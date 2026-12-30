-- Diggy M1 专项测试，仅由 --test-arg diggy_check 加载。
local Event = require("utils.event")
local Reset = require("reset")
local Config = require("config")
local Maps = require("maps.init")
local Rules = require("maps.diggy.rules")
local Hash = require("maps.diggy.hash")
local State = require("maps.diggy.state")
local Generator = require("maps.diggy.generator")
local Frontier = require("maps.diggy.frontier")
local Resources = require("maps.diggy.resources")

local stage = 0
local run_before = 0
local stage_tick = 0
local probed_x, probed_y = 0, 0
local initial_freeze = {}

local function logf(text)
  log("[diggy-check] " .. text)
end

local function wait_or_fail()
  if game.tick - stage_tick > 3600 then error("Diggy 重置超时 stage=" .. tostring(stage), 0) end
end

local function assert_serializable(value, path, seen)
  seen = seen or {}
  assert(type(value) ~= "function", "storage 含函数：" .. path)
  if type(value) == "table" and not seen[value] then
    seen[value] = true
    for key, child in pairs(value) do
      assert_serializable(key, path .. ".key", seen)
      assert_serializable(child, path .. "." .. tostring(key), seen)
    end
  end
end

local function market_at(surface)
  local spawn = game.forces.player.get_spawn_position(surface)
  return surface.find_entities_filtered { name = "market", position = spawn, radius = 10 }
end

local function resource_at(surface, x, y)
  return surface.find_entities_filtered {
    type = "resource", area = { { x + 0.02, y + 0.02 }, { x + 0.98, y + 0.98 } }, limit = 1,
  }[1]
end

local function check_registry()
  assert(#Config.presets == 3 and Maps.ids[1] == "expanse" and Maps.ids[2] == "danger_ore" and Maps.ids[3] == "diggy",
    "Diggy 注册顺序错误")
  local map = assert(Maps.by_id.diggy)
  assert(map.order == 3 and map.map_gen_preset == "default" and map.surface_name == "nauvis", "Diggy 入口字段错误")
  assert(map.reset_command == "diggy-reset" and map.spawn.radius == 12, "Diggy 重置/出生配置错误")
  assert(map.market.spawn_offset.x == 0 and map.market.spawn_offset.y == 4 and map.market.fixed_center, "Diggy 市场前置配置错误")
  assert(map.market.repairable and map.market.reset_delay_ticks == 300, "Diggy 市场重置规则错误")
  assert(map.raid.enabled == false and map.features.victory_check == false and map.features.nuclear_safety, "Diggy features 错误")
  assert(map.economy.time_income and not map.economy.research_income and map.economy.kill_income, "Diggy 经济配置错误")
  assert(Maps.tests.diggy_check == "maps.diggy.check", "diggy_check 未注册")
  logf("注册、expected_ids 对应顺序、入口经济/市场/features 通过")
end

