-- 危险矿场：第二张地图的主流程（重建/离场/完整设置恢复）。
local Event = require("utils.event")
local Rules = require("maps.danger_ore.rules")
local Generator = require("maps.danger_ore.generator")
local Terraforming = require("maps.danger_ore.terraforming")
local Planets = require("maps.danger_ore.planets")
local Restrictions = require("maps.danger_ore.restrictions")
local Enemies = require("maps.danger_ore.enemies")
local MapEconomy = require("maps.danger_ore.extra_income")
require("maps.danger_ore.gameplay")

local Main = {}

-- 单项科技的总价只读。每局只预付一次，切换研究时由引擎保存已投入的进度。
local function discount_discoveries(force)
  for _, planet in ipairs({ "vulcanus", "gleba", "fulgora", "aquilo" }) do
    local tech = force.technologies["planet-discovery-" .. planet]
    if tech and not tech.researched then
      tech.saved_progress = 1 - 2 / game.difficulty_settings.technology_price_multiplier
    end
  end
end

local function configure_map_gen(surface)
  local mgs = surface.map_gen_settings
  local controls = mgs.autoplace_controls or {}
  mgs.autoplace_controls = controls
  for _, key in ipairs({ "stone", "crude-oil", "water" }) do
    if not controls[key] then
      controls[key] = { frequency = 1, size = 1, richness = 1 }
    end
  end
  for name, fsr in pairs(controls) do
    if name == "stone" then
      fsr.frequency = 3
      fsr.size = 3
      fsr.richness = 3
    elseif name == "crude-oil" then
      -- 石油：分布/大小 300%，资源含量（富裕）400%。
      fsr.frequency = 3
      fsr.size = 3
      fsr.richness = 4
    elseif name == "water" then
      if fsr.frequency ~= nil then fsr.frequency = 1 end
      if fsr.size ~= nil then fsr.size = 1 end
      if fsr.richness ~= nil then fsr.richness = 1 end
    else
      if fsr.frequency ~= nil then fsr.frequency = 1 end
      if fsr.size ~= nil then fsr.size = 0 end
      if fsr.richness ~= nil then fsr.richness = 1 end
    end
  end
  mgs.default_enable_all_autoplace_controls = false
  mgs.starting_area = 0

  local cliff = mgs.cliff_settings or {}
  cliff.name = cliff.name or "cliff"
  cliff.cliff_elevation_0 = 1024
  cliff.cliff_elevation_interval = 10
  mgs.cliff_settings = cliff

  local as = mgs.autoplace_settings or {}
  as.tile = { treat_missing_as_default = false, settings = {} }
  for _, name in ipairs({
    "grass-1", "grass-2", "grass-3", "grass-4",
    "deepwater", "deepwater-green", "water", "water-green", "water-mud", "water-shallow",
  }) do
    as.tile.settings[name] = { frequency = 1, size = 1, richness = 1 }
  end
  as.decorative = { treat_missing_as_default = false, settings = {} }
  -- 资源实体的 FSR 也同步为对应数值，避免引擎以实体设置为准时退回 100%。
  as.entity = as.entity or { treat_missing_as_default = true, settings = {} }
  as.entity.settings = as.entity.settings or {}
  as.entity.settings["stone"] = { frequency = 3, size = 3, richness = 3 }
  as.entity.settings["crude-oil"] = { frequency = 3, size = 3, richness = 4 }
  mgs.autoplace_settings = as
  surface.map_gen_settings = mgs
end

