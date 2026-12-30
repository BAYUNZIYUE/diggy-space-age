--[[
地图重置状态机。

阶段：move_out → wipe → apply → reset_global → rebuild → move_in → close
- 分帧清理表面，每 tick 最多 Config.reset.batch_surfaces 个
- 每个表面用 surface.clear(true) 一次删光区块和实体，不再逐区块 delete_chunk
- 玩家先搬到永不重置的 lobby 表面
- 只重置 nauvis 的地图生成参数；其他行星清空后按各自原型默认重新生成
- storage.lb 永久保留；storage.stats / milestones 每局归零
]]--

local Config = require("config")
local Maps = require("maps.init")
local Stats = require("stats")
local Milestones = require("milestones")
local Market = require("market")
local Raid = require("raid.main")
local Util = require("ui.util")
local T = require("ui.tokens")

local Reset = {}

local BASIC_SCALARS = {
  "default_enable_all_autoplace_controls", "height", "no_enemies_mode",
  "peaceful_mode", "seed", "starting_area", "width",
}
local CLIFF_FIELDS = {
  "cliff_elevation_0", "cliff_elevation_interval", "cliff_smoothing",
  "control", "name", "richness",
}
local DIFF_FIELDS = { "technology_price_multiplier" }
local EVO_FIELDS = { "destroy_factor", "enabled", "pollution_factor", "time_factor" }
local EXP_FIELDS = {
  "build_base_unit_dispatch_cooldown", "enabled", "evolution_group_size_factor",
  "max_expansion_cooldown", "max_expansion_distance", "min_expansion_cooldown",
  "min_expansion_distance", "settler_group_max_size", "settler_group_min_size",
}
local POLL_FIELDS = {
  "ageing", "diffusion_ratio", "enabled",
  "enemy_attack_pollution_consumption_modifier",
  "min_pollution_to_damage_trees", "pollution_restored_per_tree_damage",
}
local ASTEROID_FIELDS = { "max_ray_portals_expanded_per_tick", "spawning_rate" }

local function copy_fields(src, fields)
  if not src then
    return nil
  end
  local out = {}
  local any = false
  for _, key in ipairs(fields) do
    local value = src[key]
    if value ~= nil then
      out[key] = value
      any = true
    end
  end
  return any and out or nil
end

local function copy_dict(src)
  if not src then
    return nil
  end
  local out = {}
  local any = false
  for key, value in pairs(src) do
    out[key] = value
    any = true
  end
  return any and out or nil
end

local function copy_fsr(src)
  return {
    frequency = src.frequency,
    size = src.size,
    richness = src.richness,
  }
end

local function merge_fsr(dst, src)
  if src.frequency ~= nil then dst.frequency = src.frequency end
  if src.size ~= nil then dst.size = src.size end
  if src.richness ~= nil then dst.richness = src.richness end
end

-- 不使用 math.random：所有端必须得到同一个 map seed。
-- run_id 每局递增，tick 在应用参数时已经同步，preset 名做哈希，足够产生不同的地图。
local function deterministic_seed(preset_id)
  local run_id = storage.run and storage.run.id or 0
  local text = tostring(preset_id or "")
  local name_hash = 0
  for i = 1, #text do
    name_hash = (name_hash * 31 + text:byte(i)) % 4294967296
  end
  return (run_id * 1103515245 + game.tick * 12345 + name_hash) % 4294967296
end

function Reset.ensure()
  if not storage.reset then
    storage.reset = { state = "idle" }
  end
  if not storage.reset.state then
    storage.reset.state = "idle"
  end
  if storage.reset.state == "running" and not storage.reset.phase then
    storage.reset.phase = "move_out"
  end
end

function Reset.get_state()
  Reset.ensure()
  return storage.reset.state
end

