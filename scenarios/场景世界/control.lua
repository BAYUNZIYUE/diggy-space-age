--[[
场景世界 · 多地图场景事件入口

模块：
- ui/topbar, ui/panels   顶部栏与五个基础面板
- poll                   投票（发起 / 改票 / 结果）
- stats                  在线统计 + 分数
- leaderboard            3 类里程碑 × maps/ 地图的排行榜
- milestones             抵达外星 / 抵达边缘 / 通关达成
- market                 每颗星球出生点旁的市场
- reset                  地图重置状态机
]]--

require "utils.data_stages"
_LIFECYCLE = _STAGE.control
_DEBUG = false
local Event = require("utils.event")

local Config = require("config")
local Topbar = require("ui.topbar")
local Cleanup = require("ui.cleanup")
local Panels = require("ui.panels")
local Scene = require("ui.screens.scene")
local Stats = require("stats")
local LB = require("leaderboard")
local Milestones = require("milestones")
local Reset = require("reset")
local Poll = require("poll_data")
local PollPopup = require("ui.poll_popup")
Poll.on_created = PollPopup.show
Poll.on_voted = PollPopup.update
Poll.on_deleted = PollPopup.remove
local Banner = require("ui.banner")
local UILoader = require("maps.ui_loader")
local Market = require("market")
local Economy = require("economy")
local Util = require("ui.util")

-- 地图 UI 的字符串路径在这里一次性解析；必须在 control.lua 解析期执行。
UILoader.load()
require("nuclear_safety").register(Event, Config.maps)

local function ensure_storage()
  storage.ui = storage.ui or {}
  if not Config.preset_by_id[storage.ui.selected_preset] then
    storage.ui.selected_preset = Config.presets[1].id
  end
  storage.ui.map_ack = storage.ui.map_ack == true

  storage.stats = storage.stats or { by_name = {} }
  storage.lb = storage.lb or {}
  LB.seed()
  storage.reset = storage.reset or { state = "idle" }

  Milestones.ensure()
  Stats.ensure()
  Reset.ensure()
  Poll.ensure()

  if not storage.run then
    storage.run = {
      id = 1,
      preset_id = storage.ui.selected_preset,
      start_tick = game.tick,
      active = true,
    }
  end
  if storage.reset.state == "idle" then
    storage.run.active = true
  end
  storage.playtime_start_tick = storage.playtime_start_tick or game.tick
end

local function build_player_gui(player)
  if not player or not player.valid then
    return
  end
  Topbar.build(player)
end

Reset.on_closed = function()
  for _, player in pairs(game.players) do
    Panels.close(player)
    if player.connected then
      build_player_gui(player)
      -- 首局和切图中途加入的玩家在这里才真正进入目标地图。
      Scene.welcome(player)
    end
  end
  -- 重置会删除区块；重新生成各星球出生点附近的区块并补市场。
  Market.ensure_all(true)
end

local function ensure_active_map()
  local map = Config.maps.active()
  if map.ensure_loaded then map.ensure_loaded() end
end

Market.on_spawn_destroyed = function(map_id)
  if Reset.get_state() == "running" then
    return
  end
  local map = Config.maps.active()
  if map.id ~= map_id then return end
  local delay = map.market and map.market.reset_delay_ticks
  if delay and delay > 0 then
    Reset.market_countdown(map_id, delay)
    return
  end
  game.print("[地图重置] 出生市场被摧毁，正在重置地图...")
  Reset.begin(map_id)
end

Event.on_init(function()
  ensure_storage()
  Reset.resume()
  Market.invalidate()
  -- 新场景已预生成原生区块。自建出生区的首图也要先走清图和重建流程。
  local map = Config.maps.active()
  if map.on_reset_rebuild then
    Reset.begin(map.id, true)
  elseif Reset.get_state() == "idle" then
    Market.ensure_all(true)
  end
end)

Event.on_configuration_changed(function()
  ensure_storage()
  Reset.resume()
  Market.invalidate()
  ensure_active_map()
  if Reset.get_state() == "idle" then
    Market.ensure_all(true)
  end
  for _, player in pairs(game.connected_players) do
    Panels.close(player)
    build_player_gui(player)
  end
end)