function Main.rebuild(r)
  local surface = game.surfaces[Rules.SURFACE]
  assert(surface and surface.valid, "危险矿场：找不到新地星表面")
  local run = storage.run
  local state = { run_id = run.id }
  Enemies.init(state)
  run.danger_ore = state

  local seed = surface.map_gen_settings.seed or 1
  state.seed = seed
  local names = {}
  for _, theme in ipairs(Rules.THEMES) do
    names[#names + 1] = theme.name
  end
  local rng = game.create_random_generator(seed)
  if rng.re_seed then
    rng.re_seed(seed)
  end
  table.shuffle_table(names, rng)
  state.theme_order = names

  local force = game.forces.player
  local military = force.technologies["military"]
  local evolution = game.map_settings.enemy_evolution
  state.saved = {
    tech_multiplier = game.difficulty_settings.technology_price_multiplier,
    always_day = surface.always_day,
    peaceful_mode = surface.peaceful_mode,
    manual_mining_speed_modifier = force.manual_mining_speed_modifier,
    manual_crafting_speed_modifier = force.manual_crafting_speed_modifier,
    character_running_speed_modifier = force.character_running_speed_modifier,
    character_inventory_slots_bonus = force.character_inventory_slots_bonus,
    military_researched = military and military.researched or false,
    enemy_pollution_factor = evolution and evolution.pollution_factor or nil,
  }

  game.difficulty_settings.technology_price_multiplier = 10
  discount_discoveries(force)
  surface.always_day = false
  surface.peaceful_mode = false
  force.manual_mining_speed_modifier = 1
  force.manual_crafting_speed_modifier = 1
  force.character_running_speed_modifier = 0.1
  force.character_inventory_slots_bonus = 20
  -- 开局默认已研究军工学（military），解锁冲锋枪、霰弹枪与霰弹；离场时恢复原状态。
  if military then
    military.researched = true
  end
  MapEconomy.sync_mining(state, force)
  -- 污染排放与污染扩散保持原版；只把污染对进化因子的贡献降为原来的 1/5。
  if evolution and state.saved.enemy_pollution_factor ~= nil then
    evolution.pollution_factor = state.saved.enemy_pollution_factor / 5
  end

  configure_map_gen(surface)
  Terraforming.init(state)
  Restrictions.enter(state)
  local shape = Generator.bind(state)
  local early = Terraforming.prepare_early_chunks(state, surface, shape)

  force.set_spawn_position({ x = 0.5, y = 0.5 }, surface)

  -- 只自动生成出生点周围 3×3 区块（原 9×9 的 1/3 边长），其余在探索时生成。
  surface.request_to_generate_chunks({ 0, 0 }, 1)
  surface.force_generate_chunk_requests()
  -- 生成并标记与初始 512×512 开发区相邻的黑暗区块，让污染数值标记可见且只出现在前沿。
  Terraforming.seed_frontier(state, surface)

  -- 出生地附近固定的 1000% 原油井。
  local oil_pos = { x = -11.5, y = 0.5 }
  if surface.can_place_entity { name = "crude-oil", position = oil_pos } then
    local oil = surface.create_entity { name = "crude-oil", position = oil_pos, amount = 3000000 }
    state.spawn_oil = oil
  end

  Planets.setup(state)
  log(string.format("[danger_ore] 重建 tick=%d run=%d seed=%d 地形=%s 提前生成=%d 前沿=%d",
    game.tick, run.id, seed, table.concat(names, ","), early, #state.terra.queue))
  return surface
end

function Main.leave()
  local run = storage.run
  if not run then
    return
  end
  local state = run.danger_ore
  if not state then
    return
  end
  Terraforming.cleanup(state)
  Enemies.cleanup(state)
  Generator.unbind()
  Restrictions.leave(state)
  Planets.restore(state)

  local saved = state.saved
  if saved then
    game.difficulty_settings.technology_price_multiplier = saved.tech_multiplier
    local surface = game.surfaces[Rules.SURFACE]
    if surface and surface.valid then
      surface.always_day = saved.always_day
      surface.peaceful_mode = saved.peaceful_mode
    end
    local force = game.forces.player
    if force and force.valid then
      force.manual_mining_speed_modifier = saved.manual_mining_speed_modifier
      force.manual_crafting_speed_modifier = saved.manual_crafting_speed_modifier
      force.character_running_speed_modifier = saved.character_running_speed_modifier
      force.character_inventory_slots_bonus = saved.character_inventory_slots_bonus
      local military = force.technologies["military"]
      if military then
        military.researched = saved.military_researched == true
      end
    end
    local evolution = game.map_settings and game.map_settings.enemy_evolution
    if evolution and saved.enemy_pollution_factor ~= nil then
      evolution.pollution_factor = saved.enemy_pollution_factor
    end
  end
  state.gen_queue = {}
  state.fish_drops = {}
end

function Main.ensure_loaded()
  Generator.rebind_if_needed()
  local state = storage.run and storage.run.danger_ore
  if state and storage.reset.state ~= "running" then
    MapEconomy.sync_mining(state, game.forces.player)
  end
end

return Main