--- 全部玩家 按 player.index 固定顺序，避免传送/复位顺序在不同端不一致。
local function sorted_players()
  local players = {}
  for _, player in pairs(game.players) do
    players[#players + 1] = player
  end
  table.sort(players, function(a, b)
    return a.index < b.index
  end)
  return players
end

-- 先按两格间距围绕出生点分散，再用空余格。所有客户端按玩家编号和固定方向遍历。
function Reset.find_player_spawn_positions(surface, spawn, count)
  local positions, used = {}, {}
  local rules = surface.name == Maps.active_surface_name() and Maps.active().spawn
  local function try(x, y)
    if #positions >= count then return end
    local key = x .. "," .. y
    if used[key] then return end
    used[key] = true
    if rules and rules.allowed and not rules.allowed(x, y) then return end
    if not surface.is_chunk_generated({math.floor(x/32), math.floor(y/32)}) then return end
    local pos = {x=x, y=y}
    if surface.can_place_entity{name="character", position=pos, force="player"} then
      positions[#positions+1] = pos
    end
  end
  try(spawn.x, spawn.y)
  for _, step in ipairs({2, 1}) do
    for r = step, rules and rules.radius or 32, step do
      if #positions >= count then return positions end
      for d = -r, r, step do
        try(spawn.x + d, spawn.y - r)
        try(spawn.x + d, spawn.y + r)
        if math.abs(d) < r then
          try(spawn.x - r, spawn.y + d)
          try(spawn.x + r, spawn.y + d)
        end
      end
    end
  end
  return positions
end

local function move_character(character, surface, position, spawn)
  if position and character.teleport(position, surface) then return true end
  -- 只在预留点不足或传送失败时按实际碰撞重找，不反复传送到同一点。
  local free = surface.find_non_colliding_position("character", spawn, 32, 0.5)
  if free and character.teleport(free, surface) then return true end
  log("[reset] 无可用落点，目标表面 " .. surface.name)
  return false
end

function Reset.get_preset_id()
  Reset.ensure()
  return storage.reset.preset_id or (storage.ui and storage.ui.selected_preset) or Config.presets[1].id
end

local function clear_loadout(player, character)
  if player.cursor_stack and player.cursor_stack.valid_for_read then player.cursor_stack.clear() end
  for _,slot in ipairs{"character_main","character_trash","character_guns","character_ammo","character_armor"} do
    local inv=character.get_inventory(defines.inventory[slot])
    if inv then inv.clear() end
  end
  character.clear_items_inside()
end

--- 每局只补一次。无角色的玩家在第一次取得角色时先清旧装备。
function Reset.ensure_starting_items(player)
  if not player or not player.valid or not storage.run then
    return false
  end
  local character = player.character
  if not character or not character.valid then
    return false
  end

  local pending = storage.pending_loadout_reset
  if pending and pending[player.index] then
    clear_loadout(player, character)
    pending[player.index] = nil
  end
  local run_id = storage.run.id or 0
  if storage.starting_items_run ~= run_id then
    storage.starting_items_run = run_id
    storage.starting_items_given = {}
  end
  storage.starting_items_given = storage.starting_items_given or {}
  if storage.starting_items_given[player.name] then
    return false
  end

  local complete = true
  for _, item in ipairs(Config.starting_items) do
    local missing = item.count - character.get_item_count(item.name)
    if missing > 0 then
      local inserted = character.insert { name = item.name, count = missing }
      if inserted < missing then
        complete = false
      end
    end
  end

  if complete then
    storage.starting_items_given[player.name] = true
  end
  return complete
end

function Reset.countdown_remaining()
  Reset.ensure()
  local r = storage.reset
  if r.state ~= "countdown" then
    return 0
  end
  return math.max(0, math.ceil((r.countdown_end - game.tick) / 60))
end

function Reset.is_admin(player)
  return player and player.valid and player.admin
end

function Reset.start_countdown(player, preset_id)
  Reset.ensure()
  if not Reset.is_admin(player) then
    return false, "仅管理员可重置"
  end
  if storage.reset.state ~= "idle" then
    return false, "当前已有重置流程"
  end
  if not Config.preset_by_id[preset_id] then
    return false, "未知地图"
  end

  storage.reset = {
    state = "countdown",
    preset_id = preset_id,
    countdown_end = game.tick + Config.reset.countdown_ticks,
    initiator = player.name,
  }
  game.print("[地图重置] " .. player.name .. " 发起重置为「"
    .. Util.preset_name(preset_id) .. "」，10 秒后执行。")
  return true
end

local NOTICE = "sf_market_reset_notice"

function Reset.show_market_countdown(player)
  local r = storage.reset
  if not r or not r.market_destroyed then return end
  local frame = player.gui.screen[NOTICE]
  if not frame then
    frame = player.gui.screen.add{type="frame", name=NOTICE, direction="vertical"}
    frame.ignored_by_interaction = true
    local label = frame.add{type="label", name="remaining"}
    label.style.font = "default-large-bold"
    label.style.font_color = {1, 0.55, 0.2}
  end
  frame.remaining.caption = string.format("出生市场已被摧毁  ·  地图即将重置  %d 秒", Reset.countdown_remaining())
  frame.force_auto_center()
  frame.bring_to_front()
end

local function update_market_countdown()
  for _, player in pairs(game.connected_players) do
    Reset.show_market_countdown(player)
  end
end

function Reset.market_countdown(map_id, delay)
  Reset.ensure()
  if storage.reset.state == "running" or storage.reset.market_destroyed then return end
  storage.reset = {
    state = "countdown", preset_id = map_id, market_destroyed = true,
    duration = delay, countdown_end = game.tick + delay,
  }
  update_market_countdown()
end

function Reset.cancel(player)
  Reset.ensure()
  if not Reset.is_admin(player) then
    return false, "仅管理员可取消"
  end
  if storage.reset.market_destroyed then return false, "出生市场已被摧毁，无法取消重置" end
  if storage.reset.state ~= "countdown" then
    return false, "当前没有可取消的重置"
  end
  storage.reset = { state = "idle" }
  game.print("[地图重置] " .. player.name .. " 已取消本次重置。")
  return true
end

function Reset.begin(preset_id, first_run)
  Reset.ensure()
  if storage.reset.state == "running" then
    return false
  end
  if not Config.preset_by_id[preset_id] then
    return false
  end

  if storage.reset.market_destroyed then
    for _, player in pairs(game.players) do
      local frame = player.gui.screen[NOTICE]
      if frame then frame.destroy() end
    end
  end
  local old_run_id = not first_run and storage.run and storage.run.id or 0
  local old_map = Maps.active()
  Raid.clear()
  if not first_run and old_map and type(old_map.on_leave) == "function" then
    pcall(old_map.on_leave)
  end
  if storage.run then
    storage.run.active = false
  end

  storage.reset = {
    state = "running",
    phase = "move_out",
    preset_id = preset_id,
    old_run_id = old_run_id,
    first_run = first_run,
    -- 首局沿用开图种子，避免每次在同一个 tick 开图生成相同地形。
    initial_seed = first_run and game.surfaces[Config.reset.default_surface].map_gen_settings.seed or nil,
    started_tick = game.tick,
    wipe_list = nil,
    wipe_index = 0,
    spawn = nil,
    new_run_created = false,
  }
  if not first_run then
    game.print("[地图重置] 开始重置为「" .. Util.preset_name(preset_id) .. "」...")
  end
  return true
end

local function get_lobby()
  local name = Config.reset.lobby_surface
  local surface = game.surfaces[name]
  if surface and surface.valid then
    return surface
  end

  local size = Config.reset.lobby_size
  local settings = {
    seed = 1,
    width = size,
    height = size,
    starting_area = 1,
    peaceful_mode = true,
    no_enemies_mode = true,
    autoplace_controls = {},
    default_enable_all_autoplace_controls = false,
    property_expression_names = {},
  }
  surface = game.create_surface(name, settings)
  surface.request_to_generate_chunks({ 0, 0 }, 1)
  surface.force_generate_chunk_requests()

  local entities = surface.find_entities_filtered {
    area = { { -16, -16 }, { 16, 16 } },
  }
  for _, entity in pairs(entities) do
    if entity and entity.valid then
      entity.destroy()
    end
  end

  local tiles = {}
  for x = -12, 12 do
    for y = -12, 12 do
      tiles[#tiles + 1] = { name = "lab-dark-1", position = { x, y } }
    end
  end
  pcall(function()
    surface.set_tiles(tiles, true, true, true)
  end)

  for _, force in pairs(game.forces) do
    force.set_surface_hidden(surface, true)
  end

  return surface
end

local function leave_remote(player)
  if player.connected and player.controller_type == defines.controllers.remote then
    player.exit_remote_view()
  end
end

local function move_players_to_lobby(players)
  local lobby = get_lobby()
  local spawn = {x=0.5, y=0.5}
  local positions = Reset.find_player_spawn_positions(lobby, spawn, #players)
  for i, player in ipairs(players) do
    player.opened = nil
    pcall(function() player.driving = false end)
    local character = player.character
    if character and character.valid and character.surface ~= lobby then
      if not move_character(character, lobby, positions[i], spawn) then
        error("玩家无法移入中转区 " .. player.index)
      end
    end
    -- 平台上可能无法直接退出远程视角，等身体转移后再退出。
    leave_remote(player)
  end
end

-- 离线时 character 为空，视角所在表面也可能与身体不同。旧档没有待送回记录，
-- 仍按身体所在表面救援。正常跨星球、查看远程地图都不应触发传送。
function Reset.recover_player(player)
  local r, run = storage.reset, storage.run
  if not run or not run.active or (r.state == "running" and r.phase ~= "close") then return end
  local pending = run.pending_returns
  if not (pending and pending[player.index]) and player.physical_surface.name ~= Config.reset.lobby_surface then
    return
  end
  local character = player.character
  if not character or not character.valid then return end
  local surface = game.surfaces[run.spawn_surface or Maps.active_surface_name()]
  if not surface or not surface.valid then return end
  local spawn = game.forces.player.get_spawn_position(surface)
  local pos = Reset.find_player_spawn_positions(surface, spawn, 1)[1]
  if not move_character(character, surface, pos, spawn) then return end
  if pending then pending[player.index] = nil end
  leave_remote(player)
  Reset.ensure_starting_items(player)
end

local function recover_connected()
  for _, player in pairs(game.connected_players) do
    Reset.recover_player(player)
  end
end

-- 清图过程中加入的角色也要避开待删除的区块。move_in 后的加入走正常出生流程。
function Reset.stage_join(player)
  local r = storage.reset
  if not r or r.state ~= "running" or r.phase == "close" then return false end
  move_players_to_lobby({player})
  return true
end

local function build_wipe_list()
  local list = {}
  local surfaces = {}
  for _, surface in pairs(game.surfaces) do
    if surface.valid and surface.name ~= Config.reset.lobby_surface then
      surfaces[#surfaces + 1] = surface
    end
  end
  table.sort(surfaces, function(a, b)
    -- 平台销毁是延迟执行的。先解除与行星的关联，最后清理新地星。
    if (a.platform ~= nil) ~= (b.platform ~= nil) then return a.platform ~= nil end
    if a.name == Config.reset.default_surface then return false end
    if b.name == Config.reset.default_surface then return true end
    return a.name < b.name
  end)

  -- 只记录表面，不再枚举每个区块。实际清理在 do_wipe 里用 surface.clear(true) 一次完成。
  for _, surface in ipairs(surfaces) do
    list[#list + 1] = {
      surface = surface.name,
      platform = surface.platform ~= nil,
    }
  end
  return list
end

local function merge_basic(dst, src)
  if not src then
    return
  end

  for _, key in ipairs(BASIC_SCALARS) do
    local value = src[key]
    if value ~= nil then
      dst[key] = value
    end
  end

  for key, value in pairs(src.autoplace_controls or {}) do
    dst.autoplace_controls[key] = dst.autoplace_controls[key] or {}
    merge_fsr(dst.autoplace_controls[key], value)
  end

  for key, value in pairs(src.property_expression_names or {}) do
    dst.property_expression_names[key] = value
  end

  local cliff = copy_fields(src.cliff_settings, CLIFF_FIELDS)
  if cliff then
    dst.cliff_settings = dst.cliff_settings or {}
    for key, value in pairs(cliff) do
      dst.cliff_settings[key] = value
    end
  end

  local points = src.starting_points
  if points then
    local out = {}
    for i = 1, #points do
      out[i] = { x = points[i].x, y = points[i].y }
    end
    dst.starting_points = out
  end
end

local function merge_advanced(dst, src)
  if not src then
    return
  end
  local difficulty = copy_fields(src.difficulty_settings, DIFF_FIELDS)
  if difficulty then
    dst.difficulty_settings = difficulty
  end
  local evolution = copy_fields(src.enemy_evolution, EVO_FIELDS)
  if evolution then
    dst.enemy_evolution = evolution
  end
  local expansion = copy_fields(src.enemy_expansion, EXP_FIELDS)
  if expansion then
    dst.enemy_expansion = expansion
  end
  local pollution = copy_fields(src.pollution, POLL_FIELDS)
  if pollution then
    dst.pollution = pollution
  end
  local asteroids = copy_fields(src.asteroids, ASTEROID_FIELDS)
  if asteroids then
    dst.asteroids = asteroids
  end
end

local function copy_autoplace_settings(src)
  if not src then
    return nil
  end
  local out = {}
  for type_name, setting in pairs(src) do
    local copied = {
      treat_missing_as_default = setting.treat_missing_as_default,
    }
    if setting.settings then
      copied.settings = {}
      for name, fsr in pairs(setting.settings) do
        copied.settings[name] = copy_fsr(fsr)
      end
    end
    out[type_name] = copied
  end
  return out
end

--- 星球专属地图生成基底。
--- game.default_map_gen_settings 是「所有星球并集」（28 项），直接给 Nauvis 会生成草星/雷星植物矿；
--- planet.prototype.map_gen_settings 才是 Nauvis 自己的 12 项控制。
function Reset.build_map_gen_settings(preset_id, seed)
  local defaults = game.default_map_gen_settings
  local planet = game.planets and game.planets[Config.reset.default_surface]
  local planet_settings = planet and planet.prototype and planet.prototype.map_gen_settings
  local settings = {}

  for _, key in ipairs(BASIC_SCALARS) do
    local value = defaults[key]
    if value ~= nil then
      settings[key] = value
    end
  end

  settings.autoplace_controls = {}
  local source_controls = (planet_settings and planet_settings.autoplace_controls)
    or defaults.autoplace_controls
    or {}
  for key, value in pairs(source_controls) do
    settings.autoplace_controls[key] = copy_fsr(value)
  end

  settings.property_expression_names = copy_dict(
    (planet_settings and planet_settings.property_expression_names)
      or defaults.property_expression_names
  ) or {}

  settings.cliff_settings = copy_fields(
    (planet_settings and planet_settings.cliff_settings) or defaults.cliff_settings,
    CLIFF_FIELDS
  )

  local autoplace_settings = copy_autoplace_settings(
    (planet_settings and planet_settings.autoplace_settings) or defaults.autoplace_settings
  )
  if autoplace_settings then
    settings.autoplace_settings = autoplace_settings
  end

  settings.seed = seed or deterministic_seed(preset_id)
  settings.starting_points = { { x = 0, y = 0 } }
  settings.default_enable_all_autoplace_controls = false

  local preset = prototypes.map_gen_preset[Maps.map_gen_preset_for(preset_id)]
  if preset then
    merge_basic(settings, preset.basic_settings)
    merge_advanced(settings, preset.advanced_settings)
  end

  return settings
end

local function do_move_out()
  local r = storage.reset
  move_players_to_lobby(sorted_players())
  game.forces.player.clear_chart()
  r.wipe_list = build_wipe_list()
  r.wipe_index = 0
  r.phase = #r.wipe_list > 0 and "wipe" or "apply"
  log(string.format("[reset] 待清理表面=%d 个", #r.wipe_list))
  game.print("[地图重置] 玩家已转移到中转区，正在清理地图...")
end

local function do_wipe()
  local r = storage.reset
  if not r.wipe_list then
    r.wipe_list = build_wipe_list()
    r.wipe_index = 0
  end

  local batch = Config.reset.batch_surfaces or 1
  for _ = 1, batch do
    -- destroy(1) 只提交删除请求。确认旧平台已消失，才允许清理行星。
    if r.wait_platform then
      local pending = game.surfaces[r.wait_platform]
      if pending and pending.valid and pending.platform then
        if game.tick - r.wait_tick > 600 then error("太空平台删除超时 " .. r.wait_platform) end
        return
      end
      r.wait_platform, r.wait_tick = nil, nil
    end
    r.wipe_index = r.wipe_index + 1
    local item = r.wipe_list[r.wipe_index]
    if not item then
      break
    end
    local surface = game.surfaces[item.surface]
    if surface and surface.valid then
      if surface.platform then
        surface.platform.destroy(1)
        r.wait_platform, r.wait_tick = item.surface, game.tick
        return
      else
        -- clear 在下一刻执行。旧区块仍存在时不要改种子。
        surface.clear(true)
      end
    end
  end

  if r.wipe_index >= #r.wipe_list then
    r.wipe_list = nil
    r.wipe_index = 0
    r.phase = "apply"
  end
end

local function do_apply()
  local r = storage.reset
  local surface = game.surfaces[Config.reset.default_surface]
  if not surface or not surface.valid then
    r.phase = "close"
    return
  end

  -- 只在清图结束后写一次，保持原来重建阶段的选种时机。
  surface.map_gen_settings = Reset.build_map_gen_settings(r.preset_id, r.initial_seed)
  if not Maps.by_id[r.preset_id].on_reset_rebuild then
    surface.request_to_generate_chunks({ 0, 0 }, 2)
    surface.force_generate_chunk_requests()
  end
  r.phase = "reset_global"
end

local function clear_statistics(force, surface)
  pcall(function()
    force.get_item_production_statistics(surface).clear()
  end)
  pcall(function()
    force.get_fluid_production_statistics(surface).clear()
  end)
  pcall(function()
    force.get_kill_count_statistics(surface).clear()
  end)
  pcall(function()
    force.get_entity_build_count_statistics(surface).clear()
  end)
end

local function do_reset_global()
  storage.pending_loadout_reset = {}
  local r = storage.reset
  local force = game.forces.player

  force.reset()
  game.forces.enemy.reset_evolution()
  force.clear_chart()
  force.rockets_launched = 0

  local surfaces = {}
  for _, surface in pairs(game.surfaces) do
    if surface.valid and surface.name ~= Config.reset.lobby_surface then
      surfaces[#surfaces + 1] = surface
    end
  end
  table.sort(surfaces, function(a, b)
    return a.name < b.name
  end)

  for _, surface in ipairs(surfaces) do
    if surface.valid then
      pcall(function()
        surface.clear_pollution()
      end)
      clear_statistics(force, surface)
      pcall(function()
        for _, tag in pairs(force.find_chart_tags(surface)) do
          if tag and tag.valid then
            tag.destroy()
          end
        end
      end)
    end
  end

  for _, player in ipairs(sorted_players()) do
    local character = player.character
    if character and character.valid then
      clear_loadout(player, character)
      character.health = character.max_health
    else
      storage.pending_loadout_reset[player.index] = true
    end
  end

  r.phase = "rebuild"
end

local function do_rebuild()
  local r = storage.reset
  -- storage.run 要到下面才会切到新 preset，这里必须按 r.preset_id 取地图。
  local map = Maps.by_id[r.preset_id] or Maps.active()
  local map_surface_name = map and map.surface_name
  local surface = game.surfaces[Config.reset.default_surface]
  local spawn = { x = 0, y = 0 }
  r.surface = Config.reset.default_surface

  -- 未接管重建的普通地图在 Nauvis 出生。
  if not (map and map.on_reset_rebuild) and (not map_surface_name or map_surface_name == Config.reset.default_surface) then
    if surface and surface.valid then
      spawn = surface.find_non_colliding_position("character", { 0, 0 }, 64, 0.5) or spawn
      game.forces.player.set_spawn_position(spawn, surface)
    end
    r.spawn = { x = spawn.x, y = spawn.y }

  end

  -- 断点续跑防重复：崩溃后重进 rebuild 阶段不重复递增 run / 重复清统计。
  if not r.new_run_created then
    storage.run = {
      id = (r.old_run_id or 0) + 1,
      preset_id = r.preset_id,
      start_tick = game.tick,
      active = true,
    }
    game.reset_time_played()
    storage.playtime_start_tick = game.tick
    storage.ui.selected_preset = r.preset_id

    Market.reset_rotation()
    Milestones.reset()
    Stats.reset(game.tick)
    r.new_run_created = true
  end

  -- 地图自己的重建钩子，必须在 storage.run 已经指向新 preset 之后调用。
  if map and type(map.on_reset_rebuild) == "function" then
    local built = map.on_reset_rebuild(r)
    if not built or not built.valid then
      error("地图重建失败：" .. tostring(map.id))
    end
    surface = built
    r.surface = surface.name
    spawn = game.forces.player.get_spawn_position(surface) or spawn
    r.spawn = { x = spawn.x, y = spawn.y }
  end
  storage.run.spawn_surface = r.surface

  -- 先切换周目和价格配置，再放市场，最后为玩家选取无碰撞落点。
  if not Market.ensure_surface(surface, true) then
    log("[reset] 出生市场首次放置失败，将在收尾阶段重试")
  end
  r.phase = "move_in"
end

local function do_move_in()
  local r = storage.reset
  local surface = game.surfaces[r.surface or Config.reset.default_surface]
  local spawn = r.spawn or { x = 0, y = 0 }

  local players = sorted_players()
  if not surface or not surface.valid then
    r.phase = "close"
    return
  end
  local positions = Reset.find_player_spawn_positions(surface, spawn, #players)
  local position_index = 1
  local pending = {}
  storage.run.pending_returns = pending

  for _, player in ipairs(players) do
    if player.connected and (not player.character or not player.character.valid) then
      pcall(function()
        player.create_character()
      end)
    end
    if player.character and player.character.valid then
      local position = positions[position_index]
      position_index = position_index + 1
      if move_character(player.character, surface, position, spawn) then
        leave_remote(player)
        player.character.health = player.character.max_health
        Reset.ensure_starting_items(player)
      else
        pending[player.index] = true
      end
    else
      pending[player.index] = true
    end
  end

  r.phase = "close"
end

local function notify_closed(phase, preset_id)
  if not Reset.on_closed then
    return
  end
  local ok, err = pcall(Reset.on_closed)
  if not ok then
    log("[reset] on_closed 失败：phase=" .. phase .. " preset=" .. tostring(preset_id)
      .. " error=" .. tostring(err))
  end
end

local function do_close()
  local r = storage.reset
  local preset_name = Util.preset_name(r.preset_id)
  local duration = math.max(0, game.tick - (r.started_tick or game.tick))
  storage.reset = { state = "idle" }

  recover_connected()
  notify_closed("close", r.preset_id)

  local map = Maps.active()
  game.print(Maps.entry_message(map), { color = T.color.header_online })
  if map and type(map.on_enter) == "function" then
    pcall(map.on_enter)
  end

  log(string.format("[reset] 完成 preset=%s 用时=%d tick", tostring(r.preset_id), duration))
  if not r.first_run then game.print("[地图重置] 已重置为「" .. preset_name .. "」。") end
end

function Reset.get_progress()
  Reset.ensure()
  local r = storage.reset
  if not r or r.state == "idle" then
    return nil
  end

  if r.state == "countdown" then
    local total = r.duration or Config.reset.countdown_ticks
    local remaining = math.max(0, r.countdown_end - game.tick)
    local processed = total - remaining
    return {
      phase = "countdown",
      market_destroyed = r.market_destroyed,
      phase_name = "倒计时",
      processed = processed,
      total = total,
      percent = total > 0 and processed / total or 0,
    }
  end

  if r.state == "running" then
    if r.phase == "wipe" and r.wipe_list then
      local total = #r.wipe_list
      local processed = math.min(r.wipe_index or 0, total)
      return {
        phase = "wipe",
        phase_name = "清理地图",
        processed = processed,
        total = total,
        percent = total > 0 and processed / total or 0,
      }
    end

    local names = {
      move_out = "转移玩家",
      apply = "应用地图参数",
      reset_global = "复位全局数据",
      rebuild = "重建出生点",
      move_in = "送回玩家",
      close = "收尾",
    }
    return {
      phase = r.phase,
      phase_name = names[r.phase] or "准备中",
      processed = 0,
      total = 0,
      percent = 0,
    }
  end

  return nil
end

--- 重置失败兜底：不让单个阶段错误打崩整个场景。
function Reset.abort(message)
  local r = storage.reset
  local preset_id = r and r.preset_id
  storage.reset = { state = "idle" }
  if storage.run then
    storage.run.active = true
  end

  local surface = game.surfaces[(r and r.surface) or Config.reset.default_surface]
  if surface and surface.valid then
    local spawn = game.forces.player.get_spawn_position(surface) or { x = 0, y = 0 }
    local players = sorted_players()
    local positions = Reset.find_player_spawn_positions(surface, spawn, #players)
    local position_index = 1
    for _, player in ipairs(players) do
      if player.character and player.character.valid then
        local position = positions[position_index]
        position_index = position_index + 1
        pcall(function()
          move_character(player.character, surface, position, spawn)
        end)
        Reset.ensure_starting_items(player)
      end
    end
  end

  notify_closed("abort", preset_id)
  log("[reset] 中止：" .. tostring(message) .. " preset=" .. tostring(preset_id))
  if script.test_arg == "selfcheck" or Maps.tests[script.test_arg] then
    script.finish_test(false)
  end
  game.print("[地图重置] 执行失败，已中止：" .. tostring(message))
end

function Reset.on_tick()
  Reset.ensure()
  local r = storage.reset
  -- 覆盖旧档读入、角色延迟恢复和临时没有安全落点的情况。
  if r.state ~= "running" and game.tick % 60 == 0 then recover_connected() end
  if r.state == "idle" then
    return
  end
  if r.state == "countdown" then
    if game.tick >= r.countdown_end then
      Reset.begin(r.preset_id)
    elseif r.market_destroyed and (r.countdown_end - game.tick) % 60 == 0 then
      update_market_countdown()
    end
    return
  end
  if r.state ~= "running" then
    return
  end

  local ok, err = pcall(function()
    if r.phase == "wipe" then
      for _, player in pairs(game.connected_players) do leave_remote(player) end
    end
    if r.phase == "move_out" then
      do_move_out()
    elseif r.phase == "wipe" then
      do_wipe()
    elseif r.phase == "apply" then
      do_apply()
    elseif r.phase == "reset_global" then
      do_reset_global()
    elseif r.phase == "rebuild" then
      do_rebuild()
    elseif r.phase == "move_in" then
      do_move_in()
    elseif r.phase == "close" then
      do_close()
    else
      r.phase = "move_out"
    end
  end)
  if not ok then
    Reset.abort(err)
  end
end

function Reset.resume()
  Reset.ensure()
  local r = storage.reset
  if r.state == "running" then
    if not r.phase then
      r.phase = "move_out"
    end
    -- 清理阶段每次读档都按表面重建列表：既便宜，也兼容旧版按区块保存的 wipe_list。
    if r.phase == "wipe" then
      r.wipe_list = build_wipe_list()
      r.wipe_index = 0
    end
  elseif r.state == "countdown" and game.tick >= r.countdown_end then
    Reset.begin(r.preset_id)
  end
end

return Reset