local function on_player_ready(event)
  local player = game.get_player(event.player_index)
  if not player or Reset.stage_join(player) then return end
  Reset.recover_player(player)
  local joined = event.name == defines.events.on_player_joined_game
  build_player_gui(player)
  if joined then Reset.show_market_countdown(player) end
  -- 每局只补一次，离线错过重置也能拿到初始物品。
  Reset.ensure_starting_items(player)
  Stats.on_player_joined(player.name)
  ensure_active_map()
  Market.ensure_for_player(player)
  if joined then
    PollPopup.update(player)
    Panels.refresh(player, true)
    Scene.welcome(player)
  end
end
Event.add(defines.events.on_player_created, on_player_ready)
Event.add(defines.events.on_player_joined_game, on_player_ready)

local function on_display_changed(event)
  local player = game.get_player(event.player_index)
  if player then
    build_player_gui(player)
    Panels.resize(player)
  end
end
Event.add(defines.events.on_player_display_resolution_changed, on_display_changed)
Event.add(defines.events.on_player_display_scale_changed, on_display_changed)
Event.add(defines.events.on_player_controller_changed, function(event)
  local player = game.get_player(event.player_index)
  if player then
    Panels.on_controller_changed(player, event.old_type)
  end
end)

Event.add(defines.events.on_pre_player_left_game, function()
  Stats.tick()
end)

local Shop = require("ui.shop")
Event.add(defines.events.on_market_item_purchased, Shop.purchased)
Event.add(defines.events.on_gui_opened, function(event)
  if event.entity and event.entity.valid and event.entity.type=="market" then Market.sync_actions() end
end)
Event.on_nth_tick(60, Market.sync_actions)
Event.add(defines.events.on_gui_click, function(event)
  local player = game.get_player(event.player_index)
  if not player then
    return
  end
  if PollPopup.on_click(player, event) then
    if Panels.get_open_panel(player) == "poll" then Panels.refresh(player) end
    return
  end
  if Cleanup.click(player, event) then return end
  if Banner.on_click(player, event) then
    return
  end
  if Topbar.on_click(player, event) then
    return
  end
  Panels.on_click(player, event)
end)

Event.add(defines.events.on_gui_closed, function(event)
  local player = game.get_player(event.player_index)
  if not player then
    return
  end
  if event.gui_type==defines.gui_type.entity then Shop.cancel(player.index) end
  Panels.on_gui_closed(player, event)
end)

Event.add(defines.events.on_gui_selection_state_changed, function(event)
  local player = game.get_player(event.player_index)
  if not player then
    return
  end
  Panels.on_gui_selection_state_changed(player, event)
end)

Event.add(defines.events.on_gui_checked_state_changed, function(event)
  local player = game.get_player(event.player_index)
  if not player then
    return
  end
  Panels.on_gui_checked_state_changed(player, event)
end)

Event.add(defines.events.on_built_entity, Stats.on_built)
Event.add(defines.events.on_robot_built_entity, Stats.on_robot_built)
Event.add(defines.events.on_space_platform_built_entity, Stats.on_platform_built)
Event.add(defines.events.on_player_mined_entity, Stats.on_mined)
Event.add(defines.events.on_player_died, Stats.on_player_died)
local Rewards = require("kill_rewards")
local Raid = require("raid.main")
Event.add(defines.events.on_script_path_request_finished, Raid.path_finished)
Event.add(defines.events.on_entity_died, function(event)
  if not Raid.death(event) then Rewards.on_death(event) end
end)
Event.add(defines.events.on_segmented_unit_died, function(event)
  if not Raid.death(event) then Rewards.on_segmented_death(event) end
end)
Event.on_nth_tick(60, Rewards.flush)
Event.add(defines.events.on_entity_died, Stats.on_entity_died)
Event.add(defines.events.on_entity_damaged, Market.on_entity_damaged)
Event.add(defines.events.on_entity_died, Market.on_entity_died)
Event.add(defines.events.on_player_repaired_entity, Market.sync_repairs)

