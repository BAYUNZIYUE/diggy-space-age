-- Diggy M1 专项测试，仅由 --test-arg diggy_check 加载。
-- M7 收尾验证命令（均只在 /tmp/opencode/diggy-qa 隔离副本运行）：
--   1) 向量对齐：diggy_check 开头输出 1187 行 [diggy-vector] {...}；
--      python3 proofs/diggy/tools/compare_vectors.py <diggy-check.log>
--      实测 exit 0，[diggy-vector-compare] OK: 1187 lines match .../vectors.jsonl。
--   2) 存档重载：python3 proofs/diggy/tools/reload_verify.py --factorio "$F" --config "$QA/config.ini"
--      --scenario world151clean --runtime "$QA/runtime" --logs "$QA"
--      先由无头服务器 game.server_save("diggy-m7-reload") 产出存档，再 --test-save + --test-arg diggy_reload_check；
--      实测 exit 0，load-snapshot ok / victory reload ... ok / dig reload queued-once ok / tasks reload ok / 全部通过 / Test passed。
--   3) 性能：--test-arg diggy_perf_check --test-ticks 7200 后用
--      python3 proofs/diggy/tools/summarize_perf.py <diggy-perf.log> 汇总每 tick 队列与墙钟耗时。
--      实测 exit 0，跨 512/2048 连续开凿、1024 格/4 chunk 队列按每 tick 128 预算 8 tick 排空。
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
local Caverns = require("maps.diggy.caverns")
local Threats = require("maps.diggy.threats")
local Lava = require("maps.diggy.lava")
local Demolishers = require("maps.diggy.demolishers")
local Safety = require("nuclear_safety")
local Victory = require("maps.diggy.victory")
local Vectors = require("maps.diggy.vectors")
local Milestones = require("milestones")
local LB = require("leaderboard")
local Panels = require("ui.panels")
local Panel = require("ui.components.panel")
local Topbar = require("ui.topbar")
local UI = require("maps.diggy.ui")

local stage = 0
local run_before = 0
local stage_tick = 0
local probed_x, probed_y = 0, 0
local initial_freeze = {}
local drill_probe = nil
local stress_probe = nil
local e_probe = nil
local victory_probe = nil
local move_in_seen = false

local function observe_move_in(event)
  local reset = storage.reset
  if not reset or reset.state ~= "running" or reset.phase ~= "move_in" or reset.preset_id ~= "diggy" then return end
  local map = Maps.by_id.diggy
  assert(map.spawn.allowed(0.5, 0.5), "重置 move_in 期间 Diggy spawn.allowed(0.5,0.5) 不为 true")
  local player = game.get_player(event.player_index)
  local character = player and player.character
  if character and character.valid and character.surface.name == "nauvis" then
    local pos = character.position
    assert(map.spawn.allowed(pos.x, pos.y), "重置 move_in 玩家落点未通过 spawn.allowed")
    assert(game.surfaces.nauvis.get_tile(math.floor(pos.x), math.floor(pos.y)).name ~= "water", "重置落点在水面")
    assert((pos.x - 0.5) ^ 2 + (pos.y - 4.5) ^ 2 > 4, "重置落点与市场重叠")
  end
  move_in_seen = true
end
Event.add(defines.events.on_player_changed_surface, observe_move_in)
if defines.events.on_player_teleported then Event.add(defines.events.on_player_teleported, observe_move_in) end
Event.add(defines.events.on_tick, function()
  local reset = storage.reset
  if not reset or reset.state ~= "running" or reset.phase ~= "move_in" or reset.preset_id ~= "diggy" then return end
  assert(Maps.by_id.diggy.spawn.allowed(0.5, 0.5), "move_in tick 期间 Diggy spawn.allowed(0.5,0.5) 不为 true")
  move_in_seen = true
end)

local function logf(text)
  log("[diggy-check] " .. text)
end

local function depth(x, y) return math.sqrt(x * x + y * y) end

local function top_group(player)
  return player.gui.top.sf_hud.sf_top_bar.sf_top_main.sf_top_group
end