local function check_caves_and_markets()
  local state = assert(State.active(false))
  for _, name in ipairs(Rules.PLANET_ORDER) do
    local surface = assert(game.surfaces[name], "缺少真实星球表面 " .. name)
    local ss = state.surfaces[name]
    local radius = Rules.SPAWN_RADIUS[name]
    local spawn = game.forces.player.get_spawn_position(surface)
    assert(spawn.x == 0.5 and spawn.y == 0.5, name .. " 出生点错误")
    assert(surface.daytime == 0.5 and surface.freeze_daytime and not surface.always_day, name .. " 地下 daytime 设置错误")
    assert(surface.map_gen_settings.default_enable_all_autoplace_controls == false, name .. " 原生 autoplace 未关闭")
    local controls = surface.map_gen_settings.autoplace_controls
    assert(controls == nil or next(controls) == nil, name .. " 原生资源控制未清空")
    assert(surface.get_tile(0, 0).name ~= "out-of-map", name .. " 出生洞中心未开放")
    assert(surface.get_tile(radius + 3, 0).name == "out-of-map", name .. " 出生洞外不是虚空")
    assert(State.is_opened(ss, 0, 0) and State.cover_count(ss, radius, 0) > 0, name .. " 出生登记或前沿覆盖缺失")
    local markets = market_at(surface)
    assert(#markets == 1, name .. " 出生市场数量错误 " .. #markets)
    assert(math.abs(markets[1].position.x - 0.5) < 0.01 and math.abs(markets[1].position.y - 4.5) < 0.01,
      name .. " 市场位置错误")
    for _, patch in ipairs(Rules.SPAWN_PATCHES[name]) do
      local found = surface.find_entities_filtered {
        name = patch.name,
        area = { { patch.x - patch.radius - 1, patch.y - patch.radius - 1 }, { patch.x + patch.radius + 1, patch.y + patch.radius + 1 } },
      }
      assert(#found > 0, name .. " 缺少出生保底矿 " .. patch.name)
      for _, ore in ipairs(found) do assert(ore.amount == Rules.SPAWN_PATCH_AMOUNT, name .. " 出生保底被 17% 缩放") end
    end
  end
  assert(game.map_settings.enemy_expansion.enabled == false, "Diggy 原生敌人扩张未关闭")

  local nauvis = game.surfaces.nauvis
  local water = Rules.SPAWN_WATER
  for y = water.y - 1, water.y + 1 do
    for x = water.x - 1, water.x + 1 do assert(nauvis.get_tile(x, y).name == "water", "Nauvis 3×3 水池缺失") end
  end
  assert(#nauvis.find_entities_filtered { name = "fish", position = { 0.5, water.y + 0.5 }, radius = 4 } >= 2, "出生水池缺鱼")
  local chest = assert(nauvis.find_entity("wooden-chest", { 2.5, 2.5 }), "出生木箱缺失")
  assert(chest.get_item_count("stone-wall") == 20 and chest.get_item_count("iron-gear-wheel") == 50, "出生木箱内容错误")
  assert(Generator.spawn_allowed(0.5, 0.5), "安全出生点被规则拒绝")
  assert(not Generator.spawn_allowed(0.5, water.y + 0.5) and not Generator.spawn_allowed(-6.5, -4.5), "水池/矿脉被当成安全落点")
  logf("五张真实星球出生洞、半径 12/10、出生点、市场、daytime、Nauvis 保底矿/水/鱼/箱通过")
end

local function check_alien_ore_scale(state)
  for cx = 0, 16 do
    for cy = 0, 16 do
      local roll = Hash.unit(state.seed, "vulcanus", cx, cy, "ore-cell-frequency")
      if roll < Rules.ORE.cell_probability * Rules.ALIEN_RESOURCE_SCALE.frequency then
        local center_x = cx * Rules.ORE.cell_size
          + math.floor(Hash.unit(state.seed, "vulcanus", cx, cy, "ore-center-x") * Rules.ORE.cell_size)
        local center_y = cy * Rules.ORE.cell_size
          + math.floor(Hash.unit(state.seed, "vulcanus", cx, cy, "ore-center-y") * Rules.ORE.cell_size)
        for dy = -4, 4 do
          for dx = -4, 4 do
            local x, y = center_x + dx, center_y + dy
            local plan = Resources.ordinary_plan(state, "vulcanus", x, y)
            if plan and plan.cell_x == cx and plan.cell_y == cy then
              assert(plan.radius <= Rules.ORE.max_radius * Rules.ALIEN_RESOURCE_SCALE.size,
                "外星实际矿脉宽度未乘 17%")
              local expected = math.floor((Rules.ORE.base_amount + Rules.ORE.depth_amount * math.sqrt(x * x + y * y))
                * Rules.ALIEN_RESOURCE_SCALE.richness + 0.5)
              assert(plan.amount == expected, "外星实际矿脉储量未乘 17%")
              logf("Vulcanus 实际矿脉 17%：单元频率 " .. roll .. "，半径 " .. plan.radius .. "，储量 " .. plan.amount)
              return
            end
          end
        end
      end
    end
  end
  error("找不到外星 17% 矿脉样本", 0)
end

local function check_idempotent_load_and_resources()
  local state = assert(State.active(false))
  local before = serpent.line(state.surfaces.nauvis.stats)
  local chunks = table_size(state.surfaces.nauvis.built_chunks)
  assert(Maps.active().ensure_loaded() and Maps.active().ensure_loaded(), "ensure_loaded 未幂等返回")
  assert(serpent.line(state.surfaces.nauvis.stats) == before and table_size(state.surfaces.nauvis.built_chunks) == chunks,
    "ensure_loaded 重复生成或发奖")

  local a = Resources.ordinary_plan(state, "nauvis", 73, -41, "nauvis")
  local b = Resources.ordinary_plan(state, "nauvis", 73, -41, "nauvis")
  assert(serpent.line(a) == serpent.line(b), "同坐标矿脉不确定")
  local coords = { { 31, 7 }, { 90, -22 }, { -65, 14 }, { 144, 80 }, { -120, -90 } }
  local forward, reverse = {}, {}
  for _, p in ipairs(coords) do
    local plan = Resources.ordinary_plan(state, "nauvis", p[1], p[2], "nauvis")
    forward[p[1] .. "," .. p[2]] = plan and plan.name .. ":" .. plan.amount or "none"
  end
  for i = #coords, 1, -1 do
    local p = coords[i]
    local plan = Resources.ordinary_plan(state, "nauvis", p[1], p[2], "nauvis")
    reverse[p[1] .. "," .. p[2]] = plan and plan.name .. ":" .. plan.amount or "none"
  end
  assert(serpent.line(forward) == serpent.line(reverse), "矿脉依赖读取顺序")

  assert(Rules.ALIEN_RESOURCE_SCALE.frequency == 0.17 and Rules.ALIEN_RESOURCE_SCALE.size == 0.17
    and Rules.ALIEN_RESOURCE_SCALE.richness == 0.17, "四星 17% 常量错误")
  assert(Resources.richness_example("nauvis", 100) == 1000, "Nauvis 基准储量错误")
  assert(Resources.richness_example("vulcanus", 100) == 170, "外星储量未乘 17%")
  assert(Resources.richness_example("vulcanus", 100) == 170, "M1 不应实现主星储量倍率")
  check_alien_ore_scale(state)
  assert(Rules.SPAWN_PATCH_AMOUNT == 5000 and Rules.INFINITE_AMOUNT == 300000, "保底/无限矿不应应用 17%")

  local special_a = Resources.special_plan(state, "gleba", 81, 33)
  local special_b = Resources.special_plan(state, "gleba", 81, 33)
  assert(serpent.line(special_a) == serpent.line(special_b), "特殊发现不确定")
  for _, name in ipairs(Rules.PLANET_ORDER) do
    local site = state.surfaces[name].infinite_sites[1]
    local distance = math.sqrt(site.x ^ 2 + site.y ^ 2)
    assert(distance >= 79 and distance <= 114, name .. " 无限矿点不在 80～112 候选环")
    assert(site.name == Rules.INFINITE[name].name, name .. " 无限矿种错误")
  end
  State.assert_valid(state)
  assert_serializable(state, "storage.run.diggy")
  logf("ensure_loaded 幂等、矿脉/特殊发现坐标确定性、四星 17%（无主星倍率）、出生与无限矿豁免通过")
end

local function find_ore_tile(state)
  for x = 42, 180 do
    for y = -24, 24 do
      local plan = Resources.ordinary_plan(state, "nauvis", x, y, "nauvis")
      if plan then
        local site = state.surfaces.nauvis.infinite_sites[1]
        if math.abs(x - site.x) > site.radius or math.abs(y - site.y) > site.radius then return x, y, plan end
      end
    end
  end
  error("测试矿脉取样失败", 0)
end

local function check_first_open_and_frontier()
  local state = assert(State.active(false))
  local surface = game.surfaces.nauvis
  local ss = state.surfaces.nauvis
  local x, y, plan = find_ore_tile(state)
  probed_x, probed_y = x, y
  assert(Frontier.make_wall(surface, x, y), "无法放置首开测试岩墙")
  local opens, resources = ss.stats.first_opens, ss.stats.resources_created
  assert(Frontier.dig_tile(surface, x, y, "test") == "queued", "最后覆盖物未进入首开队列")
  assert(Frontier.dig_tile(surface, x, y, "test") == "queued" and #state.jobs.digs == 1, "同 tick 重复首开未去重")
  Frontier.flush()
  assert(ss.stats.first_opens == opens + 1 and ss.stats.resources_created == resources + 1, "首开计数或发矿错误")
  local ore = assert(resource_at(surface, x, y), "首开未生成计划矿脉")
  assert(ore.name == plan.name and ore.amount == plan.amount, "实际矿脉与纯计划不一致")
  local snapshot = serpent.line(ss.stats)
  local amount = ore.amount
  for _ = 1, 4 do assert(Frontier.dig_tile(surface, x, y, "test") == "cleared", "已开格重挖返回错误") end
  Frontier.flush()
  assert(serpent.line(ss.stats) == snapshot and resource_at(surface, x, y).amount == amount, "重复 dig_tile 重复发矿/首开")
  assert(State.is_opened(ss, x, y), "opened 未登记")

  for dy = -2, 2 do
    for dx = -2, 2 do
      local d = math.abs(dx) + math.abs(dy)
      if d == 1 or d == 2 then assert(surface.get_tile(x + dx, y + dy).name ~= "out-of-map", "两层前沿仍有虚空") end
    end
  end
  assert(State.cover_count(ss, x + 1, y) > 0 and State.cover_count(ss, x + 2, y) > 0, "两层前沿未生成覆盖物")

  local jobs = {
    { surface_name = "nauvis", x = 4, y = 2, cause_id = 1 },
    { surface_name = "aquilo", x = 9, y = 9, cause_id = 1 },
    { surface_name = "nauvis", x = 2, y = 2, cause_id = 2 },
    { surface_name = "nauvis", x = 2, y = 2, cause_id = 1 },
  }
  local sorted = Frontier.sort_jobs(jobs)
  assert(sorted[1].surface_name == "aquilo" and sorted[2].cause_id == 1 and sorted[3].cause_id == 2 and sorted[4].x == 4,
    "同 tick (surface,y,x,cause) 排序错误")

  assert(Frontier.make_wall(surface, -44, -7), "无法放置负坐标前沿")
  Frontier.dig_tile(surface, -44, -7, "test")
  Frontier.flush()
  assert(State.is_opened(ss, -44, -7), "负坐标 opened 分块错误")

  local gleba = game.surfaces.gleba
  local gs = state.surfaces.gleba
  assert(Frontier.make_wall(gleba, 22, 22), "无法创建 Gleba 多覆盖物")
  local count = State.cover_count(gs, 22, 22)
  assert(count >= 3 and count <= 5, "Gleba 应有 2～4 棵树加层叠石")
  local before = gs.stats.first_opens
  for _ = 1, count - 1 do assert(Frontier.dig_tile(gleba, 22, 22, "test") == "cover", "多覆盖物被一次挖穿") end
  assert(not State.is_opened(gs, 22, 22) and gs.stats.first_opens == before, "多覆盖物提前首开")
  assert(Frontier.dig_tile(gleba, 22, 22, "test") == "queued", "Gleba 最后覆盖物未触发首开")
  Frontier.flush()
  assert(gs.stats.first_opens == before + 1, "Gleba 首开次数错误")
  logf("首开幂等、不重复发矿、两层前沿、稳定排序、负坐标与 Gleba 多覆盖事务通过")
end

local function raise_player_mined(entity, player)
  local event_name = defines.events.on_player_mined_entity
  script.get_event_handler(event_name) {
    name = event_name, tick = game.tick, player_index = player.index, entity = entity,
    buffer = player.get_main_inventory(),
  }
end

local function check_event_paths(player)
  local state = assert(State.active(false))
  local surface = game.surfaces.nauvis
  local ss = state.surfaces.nauvis

  assert(Frontier.make_wall(surface, 204, 200), "手挖事件测试墙创建失败")
  local covers = ss.covers[State.tile_key(204, 200)]
  local rock = covers[1].entity
  raise_player_mined(rock, player)
  rock.destroy() -- 模拟引擎在 on_player_mined_entity 返回后移除来源实体。
  Frontier.flush()
  assert(State.is_opened(ss, 204, 200), "玩家手挖事件未接入 dig_tile")

  assert(Frontier.make_wall(surface, 208, 200), "伤害死亡测试墙创建失败")
  rock = ss.covers[State.tile_key(208, 200)][1].entity
  assert(rock.die(player.force, player.character), "岩石伤害死亡模拟失败")
  Frontier.flush()
  assert(State.is_opened(ss, 208, 200), "伤害死亡事件未接入 dig_tile")

  assert(Frontier.make_wall(surface, 212, 200), "机器人兜底测试墙创建失败")
  covers = ss.covers[State.tile_key(212, 200)]
  rock = covers[1].entity
  local robot = assert(surface.create_entity { name = "construction-robot", position = { 0.5, 0.5 }, force = player.force })
  local cleared = false
  local before = ss.stats.robot_restores
  local event_name = defines.events.on_robot_mined_entity
  script.get_event_handler(event_name) {
    name = event_name, tick = game.tick, robot = robot, entity = rock,
    buffer = { clear = function() cleared = true end },
  }
  robot.destroy()
  assert(cleared and not rock.valid and ss.stats.robot_restores == before + 1, "机器人产出未清空或覆盖物未恢复")
  assert(State.cover_count(ss, 212, 200) == 1 and not State.is_opened(ss, 212, 200), "机器人绕过首开")
  rock = ss.covers[State.tile_key(212, 200)][1].entity
  rock.order_deconstruction(player.force)
  local mark_event = defines.events.on_marked_for_deconstruction
  script.get_event_handler(mark_event) { name = mark_event, tick = game.tick, player_index = player.index, entity = rock }
  assert(not rock.to_be_deconstructed(player.force), "前沿覆盖物未取消机器人拆除标记")
  logf("玩家手挖、伤害死亡、机器人清产出/恢复覆盖/取消拆除标记且不首开通过")
end

local function check_infinite_resources()
  local state = assert(State.active(false))
  local function open_site_tile(name, surface, site, x, y)
    local ss = state.surfaces[name]
    if not State.is_opened(ss, x, y) then
      if State.cover_count(ss, x, y) == 0 then
        assert(Frontier.make_wall(surface, x, y, true), name .. " 无限矿测试墙创建失败")
      end
      local cover_count = State.cover_count(ss, x, y)
      for _ = 1, cover_count do Frontier.dig_tile(surface, x, y, "test") end
      Frontier.flush()
    end
  end

  for _, name in ipairs(Rules.PLANET_ORDER) do
    local surface = game.surfaces[name]
    local site = state.surfaces[name].infinite_sites[1]
    local expected = 0
    for dy = -site.radius, site.radius do
      for dx = -site.radius, site.radius do
        local x, y = site.x + dx, site.y + dy
        open_site_tile(name, surface, site, x, y)
        local ore = assert(resource_at(surface, x, y), name .. " 无限矿点未实体化")
        assert(ore.name == site.name and ore.amount == Rules.INFINITE_AMOUNT, name .. " 无限矿储量或矿种错误")
        expected = expected + 1
      end
    end
    assert(expected == (site.radius * 2 + 1) ^ 2, name .. " 无限矿片格数错误")
    logf(name .. " 无限矿 " .. expected .. " 格实体化通过 site=" .. site.x .. "," .. site.y)
  end

  local name = "aquilo"
  local surface = game.surfaces.aquilo
  local site = state.surfaces[name].infinite_sites[1]
  local ore = assert(resource_at(surface, site.x, site.y))
  local event_name = defines.events.on_resource_depleted
  script.get_event_handler(event_name) { name = event_name, tick = game.tick, entity = ore }
  ore.destroy()
  logf("Aquilo 耗竭诊断 jobs=" .. #state.jobs.respawns .. " now=" .. game.tick
    .. " due=" .. tostring(state.jobs.respawns[1] and state.jobs.respawns[1].due) .. " expected=" .. (game.tick + Rules.RESPAWN_TICKS))
  assert(#state.jobs.respawns == 1 and state.jobs.respawns[1].due == game.tick + Rules.RESPAWN_TICKS,
    "无限矿未统一延迟 60 秒")
  Resources.process_respawns()
  assert(not resource_at(surface, site.x, site.y), "无限矿提前重建")
  state.jobs.respawns[1].due = game.tick -- 到期分支立即验证，不让专项等待真实 60 秒。
  Resources.process_respawns()
  ore = assert(resource_at(surface, site.x, site.y), "无限矿到期未在原格重建")
  assert(ore.name == site.name and #state.jobs.respawns == 0, "无限矿重建矿种或队列错误")
  State.assert_valid(state)
  logf("五星无限矿点、Nauvis/Vulcanus 原生无限配置及其余延迟原格重建通过")
end

local function run_diggy_checks(player)
  check_caves_and_markets()
  check_idempotent_load_and_resources()
  check_first_open_and_frontier()
  check_event_paths(player)
  check_infinite_resources()
  assert_serializable(storage.run.diggy, "storage.run.diggy")
  logf("storage 可序列化检查通过（M1 未做存档重载）")
end

local function check_new_run()
  local state = assert(State.active(false))
  assert(storage.run.id == run_before + 1 and state.run_id == storage.run.id, "同图重开 run_id 未恰增 1")
  assert(#state.jobs.digs == 0 and #state.jobs.respawns == 0 and #state.jobs.restores == 0, "同图重开残留旧任务")
  assert(state.surfaces.nauvis.stats.first_opens == 0 and not State.is_opened(state.surfaces.nauvis, probed_x, probed_y),
    "同图重开残留 opened/统计")
  check_caves_and_markets()
  State.assert_valid(state)
  logf("框架 Reset 同图重开：run_id +1、opened/任务/市场/出生洞重建通过")
end

local function check_restored()
  assert(Maps.active_id() == "expanse" and not storage.run.diggy, "切回 Expanse 后 Diggy 状态残留")
  assert(game.map_settings.enemy_expansion.enabled == true, "离场未恢复敌人扩张")
  for _, name in ipairs(Rules.PLANET_ORDER) do
    local surface = assert(game.surfaces[name])
    assert(next(surface.map_gen_settings.autoplace_controls) ~= nil, name .. " 离场后仍是 Diggy 空白地图参数")
    assert(surface.freeze_daytime == initial_freeze[name], name .. " 离场未恢复 freeze_daytime")
    assert(#market_at(surface) == 1, name .. " 切回后市场缺失")
  end
  logf("切回 Expanse：Diggy 地图参数/daytime 冻结/敌人扩张恢复，五星市场保留")
end

Event.on_nth_tick(1, function()
  local ok, err = xpcall(function()
    if stage == 0 then
      if game.tick >= 30 and Reset.get_state() == "idle" then
        check_registry()
        for _, name in ipairs(Rules.PLANET_ORDER) do
          initial_freeze[name] = game.surfaces[name].freeze_daytime
        end
        run_before = storage.run.id
        stage_tick = game.tick
        assert(Reset.begin("diggy"))
        stage = 1
      end
    elseif stage == 1 then
      if Reset.get_state() == "idle" and storage.run.id > run_before then
        run_diggy_checks(game.players[1])
        run_before = storage.run.id
        stage_tick = game.tick
        assert(Reset.begin("diggy"))
        stage = 2
      else
        wait_or_fail()
      end
    elseif stage == 2 then
      if Reset.get_state() == "idle" and storage.run.id > run_before then
        check_new_run()
        run_before = storage.run.id
        stage_tick = game.tick
        assert(Reset.begin("expanse"))
        stage = 3
      else
        wait_or_fail()
      end
    elseif stage == 3 then
      if Reset.get_state() == "idle" and storage.run.id > run_before then
        check_restored()
        logf("全部通过")
        script.finish_test(true)
      else
        wait_or_fail()
      end
    end
  end, debug.traceback)
  if not ok then
    log("[diggy-check] 失败 " .. tostring(err))
    script.finish_test(false)
  end
end)

return {}