Event.add(defines.events.on_player_changed_surface, function(event)
  Milestones.on_player_changed_surface(event)
  Market.on_player_changed_surface(event)
end)
Event.add(defines.events.on_surface_created, Market.on_surface_created)
Event.add(defines.events.on_space_platform_changed_state, Milestones.on_space_platform_changed_state)
-- 同一 tick 批量研究只重算一次，避免高等级研究连续重建所有星球的市场。
local Research = require("research_income")
local function research_changed(event)
  Research.invalidate()
  if event.research.force == game.forces.player and Reset.get_state() ~= "running" then
    storage.market_dirty = true
    if storage.run and storage.run.raid then storage.run.raid.research_dirty=true end
  end
end
Event.add(defines.events.on_research_finished, research_changed)
Event.add(defines.events.on_research_reversed, research_changed)

Event.on_nth_tick(1, function()
  Reset.on_tick()
  Raid.tick()
  Market.sync_repairs()
  local run = storage.run
  if not run or not run.active or storage.reset.state == "running" then return end
  local elapsed = game.tick - run.start_tick
  if elapsed <= 0 then return end
  local into_cycle = elapsed % Market.refresh_ticks
  if Market.refresh_ticks > 600 and into_cycle == Market.refresh_ticks - 600 then
    Market.announce_refresh()
  end
  if into_cycle == 0 then
    storage.market_dirty = nil
    Market.refresh_all()
  elseif storage.market_dirty then
    storage.market_dirty = nil
    Market.invalidate()
    Market.ensure_all(false)
  end
  if elapsed % 3600 == 0 then
    Economy.grant_income()
  end
end)

Event.on_nth_tick(Config.walk.interval, function()
  Stats.sample_walk()
end)

Event.on_nth_tick(Config.ui.score_refresh_ticks, function()
  Stats.tick()
  Poll.tick()
  Banner.update()
  -- 同一轮顶栏刷新按阵营计算一次，个人挂机比例仍分别判断。
  local rates = {}
  for _, player in pairs(game.connected_players) do
    if player.valid then
      Topbar.update_displays(player, rates)
      PollPopup.update(player)
      Panels.refresh(player)
    end
  end
end)

local function command_reply(player, text)
  if player and type(player.print) == "function" then
    player.print(text)
  else
    game.print(text)
  end
end

local function command_player(event)
  if event.player_index then
    return game.get_player(event.player_index)
  end
  return { admin = true, valid = true, name = "console" }
end

commands.add_command("dlc_reset", "管理员：10 秒后重置到指定地图（preset_id）", function(event)
  local player = command_player(event)
  local preset_id = (event.parameter or ""):match("^%s*(%S+)")
  if not preset_id or not Config.preset_by_id[preset_id] then
    command_reply(player, "用法：/dlc_reset <preset_id>；可用："
      .. table.concat(Config.preset_ids, ", "))
    return
  end
  local ok, message = Reset.start_countdown(player, preset_id)
  if not ok then
    command_reply(player, "[地图重置] " .. tostring(message))
  end
end)

for _, map in ipairs(Config.presets) do
  if map.reset_command then
    commands.add_command(map.reset_command, "管理员：按框架流程重置" .. map.name, function(event)
      if Config.maps.active() ~= map or not storage.run.active then return end
      local player = command_player(event)
      local ok, message = Reset.start_countdown(player, map.id)
      if not ok then command_reply(player, message) end
    end)
  end
end

commands.add_command("dlc_reset_cancel", "管理员：取消当前重置倒计时", function(event)
  local player = command_player(event)
  local ok, message = Reset.cancel(player)
  if not ok then
    command_reply(player, "[地图重置] " .. tostring(message))
  end
end)