local function send_gui_click(player, element)
  local ev = defines.events.on_gui_click
  script.get_event_handler(ev) {
    name = ev, tick = game.tick, player_index = player.index,
    element = element, button = defines.mouse_button_type.left,
  }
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

  local offsets = Stress.spread_offsets(4)
  assert(#offsets > 0, "扩散偏移为空")
  local offset_map = {}
  for _, offset in ipairs(offsets) do
    assert(offset.dx % 2 == 0 and offset.dy % 2 == 0, "扩散偏移不是 2×2 单元中心")
    assert(math.abs(offset.dx) <= 4 and math.abs(offset.dy) <= 4, "扩散偏移越出基础半径")
    local key = string.format("%d,%d", offset.du, offset.dv)
    assert(not offset_map[key], "扩散单元偏移重复")
    offset_map[key] = offset.weight
  end
  for _, offset in ipairs(offsets) do
    for _, transformed in ipairs({ { -offset.du, offset.dv }, { offset.du, -offset.dv }, { -offset.dv, offset.du }, { offset.dv, offset.du } }) do
      local key = string.format("%d,%d", transformed[1], transformed[2])
      assert(offset_map[key] == offset.weight,
        "扩散单元权重不满足镜像/旋转对称：" .. offset.du .. "," .. offset.dv)
    end
  end
  local w = 3
  local spread_boundary = C.COLLAPSE_CENTI * C.MICRO - math.floor(w * C.SPREAD_FACTOR * 100 * C.MICRO / 140)
  assert(Stress.spread_condition(w, spread_boundary), "扩散边界等号应满足判定")
  assert(not Stress.spread_condition(w, spread_boundary - 1), "扩散边界下一较冷刻度应不满足判定")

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

  local function in_site(name, x, y)
    local site = state.surfaces[name].infinite_sites[1]
    return math.abs(x - site.x) <= site.radius and math.abs(y - site.y) <= site.radius
  end
  local function find_plan_samples(surface_name, need)
    local result = {}
    for x = -140, 220 do
      for y = -40, 40 do
        local plan = Resources.ordinary_plan(state, surface_name, x, y, surface_name)
        if plan and not in_site(surface_name, x, y) then
          result[#result + 1] = { x = x, y = y, text = plan.name .. ":" .. plan.amount }
          if #result >= need then return result end
        end
      end
    end
    error("找不到非 nil 普通矿样本：" .. surface_name, 0)
  end
  local samples = find_plan_samples("nauvis", 5)
  local a = Resources.ordinary_plan(state, "nauvis", samples[1].x, samples[1].y, "nauvis")
  local b = Resources.ordinary_plan(state, "nauvis", samples[1].x, samples[1].y, "nauvis")
  assert(a and b and serpent.line(a) == serpent.line(b), "同坐标矿脉不确定或为空")
  local forward, reverse = {}, {}
  for _, sample in ipairs(samples) do forward[sample.x .. "," .. sample.y] = sample.text end
  for i = #samples, 1, -1 do
    local sample = samples[i]
    local plan = assert(Resources.ordinary_plan(state, "nauvis", sample.x, sample.y, "nauvis"))
    reverse[sample.x .. "," .. sample.y] = plan.name .. ":" .. plan.amount
  end
  assert(serpent.line(forward) == serpent.line(reverse), "矿脉依赖读取顺序")

  assert(Rules.ALIEN_RESOURCE_SCALE.frequency == 0.17 and Rules.ALIEN_RESOURCE_SCALE.size == 0.17
    and Rules.ALIEN_RESOURCE_SCALE.richness == 0.17, "四星 17% 常量错误")
  assert(Resources.richness_example("nauvis", 100) == 1000, "Nauvis 基准储量错误")
  assert(Resources.richness_example("vulcanus", 100) == 170, "外星储量未乘 17%")
  check_alien_ore_scale(state)
  assert(Rules.SPAWN_PATCH_AMOUNT == 5000 and Rules.INFINITE_AMOUNT == 300000, "保底/无限矿不应应用 17%")
  assert(prototypes.entity["crude-oil"].infinite_resource == true
    and prototypes.entity["sulfuric-acid-geyser"].infinite_resource == true,
    "Nauvis 原油 / Vulcanus 硫酸泉原型不是原生 infinite")

  local special_point
  for x = 25, 220 do
    for y = -40, 40 do
      local plan = Resources.special_plan(state, "nauvis", x, y)
      if plan and plan.name == "crude-oil" and not Resources.ordinary_plan(state, "nauvis", x, y)
        and not in_site("nauvis", x, y) and depth(x, y) >= 120 then
        special_point = { x = x, y = y, plan = plan }
        break
      end
    end
    if special_point then break end
  end
  assert(special_point, "找不到非 nil 特殊发现坐标")
  local special_a = Resources.special_plan(state, "nauvis", special_point.x, special_point.y)
  local special_b = Resources.special_plan(state, "nauvis", special_point.x, special_point.y)
  assert(special_a and special_b and serpent.line(special_a) == serpent.line(special_b), "特殊发现不确定")
  local surface = game.surfaces.nauvis
  local ss = state.surfaces.nauvis
  assert(Frontier.make_wall(surface, special_point.x, special_point.y), "特殊发现测试墙创建失败")
  for _ = 1, State.cover_count(ss, special_point.x, special_point.y) do
    Frontier.dig_tile(surface, special_point.x, special_point.y, "test")
  end
  local before_special = ss.stats.special_created
  Frontier.flush()
  assert(ss.stats.special_created == before_special + 1, "首开未触发特殊发现显影")
  assert(surface.find_entity(special_point.plan.name, { special_point.x + 0.5, special_point.y + 0.5 }),
    "特殊发现实体未创建")

  for _, name in ipairs(Rules.PLANET_ORDER) do
    local site = state.surfaces[name].infinite_sites[1]
    local distance = math.sqrt(site.x ^ 2 + site.y ^ 2)
    assert(distance >= 79 and distance <= 114, name .. " 无限矿点不在 80～112 候选环")
    assert(site.name == Rules.INFINITE[name].name, name .. " 无限矿种错误")
  end
  State.assert_valid(state)
  assert_serializable(state, "storage.run.diggy")
  logf("ensure_loaded 幂等、非 nil 矿脉/特殊发现确定性与显影、四星17%、原生 infinite 通过")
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

local function check_script_destroy_and_restore()
  local state = assert(State.active(false))
  local surface = game.surfaces.nauvis
  local ss = state.surfaces.nauvis
  assert(Frontier.make_wall(surface, 218, 200), "script_raised_destroy 测试墙创建失败")
  local record = ss.covers[State.tile_key(218, 200)][1]
  local entity = record.entity
  -- 原版 API 的 raise_destroy 自然触发 script_raised_destroy。
  entity.destroy { raise_destroy = true }
  Frontier.flush()
  assert(State.is_opened(ss, 218, 200), "script_raised_destroy 未接入首开事务")

  assert(Frontier.make_wall(surface, 222, 200), "恢复队列测试墙创建失败")
  local key = State.tile_key(222, 200)
  record = ss.covers[key][1]
  entity = record.entity
  entity.health = math.max(1, math.floor(entity.max_health * 0.4))
  local health = entity.health
  entity.destroy()
  record.entity, record.unit, record.restoring = nil, nil, true
  local job = {
    run_id = state.run_id, surface_name = "nauvis", x = 222, y = 200,
    name = record.name, cover_id = record.id, health = health,
  }
  state.jobs.restores[#state.jobs.restores + 1] = job
  Frontier.process_restores()
  assert(#state.jobs.restores == 0 and record.entity and record.entity.valid and not record.restoring,
    "process_restores 未按稳定 cover_id 恢复")
  assert(record.entity.name == record.name and record.entity.health == math.min(health, record.entity.max_health),
    "恢复覆盖物种类或血量错误")
end

local function check_charted_chunks(player)
  local state = assert(State.active(false))
  local surface = game.surfaces.nauvis
  local ss = state.surfaces.nauvis
  surface.request_to_generate_chunks({ 512, 512 }, 1)
  surface.force_generate_chunk_requests()
  Generator.prepare_early_chunks(surface)
  local keys = {}
  for cy = 15, 16 do
    for cx = 15, 16 do
      local key = State.chunk_key(cx, cy)
      assert(ss.built_chunks[key], "charted 测试前置区块未登记：" .. key)
      ss.built_chunks[key] = nil
      keys[#keys + 1] = key
    end
  end
  local event_name = defines.events.on_chunk_charted
  script.get_event_handler(event_name) {
    name = event_name, tick = game.tick, surface_index = surface.index, force = player.force,
    area = { left_top = { x = 480, y = 480 }, right_bottom = { x = 544, y = 544 } },
  }
  for _, key in ipairs(keys) do
    assert(ss.built_chunks[key], "on_chunk_charted 未覆盖 event.area 内全部 chunk：" .. key)
  end
  logf("script_raised_destroy、稳定 ID 恢复队列、on_chunk_charted 多 chunk 覆盖通过")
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
  local enemy_pos = { x = enemy.position.x, y = enemy.position.y }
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
    enemy_pos = enemy_pos,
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
  assert(probe.enemy.position.x == probe.enemy_pos.x and probe.enemy.position.y == probe.enemy_pos.y,
    "测试大型 SA 敌人发生移动，用例不确定")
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

local function check_caverns_and_threats(player)
  local state = assert(State.active(false))
  local surface = game.surfaces.nauvis
  local ss = state.surfaces.nauvis
  local saved_time_factor = game.map_settings.enemy_evolution.time_factor
  game.map_settings.enemy_evolution.time_factor = 0

  -- 宝箱：先定位实际命中坐标并验证计划确定，再走首开显影。
  local chest_point
  for x = 26, 220 do
    for y = -40, 40 do
      local plan = Caverns.chest_plan(state, "nauvis", x, y)
      if plan and not Caverns.serpent_plan(state, "nauvis", x, y) then
        chest_point = { x = x, y = y, plan = plan }
        break
      end
    end
    if chest_point then break end
  end
  assert(chest_point, "找不到宝箱概率命中坐标")
  local chest_again = assert(Caverns.chest_plan(state, "nauvis", chest_point.x, chest_point.y))
  assert(serpent.line(chest_again) == serpent.line(chest_point.plan), "宝箱计划不确定")
  assert(chest_point.plan.tier == "wooden-chest" or chest_point.plan.tier == "iron-chest"
    or chest_point.plan.tier == "steel-chest", "宝箱分档错误")
  assert(#chest_point.plan.items >= 2, "宝箱内容过少")
  for _, item in ipairs(chest_point.plan.items) do
    assert(prototypes.item[item.name] and type(item.count) == "number" and item.count > 0, "宝箱物品无效")
  end
  assert(Caverns.chest_plan(state, "nauvis", 110, 0, true).tier == "iron-chest"
    and Caverns.chest_plan(state, "nauvis", 260, 0, true).tier == "steel-chest", "铁/钢箱深度分档错误")
  local weights = {}
  for _, entry in ipairs(Rules.CAVERNS.ROOM_TYPES) do weights[entry.kind] = entry.weight end
  assert(weights.empty == 50 and weights.nest == 30 and weights.treasury == 15 and weights.oasis == 8,
    "房间类型权重不是 50/30/15/8")
  assert(Frontier.make_wall(surface, chest_point.x, chest_point.y), "宝箱测试墙创建失败")
  local before_chests = ss.stats.chests
  for _ = 1, State.cover_count(ss, chest_point.x, chest_point.y) do
    Frontier.dig_tile(surface, chest_point.x, chest_point.y, "test")
  end
  Frontier.flush()
  assert(ss.stats.chests == before_chests + 1, "首开 0.5% 宝箱未生成")
  local chest = assert(surface.find_entity(chest_point.plan.tier,
    { chest_point.x + 0.5, chest_point.y + 0.5 }), "宝箱实体缺失或分档错误")
  assert(not chest.get_inventory(defines.inventory.chest).is_empty(), "宝箱内容为空")

  -- 房间类型分布：多个 seed、深度满足全部房型，比例应接近 50/30/15/8 且四类都出现。
  local saved_seed = state.seed
  local kind_counts = { empty = 0, nest = 0, treasury = 0, oasis = 0 }
  for _, seed in ipairs({ 1199579152, 1, 7, 42, 12345 }) do
    state.seed = seed
    for x = 60, 80 do
      for y = -10, 10 do
        local kind = Caverns.room_kind(state, "nauvis", x, y, depth(x, y))
        kind_counts[kind] = (kind_counts[kind] or 0) + 1
      end
    end
  end
  state.seed = saved_seed
  local total_kinds = 0
  for _, count in pairs(kind_counts) do total_kinds = total_kinds + count end
  for _, kind in ipairs({ "empty", "nest", "treasury", "oasis" }) do
    assert(kind_counts[kind] > 0, "房间类型自然分布缺失：" .. kind)
  end
  assert(math.abs(kind_counts.empty / total_kinds - 0.50) < 0.07
    and math.abs(kind_counts.nest / total_kinds - 0.30) < 0.07
    and math.abs(kind_counts.treasury / total_kinds - 0.15) < 0.06
    and math.abs(kind_counts.oasis / total_kinds - 0.08) < 0.05,
    string.format("房间类型分布偏离 50/30/15/8：%d/%d/%d/%d", kind_counts.empty,
      kind_counts.nest, kind_counts.treasury, kind_counts.oasis))

  -- 蛇形洞：直接计划验证重叠格第二次不重复结算。
  local serpent_plan
  for x = 32, 180 do
    for y = -40, 40 do
      local plan = Caverns.serpent_plan(state, "nauvis", x, y)
      if plan and #plan.tiles > 0 and not plan.room then
        serpent_plan = plan
        break
      end
    end
    if serpent_plan then break end
  end
  assert(serpent_plan, "找不到无房间蛇形洞概率命中坐标")
  local serpent_again = assert(Caverns.serpent_plan(state, "nauvis", serpent_plan.x, serpent_plan.y))
  assert(serpent_again.length == serpent_plan.length and #serpent_again.tiles == #serpent_plan.tiles,
    "蛇形洞计划不确定")
  assert(serpent_plan.length >= 12 and serpent_plan.length <= 40, "蛇形洞长度越界")
  local before_caves = ss.stats.serpent_caves
  local carved = Caverns.apply_serpent(state, surface, serpent_plan)
  assert(carved > 0 and ss.stats.serpent_caves == before_caves + 1, "蛇形洞开凿失败")
  assert(State.is_opened(ss, serpent_plan.x, serpent_plan.y), "蛇形洞入口未登记 opened")
  local carved_again = Caverns.apply_serpent(state, surface, serpent_plan)
  assert(carved_again == 0 and ss.stats.serpent_caves == before_caves + 1, "蛇形洞重叠格重复结算")

  -- 真实首开路径触发带房间蛇形洞：房间圆必须全部开凿，实体只能落在已开放地板。
  local natural_x, natural_y, natural_plan
  for x = 520, 700 do
    for y = -130, -70 do
      local plan = Caverns.serpent_plan(state, "nauvis", x, y)
      if plan and plan.room then natural_x, natural_y, natural_plan = x, y, plan; break end
    end
    if natural_plan then break end
  end
  assert(natural_plan, "找不到带房间的自然蛇形洞命中坐标")
  local rooms_before = #state.rooms
  local caves_before = ss.stats.serpent_caves
  assert(Frontier.make_wall(surface, natural_x, natural_y), "自然蛇形洞首开测试墙失败")
  for _ = 1, State.cover_count(ss, natural_x, natural_y) do
    Frontier.dig_tile(surface, natural_x, natural_y, "test")
  end
  Frontier.flush()
  assert(ss.stats.serpent_caves == caves_before + 1 and #state.rooms == rooms_before + 1,
    "经 Frontier 首开未触发蛇形洞→房间生成")
  local natural_room = state.rooms[#state.rooms]
  assert(natural_room.surface_name == "nauvis" and natural_room.kind == natural_plan.room.kind
    and natural_room.stable == (natural_room.kind == "oasis"), "自然房间类型或稳定标记错误")
  local opened_circle = 0
  for dy = -natural_room.radius, natural_room.radius do
    for dx = -natural_room.radius, natural_room.radius do
      if dx * dx + dy * dy <= natural_room.radius * natural_room.radius then
        local tx, ty = natural_room.x + dx, natural_room.y + dy
        assert(State.is_opened(ss, tx, ty), "蛇形洞末端房间圆未开凿：" .. tx .. "," .. ty)
        local tile = surface.get_tile(tx, ty)
        assert(tile.valid and tile.name ~= "out-of-map", "房间圆内仍是虚空")
        opened_circle = opened_circle + 1
      end
    end
  end
  assert(opened_circle > 0, "自然房间圆为空")
  for _, entity in ipairs(surface.find_entities_filtered {
    area = { { natural_room.x - natural_room.radius, natural_room.y - natural_room.radius },
      { natural_room.x + natural_room.radius + 1, natural_room.y + natural_room.radius + 1 } },
  }) do
    local tx, ty = math.floor(entity.position.x), math.floor(entity.position.y)
    local dx, dy = tx - natural_room.x, ty - natural_room.y
    if dx * dx + dy * dy <= natural_room.radius * natural_room.radius then
      assert(State.is_opened(ss, tx, ty), "房内实体位于未开凿格：" .. entity.name)
      assert(surface.get_tile(tx, ty).name ~= "out-of-map", "房内实体位于虚空")
    end
  end

  -- 五颗星敌种、虫巢/守卫原型有效性；真实生成一个虫巢房间验证沙虫/虫巢落在开放地板。
  for _, surface_name in ipairs(Rules.PLANET_ORDER) do
    for tier = 1, 3 do
      for _, name in ipairs(Threats.enemy_pack(state, surface_name, 80, 80, tier)) do
        assert(prototypes.entity[name], "挖掘刷怪原型不存在：" .. surface_name .. ":" .. name)
      end
    end
    for _, at_depth in ipairs({ 50, 250 }) do
      local spawner = Caverns.spawner_for(surface_name, 100, 80, at_depth)
      if spawner then assert(prototypes.entity[spawner], "房间虫巢原型不存在：" .. spawner) end
    end
  end
  local nauvis_seen = {}
  for tier = 1, 3 do
    for i = 1, 24 do
      for _, name in ipairs(Threats.enemy_pack(state, "nauvis", 60 + i * 7, 80, tier)) do
        nauvis_seen[name] = true
      end
    end
  end
  assert(nauvis_seen["small-worm-turret"] and nauvis_seen["medium-worm-turret"]
    and nauvis_seen["big-worm-turret"], "Nauvis pack 未包含三档沙虫")
  assert(Caverns.spawner_for("vulcanus", 80, 80, 100) == nil, "Vulcanus 房间不应生成普通虫巢")
  for _, name in ipairs({ "small-worm-turret", "medium-worm-turret", "big-worm-turret",
    "biter-spawner", "spitter-spawner", "gleba-spawner", "gleba-spawner-small" }) do
    assert(prototypes.entity[name], "威胁/房间原型不存在：" .. name)
  end
  open_bare_zone(state, surface, 100, 500, 3)
  local nest_room = Caverns.create_room(state, surface, 100, 500, 3, "nest", false)
  assert(not nest_room.stable and #nest_room.guards > 0, "虫巢房缺少守卫或稳定标记错误")
  local nest_spawner = assert(Caverns.spawner_for("nauvis", 100, 500, depth(100, 500)), "Nauvis 虫巢房缺少 spawner 定义")
  assert(#surface.find_entities_filtered {
    name = nest_spawner, position = { x = 100.5, y = 500.5 }, radius = 5,
  } >= 1, "虫巢房未生成真实 spawner：" .. nest_spawner)
  for _, guard in ipairs(nest_room.guards) do
    assert(guard.valid and prototypes.entity[guard.name]
      and guard.name:find("worm%-turret") ~= nil, "沙虫守卫原型无效")
    local dx, dy = math.floor(guard.position.x) - 100, math.floor(guard.position.y) - 500
    assert(dx * dx + dy * dy <= 9, "沙虫守卫落在房间圆外")
  end

  -- 宝库房：沙虫守卫全灭后 15 秒按真实应力稀疏塌方。
  open_bare_zone(state, surface, 380, 300, 5)
  local treasury = Caverns.create_room(state, surface, 380, 300, 5, "treasury", false)
  assert(#treasury.guards > 0, "宝库房未生成沙虫守卫")
  assert(Stress.compute_cell(surface, 380, 300) > Rules.STRESS.COLLAPSE_CENTI * Rules.STRESS.MICRO,
    "宝库房测试区应力不足")
  for _, guard in ipairs(treasury.guards) do
    if guard and guard.valid then assert(guard.die(player.force, player.character), "沙虫守卫死亡模拟失败") end
  end
  local room_job = assert(Caverns.get_room_collapse_job(state, treasury.id), "最后守卫死亡未排 15 秒塌方")
  assert(room_job.due == game.tick + Rules.CAVERNS.GUARD_COLLAPSE_DELAY, "房间塌方延迟不是 15 秒")
  local room_due = room_job.due

  -- 绿洲：永久稳定，不进入塌方判定。
  open_bare_zone(state, surface, 420, 300, 5)
  local oasis = Caverns.create_room(state, surface, 420, 300, 5, "oasis", false)
  assert(Caverns.room_is_stable("nauvis", 420, 300) and Stress.compute_cell(surface, 420, 300) == 0,
    "绿洲未被应力永久豁免")
  Stress.recompute(surface, 420, 300)
  assert(not Stress.get_collapse_job(state, "nauvis", 420, 300), "绿洲错误建立塌方倒计时")

  -- Vulcanus 噪音：超阈值且有裸露岩面也不能回退生成 Nauvis 普通虫。
  local vulcanus_surface = game.surfaces.vulcanus
  local vss = state.surfaces.vulcanus
  open_bare_zone(state, vulcanus_surface, 460, 300, 7)
  local vulcanus_positions = {
    { 456.5, 295.5 }, { 459.5, 295.5 }, { 462.5, 295.5 },
    { 456.5, 298.5 }, { 459.5, 298.5 }, { 462.5, 298.5 },
  }
  for i, pos in ipairs(vulcanus_positions) do
    assert(vulcanus_surface.create_entity {
      name = "assembling-machine-3", position = { x = pos[1], y = pos[2] }, force = player.force,
    }, "Vulcanus 噪音测试机器创建失败 #" .. i)
  end
  assert(Frontier.make_wall(vulcanus_surface, 467, 300, true), "Vulcanus 噪音测试裸露岩面创建失败")
  for tier = 1, 3 do
    assert(#Threats.enemy_pack(state, "vulcanus", 460, 300, tier) == 0,
      "Vulcanus enemy_pack 不得回退 Nauvis 虫种 tier=" .. tier)
  end
  state.noise.by_surface.vulcanus = nil
  local vulcanus_waves_before = vss.stats.noise_waves
  state.noise.last_scan = game.tick - Rules.THREATS.NOISE_INTERVAL
  Threats.process()
  local vulcanus_noise = state.noise.by_surface.vulcanus
  assert(vss.stats.noise_waves == vulcanus_waves_before and (vulcanus_noise == nil or vulcanus_noise.waves == 0),
    "Vulcanus 噪音超阈值仍产生普通波次")
  assert(#vulcanus_surface.find_entities_filtered {
    area = { { 440, 270 }, { 480, 320 } }, force = "enemy",
  } == 0, "Vulcanus 噪音生成了普通虫/沙虫")

  -- 噪音：同 48×48 区超阈值出兵，冷却 90 秒内不再出兵，增大噪音只增强波次。
  open_bare_zone(state, surface, 460, 300, 7)
  local machines = {}
  local positions = {
    { 456.5, 295.5 }, { 459.5, 295.5 }, { 462.5, 295.5 },
    { 456.5, 298.5 }, { 459.5, 298.5 }, { 462.5, 298.5 },
    { 456.5, 301.5 }, { 459.5, 301.5 }, { 462.5, 301.5 },
    { 456.5, 304.5 }, { 459.5, 304.5 }, { 462.5, 304.5 },
  }
  local function create_machine(index)
    local machine = assert(surface.create_entity {
      name = "assembling-machine-3", position = { x = positions[index][1], y = positions[index][2] }, force = player.force,
    }, "噪音测试机器创建失败")
    machines[#machines + 1] = machine
  end
  local enemy_area = { { 440, 280 }, { 480, 320 } }
  create_machine(1)
  state.noise.by_surface.nauvis = nil
  local before_noise_waves = ss.stats.noise_waves
  -- 1 台机器 noise=5 低于阈值 24；300 tick 自动调度触发扫描但不应出兵。
  state.noise.last_scan = game.tick - Rules.THREATS.NOISE_INTERVAL
  Threats.process()
  local ns = assert(state.noise.by_surface.nauvis)
  assert(ns.waves == 0 and #surface.find_entities_filtered { area = enemy_area, force = "enemy" } == 0,
    "噪音低于阈值仍触发波次")
  for i = 2, 6 do create_machine(i) end -- 6 台合计 30：超阈值但尚无裸露岩面
  state.noise.last_scan = game.tick - Rules.THREATS.NOISE_INTERVAL
  Threats.process()
  assert(ns.waves == 0 and #surface.find_entities_filtered { area = enemy_area, force = "enemy" } == 0,
    "无裸露岩面仍生成噪音波次")
  assert(Frontier.make_wall(surface, 467, 300, true), "噪音测试裸露岩面创建失败")
  -- 表面冷却边界：差 1 tick 不触发，恰好 90 秒允许。
  ns.last_attack = game.tick - Rules.THREATS.NOISE_MIN_INTERVAL + 1
  state.noise.last_scan = game.tick - Rules.THREATS.NOISE_INTERVAL
  Threats.process()
  assert(ns.waves == 0, "90 秒冷却差 1 tick 仍出兵")
  ns.last_attack = game.tick - Rules.THREATS.NOISE_MIN_INTERVAL
  state.noise.last_scan = game.tick - Rules.THREATS.NOISE_INTERVAL
  Threats.process()
  assert(ns.waves == 1 and ss.stats.noise_waves == before_noise_waves + 1 and ns.last_attack == game.tick,
    "300 tick 自动调度或冷却边界未触发首波")
  local first_enemies = #surface.find_entities_filtered { area = enemy_area, force = "enemy" }
  assert(first_enemies > 0, "噪音波次未生成敌人")
  for i = 7, 12 do create_machine(i) end
  Threats.scan_surface(surface, state)
  assert(ns.waves == 1, "90 秒冷却内重复出兵")
  ns.last_attack = game.tick - Rules.THREATS.NOISE_MIN_INTERVAL
  state.noise.last_scan = game.tick - Rules.THREATS.NOISE_INTERVAL
  Threats.process()
  local second_enemies = #surface.find_entities_filtered { area = enemy_area, force = "enemy" }
  assert(ns.waves == 2 and second_enemies > first_enemies, "大基地噪音未增强波次")

  local efficiency_base = Threats.entity_noise(machines[1])
  local inv = machines[1].get_module_inventory and machines[1].get_module_inventory()
  if inv then
    assert(inv.insert { name = "efficiency-module", count = 1 } == 1, "效率模块插入失败")
    assert(Threats.entity_noise(machines[1]) < efficiency_base, "效率模块未降噪")
    inv.clear()
    assert(inv.insert { name = "speed-module", count = 1 } == 1, "速度模块插入失败")
    assert(Threats.entity_noise(machines[1]) > efficiency_base, "速度模块未增噪")
  else
    error("组装机无法读取模块库存", 0)
  end

  -- 挖掘刷怪：定位 2% 命中坐标，走 5 秒震动预警与到期出怪。
  local rumble_x, rumble_y, rumble_plan
  for x = 520, 680 do
    for y = -30, 30 do
      local plan = Threats.rumble_plan(state, "nauvis", x, y)
      if plan then rumble_x, rumble_y, rumble_plan = x, y, plan; break end
    end
    if rumble_plan then break end
  end
  assert(rumble_plan, "找不到挖掘刷怪概率命中坐标")
  for x = 80, 120 do
    assert(Threats.rumble_plan(state, "vulcanus", x, 0) == nil, "Vulcanus 不应返回普通挖掘刷怪计划")
  end
  open_bare_zone(state, surface, rumble_x, rumble_y, 4)
  local before_rumbles = ss.stats.rumble_warnings
  Threats.on_first_open(state, surface, rumble_x, rumble_y)
  assert(ss.stats.rumble_warnings == before_rumbles + 1, "首开挖掘刷怪未进入 5 秒预警")
  local rumble_key = "nauvis:" .. State.tile_key(rumble_x, rumble_y)
  assert(state.jobs.rumbles_index[rumble_key], "刷怪任务未登记")
  local rumble_due = game.tick + Rules.THREATS.RUMBLE_DELAY
  local evolution_before = game.forces.enemy.get_evolution_factor(surface)

  return {
    room = treasury, room_due = room_due, oasis = oasis,
    rumble_x = rumble_x, rumble_y = rumble_y, rumble_key = rumble_key, rumble_due = rumble_due,
    rumble_spawned = ss.stats.rumble_spawned, room_collapses = ss.stats.room_collapses,
    evolution = evolution_before, saved_time_factor = saved_time_factor,
  }
end

local function check_caverns_threats_results(probe)
  local state = assert(State.active(false))
  local surface = game.surfaces.nauvis
  local ss = state.surfaces.nauvis
  assert(Caverns.get_room_collapse_job(state, probe.room.id) == nil, "宝库房塌方任务未到期处理")
  assert(ss.stats.room_collapses >= probe.room_collapses + 1, "宝库房未按真实应力稀疏塌方")
  local room_cover = 0
  for dy = -probe.room.radius, probe.room.radius do
    for dx = -probe.room.radius, probe.room.radius do
      if dx * dx + dy * dy <= probe.room.radius * probe.room.radius then
        room_cover = room_cover + State.cover_count(ss, probe.room.x + dx, probe.room.y + dy)
      end
    end
  end
  assert(room_cover > 0, "宝库房稀疏塌方未回填任何覆盖")
  for dy = -probe.oasis.radius, probe.oasis.radius do
    for dx = -probe.oasis.radius, probe.oasis.radius do
      if dx * dx + dy * dy <= probe.oasis.radius * probe.oasis.radius then
        assert(State.cover_count(ss, probe.oasis.x + dx, probe.oasis.y + dy) == 0, "永久绿洲被塌方覆盖")
      end
    end
  end
  assert(state.jobs.rumbles_index[probe.rumble_key] == nil, "震动预警任务未到期处理")
  assert(ss.stats.rumble_spawned > probe.rumble_spawned, "5 秒震动预警后未出怪")
  assert(#surface.find_entities_filtered {
    area = { { probe.rumble_x - 8, probe.rumble_y - 8 }, { probe.rumble_x + 8, probe.rumble_y + 8 } },
    force = "enemy",
  } > 0, "刷怪坐标附近没有敌人")
  game.map_settings.enemy_evolution.time_factor = probe.saved_time_factor
  assert(game.forces.enemy.get_evolution_factor(surface) == probe.evolution, "挖掘刷怪不应改变 evolution")
  assert(game.map_settings.enemy_expansion.enabled == false, "挖掘/刷怪不应重开敌人扩张")
  State.assert_valid(state)
  logf("宝箱分档/蛇形洞去重/守卫15秒稀疏塌方/绿洲永久稳定/噪音冷却与大基地增强/5秒震动刷怪且不加 evolution 通过")
end

local function open_rect_zone(state, surface, x0, x1, y0, y1)
  local ss = state.surfaces[surface.name]
  for y = y0, y1 do
    for x = x0, x1 do
      Generator.ensure_generated_at(surface, x, y)
      surface.set_tiles({ { name = Generator.floor_tile(state, surface.name, x, y), position = { x, y } } }, true, false)
      State.mark_opened(ss, x, y)
    end
  end
end

local function check_vulcanus_features(player)
  local state = assert(State.active(false))
  local surface = game.surfaces.vulcanus
  local ss = state.surfaces.vulcanus

  -- 唤醒几何：小空间、细长通道不满足；24×14 开放矩形满足 256 格且最窄 12。
  open_rect_zone(state, surface, 90, 99, 90, 99)
  open_rect_zone(state, surface, 179, 181, 55, 144)
  surface.request_to_generate_chunks({ 6 * 32 + 16, 3 * 32 + 16 }, 1)
  surface.force_generate_chunk_requests()
  Generator.prepare_early_chunks(surface)
  open_rect_zone(state, surface, 190, 209, 93, 106)
  local small = Demolishers.measure_region(state, surface, 94, 94)
  assert(Demolishers.tier_for(64, 0) == "small" and Demolishers.tier_for(300, 0) == "medium"
    and Demolishers.tier_for(800, 0) == "big", "撼地虫深度档位不是 64/300/800")
  assert(Rules.DEMOLISHER.AWAKEN_CHANCE == 0.004, "撼地虫首开唤醒概率不是 0.4%")
  assert(small.area < Rules.DEMOLISHER.MIN_AREA and not small.ok, "小空间错误满足唤醒面积")
  local thin = Demolishers.measure_region(state, surface, 180, 100)
  assert(thin.area >= 256 and thin.width < 12 and not thin.ok, "窄通道未被最窄 12 格条件拒绝")
  local wide = Demolishers.measure_region(state, surface, 200, 100)
  assert(wide.area >= 256 and wide.width >= 12 and wide.ok, "20×14 开放区不满足唤醒条件")
  assert(not Demolishers.can_wake(state, surface, 94, 94), "小空间不应可唤醒")
  assert(not Demolishers.can_wake(state, surface, 180, 100), "窄通道不应可唤醒")
  assert(Demolishers.can_wake(state, surface, 200, 100), "满足几何/home 的 Vulcanus 区域不可唤醒")
  local warning = assert(Demolishers.begin_warning(state, surface, 200, 100), "无法进入 5 秒预警")
  assert(warning.status == "warning" and warning.due == game.tick + Rules.DEMOLISHER.WARNING_TICKS,
    "撼地虫预警不是 5 秒")
  assert(state.demolishers.last_awaken.vulcanus == game.tick, "本星唤醒冷却起点未记录")
  warning.due = game.tick
  Demolishers.process(state, true)
  local entry = assert(state.demolishers.entries[warning.id], "预警到期未形成撼地虫条目")
  assert(entry.status == "active" and entry.unit and entry.unit.valid, "预警到期未创建真实 segmented unit")
  assert(entry.unit.prototype.name == "small-demolisher", "深度 64～300 未生成 small-demolisher")
  assert(entry.territory and entry.territory.valid and #entry.territory.get_chunks() == 9,
    "home 不是固定 3×3 区块")
  local home_seen = {}
  for _, chunk in ipairs(entry.territory.get_chunks()) do
    local dx, dy = chunk.x - math.floor(entry.x / 32), chunk.y - math.floor(entry.y / 32)
    assert(math.abs(dx) <= 1 and math.abs(dy) <= 1, "home 区块越出 3×3")
    home_seen[chunk.x .. "," .. chunk.y] = true
  end
  assert(table_size(home_seen) == 9, "home 区块不唯一")
  assert(State.is_opened(ss, 200, 92) and surface.get_tile(200, 92).name ~= "out-of-map",
    "半径约 8 的腔室未开出")

  -- 布置震源与两件岩石；验证 30 tick 引导选择、毁岩换目标、毁震源恢复巡逻。
  assert(Frontier.make_wall(surface, 211, 99), "引导岩石 1 创建失败")
  assert(Frontier.make_wall(surface, 212, 100), "引导岩石 2 创建失败")
  assert(Frontier.make_wall(surface, 211, 101), "引导岩石 3 创建失败")
  Frontier.open_carved_tile(state, surface, 210, 100)
  local speaker = assert(surface.create_entity {
    name = "programmable-speaker", position = { x = 210.5, y = 100.5 }, force = player.force,
  }, "无法创建 programmable-speaker 震源")
  assert(Demolishers.process_guidance(state, true) >= 1, "speaker 未产生引导目标")
  local target1 = entry.target
  assert(target1 and target1.valid, "撼地虫无 AI 目标")
  local ai1 = entry.unit.get_ai_state()
  assert(ai1 and ai1.target and ai1.target.valid and ai1.target.name == target1.name
    and math.abs(ai1.target.position.x - target1.position.x) < 0.01
    and math.abs(ai1.target.position.y - target1.position.y) < 0.01,
    "set_ai_state 目标未写入撼地虫")
  assert(Demolishers.in_home(entry, math.floor(target1.position.x), math.floor(target1.position.y)),
    "引导目标跳出 home")
  assert(target1.die(player.force, player.character), "无法销毁首个引导岩石")
  Demolishers.process_guidance(state, true)
  local target2 = entry.target
  assert(target2 and target2.valid, "岩石毁后未选择下一目标")
  assert(target2 ~= target1, "岩石毁后仍指向旧目标")
  assert(Demolishers.in_home(entry, math.floor(target2.position.x), math.floor(target2.position.y)),
    "替换目标跳出 home")
  speaker.destroy()
  Demolishers.process_guidance(state, true)
  assert(entry.target == nil, "震源被毁后仍保留目标")
  local ai_after = entry.unit.get_ai_state()
  assert(entry.unit.valid and ai_after and ai_after.target == nil, "震源被毁未恢复巡逻：" .. serpent.line(ai_after))

  -- 死亡：control 击杀奖励只结算一次，Dev 模块不重复发币并清除 home。
  local territory = entry.territory
  local coin_before = player.get_item_count("coin")
  entry.unit.die(player.force, player.character)
  assert(entry.status == "dead" and entry.unit == nil and entry.target == nil, "撼地虫死亡状态未清理")
  assert(player.get_item_count("coin") == coin_before + 1000, "撼地虫击杀金币未且仅结算一次 1000")
  Demolishers.cleanup_dead(state)
  assert(not territory.valid and entry.territory == nil, "撼地虫死亡后 3×3 领地未清理")

  -- 熔岩池：构造 24×24 开放区，布置工程墙/水/前沿岩石阻挡。
  open_rect_zone(state, surface, 110, 133, 300, 323)
  surface.set_tiles({ { name = "water", position = { x = 121, y = 313 } } }, true)
  local blocking_wall = assert(surface.create_entity {
    name = "stone-wall", position = { x = 124.5, y = 311.5 }, force = player.force,
  }, "熔岩阻挡石墙创建失败")
  assert(Frontier.make_wall(surface, 119, 311, true), "熔岩阻挡岩石创建失败")
  local pool_count_before = ss.stats.lava_pools_created
  local pool = assert(Lava.start_pool(state, surface, 121, 311), "Vulcanus 熔岩噪声池未形成")
  assert(ss.stats.lava_pools_created == pool_count_before + 1, "熔岩池创建统计错误")
  assert(pool.active and pool.expanding and #pool.order >= 9, "初始熔岩池体未揭示")
  assert(surface.get_tile(121, 311).name == "lava-hot" and surface.get_tile(120, 311).name == "lava",
    "初始池体未写 lava/lava-hot")
  local wave_job = assert(state.jobs.lava_index["vulcanus:" .. State.tile_key(121, 311)], "缺少 3 秒预警任务")
  assert(wave_job.due == game.tick + Rules.LAVA.WARN_TICKS and wave_job.phase == "warn",
    "熔岩预警不是 3 秒")
  assert(#pool.warning_renders > 0, "邻接可流地板缺少文字预警")

  local candidates = Lava.candidates(state, surface, pool)
  assert(#candidates >= 8, "熔岩池周边没有足够可流地板")
  -- 离线/多角色救援：game.players 遍历改为支持离线角色；用角色实体注入离线玩家列表验证。
  local offline_a = assert(surface.create_entity {
    name = "character", position = { candidates[3].x + 0.5, candidates[3].y + 0.5 }, force = player.force,
  }, "离线角色 A 创建失败")
  local offline_b = assert(surface.create_entity {
    name = "character", position = { candidates[4].x + 0.5, candidates[4].y + 0.5 }, force = player.force,
  }, "离线角色 B 创建失败")
  local offline_keys = {
    [State.tile_key(candidates[3].x, candidates[3].y)] = true,
    [State.tile_key(candidates[4].x, candidates[4].y)] = true,
  }
  local rescues_before = ss.stats.lava_rescues
  local moved = Lava.rescue_players(state, surface, offline_keys, {
    { connected = false, character = offline_a },
    { connected = false, character = offline_b },
  })
  assert(moved == 2 and ss.stats.lava_rescues == rescues_before + 2, "离线/多角色未全部转移")
  for _, character in ipairs({ offline_a, offline_b }) do
    assert(character.valid and character.surface == surface, "离线/多角色救援后角色丢失")
    local ct = surface.get_tile(math.floor(character.position.x), math.floor(character.position.y))
    assert(ct.name ~= "lava" and ct.name ~= "lava-hot", "离线/多角色被留在熔岩")
  end
  offline_a.destroy()
  offline_b.destroy()
  -- 未被救援列表覆盖的角色仍在目标格时，convert_tile 必须跳过整格而不是 destroy 角色。
  local skip_candidate = candidates[5]
  local skip_character = assert(surface.create_entity {
    name = "character", position = { skip_candidate.x + 0.5, skip_candidate.y + 0.5 }, force = player.force,
  }, "未救出角色创建失败")
  local skip_key = State.tile_key(skip_candidate.x, skip_candidate.y)
  local skip_floor = surface.get_tile(skip_candidate.x, skip_candidate.y).name
  assert(Lava.convert_tile(state, surface, pool, skip_candidate.x, skip_candidate.y, "lava") == false,
    "未救出角色所在格仍被转换熔岩")
  assert(skip_character.valid and not pool.tiles[skip_key] and surface.get_tile(skip_candidate.x, skip_candidate.y).name == skip_floor,
    "未救出角色被销毁或熔岩格已写入")
  skip_character.destroy()

  local target = candidates[1]
  local rescue_target = candidates[2]
  local reactor = assert(surface.create_entity {
    name = "nuclear-reactor", position = { x = target.x + 0.5, y = target.y + 0.5 }, force = player.force,
  }, "熔岩热反应堆创建失败")
  reactor.temperature = 1000
  local original_ore = assert(surface.create_entity {
    name = "iron-ore", position = { x = target.x + 0.5, y = target.y + 0.5 }, amount = 1000, force = "neutral",
  }, "熔岩原矿创建失败")
  local saved_surface = player.character.surface
  local saved_pos = { x = player.character.position.x, y = player.character.position.y }
  assert(player.character.teleport({ x = rescue_target.x + 0.5, y = rescue_target.y + 0.5 }, surface),
    "无法把角色放到熔岩目标格")
  local original_cool = Safety.cool
  local cooled_temperature
  Safety.cool = function(entity)
    if entity and entity.valid and entity.type == "reactor" then cooled_temperature = entity.temperature end
    return original_cool(entity)
  end
  local before_wave_tiles = ss.stats.lava_tiles_created
  local order_before = {}
  for i, key in ipairs(pool.order) do order_before[i] = key end
  wave_job.due = game.tick
  Lava.process(state, true)
  Safety.cool = original_cool
  assert(cooled_temperature == 1000 and pool.cooled_reactors == 1, "铺熔岩前未对热反应堆执行 nuclear_safety.cool")
  assert(not reactor.valid, "熔岩未覆盖热反应堆")
  local new_tiles = ss.stats.lava_tiles_created - before_wave_tiles
  assert(new_tiles >= 8 and new_tiles <= 12, "熔岩单圈新增不是 8～12 格：" .. new_tiles)
  assert(surface.get_tile(target.x, target.y).name == "lava", "目标格未变为 lava")
  local char_tile = surface.get_tile(math.floor(player.character.position.x), math.floor(player.character.position.y))
  assert(char_tile.name ~= "lava" and char_tile.name ~= "lava-hot" and ss.stats.lava_rescues >= 1,
    "岸边/熔岩角色未被传到安全干地")
  assert(player.character.teleport(saved_pos, saved_surface), "无法复原测试角色位置")
  assert(blocking_wall.valid and surface.get_tile(124, 311).name ~= "lava", "石墙未阻挡熔岩")
  assert(surface.get_tile(121, 313).name == "water", "水体未阻挡熔岩")
  assert(State.cover_count(ss, 119, 311) > 0 and surface.get_tile(119, 311).name ~= "lava", "前沿岩石未阻挡熔岩")
  local next_job = assert(state.jobs.lava_index["vulcanus:" .. State.tile_key(121, 311)], "30 tick 下一圈队列缺失")
  assert(next_job.due == game.tick + Rules.LAVA.WAVE_INTERVAL and next_job.phase == "expand",
    "熔岩下一圈不是 30 tick")

  -- 邻接熔岩的 offshore-pump：玩家事件拒绝并退还；周期检查也清除并退款。
  local pump_spots = {}
  for y = 300, 323 do
    for x = 110, 133 do
      local t = surface.get_tile(x, y)
      if t.valid and t.name ~= "lava" and t.name ~= "lava-hot" and t.name ~= "water"
        and State.cover_count(ss, x, y) == 0 and #pump_spots < 2 then
        local neighbor_lava = false
        for dy = -1, 1 do
          for dx = -1, 1 do
            local nt = surface.get_tile(x + dx, y + dy)
            if nt.valid and (nt.name == "lava" or nt.name == "lava-hot") then neighbor_lava = true end
          end
        end
        if neighbor_lava and surface.can_place_entity {
          name = "offshore-pump", position = { x = x + 0.5, y = y + 0.5 }, force = player.force,
        } then
          pump_spots[#pump_spots + 1] = { x = x, y = y }
        end
      end
    end
  end
  assert(#pump_spots >= 2, "找不到邻接熔岩的泵测试落点")
  local pump_count = player.get_item_count("offshore-pump")
  local pump1 = assert(surface.create_entity {
    name = "offshore-pump", position = { x = pump_spots[1].x + 0.5, y = pump_spots[1].y + 0.5 }, force = player.force,
  }, "无法创建测试熔岩泵")
  local built_event = defines.events.on_built_entity
  script.get_event_handler(built_event) {
    name = built_event, tick = game.tick, entity = pump1, player_index = player.index,
  }
  assert(not pump1.valid and player.get_item_count("offshore-pump") == pump_count + 1,
    "邻接熔岩的 offshore-pump 未被拒绝并退还")
  local rejections = ss.stats.pump_rejections
  assert(surface.create_entity {
    name = "offshore-pump", position = { x = pump_spots[2].x + 0.5, y = pump_spots[2].y + 0.5 }, force = player.force,
  }, "无法创建周期检查熔岩泵")
  Lava.forbid_pumps(state, surface)
  assert(ss.stats.pump_rejections == rejections + 1, "周期熔岩泵检查未移除/退款")

  -- 停止扩散 10 分钟后冷却，逆序恢复原地板并返还 50% 原矿。
  Lava.stop_pool(state, surface, pool)
  assert(not pool.expanding and pool.cooldown_due == game.tick + Rules.LAVA.COOLDOWN_TICKS,
    "熔岩停止后冷却不是 10 分钟")
  local saved_floors = {}
  for key, t in pairs(pool.tiles) do saved_floors[key] = { x = t.x, y = t.y, floor = t.floor } end
  local tile_count = #pool.order
  pool.cooldown_due = game.tick
  Lava.process(state, true)
  assert(pool.restored and not pool.active and #pool.order == tile_count, "熔岩冷却后未恢复")
  assert(#pool.restored_order == tile_count, "熔岩恢复顺序记录长度错误")
  for i, key in ipairs(pool.order) do
    assert(pool.restored_order[i] == pool.order[#pool.order - i + 1], "熔岩未按逆序恢复")
  end
  for _, t in pairs(saved_floors) do
    assert(surface.get_tile(t.x, t.y).name == t.floor, "熔岩恢复后的地板与原地板不一致")
  end
  local restored_ore = surface.find_entity("iron-ore", { x = target.x + 0.5, y = target.y + 0.5 })
  assert(restored_ore and restored_ore.amount == 500, "熔岩恢复未返还 50% 原矿")
  assert(not original_ore.valid, "旧矿实体不应仍在")
  assert(ss.stats.lava_restored_resources >= 1 and ss.stats.lava_restored >= tile_count,
    "熔岩恢复统计错误")
  State.assert_valid(state)
  logf("熔岩 3 秒预警/单圈 8～12/墙水岩阻挡/在线与离线多角色转移/未救出跳过销毁/热堆 cool/pump 退款/10 分钟逆序恢复与 50% 原矿通过")
  logf("撼地虫最小空间与窄通道拒绝/256 格且宽 12 唤醒/5 秒预警/固定 3×3 home/speaker 引导换目标与巡逻/死亡单次奖励清理通过")
end

local function check_victory_and_ui(player)
  local state = assert(State.active(false))
  local items = Rules.VICTORY.ITEMS
  assert(#items == 7 and Rules.VICTORY.TARGET == 2000, "消耗通关目标常量不是七类各 2000")
  local expected = {
    "automation-science-pack", "logistic-science-pack", "chemical-science-pack",
    "metallurgic-science-pack", "electromagnetic-science-pack",
    "agricultural-science-pack", "cryogenic-science-pack",
  }
  local lookup = {}
  for i, entry in ipairs(items) do
    assert(entry.pack == expected[i], "科技包顺序/名称错误：" .. tostring(entry.pack))
    lookup[entry.pack] = true
  end
  local full = {}
  for _, pack in ipairs(expected) do full[pack] = 2000 end
  local eval = Victory.evaluate(full)
  assert(eval.ready and eval.total == 14000 and eval.total_target == 14000 and #eval.rows == 7, "七项达标评估错误")
  for _, row in ipairs(eval.rows) do
    local missing = {}
    for pack, value in pairs(full) do missing[pack] = value end
    missing[row.pack] = 1999
    local partial = Victory.evaluate(missing)
    assert(not partial.ready and #partial.missing == 1 and partial.missing[1] == row.pack
      and partial.total == 13999, "缺一项仍被误判通关：" .. row.pack)
  end
  local over = {}
  for pack in pairs(full) do over[pack] = 5000 end
  assert(Victory.evaluate(over).total == 14000, "单项超目标未按 2000 封顶合计")

  -- 构造快照：局部进度 -> 异常下降不累加 -> 七项齐全自动记榜一次。
  local partial_values = { ["automation-science-pack"] = 2000, ["logistic-science-pack"] = 1500 }
  local partial_eval = Victory.apply_snapshot(state, partial_values, game.tick)
  assert(not partial_eval.ready and partial_eval.total == 3500, "局部快照合计错误")
  local anomaly_before = state.victory.anomalies
  local lowered = { ["automation-science-pack"] = 1000, ["logistic-science-pack"] = 1500 }
  Victory.apply_snapshot(state, lowered, game.tick + 1)
  assert(state.victory.anomalies == anomaly_before + 1 and state.victory.last["automation-science-pack"] == 1000,
    "快照倒退未记异常或错误累加")
  assert(state.victory.last_anomaly and state.victory.last_anomaly.previous == 2000
    and state.victory.last_anomaly.current == 1000, "异常快照明细错误")
  Victory.apply_snapshot(state, partial_values, game.tick + 2)

  -- UI：顶栏按钮、面板、只读刷新与 draw_map。
  local map = Maps.by_id.diggy
  assert(type(map.ui.draw_map) == "function" and Panels.has_screen("diggy_status"), "Diggy UI 入口未注册")
  assert(map.ui.screens.diggy_status == UI, "diggy_status 未由 ui_loader 解析")
  assert(Panels.has_screen("income"), "Diggy 不应覆盖公共收益面板")
  Topbar.update_displays(player)
  local button = assert(Topbar.button(top_group(player), "diggy_status"), "Diggy 顶栏按钮缺失")
  assert(button.caption == "3500/14000", "顶栏进度 caption 错误：" .. tostring(button.caption))
  assert(button.tooltip:find("3500 / 14000", 1, true), "顶栏 tooltip 未显示消耗进度")

  Panels.open(player, "scene")
  local scene_parts = Panel.parts(Panel.get(player))
  assert(scene_parts.content.sf_map_diggy_planets and scene_parts.content.sf_map_diggy_support
    and scene_parts.content.sf_map_diggy_vulcanus and scene_parts.content.sf_map_diggy_victory
    and scene_parts.content.sf_map_diggy_economy, "draw_map 分段介绍缺失")
  local victory_group = scene_parts.content.sf_map_diggy_victory
  local map_text = victory_group.children[2].caption
  assert(map_text:find("14000", 1, true) and map_text:find("44 级", 1, true)
    and map_text:find("222 级", 1, true), "draw_map 未说明七项 14000 且不同于 44/222")
  assert(not map_text:find("5 小时", 1, true) and not map_text:find("主发展星球", 1, true),
    "draw_map 不应宣传已取消的 5h 主星选择")
  Panels.close(player)

  send_gui_click(player, button)
  assert(Panels.get_open_panel(player) == "diggy_status", "未打开 Diggy 专属面板")
  local frame = assert(Panel.get(player))
  assert(frame.sf_panel_header.children[1].caption == UI.title, "面板标题错误")
  local parts = Panel.parts(frame)
  assert(parts.content.sf_diggy_pack_1_row.sf_diggy_pack_1.caption == "2000 / 2000", "红瓶进度错误")
  assert(parts.content.sf_diggy_pack_2_row.sf_diggy_pack_2.caption == "1500 / 2000", "绿瓶进度错误")
  assert(parts.content.sf_diggy_pack_3_row.sf_diggy_pack_3.caption == "0 / 2000", "蓝瓶进度错误")
  assert(parts.content.sf_diggy_total_row.sf_diggy_total.caption == "3500 / 14000", "面板合计错误")
  assert(parts.content.sf_diggy_status_row.sf_diggy_status.caption == "未通关", "面板通关状态错误")
  assert(parts.content.sf_diggy_anomaly_row.sf_diggy_anomaly.caption == "1", "面板异常计数错误")
  assert(parts.content.sf_diggy_sampling_row.sf_diggy_sampling.caption:find("tick", 1, true), "面板采样状态错误")
  assert(frame.sf_panel_header.sf_panel_close == nil, "面板不应添加右上角关闭按钮")
  assert(#parts.action.children == 0 and parts.action.visible == false, "空白 action 区未隐藏")
  local before_refresh = serpent.line(state.victory)
  Panels.refresh(player, true)
  assert(serpent.line(state.victory) == before_refresh, "面板刷新不应采样或结算")
  Panels.close(player)

  -- 七项全部达标：临时让本局满足 10h 入榜门槛，断言 Milestones.achieve 仅调用一次且产生记录。
  local old_start = storage.run.start_tick
  storage.run.start_tick = game.tick - Config.leaderboard.min_ticks.victory - 10
  local records_before = #LB.get_records("diggy", "victory")
  local original_achieve = Milestones.achieve
  local achieve_calls = 0
  Milestones.achieve = function(...)
    achieve_calls = achieve_calls + 1
    return original_achieve(...)
  end
  local saved_reset = storage.reset
  storage.reset = { state = "running", phase = "wipe", preset_id = "diggy" }
  Victory.apply_snapshot(state, full, game.tick)
  assert(achieve_calls == 0 and not state.victory.achieved
    and #LB.get_records("diggy", "victory") == records_before, "Stats 静音/重置中错误触发通关")
  storage.reset = saved_reset
  local full_eval = Victory.apply_snapshot(state, full, game.tick)
  assert(full_eval.ready and achieve_calls == 1, "七项达标未恰好调用一次 Milestones.achieve")
  assert(state.victory.achieved and storage.milestones.victory == true, "通关状态未写入本局/里程碑")
  local records = LB.get_records("diggy", "victory")
  assert(#records == records_before + 1, "达标未产生通关榜单记录")
  local latest = records[#records]
  assert(latest.run_id == storage.run.id and latest.ticks >= Config.leaderboard.min_ticks.victory,
    "通关记录周目/用时错误")
  Victory.apply_snapshot(state, full, game.tick + 1)
  assert(achieve_calls == 1 and #LB.get_records("diggy", "victory") == #records,
    "重复检测重复调用 achieve 或写入榜单")
  Milestones.achieve = original_achieve
  storage.run.start_tick = old_start

  Topbar.update_displays(player)
  assert(button.caption == "14000/14000" and button.tooltip:find("已通关", 1, true), "通关后顶栏未更新")
  send_gui_click(player, button)
  assert(Panels.get_open_panel(player) == "diggy_status", "通关后无法重开 Diggy 面板")
  Panels.refresh(player, true)
  local full_parts = Panel.parts(Panel.get(player))
  assert(full_parts.content.sf_diggy_total_row.sf_diggy_total.caption == "14000 / 14000"
    and full_parts.content.sf_diggy_status_row.sf_diggy_status.caption == "已通关", "通关后面板进度错误")
  Panels.close(player)

  -- 真实实验室：在临时表面消耗红瓶并确认 output_count 与跨表面收集器能读到真实消耗。
  local force = player.force
  local probe_surface = game.create_surface("diggy_victory_probe", { seed = 101 })
  probe_surface.request_to_generate_chunks({ 0, 0 }, 1)
  probe_surface.force_generate_chunk_requests()
  assert(probe_surface.create_entity { name = "electric-energy-interface", position = { 0, 0 }, force = force },
    "实验室供电源创建失败")
  assert(probe_surface.create_entity { name = "substation", position = { 4, 0 }, force = force },
    "实验室变电站创建失败")
  local lab = assert(probe_surface.create_entity { name = "lab", position = { 7, 0 }, force = force },
    "真实实验室创建失败")
  local inventory = lab.get_inventory(defines.inventory.lab_input)
  assert(inventory.insert { name = "automation-science-pack", count = 20 } == 20, "实验室红瓶插入失败")
  force.get_item_production_statistics(probe_surface).clear()
  force.cancel_current_research()
  force.technologies["automation-science-pack"].researched = true
  local automation = force.technologies["automation"]
  automation.enabled = true
  automation.researched = false
  assert(force.add_research("automation"), "无法启动真实自动化科技研究")
  victory_probe = {
    surface = probe_surface, lab = lab, inventory = inventory,
    stats = force.get_item_production_statistics(probe_surface), checked = false,
  }
  State.assert_valid(state)
  logf("七项缺一不可、快照异常、UI 按钮/面板/draw_map、七项满额仅一次记榜并通过 10h 榜单记录通过")
end

local function check_victory_probe()
  if not victory_probe or victory_probe.checked then return true end
  local count = victory_probe.stats.get_output_count("automation-science-pack")
  if count <= 0 then return false end
  assert(count >= 1 and victory_probe.inventory.get_item_count("automation-science-pack") < 20,
    "真实实验室未实际消耗红瓶")
  local values = Victory.collect_values()
  assert((values["automation-science-pack"] or 0) >= count and count >= 1,
    "Victory.collect_values 未汇总真实表面 output_count")
  local eval = Victory.sample()
  local state = assert(State.active(false))
  assert(eval and state.victory.last["automation-science-pack"] >= count and state.victory.last_tick == game.tick,
    "生产 Victory.sample 未写回真实引擎消耗快照")
  victory_probe.checked = true
  logf("真实实验室消耗红瓶 output=" .. count .. "，Victory.sample/collect_values 跨表面写回通过")
  pcall(function() victory_probe.surface.force_generate_chunk_requests() end)
  game.delete_surface(victory_probe.surface)
  pcall(function() game.forces.player.cancel_current_research() end)
  return true
end

local function run_diggy_checks(player)
  Vectors.emit()
  assert(not assert(State.active(false)).prune_pending,
    "重建后市场清障失效覆盖清理未在首个 idle tick 执行")
  check_caves_and_markets()
  check_idempotent_load_and_resources()
  check_stress_math()
  check_first_open_and_frontier()
  check_event_paths(player)
  check_script_destroy_and_restore()
  check_charted_chunks(player)
  check_infinite_resources()
  e_probe = check_caverns_and_threats(player)
  check_vulcanus_features(player)
  check_victory_and_ui(player)
  stress_probe = check_stress_actual(player)
  logf("storage 可序列化检查通过（M3 房间/刷怪/噪音与应力异步用例随后复核）")
end

local function check_spawn_landing(player)
  local pos = assert(player.character and player.character.position)
  local map = Maps.by_id.diggy
  assert(map.spawn.allowed(pos.x, pos.y), "重置后玩家落点不满足 spawn.allowed")
  local tile = game.surfaces.nauvis.get_tile(math.floor(pos.x), math.floor(pos.y))
  assert(tile.name ~= "water", "重置后玩家落在水池")
  assert((pos.x - 0.5) ^ 2 + (pos.y - 4.5) ^ 2 > 4, "重置后玩家落在市场")
  for _, patch in ipairs(Rules.SPAWN_PATCHES.nauvis) do
    assert((pos.x - patch.x) ^ 2 + (pos.y - patch.y) ^ 2 > patch.radius ^ 2, "重置后玩家落在矿脉")
  end
end

local function check_new_run()
  local state = assert(State.active(false))
  assert(storage.run.id == run_before + 1 and state.run_id == storage.run.id, "同图重开 run_id 未恰增 1")
  assert(#state.jobs.digs == 0 and #state.jobs.collapses == 0 and #state.jobs.restores == 0
    and #state.jobs.room_collapses == 0 and #state.jobs.rumbles == 0 and #state.jobs.lava == 0,
    "同图重开残留旧挖掘/塌方/恢复/房间/刷怪/熔岩任务")
  assert(next(state.lava.pools) == nil and next(state.demolishers.entries) == nil,
    "同图重开残留旧熔岩池或撼地虫")
  for _, job in ipairs(state.jobs.stress_cells) do
    assert(job.run_id == state.run_id, "同图重开残留旧周目应力任务")
  end
  assert(state.jobs.respawns == nil and state.jobs.respawns_index == nil, "无限矿旧延迟队列残留")
  assert(not state.victory.achieved and not state.victory.ready and state.victory.anomalies == 0,
    "同图重开未清理 Diggy 通关快照状态")
  for _, entry in ipairs(Rules.VICTORY.ITEMS) do
    assert(state.victory.last[entry.pack] == 0, "同图重开未清零科技包快照：" .. entry.pack)
  end
  assert(#LB.get_records("diggy", "victory") >= 1, "同图重开误删历史通关榜单")
  assert(state.surfaces.nauvis.stats.first_opens == 0 and not State.is_opened(state.surfaces.nauvis, probed_x, probed_y),
    "同图重开残留 opened/统计")
  assert(state.prune_pending, "同图重开未标记首个 idle tick 清理")
  check_caves_and_markets()
  Frontier.prune_invalid_covers(state) -- 正常运行时由首个 idle tick 执行一次清理。
  state.prune_pending = false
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
        move_in_seen = false
        assert(Reset.begin("diggy"))
        stage = 1
      end
    elseif stage == 1 then
      local diggy = storage.run and storage.run.diggy
      if Reset.get_state() == "idle" and storage.run.id > run_before
        and not (diggy and diggy.prune_pending) then
        assert(move_in_seen, "首次重建 move_in 期间未观测到 spawn.allowed 回调")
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
      if stress_probe and stress_probe.enemy and stress_probe.enemy.valid then
        assert(stress_probe.enemy.teleport(stress_probe.enemy_pos), "无法把测试大型 SA 敌人固定在原格")
      end
      check_victory_probe()
      if stress_probe.reactor.valid and Stress.get_collapse_job(
          assert(State.active(false)), "nauvis", stress_probe.tx, stress_probe.ty) then
        stress_probe.reactor.temperature = 1000
      end
      local state = assert(State.active(false))
      local e_done = e_probe and game.tick >= e_probe.room_due
        and Caverns.get_room_collapse_job(state, e_probe.room.id) == nil
        and game.tick >= e_probe.rumble_due
        and state.jobs.rumbles_index[e_probe.rumble_key] == nil
      local done = e_done and game.tick >= stress_probe.deadline
        and Stress.get_collapse_job(state, "nauvis", stress_probe.sx, stress_probe.sy) == nil
        and Stress.get_collapse_job(state, "nauvis", stress_probe.tx, stress_probe.ty) == nil
        and drill_probe.ore.valid and drill_probe.ore.amount < Rules.INFINITE_AMOUNT
      if done then
        check_stress_results(stress_probe)
        check_caverns_threats_results(e_probe)
        local drill, ore = drill_probe.drill, drill_probe.ore
        assert(drill_probe.refilled and drill.valid and ore.valid, "无限矿/采矿机未继续存在")
        assert(drill.status == 1 and drill.mining_target == ore, "回填后在位采矿机未继续工作或丢失 target")
        assert(ore.amount < Rules.INFINITE_AMOUNT and ore.amount > 0, "回填后采矿机未实际消耗矿量")
        assert(victory_probe and victory_probe.checked, "真实实验室消耗测试未完成")
        assert_serializable(storage.run.diggy, "storage.run.diggy")
        logf("回填后采矿机继续工作：status=" .. drill.status .. " target=" .. drill.mining_target.name
          .. " amount=" .. ore.amount)
        run_before = storage.run.id
        stage_tick = game.tick
        move_in_seen = false
        assert(Reset.begin("diggy"))
        stage = 2
      else
        wait_or_fail()
      end
    elseif stage == 2 then
      if Reset.get_state() == "idle" and storage.run.id > run_before then
        assert(move_in_seen, "同图重置 move_in 期间未观测到 spawn.allowed 回调")
        check_spawn_landing(game.players[1])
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
