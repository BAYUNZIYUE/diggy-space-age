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
local Stress = require("maps.diggy.stress")

local stage = 0
local run_before = 0
local stage_tick = 0
local probed_x, probed_y = 0, 0
local initial_freeze = {}
local drill_probe = nil
local stress_probe = nil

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

local function check_stress_math()
  local C = Rules.STRESS
  assert(Stress.masks[4].points == 57 and Stress.masks[4].sum == 140, "R4 掩码应为 57 点/W4=140")
  for _, radius in ipairs(C.RADII) do
    assert(Stress.masks[radius].points > 0 and Stress.kernels[radius], "缺少半径核：" .. radius)
  end

  local function raw_kernel(radius, ox, oy)
    local r2 = (radius + 0.2) ^ 2
    local function w(x, y)
      local d2 = x * x + y * y
      if d2 <= r2 / 9 then return 4 end
      if d2 <= 4 * r2 / 9 then return 3 end
      if d2 <= r2 then return 2 end
      return 0
    end
    local sum = 0
    for a = 0, 1 do
      for b = 0, 1 do sum = sum + w(ox - a, oy - b) end
    end
    return math.floor(C.MICRO * sum / (4 * Stress.masks[radius].sum) + 0.5)
  end
  for _, radius in ipairs(C.RADII) do
    local R = radius
    for ox = -R, R + 1 do
      for oy = -R, R + 1 do
        local k = Stress.kernel_micro(R, ox, oy)
        assert(k == raw_kernel(R, ox, oy), "核量化不匹配 R=" .. R .. " (" .. ox .. "," .. oy .. ")")
        assert(k == Stress.kernel_micro(R, 1 - ox, oy), "核水平镜像不对称")
        assert(k == Stress.kernel_micro(R, ox, 1 - oy), "核垂直镜像不对称")
        assert(k == Stress.kernel_micro(R, oy, ox), "核转置不对称")
        assert(k == Stress.kernel_micro(R, 1 - oy, ox), "核 90° 旋转不对称")
      end
    end
  end

  local quality_cases = { [0] = 5, [1] = 6, [2] = 7, [3] = 8, [5] = 10 }
  for level, expected in pairs(quality_cases) do
    assert(Stress.quality_radius(level) == expected, "石墙品质范围错误 level=" .. level)
  end
  assert(Stress.quality_radius(0) == 5 and Stress.quality_radius(1) == 6 and Stress.quality_radius(2) == 7
    and Stress.quality_radius(3) == 8 and Stress.quality_radius(5) == 10, "品质 R5/6/7/8/10 错误")
  assert(C.SUPPORT["stone-wall"] == 500 and C.SUPPORT.gate == 200 and C.SUPPORT.market == 900
    and C.SUPPORT["nuclear-reactor"] == 400, "工程支撑强度表错误")
  assert(C.NATURAL["big-rock"] == 200 and C.NATURAL["huge-rock"] == 250, "普通/大型岩石支撑强度错误")
  assert(C.TREE_STRENGTH == 50 and C.TREE_CAP_PER_TILE == 200 and C.FLOORS["stone-brick"] == 3
    and C.FLOORS.concrete == 4 and C.FLOORS["refined-concrete"] == 6, "树/地坪支撑常量错误")

  local boundary = C.COLLAPSE_CENTI * C.MICRO
  local near = C.NEAR_CENTI * C.MICRO
  assert(Stress.level(near) == 0 and Stress.level(near + 1) == 1, "S>3.30 严格阈值错误")
  assert(Stress.level(boundary) == 1 and Stress.level(boundary + 1) == 2, "S>3.57 严格阈值错误")
  assert(Stress.score(1000000, 0, 0) == 400000000, "满载/空支撑应力不等于 4.0")
  assert(Stress.score(0, 0, 3) == -3000000, "地坪百分数扣减错误")

  -- 非对称开放区、支撑与地坪一起做四向旋转与镜像，分数与分项必须完全一致。
  local base = {
    open = {},
    supports = {
      { x = -3, y = -1, strength_centi = 500, radius = 5 },
      { x = 2, y = 3, strength_centi = 400, radius = 4 },
      { x = -1, y = 4, strength_centi = 50, radius = 4 },
    },
    floors = { ["0,0"] = 4, ["1,0"] = 3, ["0,1"] = 6, ["1,1"] = 3 },
    floor_tiles = { { x = 0, y = 0, centi = 4 }, { x = 1, y = 0, centi = 3 }, { x = 0, y = 1, centi = 6 }, { x = 1, y = 1, centi = 3 } },
  }
  for y = -3, 4 do
    for x = -4, 5 do base.open[#base.open + 1] = { x = x, y = y } end
  end
  local function transformed(fn)
    local out = { open = {}, supports = {}, floors = {}, floor_tiles = {} }
    for _, p in ipairs(base.open) do
      local x, y = fn(p.x, p.y)
      out.open[#out.open + 1] = { x = x, y = y }
    end
    for _, p in ipairs(base.supports) do
      local x, y = fn(p.x, p.y)
      out.supports[#out.supports + 1] = { x = x, y = y, strength_centi = p.strength_centi, radius = p.radius }
    end
    for _, p in ipairs(base.floor_tiles) do
      local x, y = fn(p.x, p.y)
      out.floors[State.tile_key(x, y)] = p.centi
      out.floor_tiles[#out.floor_tiles + 1] = { x = x, y = y, centi = p.centi }
    end
    return out
  end
  local base_score, base_terms = Stress.compute_geometry(base, 0, 0)
  local variants = {
    transformed(function(x, y) return 1 - y, x end),
    transformed(function(x, y) return 1 - x, 1 - y end),
    transformed(function(x, y) return y, 1 - x end),
    transformed(function(x, y) return 1 - x, y end),
    transformed(function(x, y) return x, 1 - y end),
    transformed(function(x, y) return y, x end),
  }
  for i, layout in ipairs(variants) do
    local score, terms = Stress.compute_geometry(layout, 0, 0)
    assert(score == base_score, "布局旋转/镜像 #" .. i .. " 分数不对称")
    assert(serpent.line(terms) == serpent.line(base_terms), "布局旋转/镜像 #" .. i .. " 分项不对称")
  end
  logf("应力纯函数：57 点/W4=140、量化核对称、R5/6/7/8/10、3.30/3.57 严格边界与布局对称通过；"
    .. "样本 baseline score=" .. base_score .. " open=" .. base_terms.open_micro
    .. " support=" .. base_terms.support_micro .. " floor=" .. base_terms.floor_centi)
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

  for _, name in ipairs({ "gleba", "fulgora", "aquilo" }) do
    local surface = game.surfaces[name]
    local site = state.surfaces[name].infinite_sites[1]
    local ore = assert(resource_at(surface, site.x, site.y))
    if name == "gleba" then
      -- 只留中心矿，确保采矿机的 mining_target 明确指向待耗竭实体。
      for _, other in ipairs(surface.find_entities_filtered { name = "stone", position = ore.position, radius = 4 }) do
        if other ~= ore then other.destroy() end
      end
      local drill = assert(surface.create_entity {
        name = "electric-mining-drill", position = ore.position, force = game.forces.player,
      }, "无法创建无限矿采矿机")
      local drop = drill.drop_position
      assert(surface.create_entity { name = "wooden-chest", position = drop, force = game.forces.player },
        "无法创建无限矿落料箱")
      drill.energy = 1000000000
      drill_probe = { surface = surface, ore = ore, drill = drill, refilled = false }
    else
      local before = state.surfaces[name].stats.infinite_refills
      ore.amount = 1
      local event_name = defines.events.on_resource_depleted
      script.get_event_handler(event_name) { name = event_name, tick = game.tick, entity = ore }
      assert(ore.valid and ore.amount == Rules.INFINITE_AMOUNT and state.surfaces[name].stats.infinite_refills == before + 1,
        name .. " 耗竭事件未直接回填原实体")
    end
  end
  assert(state.jobs.respawns == nil and state.jobs.respawns_index == nil, "无限矿仍存在延迟重建队列")
  State.assert_valid(state)
  logf("五星无限矿点、Fulgora/Aquilo 原实体直接回填通过；Gleba 采矿机续采进入异步验证")
end

local function open_bare_zone(state, surface, cell_x, cell_y, half)
  local ss = state.surfaces[surface.name]
  for y = cell_y - half, cell_y + half + 1 do
    for x = cell_x - half, cell_x + half + 1 do
      Generator.ensure_generated_at(surface, x, y)
      surface.set_tiles({ { name = Generator.floor_tile(state, surface.name, x, y), position = { x, y } } }, true, false)
      State.mark_opened(ss, x, y)
    end
  end
end

local function check_stress_actual(player)
  local state = assert(State.active(false))
  local surface = game.surfaces.nauvis
  local ss = state.surfaces.nauvis

  -- A：充分开放热区，倒计时内补四根普通石墙，到期应重算并取消。
  local ax, ay = 300, 300
  open_bare_zone(state, surface, ax, ay, 5)
  local score_a = Stress.compute_cell(surface, ax, ay)
  assert(score_a > Rules.STRESS.COLLAPSE_CENTI * Rules.STRESS.MICRO,
    "救援测试区不是热区：" .. score_a)
  Stress.recompute(surface, ax, ay)
  local job_a = assert(Stress.get_collapse_job(state, "nauvis", ax, ay), "热区 A 未建立倒计时")
  assert(job_a.due == game.tick + Rules.STRESS.DELAY_TICKS, "倒计时不是 150 tick")
  assert(ss.stress.warnings[State.tile_key(ax, ay)], "热区 A 缺少警示")
  Stress.recompute(surface, ax, ay)
  assert(Stress.get_collapse_job(state, "nauvis", ax, ay) == job_a and job_a.due == game.tick + Rules.STRESS.DELAY_TICKS,
    "同单元重复重算重置/重复建立倒计时")

  local rescue_walls = {}
  local built_event = defines.events.on_built_entity
  for _, p in ipairs({ { ax, ay }, { ax + 1, ay }, { ax, ay + 1 }, { ax + 1, ay + 1 },
      { ax - 1, ay }, { ax + 2, ay + 1 } }) do
    local wall = assert(surface.create_entity {
      name = "stone-wall", position = { x = p[1] + 0.5, y = p[2] + 0.5 }, force = player.force,
    }, "无法创建救援石墙")
    script.get_event_handler(built_event) {
      name = built_event, tick = game.tick, entity = wall, player_index = player.index,
    }
    rescue_walls[#rescue_walls + 1] = wall
  end
  local score_a_after = Stress.compute_cell(surface, ax, ay)
  assert(score_a_after <= Rules.STRESS.COLLAPSE_CENTI * Rules.STRESS.MICRO,
    "四石墙未把 A 降回阈值内：" .. score_a_after)

  -- B：保持热区，验证资源保留/重挖、支撑/大型 SA 敌人不埋、热反应堆降温。
  local bx, by = 340, 300
  open_bare_zone(state, surface, bx, by, 5)
  local score_b = Stress.compute_cell(surface, bx, by)
  assert(score_b > Rules.STRESS.COLLAPSE_CENTI * Rules.STRESS.MICRO, "触发测试区不是热区：" .. score_b)
  local resource = assert(surface.create_entity {
    name = "iron-ore", position = { x = bx + 0.5, y = by + 0.5 }, amount = 12345, force = "neutral",
  }, "无法创建塌方资源")
  local chest = assert(surface.create_entity {
    name = "wooden-chest", position = { x = bx + 0.5, y = by + 0.5 }, force = "neutral",
  }, "无法创建塌方测试箱")
  local support_wall = assert(surface.create_entity {
    name = "stone-wall", position = { x = bx + 1.5, y = by + 0.5 }, force = player.force,
  }, "无法创建塌方支撑石墙")
  local reactor = assert(surface.create_entity {
    name = "nuclear-reactor", position = { x = bx + 1.5, y = by + 1.5 }, force = player.force,
  }, "无法创建塌方热反应堆")
  reactor.temperature = 1000
  local enemy = assert(surface.create_entity {
    name = "small-stomper-pentapod", position = { x = bx - 2.5, y = by + 0.5 }, force = "enemy",
  }, "无法创建大型 SA 敌人")
  if enemy.commandable then
    pcall(function() enemy.commandable.set_command { type = defines.command.stop } end)
  end
  Stress.recompute(surface, bx, by)
  local job_b = assert(Stress.get_collapse_job(state, "nauvis", bx, by), "热区 B 未建立倒计时")

  local before = {
    held = ss.stats.collapses_held,
    collapsed = ss.stats.collapses,
    tiles = ss.stats.collapse_tiles,
    opens = ss.stats.first_opens,
    resources = ss.stats.resources_created,
  }
  return {
    surface = surface, sx = ax, sy = ay, tx = bx, ty = by,
    rescue_walls = rescue_walls, resource = resource, chest = chest,
    support_wall = support_wall, reactor = reactor, enemy = enemy,
    enemy_x = bx - 3, enemy_y = by,
    deadline = game.tick + Rules.STRESS.DELAY_TICKS,
    before = before,
  }
end

local function check_stress_results(probe)
  local state = assert(State.active(false))
  local surface = probe.surface
  local ss = state.surfaces.nauvis
  assert(Stress.get_collapse_job(state, "nauvis", probe.sx, probe.sy) == nil, "救援格倒计时未结束")
  assert(Stress.get_collapse_job(state, "nauvis", probe.tx, probe.ty) == nil, "触发格倒计时未结束")
  assert(ss.stats.collapses_held >= probe.before.held + 1, "到期重算取消未计为支撑住")
  assert(ss.stats.collapses >= probe.before.collapsed + 1 and ss.stats.collapse_tiles > probe.before.tiles,
    "热区到期未发生塌方回填")

  for _, wall in ipairs(probe.rescue_walls) do assert(wall.valid, "救援石墙被塌方误毁") end
  for dy = 0, 1 do
    for dx = 0, 1 do
      assert(State.cover_count(ss, probe.sx + dx, probe.sy + dy) == 0, "已救援震中仍被回填")
    end
  end

  assert(probe.resource.valid and probe.resource.amount == 12345, "塌方未保留资源或改了储量")
  assert(State.cover_count(ss, probe.tx, probe.ty) > 0, "资源格未被塌方覆盖")
  assert(State.cover_count(ss, probe.tx - 2, probe.ty) > 0, "16 倍扩散未回填相邻热区格")
  assert(probe.support_wall.valid and State.cover_count(ss, probe.tx + 1, probe.ty) == 0, "支撑石墙被埋或摧毁")
  assert(probe.reactor.valid and probe.reactor.temperature <= 900, "热反应堆未被核安全降温")
  assert(State.cover_count(ss, probe.tx + 1, probe.ty + 1) == 0, "反应堆格被回填")
  assert(probe.enemy.valid and State.cover_count(ss, probe.enemy_x, probe.enemy_y) == 0, "大型 SA 敌人被埋杀")
  assert(not probe.chest.valid, "普通建筑未被塌方摧毁")

  local opens, resources = ss.stats.first_opens, ss.stats.resources_created
  local redig = Frontier.dig_tile(surface, probe.tx, probe.ty, "test")
  assert(redig == "cleared" or redig == "queued", "塌方覆盖未被清除")
  Frontier.flush()
  assert(State.cover_count(ss, probe.tx, probe.ty) == 0, "重挖后资源格仍残留覆盖")
  assert(probe.resource.valid and probe.resource.amount == 12345, "重挖重复发矿或改动原资源")
  assert(ss.stats.first_opens == opens and ss.stats.resources_created == resources,
    "塌方后重挖重复记首开/发矿")
  assert(State.is_opened(ss, probe.tx, probe.ty), "塌方重挖丢失 opened")
  logf("应力实测：150 tick 到期重算取消、16 倍扩散回填、资源保留/重挖不重复、支撑与大型 SA 敌人不埋、热反应堆 cool 通过")
end

local function run_diggy_checks(player)
  check_caves_and_markets()
  check_idempotent_load_and_resources()
  check_stress_math()
  check_first_open_and_frontier()
  check_event_paths(player)
  check_infinite_resources()
  stress_probe = check_stress_actual(player)
  logf("storage 可序列化检查通过（应力/异步用例将在 150 tick 后复核）")
end

local function check_new_run()
  local state = assert(State.active(false))
  assert(storage.run.id == run_before + 1 and state.run_id == storage.run.id, "同图重开 run_id 未恰增 1")
  assert(#state.jobs.digs == 0 and #state.jobs.collapses == 0 and #state.jobs.restores == 0,
    "同图重开残留旧挖掘/塌方/恢复任务")
  for _, job in ipairs(state.jobs.stress_cells) do
    assert(job.run_id == state.run_id, "同图重开残留旧周目应力任务")
  end
  assert(state.jobs.respawns == nil and state.jobs.respawns_index == nil, "无限矿旧延迟队列残留")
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
        stage_tick = game.tick
        stage = "prime_drill"
      else
        wait_or_fail()
      end
    elseif stage == "prime_drill" then
      local probe = assert(drill_probe, "缺少采矿机测试对象")
      assert(game.tick - stage_tick < 300, "采矿机未在 300 tick 内锁定无限矿")
      if probe.drill.valid then
        probe.drill.energy = 1000000000
        if not probe.depleting and probe.drill.status == 1 and probe.drill.mining_target == probe.ore then
          probe.depleting = true
          probe.refills_before = State.active(false).surfaces.gleba.stats.infinite_refills
          probe.ore.amount = 1
        elseif probe.depleting then
          local state = assert(State.active(false))
          if state.surfaces.gleba.stats.infinite_refills > probe.refills_before then
            assert(probe.ore.valid and probe.ore.amount == Rules.INFINITE_AMOUNT,
              "Gleba 无限石采空事件未原实体回填")
            probe.refilled = true
            logf("Gleba 在位采矿机 status=1、mining_target 指向原矿；真实采空事件内 amount 回填 300000")
            stage = "stress_wait"
          end
        end
      end
    elseif stage == "stress_wait" then
      assert(drill_probe and drill_probe.drill.valid, "等待塌方期间无限矿采矿机消失")
      drill_probe.drill.energy = 1000000000
      if stress_probe.reactor.valid and Stress.get_collapse_job(
          assert(State.active(false)), "nauvis", stress_probe.tx, stress_probe.ty) then
        stress_probe.reactor.temperature = 1000
      end
      local state = assert(State.active(false))
      local done = game.tick >= stress_probe.deadline
        and Stress.get_collapse_job(state, "nauvis", stress_probe.sx, stress_probe.sy) == nil
        and Stress.get_collapse_job(state, "nauvis", stress_probe.tx, stress_probe.ty) == nil
        and drill_probe.ore.valid and drill_probe.ore.amount < Rules.INFINITE_AMOUNT
      if done then
        check_stress_results(stress_probe)
        local drill, ore = drill_probe.drill, drill_probe.ore
        assert(drill_probe.refilled and drill.valid and ore.valid, "无限矿/采矿机未继续存在")
        assert(drill.status == 1 and drill.mining_target == ore, "回填后在位采矿机未继续工作或丢失 target")
        assert(ore.amount < Rules.INFINITE_AMOUNT and ore.amount > 0, "回填后采矿机未实际消耗矿量")
        assert_serializable(storage.run.diggy, "storage.run.diggy")
        logf("回填后采矿机继续工作：status=" .. drill.status .. " target=" .. drill.mining_target.name
          .. " amount=" .. ore.amount)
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