local function command_words(event)
  local words = {}
  for word in (event.parameter or ""):gmatch("%S+") do
    words[#words + 1] = word
  end
  return words
end

local function leaderboard_command(name, help, handler)
  commands.add_command(name, help, function(event)
    local player = command_player(event)
    if not player or not player.admin then
      command_reply(player, "[排行榜] 仅管理员可查看或删除记录。")
      return
    end
    handler(player, command_words(event))
  end)
end

local function lb_usage(player)
  command_reply(player, "用法：/dlc_lb_list <地图ID> <里程碑ID>")
  command_reply(player, "地图：" .. table.concat(Config.preset_ids, ", "))
  local categories = {}
  for _, category in ipairs(Config.categories) do
    categories[#categories + 1] = category.id
  end
  command_reply(player, "里程碑：" .. table.concat(categories, ", "))
  command_reply(player, "删除一条：/dlc_lb_delete <地图ID> <里程碑ID> <名次>")
  command_reply(player, "清空一组：/dlc_lb_clear <地图ID> <里程碑ID> confirm")
  command_reply(player, "清理低门槛旧记录：/dlc_lb_purge_fast confirm")
end

local function check_lb_target(player, preset_id, category_id)
  if not preset_id or not category_id then
    lb_usage(player)
    return false
  end
  if not Config.preset_by_id[preset_id] then
    command_reply(player, "[排行榜] 未知地图：" .. tostring(preset_id))
    lb_usage(player)
    return false
  end
  if not Config.category_by_id[category_id] then
    command_reply(player, "[排行榜] 未知里程碑：" .. tostring(category_id))
    lb_usage(player)
    return false
  end
  return true
end

leaderboard_command("dlc_lb_list", "管理员：列出某地图/里程碑的排行榜记录", function(player, words)
  local preset_id, category_id = words[1], words[2]
  if not check_lb_target(player, preset_id, category_id) then
    return
  end

  local records = LB.get_records(preset_id, category_id)
  command_reply(player, string.format("[排行榜] %s / %s：%d 条",
    Util.preset_name(preset_id), Util.category_name(category_id), #records))
  for index, record in ipairs(records) do
    local names = {}
    for _, snapshot in ipairs(record.players or {}) do
      names[#names + 1] = snapshot.name
    end
    command_reply(player, string.format("%02d  %s  %s  %s",
      index, Util.format_ticks(record.ticks), record.run_id == 0 and "原档" or ("第" .. tostring(record.run_id or "?") .. "代"),
      #names > 0 and table.concat(names, ", ") or "—"))
  end
end)

leaderboard_command("dlc_lb_delete", "管理员：删除某地图/里程碑的第 N 名记录", function(player, words)
  local preset_id, category_id, rank = words[1], words[2], words[3]
  if not check_lb_target(player, preset_id, category_id) then
    return
  end
  if not LB.delete_record(preset_id, category_id, rank) then
    command_reply(player, "[排行榜] 删除失败：名次不存在或参数错误。")
    return
  end
  command_reply(player, string.format("[排行榜] 已删除 %s / %s 的第 %s 名记录。",
    Util.preset_name(preset_id), Util.category_name(category_id), tostring(rank)))
end)

leaderboard_command("dlc_lb_purge_fast", "管理员：清理低于入榜门槛的历史排行榜记录", function(player, words)
  if words[1] ~= "confirm" then
    command_reply(player, "[排行榜] 危险操作：请在命令末尾加 confirm，例如 /dlc_lb_purge_fast confirm")
    return
  end
  local removed = LB.purge_below_gate()
  command_reply(player, string.format("[排行榜] 已清理 %d 条低于入榜门槛的记录。", removed))
end)

leaderboard_command("dlc_lb_clear", "管理员：清空某地图/里程碑的全部排行榜记录", function(player, words)
  local preset_id, category_id, confirm = words[1], words[2], words[3]
  if not check_lb_target(player, preset_id, category_id) then
    return
  end
  if confirm ~= "confirm" then
    command_reply(player, "[排行榜] 危险操作：请在命令末尾加 confirm，例如 /dlc_lb_clear " .. preset_id .. " " .. category_id .. " confirm")
    return
  end
  LB.clear(preset_id, category_id)
  command_reply(player, string.format("[排行榜] 已清空 %s / %s 的全部记录。",
    Util.preset_name(preset_id), Util.category_name(category_id)))
end)

if script.test_arg == "selfcheck" then
  require("ui.selfcheck").schedule()
elseif script.test_arg == "cleanup_check" then
  require("ui.cleanup_check")
elseif script.test_arg == "nuclear_check" then
  require("ui.nuclear_check")
elseif Config.maps.tests[script.test_arg] then
  require(Config.maps.tests[script.test_arg])
end
