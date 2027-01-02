-- Diggy：重建/离场组合与分帧主流程。
local Event = require("utils.event")
local Rules = require("maps.diggy.rules")
local State = require("maps.diggy.state")
local Generator = require("maps.diggy.generator")
local Frontier = require("maps.diggy.frontier")
local Resources = require("maps.diggy.resources")
local Stress = require("maps.diggy.stress")
local Caverns = require("maps.diggy.caverns")
local Threats = require("maps.diggy.threats")
local Lava = require("maps.diggy.lava")
local LiquidPools = require("maps.diggy.liquid_pools")
local Demolishers = require("maps.diggy.demolishers")
local Victory = require("maps.diggy.victory")
local SupportRange = require("maps.diggy.support_range")
local Market = require("market")
local MarketPin = require("maps.diggy.market_pin")
local Reload = require("maps.diggy.reload_check")

Frontier.add_first_open_hook(Caverns.on_first_open)
Frontier.add_first_open_hook(Threats.on_first_open)
Frontier.add_first_open_hook(Lava.on_first_open)
-- 静态液体池在动态熔岩池之后：同格同时命中时动态池先生成，静态池预检见熔岩后放弃。
Frontier.add_first_open_hook(LiquidPools.on_first_open)
Frontier.add_first_open_hook(Demolishers.on_first_open)

local Main = {}

function Main.rebuild(r)
  SupportRange.clear()
  local nauvis = assert(game.surfaces.nauvis, "Diggy：找不到 Nauvis")
  local seed = nauvis.map_gen_settings.seed or game.default_map_gen_settings.seed or 1
  local state = State.new(storage.run, seed)
  Resources.init(state)

  state.saved_settings.enemy_expansion_enabled = game.map_settings.enemy_expansion.enabled
  game.map_settings.enemy_expansion.enabled = false

  local force = game.forces.player
  local spawn = { x = 0.5, y = 0.5 }
  for _, name in ipairs(Rules.PLANET_ORDER) do
    local surface = game.surfaces[name]
    if not surface then
      local planet = assert(game.planets[name], "Diggy：缺少行星 " .. name)
      surface = planet.surface or planet.create_surface()
    end
    assert(surface and surface.valid, "Diggy：表面创建失败 " .. name)
    Generator.configure_surface(state, name, surface)
    Generator.generate_spawn_chunks(surface)
    Generator.build_spawn_terrain(surface, name)
    Frontier.build_spawn_frontier(surface, name)
    Resources.populate_spawn(surface, name)
    local point = Generator.find_safe_spawn(surface, name)
    -- 先用原点放置市场（原点南侧 4 格），再把出生/重生点移到中央柱旁的安全格；
    -- 框架随后 ensure_surface 会复用已存在的市场，不会把市场挪到安全点下方。
    force.set_spawn_position({ x = 0.5, y = 0.5 }, surface)
    Market.ensure_surface(surface, true)
    if name == "nauvis" then spawn = point end
    force.set_spawn_position(point, surface)
  end

  r.spawn = { x = spawn.x, y = spawn.y }
  r.surface = nauvis
  state.prune_pending = true -- 市场 after-rebuild 清障完成后在首个 idle tick 清理失效覆盖记录。
  log(string.format("[diggy] 重建 tick=%d run=%d seed=%d 五星出生洞=N12/other10",
    game.tick, state.run_id, state.seed))
  return nauvis
end

function Main.leave()
  local run = storage.run
  local state = run and run.diggy
  if not state then return end
  for _, name in ipairs(Rules.PLANET_ORDER) do Generator.restore_surface(state, name) end
  if state.saved_settings and state.saved_settings.enemy_expansion_enabled ~= nil then
    game.map_settings.enemy_expansion.enabled = state.saved_settings.enemy_expansion_enabled
  end
  SupportRange.clear()
  Stress.leave(state)
  Caverns.leave(state)
  Lava.leave(state)
  Demolishers.leave(state)
  Victory.leave(state)
  -- 清图仍归框架；各模块只清理渲染与本地任务。
end

function Main.ensure_loaded()
  local state = State.current()
  if not state then return false end
  -- 只重绑模块缓存；不得重新生成区块、市场、矿点或发首开奖励。
  State.rebind(state)
  return true
end

function Main.spawn_allowed(x, y)
  return Generator.spawn_allowed(x, y)
end

Event.on_nth_tick(1, function()
  Reload.before_main_tick()
  local state = State.active(false)
  if not state then return end
  -- 旧存档缺失的 state.liquids/liquid_* 统计在此（允许写 storage 的 tick 时机）补齐；已规范化时零写入。
  if state.liquids == nil then State.normalize(state) end
  if state.prune_pending then
    Frontier.prune_invalid_covers(state)
    state.prune_pending = false
  end
  Frontier.process_restores()
  Frontier.process_carves(Rules.CARVE_BUDGET)
  Frontier.process(Rules.DIG_BUDGET)
  Stress.process()
  Caverns.process()
  Threats.process()
  Lava.process(state)
  Demolishers.process(state)
  -- 消耗通关采样由 Victory 的 60 tick 事件独立执行；focus 已取消。
end)

-- 重载测试观察器在主循环之后运行：准备存档在本 tick 主循环已处理完任务后调用 server_save；
-- 重载后的瞬间快照由上面的 before_main_tick 在任何状态推进前核对。
Reload.register_events()

Event.on_load(function()
  Main.ensure_loaded()
end)

Event.add(defines.events.on_resource_depleted, Resources.on_resource_depleted)

return Main
