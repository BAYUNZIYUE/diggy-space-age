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
local SupportRange = require("maps.diggy.support_range")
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
local Market = require("market")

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
  local spawn_pos = game.forces.player.get_spawn_position(game.surfaces.nauvis)
  assert(not map.spawn.allowed(0.5, 0.5), "中央支柱未把原出生格排除")
  assert(map.spawn.allowed(spawn_pos.x, spawn_pos.y), "重置 move_in 出生点未避开中央支柱")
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
  local spawn_pos = game.forces.player.get_spawn_position(game.surfaces.nauvis)
  assert(not Maps.by_id.diggy.spawn.allowed(0.5, 0.5), "中央支柱未把原出生格排除")
  assert(Maps.by_id.diggy.spawn.allowed(spawn_pos.x, spawn_pos.y), "move_in 出生点未避开中央支柱")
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

local function wall_at(surface, x, y)
  return surface.find_entities_filtered {
    name = "stone-wall", position = { x = x, y = y }, radius = 0.2, limit = 1,
  }[1]
end

local function market_wall_rows(entity)
  local rows = {}
  for _, row in ipairs(entity and entity.get_market_items() or {}) do
    if row.offer and row.offer.item == Rules.SPAWN_MARKET_WALL.item then
      rows[#rows + 1] = row
    end
  end
  return rows
end

local function assert_spawn_market_wall(entity, label)
  local spec = Rules.SPAWN_MARKET_WALL
  local rows = market_wall_rows(entity)
  assert(#rows == 1, label .. " 出生市场石墙项数量错误：" .. #rows)
  local row = rows[1]
  assert(row.offer.type == "give-item" and row.offer.count == spec.count, label .. " 石墙给货数量错误")
  assert((row.offer.quality or "normal") == spec.quality, label .. " 石墙品质错误")
  local paid = 0
  for _, price in ipairs(row.price or {}) do
    assert(price.name == "coin", label .. " 石墙报价货币错误")
    paid = paid + price.count
  end
  assert(paid == spec.price, label .. " 石墙价格错误：" .. paid)
  local state = storage.markets and storage.markets[entity.surface.name]
  local found = false
  for _, offer in ipairs(state and state.offers or {}) do
    if offer.diggy_spawn_wall and offer.name == spec.item then
      found = true
      assert(offer.lot_count == spec.count and offer.lot_price == spec.price, label .. " 石墙货架状态参数错误")
    end
  end
  assert(found, label .. " 货架状态缺少常驻石墙")
  return row, state
end

local function check_spawn_market_wall(player)
  local force = game.forces.player
  local nauvis = game.surfaces.nauvis
  local spec = Rules.SPAWN_MARKET_WALL
  assert(spec.enabled == true and spec.item == "stone-wall" and spec.count == 1 and spec.price == 11,
    "出生市场石墙规则默认参数错误")
  local tech = force.technologies["stone-wall"]
  assert(not (tech and tech.researched), "石墙科技不应在研究前已解锁")
  local market = assert(storage.markets and storage.markets.nauvis and storage.markets.nauvis.entity,
    "Nauvis 出生市场状态缺失")
  assert(market.valid, "Nauvis 出生市场实体无效")
  assert_spawn_market_wall(market, "开局")

  -- 非出生市场：其它星球市场不得出现石墙。
  for _, name in ipairs({ "vulcanus", "gleba", "fulgora", "aquilo" }) do
    local entry = storage.markets and storage.markets[name]
    local other = entry and entry.entity
    if not other or not other.valid then
      other = assert(Market.ensure_surface(game.surfaces[name], true), name .. " 市场缺失")
    end
    assert(#market_wall_rows(other) == 0, name .. " 非出生市场不应出现石墙项")
  end

  -- 周期刷新与手动刷新。
  Market.refresh_all()
  market = assert(storage.markets.nauvis.entity, "周期刷新后出生市场缺失")
  assert_spawn_market_wall(market, "周期刷新")
  local count = storage.run.refreshes and storage.run.refreshes.nauvis and storage.run.refreshes.nauvis.count or 0
  assert(Market.configure(market, nauvis, nil, count + 1), "手动刷新 configure 未返回 true")
  assert_spawn_market_wall(market, "手动刷新")

  -- 切到其它星球再切回（走 ensure_surface / configure 路径）。
  assert(Market.ensure_surface(game.surfaces.vulcanus, true), "切到 Vulcanus 失败")
  local vmarket = assert(storage.markets.vulcanus.entity, "Vulcanus 市场缺失")
  assert(#market_wall_rows(vmarket) == 0, "切到 Vulcanus 后出现石墙项")
  assert(Market.ensure_surface(nauvis, true), "切回 Nauvis 失败")
  market = assert(storage.markets.nauvis.entity, "切回后出生市场缺失")
  assert_spawn_market_wall(market, "切回出生星球")

  -- 市场被摧毁后重建（等价 reset_delay_ticks 到期后重新 ensure_surface）。
  local old_market = market
  old_market.destroy()
  local safe_spawn = game.forces.player.get_spawn_position(nauvis)
  game.forces.player.set_spawn_position({ x = 0.5, y = 0.5 }, nauvis)
  local rebuilt = assert(Market.ensure_surface(nauvis, true), "市场重建失败")
  game.forces.player.set_spawn_position(safe_spawn, nauvis)
  assert(rebuilt.valid and math.abs(rebuilt.position.x - 0.5) < 0.01 and math.abs(rebuilt.position.y - 4.5) < 0.01,
    "重建出生市场位置错误")
  assert_spawn_market_wall(rebuilt, "市场重建")
  market = rebuilt

  -- 模拟玩家购买一单：验证货架索引指向常驻石墙、报价与消费记账。
  local row = assert_spawn_market_wall(market, "购买前")
  local board_index
  for i, item in ipairs(market.get_market_items() or {}) do
    if item.offer and item.offer.item == spec.item then board_index = i break end
  end
  local state = assert(storage.markets.nauvis)
  assert(board_index and board_index > state.action_count, "石墙货架索引不在操作项之后")
  local offer_index = board_index - state.action_count
  local offer = state.offers[offer_index]
  assert(offer and offer.diggy_spawn_wall, "石墙货架索引未对齐 state.offers")
  local spent_before = (storage.run.spent and storage.run.spent[player.index] and storage.run.spent[player.index].market) or 0
  assert(player.insert { name = "coin", count = spec.price } == spec.price, "购买测试金币注入失败")
  assert(player.remove_item { name = "coin", count = spec.price } == spec.price, "购买测试模拟扣款失败")
  local purchase = defines.events.on_market_item_purchased
  script.get_event_handler(purchase) {
    name = purchase, tick = game.tick, market = market, player_index = player.index,
    offer_index = board_index, count = 1,
  }
  local spent_after = (storage.run.spent and storage.run.spent[player.index] and storage.run.spent[player.index].market) or 0
  assert(spent_after == spent_before + spec.price, "石墙购买消费记账错误")
  assert(row.offer.item == spec.item, "石墙货架给货物品错误")

  -- 研究石墙科技后：disabled 排除随机轮换，12 次不同种子手动刷新仍恰好 1 行常驻项、无空耗位。
  local wall_tech = assert(force.technologies["stone-wall"], "缺少石墙科技原型")
  local saved_researched = wall_tech.researched
  local recipe = force.recipes["stone-wall"]
  local saved_recipe_enabled = recipe and recipe.enabled
  wall_tech.researched = true
  if recipe and not recipe.enabled then pcall(function() recipe.enabled = true end) end
  for i = 1, 12 do
    assert(Market.configure(market, nauvis, nil, 100 + i), "石墙科技手动刷新失败 #" .. i)
    local rows = market_wall_rows(market)
    assert(#rows == 1, "石墙科技刷新后石墙行数错误 #" .. i .. "：" .. #rows)
    local wall_row = rows[1]
    assert(wall_row.offer.count == spec.count and (wall_row.offer.quality or "normal") == spec.quality,
      "石墙科技刷新后给货参数错误 #" .. i)
    local paid = 0
    for _, price in ipairs(wall_row.price or {}) do paid = paid + price.count end
    assert(paid == spec.price, "石墙科技刷新后价格错误 #" .. i .. "：" .. paid)
    local st = assert(storage.markets.nauvis)
    local wall_offers = 0
    for _, o in ipairs(st.offers or {}) do
      if o.name == spec.item then
        wall_offers = wall_offers + 1
        assert(o.diggy_spawn_wall, "出现非恒常石墙轮换项 #" .. i)
      end
    end
    assert(wall_offers == 1, "state.offers 石墙项数量错误 #" .. i .. "：" .. wall_offers)
    assert(#(market.get_market_items() or {}) == st.action_count + #st.offers,
      "货架行数与 offers 不一致（可能空耗轮换位）#" .. i)
    assert(Market.item_unlocked(nauvis, "stone-wall") == false, "disabled 未排除 stone-wall 随机轮换")
  end
  wall_tech.researched = saved_researched
  if recipe and saved_recipe_enabled ~= nil then recipe.enabled = saved_recipe_enabled end
  Market.invalidate()
  assert(Market.configure(market, nauvis, nil, 113), "恢复石墙科技后刷新失败")
  assert_spawn_market_wall(market, "恢复石墙科技后")

  -- 旧存档路径：货架与 state.offers 都缺少常驻项时，sync_actions 一次补回。
  local old_state = assert(storage.markets.nauvis)
  local pin_index
  for i, o in ipairs(old_state.offers or {}) do
    if o.diggy_spawn_wall then pin_index = i break end
  end
  assert(pin_index, "旧存档路径前缺少常驻项")
  local old_board = market.get_market_items() or {}
  local actions = old_state.action_count or 0
  assert(#old_board == actions + #old_state.offers, "旧存档路径货架对齐失败")
  local kept_rows = {}
  for i = 1, actions do kept_rows[#kept_rows + 1] = old_board[i] end
  for i, o in ipairs(old_state.offers) do
    if i ~= pin_index then kept_rows[#kept_rows + 1] = old_board[actions + i] end
  end
  table.remove(old_state.offers, pin_index)
  old_state.count = #old_state.offers
  market.clear_market_items()
  for _, board_row in ipairs(kept_rows) do market.add_market_item(board_row) end
  assert(#market_wall_rows(market) == 0, "旧存档模拟后仍有石墙行")
  assert(#(market.get_market_items()) == actions + #old_state.offers, "旧存档模拟货架未对齐")
  Market.sync_actions()
  assert_spawn_market_wall(market, "旧存档 sync_actions 补回")

  logf(string.format("出生市场常驻石墙：开局/周期刷新/手动刷新/切星切回/市场重建/石墙科技12次刷新/旧存档补回均通过；每单 %d 个 %d 金，无需科技；购买记账通过",
    spec.count, spec.price))
end

local function check_registry()
  assert(#Config.presets == 3 and Maps.ids[1] == "expanse" and Maps.ids[2] == "danger_ore" and Maps.ids[3] == "diggy",
    "Diggy 注册顺序错误")
  local map = assert(Maps.by_id.diggy)
  assert(map.order == 3 and map.map_gen_preset == "default" and map.surface_name == "nauvis", "Diggy 入口字段错误")
  assert(map.reset_command == "diggy-reset" and map.spawn.radius == 12, "Diggy 重置/出生配置错误")
  assert(map.market.spawn_offset.x == 0 and map.market.spawn_offset.y == 4 and map.market.fixed_center, "Diggy 市场前置配置错误")
  assert(map.market.repairable and map.market.reset_delay_ticks == 300, "Diggy 市场重置规则错误")
  assert(map.market.disabled and map.market.disabled["stone-wall"] == true,
    "Diggy 市场未把 stone-wall 排除出随机轮换")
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

  -- 新支撑表：石墙与四类电线杆/门按品质 0..4（Factorio 实际 level 0/1/2/3/5）取值。
  local stone_cases = { [0] = 7, [1] = 8, [2] = 9, [3] = 11, [4] = 13, [5] = 13 }
  for level, expected in pairs(stone_cases) do
    assert(Stress.quality_radius(level) == expected, "石墙品质范围错误 level=" .. level)
    assert(Stress.quality_radius(level, "stone-wall") == expected, "石墙品质范围错误 level=" .. level)
  end
  local support_table = {
    { name = "stone-wall", radii = { 7, 8, 9, 11, 13 }, strengths = { 80, 95, 110, 140, 180 } },
    { name = "small-electric-pole", radii = { 4, 5, 6, 7, 8 }, strengths = { 80, 85, 90, 100, 110 } },
    { name = "medium-electric-pole", radii = { 5, 6, 7, 8, 9 }, strengths = { 80, 90, 100, 115, 130 } },
    { name = "big-electric-pole", radii = { 6, 7, 8, 10, 11 }, strengths = { 80, 100, 120, 150, 180 } },
    { name = "substation", radii = { 5, 6, 7, 8, 10 }, strengths = { 80, 90, 100, 115, 140 } },
    { name = "gate", radii = { 4, 5, 6, 7, 8 }, strengths = { 80, 85, 90, 95, 100 } },
  }
  for _, row in ipairs(support_table) do
    local spec = assert(C.SUPPORT[row.name], "缺少支撑表：" .. row.name)
    for i = 1, 5 do
      assert(spec.radii[i] == row.radii[i] and spec.strengths[i] == row.strengths[i],
        "支撑表错误：" .. row.name .. " #" .. i)
    end
  end
  assert(C.SUPPORT.market.radii[1] == 5 and C.SUPPORT.market.strengths[1] == 150, "市场支撑应为 S150/R5")
  assert(C.SUPPORT["nuclear-reactor"].radii[1] == 5 and C.SUPPORT["nuclear-reactor"].strengths[1] == 100,
    "核反应堆支撑应为 S100/R5")
  assert(C.NATURAL["big-rock"] == 40 and C.NATURAL["big-sand-rock"] == 40 and C.NATURAL["big-volcanic-rock"] == 40
    and C.NATURAL["big-fulgora-rock"] == 40 and C.NATURAL.fulgurite == 40 and C.NATURAL["fulgurite-small"] == 40
    and C.NATURAL["lithium-iceberg-big"] == 40 and C.NATURAL["iron-stromatolite"] == 40
    and C.NATURAL["copper-stromatolite"] == 40 and C.NATURAL["vulcanus-chimney"] == 40
    and C.NATURAL["fulgoran-ruin-vault"] == 40 and C.NATURAL["fulgora-sunk-ruin-big"] == 40,
    "big 类自然岩石支撑强度错误")
  assert(C.NATURAL["huge-rock"] == 60 and C.NATURAL["huge-volcanic-rock"] == 60 and C.NATURAL["lithium-iceberg-huge"] == 60,
    "huge 类自然岩石支撑强度错误")
  assert(C.NATURAL_RADIUS == 4 and C.TREE_STRENGTH == 20 and C.TREE_CAP_PER_TILE == 60 and C.TREE_RADIUS == 4,
    "自然岩石/树支撑常量错误")
  assert(C.EXEMPT_SURFACES.gleba == true and not C.EXEMPT_SURFACES.nauvis and not C.EXEMPT_SURFACES.vulcanus
    and not C.EXEMPT_SURFACES.fulgora and not C.EXEMPT_SURFACES.aquilo, "句芒免应力开关错误")
  assert(C.FLOORS["stone-brick"] == 60 and C.FLOORS["stone-path"] == 60 and C.FLOORS.concrete == 80
    and C.FLOORS["refined-concrete"] == 120, "地坪支撑常量错误")

  local function fake_entity(name, level)
    return { valid = true, name = name, quality = { level = level or 0 } }
  end
  local levels = { 0, 1, 2, 3, 5 }
  for _, row in ipairs(support_table) do
    for i, level in ipairs(levels) do
      local spec = assert(Stress.support_for(fake_entity(row.name, level)), "support_for 缺少：" .. row.name)
      assert(spec.radius == row.radii[i] and spec.strength_centi == row.strengths[i],
        "support_for 品质支撑错误：" .. row.name .. " level=" .. level)
    end
  end
  local market_spec = assert(Stress.support_for(fake_entity("market", 5)))
  assert(market_spec.radius == 5 and market_spec.strength_centi == 150, "市场 support_for 错误")
  local reactor_spec = assert(Stress.support_for(fake_entity("nuclear-reactor", 5)))
  assert(reactor_spec.radius == 5 and reactor_spec.strength_centi == 100, "核反应堆 support_for 错误")
  local big_spec = assert(Stress.support_for(fake_entity("big-rock")))
  assert(big_spec.radius == 4 and big_spec.strength_centi == 40, "big 岩石 support_for 错误")
  local huge_spec = assert(Stress.support_for(fake_entity("huge-rock")))
  assert(huge_spec.radius == 4 and huge_spec.strength_centi == 60, "huge 岩石 support_for 错误")
  assert(Stress.support_for(fake_entity("vulcanus-chimney-faded")).strength_centi == 40
    and Stress.support_for(fake_entity("fulgora-sunk-ruin-anything")).strength_centi == 40,
    "自然岩石通配前缀支撑错误")
  local tree_spec = assert(Stress.support_for(fake_entity("yumako-tree")))
  assert(tree_spec.strength_centi == 20 and tree_spec.radius == 4 and tree_spec.tree, "树 support_for 错误")
  assert(Stress.support_for(fake_entity("iron-ore")) == nil, "非支撑实体不应返回 support_for")

  local boundary = C.COLLAPSE_CENTI * C.MICRO
  local near = C.NEAR_CENTI * C.MICRO
  assert(Stress.level(near) == 0 and Stress.level(near + 1) == 1, "S>3.30 严格阈值错误")
  assert(Stress.level(boundary) == 1 and Stress.level(boundary + 1) == 2, "S>3.57 严格阈值错误")
  assert(Stress.score(1000000, 0, 0) == 400000000, "满载/空支撑应力不等于 4.0")
  assert(Stress.score(1000000, 0, 60) == 340000000, "地坪百分数扣减错误")
  assert(Stress.score(0, 0, 60) == 0 and Stress.score(1000000, 500 * C.MICRO, 60) == 0, "应力下限应钳制为 0")
  assert(Stress.score(1000000, 80 * C.MICRO, 0) == 320000000, "硬圆支撑全额扣减错误")

  -- 精确整数硬圆判定：1×1 中心 (sx+0.5,sy+0.5) 与 2×2 中心 (sx+1,sy+1) 通用。
  assert(Stress.support_hits_cell({ x = 7, y = 0, radius = 7, strength_centi = 4 }, 0, 0),
    "1×1 实体 R7 边界内应命中")
  assert(not Stress.support_hits_cell({ x = 8, y = 0, radius = 7, strength_centi = 4 }, 0, 0),
    "1×1 实体 R7 边界外应未命中")
  assert(Stress.support_hits_cell({ px = 7.75, py = 0.75, radius = 7, strength_centi = 4 }, 0, 0),
    "dx2=14,dy2=0 应恰在 R7 圆上命中")
  assert(not Stress.support_hits_cell({ px = 7.75, py = 1.25, radius = 7, strength_centi = 4 }, 0, 0),
    "dx2=14,dy2=1 应越出 R7 圆")
  assert(Stress.support_hits_cell({ px = 3.75, py = 4.75, radius = 5, strength_centi = 3 }, 0, 0),
    "6-8-10 应恰在 R5 圆上命中")
  assert(not Stress.support_hits_cell({ px = 3.75, py = 5.25, radius = 5, strength_centi = 3 }, 0, 0),
    "6-9-10 应越出 R5 圆")
  assert(Stress.support_hits_cell({ px = 1, py = 1, radius = 5, strength_centi = 3 }, 0, 0),
    "2×2 变电站中心 (sx+1,sy+1) 应命中同格单元")

  -- 多个支撑直接相加；未命中的支撑不贡献。
  local stack_score, stack_terms = Stress.compute_geometry({
    open = {},
    supports = {
      { x = 0, y = 0, strength_centi = 80, radius = 7 },
      { x = 1, y = 1, strength_centi = 80, radius = 5 },
      { x = 5, y = 5, strength_centi = 40, radius = 4 },
    },
  }, 0, 0)
  assert(stack_score == 0 and stack_terms.support_centi == 160
    and stack_terms.support_micro == 160 * C.MICRO, "支撑硬圆叠加/未命中处理错误")

  -- 非对称开放区、支撑与地坪一起做四向旋转与镜像，分数与分项必须完全一致。
  local base = {
    open = {},
    supports = {
      { x = -3, y = -1, strength_centi = 80, radius = 7 },
      { x = 2, y = 3, strength_centi = 80, radius = 5 },
      { x = -1, y = 4, strength_centi = 20, radius = 4 },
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
  logf("应力纯函数：57 点/W4=140、量化核对称、硬圆边界/叠加、新支撑表与品质 7/8/9/11/13、3.30/3.57 严格边界与布局对称通过；"
    .. "样本 baseline score=" .. base_score .. " open=" .. base_terms.open_micro
    .. " support=" .. base_terms.support_micro .. " floor=" .. base_terms.floor_centi)
end

local function set_floor_tile(state, surface, x, y)
  Generator.ensure_generated_at(surface, x, y)
  surface.set_tiles({ { name = Generator.floor_tile(state, surface.name, x, y), position = { x = x, y = y } } }, true, false)
end

local function open_square_zone(state, surface, cx, cy, half, mark_opened)
  local ss = state.surfaces[surface.name]
  local tiles = {}
  for y = cy - half, cy + half do
    for x = cx - half, cx + half do
      Generator.ensure_generated_at(surface, x, y)
      tiles[#tiles + 1] = { name = Generator.floor_tile(state, surface.name, x, y), position = { x = x, y = y } }
      if mark_opened then State.mark_opened(ss, x, y) end
    end
  end
  surface.set_tiles(tiles, true, false)
end

local function build_walled_room(state, surface, cx, cy, n)
  local a = math.floor(n / 2)
  local ss = state.surfaces[surface.name]
  local tiles = {}
  for y = cy - a - 1, cy + a + 1 do
    for x = cx - a - 1, cx + a + 1 do
      Generator.ensure_generated_at(surface, x, y)
      local inside = x >= cx - a and x <= cx + a and y >= cy - a and y <= cy + a
      local ring = math.max(math.abs(x - cx), math.abs(y - cy)) == a + 1
      if inside or ring then
        tiles[#tiles + 1] = { name = Generator.floor_tile(state, surface.name, x, y), position = { x = x, y = y } }
      end
      if inside then State.mark_opened(ss, x, y) end
    end
  end
  surface.set_tiles(tiles, true, false)
  for y = cy - a - 1, cy + a + 1 do
    for x = cx - a - 1, cx + a + 1 do
      if math.max(math.abs(x - cx), math.abs(y - cy)) == a + 1 then
        assert(surface.create_entity {
          name = "stone-wall", position = { x = x + 0.5, y = y + 0.5 }, force = "neutral",
        }, "标定石墙创建失败")
      end
    end
  end
end

local function check_support_calibration(state)
  local surface = game.surfaces.nauvis
  local C = Rules.STRESS
  local cases = {
    { n = 7, cx = 560, expected = 0, level = 0 },
    { n = 9, cx = 590, expected = 0, level = 0 },
    { n = 11, cx = 620, expected = 0, level = 0 },
    { n = 13, cx = 650, expected = 0, level = 0 },
    { n = 15, cx = 680, expected = 399995200, level = 2 },
  }
  local parts = {}
  for _, case in ipairs(cases) do
    build_walled_room(state, surface, case.cx, 600, case.n)
    local score = Stress.compute_cell(surface, case.cx - 1, 599)
    assert(score == case.expected, string.format("%d×%d 房间中心应力 %d != %d", case.n, case.n, score, case.expected))
    assert(Stress.level(score) == case.level, string.format("%d×%d 房间应力等级错误", case.n, case.n))
    parts[#parts + 1] = string.format("%d×%d=%d(%.4f)", case.n, case.n, score, score / C.MICRO)
  end
  -- 无支撑 9×9 仍约 383 并塌方。
  open_square_zone(state, surface, 710, 600, 4, true)
  local bare_score = Stress.compute_cell(surface, 709, 599)
  assert(bare_score == 382852800 and Stress.level(bare_score) == 2,
    "无支撑 9×9 中心应力应约 383 且塌方：" .. bare_score)
  parts[#parts + 1] = string.format("无支撑9×9=%d(%.4f)", bare_score, bare_score / C.MICRO)

  -- 直走廊：2 格宽，双侧普通石墙；全走廊应力不得超过 3.20。
  local base_x, base_y = 760, 590
  local ss = state.surfaces.nauvis
  for y = base_y, base_y + 8 do
    for x = base_x, base_x + 1 do
      Generator.ensure_generated_at(surface, x, y)
      surface.set_tiles({ { name = Generator.floor_tile(state, surface.name, x, y), position = { x = x, y = y } } }, true, false)
      State.mark_opened(ss, x, y)
    end
    for _, x in ipairs({ base_x - 1, base_x + 2 }) do
      set_floor_tile(state, surface, x, y)
      assert(surface.create_entity { name = "stone-wall", position = { x = x + 0.5, y = y + 0.5 }, force = "neutral" },
        "直走廊支撑创建失败")
    end
  end
  local corridor_max = nil
  for cy = base_y, base_y + 8, 2 do
    local score = Stress.compute_cell(surface, base_x, cy)
    corridor_max = corridor_max and math.max(corridor_max, score) or score
  end
  assert(corridor_max <= 3.20 * 100000000, "直走廊仍有 >3.20 单元：" .. corridor_max)
  parts[#parts + 1] = string.format("直走廊max=%d(%.4f)", corridor_max, corridor_max / C.MICRO)
  logf("普通石墙房间标定：" .. table.concat(parts, " "))
end

local function check_support_types(player)
  local state = assert(State.active(false))
  local surface = game.surfaces.nauvis
  local C = Rules.STRESS

  open_square_zone(state, surface, 800, 800, 8, true)
  local wall = assert(surface.create_entity {
    name = "stone-wall", position = { x = 800.5, y = 800.5 }, force = player.force,
  }, "支撑测试石墙创建失败")
  local small = assert(surface.create_entity {
    name = "small-electric-pole", position = { x = 802.5, y = 800.5 }, force = player.force,
  }, "小型电线杆创建失败")
  local medium = assert(surface.create_entity {
    name = "medium-electric-pole", position = { x = 800.5, y = 802.5 }, force = player.force,
  }, "中型电线杆创建失败")
  local big = assert(surface.create_entity {
    name = "big-electric-pole", position = { x = 803.5, y = 801.5 }, force = player.force,
  }, "大型电线杆创建失败")
  local substation = assert(surface.create_entity {
    name = "substation", position = { x = 802, y = 802 }, force = player.force,
  }, "变电站创建失败")
  local gate = assert(surface.create_entity {
    name = "gate", position = { x = 798.5, y = 801.5 }, force = player.force,
  }, "门创建失败")

  local expectations = {
    { entity = wall, radius = 7, strength = 80 },
    { entity = small, radius = 4, strength = 80 },
    { entity = medium, radius = 5, strength = 80 },
    { entity = big, radius = 6, strength = 80 },
    { entity = substation, radius = 5, strength = 80 },
    { entity = gate, radius = 4, strength = 80 },
  }
  for _, row in ipairs(expectations) do
    local spec = assert(Stress.support_for(row.entity), "实际实体 support_for 为空：" .. row.entity.name)
    assert(spec.radius == row.radius and spec.strength_centi == row.strength,
      "实际实体支撑规格错误：" .. row.entity.name)
  end
  local score, terms = Stress.compute_cell(surface, 800, 800)
  assert(terms.support_centi == 480 and terms.support_micro == 480 * C.MICRO,
    "六类支撑叠加错误：" .. tostring(terms.support_centi))
  assert(score == math.max(0, 400 * terms.open_micro - 480 * C.MICRO), "叠加后应力公式错误")

  -- 传说石墙 R13 可支撑 12 格外单元；普通石墙 R7 不可。
  open_square_zone(state, surface, 820, 800, 5, true)
  set_floor_tile(state, surface, 833, 801)
  local normal_wall = assert(surface.create_entity {
    name = "stone-wall", position = { x = 833.5, y = 801.5 }, force = player.force,
  }, "远距普通石墙创建失败")
  local _, normal_terms = Stress.compute_cell(surface, 820, 800)
  assert(normal_terms.support_centi == 0, "普通石墙 R7 不应命中 12 格外单元")
  normal_wall.destroy()
  local legendary_wall = assert(surface.create_entity {
    name = "stone-wall", position = { x = 833.5, y = 801.5 }, force = player.force, quality = "legendary",
  }, "远距传说石墙创建失败")
  local legendary_spec = assert(Stress.support_for(legendary_wall), "传说石墙 support_for 为空")
  assert(legendary_spec.radius == 13 and legendary_spec.strength_centi == 180, "传说石墙应为 S180/R13")
  local _, legendary_terms = Stress.compute_cell(surface, 820, 800)
  assert(legendary_terms.support_centi == 180 and legendary_terms.support_micro == 180 * C.MICRO,
    "传说石墙 R13 未命中 12 格外单元")
  Stress.invalidate_entity(legendary_wall)
  assert(state.jobs.stress_cells_index["nauvis:" .. State.tile_key(820, 800)] ~= nil,
    "传说石墙几何变更未把 12 格外单元入队")
  local legendary_pole = assert(surface.create_entity {
    name = "small-electric-pole", position = { x = 818.5, y = 800.5 }, force = player.force, quality = "legendary",
  }, "传说小型电线杆创建失败")
  local pole_spec = assert(Stress.support_for(legendary_pole), "传说电线杆 support_for 为空")
  assert(pole_spec.radius == 8 and pole_spec.strength_centi == 110, "传说小型电线杆应为 S110/R8")
  legendary_pole.destroy()

  -- 树：每棵 S=1，同格上限 3，半径 4。
  open_square_zone(state, surface, 880, 800, 5, true)
  local tree_names = Rules.THEMES.gleba.trees
  local offsets = { { -0.25, -0.25 }, { 0.25, -0.25 }, { -0.25, 0.25 }, { 0.25, 0.25 } }
  for i = 1, 4 do
    assert(surface.create_entity {
      name = tree_names[(i - 1) % #tree_names + 1],
      position = { x = 881.5 + offsets[i][1], y = 801.5 + offsets[i][2] },
      force = "neutral", raise_built = false, create_build_effect_smoke = false, spawn_decorations = false,
    }, "同格树创建失败 #" .. i)
  end
  local _, tree_terms = Stress.compute_cell(surface, 880, 800)
  assert(tree_terms.support_centi == 60, "同格树支撑未封顶 60 centi：" .. tostring(tree_terms.support_centi))
  -- 蓝圈保证：普通石墙/核反应堆单独支撑即可把完全敞开单元压到 ≤3.20/3.00，不进入倒计时。
  open_square_zone(state, surface, 900, 800, 5, true)
  local guarantee_wall = assert(surface.create_entity {
    name = "stone-wall", position = { x = 900.5, y = 800.5 }, force = player.force,
  }, "普通石墙保证测试创建失败")
  local wall_score = Stress.compute_cell(surface, 900, 800)
  assert(wall_score == 319995200, "普通石墙单独支撑未压到 3.20：" .. wall_score)
  Stress.recompute(surface, 900, 800)
  assert(not Stress.get_collapse_job(state, "nauvis", 900, 800), "普通石墙单独支撑仍进入倒计时")
  guarantee_wall.destroy()
  local reactor = assert(surface.create_entity {
    name = "nuclear-reactor", position = { x = 901.5, y = 801.5 }, force = player.force,
  }, "核反应堆保证测试创建失败")
  local reactor_score = Stress.compute_cell(surface, 900, 800)
  assert(reactor_score == 299995200, "核反应堆单独支撑未压到 3.00：" .. reactor_score)
  Stress.recompute(surface, 900, 800)
  assert(not Stress.get_collapse_job(state, "nauvis", 900, 800), "核反应堆单独支撑仍进入倒计时")
  reactor.destroy()
  logf("支撑类型/品质/叠加：六类普通实体合计 480 centi、传说石墙 S180/R13 命中 12 格外、传说电线杆 S110/R8、同格 4 树封顶 60、普通墙/反应堆单独支撑 ≤3.20/3.00 通过")
end

local function check_gleba_rules(state, player)
  local C = Rules.STRESS
  local surface = game.surfaces.gleba
  local ss = state.surfaces.gleba
  assert(Stress.is_exempt("gleba") and not Stress.is_exempt("nauvis"), "句芒免应力开关未生效")

  -- 句芒 15×15 大空房：无应力、无警示、无倒计时、不塌方。
  open_square_zone(state, surface, 600, 600, 7, true)
  local score, terms = Stress.compute_cell(surface, 599, 599)
  assert(score == 0 and terms.exempt == true and terms.support_centi == 0,
    "句芒 15×15 空房仍计算应力：" .. tostring(score))
  Stress.recompute(surface, 599, 599)
  assert(not Stress.get_collapse_job(state, "gleba", 599, 599), "句芒不应建立塌方倒计时")
  assert(ss.stress.warnings[State.tile_key(599, 599)] == nil, "句芒不应显示应力/塌方提示")
  local before_jobs = #state.jobs.stress_cells
  Stress.invalidate(surface, 600, 600, C.MAX_SUPPORT_RADIUS)
  assert(#state.jobs.stress_cells == before_jobs, "句芒不应把应力单元入队")
  for _, job in ipairs(state.jobs.stress_cells) do
    assert(job.surface_name ~= "gleba", "句芒存在残留应力任务")
  end
  assert(Stress.sparse_collapse(surface, 600, 600, 5) == 0, "句芒不应执行稀疏塌方")
  assert(State.cover_count(ss, 600, 600) == 0, "句芒空房被塌方覆盖")

  -- 句芒前沿密度：每格树 1..2，层叠石 50% 概率。
  local sample_count, seam_tiles, tree1_tiles, tree2_tiles = 0, 0, 0, 0
  local tree_set = {}
  for _, name in ipairs(Rules.THEMES.gleba.trees) do tree_set[name] = true end
  for dy = 0, 7 do
    for dx = 0, 9 do
      local x, y = 1000 + dx, 1000 + dy
      assert(Frontier.make_wall(surface, x, y), "句芒密度采样墙创建失败：" .. x .. "," .. y)
      local tree_count, seam_count = 0, 0
      for _, cover in ipairs(ss.covers[State.tile_key(x, y)] or {}) do
        if tree_set[cover.name] then tree_count = tree_count + 1 end
        if cover.name == "iron-stromatolite" or cover.name == "copper-stromatolite" then seam_count = seam_count + 1 end
      end
      local expected_trees = 1 + math.floor(Hash.unit(state.seed, "gleba", x, y, "tree-count") * 2)
      local expected_seam = Hash.unit(state.seed, "gleba", x, y, "stromatolite-present") < 0.5 and 1 or 0
      assert(tree_count == expected_trees and tree_count >= 1 and tree_count <= 2,
        "句芒树数量不是 1..2：" .. tree_count)
      assert(seam_count == expected_seam and seam_count <= 1, "句芒层叠石概率流错误：" .. seam_count)
      sample_count = sample_count + 1
      seam_tiles = seam_tiles + seam_count
      if tree_count == 1 then tree1_tiles = tree1_tiles + 1 else tree2_tiles = tree2_tiles + 1 end
    end
  end
  assert(seam_tiles > 0 and seam_tiles < sample_count, "句芒层叠石样本未同时出现 0/1")
  assert(tree1_tiles > 0 and tree2_tiles > 0, "句芒树数量样本未同时出现 1/2")
  local seam_ratio = seam_tiles / sample_count
  assert(seam_ratio >= 0.3 and seam_ratio <= 0.7, string.format("句芒层叠石比例偏离 50%%：%.2f", seam_ratio))
  logf(string.format("句芒免应力 15×15 空房通过；前沿采样 %d 格：树 1=%d/2=%d，层叠石 %d 格(%.1f%%)",
    sample_count, tree1_tiles, tree2_tiles, seam_tiles, seam_ratio * 100))
end

local function check_support_range_display(player)
  local state = assert(State.active(false))
  local surface = game.surfaces.nauvis
  local C = Rules.STRESS
  open_square_zone(state, surface, 860, 800, 4, true)
  local wall = assert(surface.create_entity {
    name = "stone-wall", position = { x = 860.5, y = 800.5 }, force = player.force,
  }, "范围显示测试石墙创建失败")
  local chest = assert(surface.create_entity {
    name = "wooden-chest", position = { x = 861.5, y = 800.5 }, force = player.force,
  }, "范围显示测试箱子创建失败")

  local color = SupportRange.range_color()
  local src = prototypes.utility_constants.lightning_attractor_protection_range_color
  assert(src and math.abs(color.r - src.r) < 1e-6 and math.abs(color.g - src.g) < 1e-6
    and math.abs(color.b - src.b) < 1e-6 and math.abs(color.a - src.a) < 1e-6,
    "支撑范围颜色未取 lightning_attractor_protection_range_color")

  local select_event = defines.events.on_selected_entity_changed
  local cursor_event = defines.events.on_player_cursor_stack_changed
  local function fire_select()
    script.get_event_handler(select_event) {
      name = select_event, tick = game.tick, player_index = player.index, last_entity = nil,
    }
  end
  local function fire_cursor()
    script.get_event_handler(cursor_event) {
      name = cursor_event, tick = game.tick, player_index = player.index,
    }
  end

  player.selected = wall
  fire_select()
  local selected = assert(SupportRange.get_selected(player), "选中支撑实体未绘制范围圈")
  assert(selected.radius == 7 and selected.render and selected.render.valid, "选中石墙范围圈半径错误")
  player.selected = chest
  fire_select()
  assert(SupportRange.get_selected(player) == nil, "选中非支撑实体仍保留范围圈")
  local rock = assert(surface.create_entity {
    name = "big-rock", position = { x = 861.5, y = 801.5 }, force = "neutral",
  }, "自然岩石范围测试创建失败")
  player.selected = rock
  fire_select()
  assert(SupportRange.get_selected(player) == nil, "自然岩石不应显示蓝圈")
  player.selected = nil
  fire_select()

  local stack = player.cursor_stack
  stack.set_stack({ name = "stone-wall", count = 1 })
  fire_cursor()
  local preview = assert(SupportRange.get_preview(player), "手持石墙未绘制预览圈")
  assert(preview.radius == 7 and preview.render and preview.render.valid, "手持普通石墙预览半径错误")
  stack.set_stack({ name = "stone-wall", count = 1, quality = "legendary" })
  fire_cursor()
  preview = assert(SupportRange.get_preview(player), "手持传说石墙预览圈丢失")
  assert(preview.radius == 13, "手持传说石墙预览半径应为 13")
  local item_radii = {
    { "stone-wall", 7 }, { "small-electric-pole", 4 }, { "medium-electric-pole", 5 },
    { "big-electric-pole", 6 }, { "substation", 5 }, { "gate", 4 },
  }
  for _, row in ipairs(item_radii) do
    stack.set_stack({ name = row[1], count = 1 })
    fire_cursor()
    local entry = assert(SupportRange.get_preview(player), "手持支撑物品未绘制预览圈：" .. row[1])
    assert(entry.radius == row[2], "手持物品预览半径错误：" .. row[1])
  end
  stack.set_stack({ name = "small-electric-pole", count = 1, quality = "legendary" })
  fire_cursor()
  assert(SupportRange.get_preview(player).radius == 8, "手持传说小型电线杆预览半径应为 8")
  player.clear_cursor()
  fire_cursor()
  assert(SupportRange.get_preview(player) == nil, "清空光标后预览圈未销毁")

  player.selected = wall
  fire_select()
  assert(SupportRange.active_count() >= 1, "范围显示未创建渲染对象")
  SupportRange.clear()
  assert(SupportRange.active_count() == 0, "SupportRange.clear 未销毁全部渲染对象")
  local pillar = assert(wall_at(surface, 0.5, 0.5), "缺少中央支柱范围测试")
  player.selected = pillar
  fire_select()
  local pillar_selected = assert(SupportRange.get_selected(player), "中央支柱未显示范围圈")
  assert(pillar_selected.radius == 7, "中央普通石柱范围圈应为 R7")
  player.selected = nil
  fire_select()
  logf("支撑范围蓝圈：选中支撑/非支撑清除、手持六类支撑及品质预览、清空与 clear 清理通过")
end

local function check_caves_and_markets()
  local state = assert(State.active(false))
  for _, name in ipairs(Rules.PLANET_ORDER) do
    local surface = assert(game.surfaces[name], "缺少真实星球表面 " .. name)
    local ss = state.surfaces[name]
    local radius = Rules.SPAWN_RADIUS[name]
    local spawn = game.forces.player.get_spawn_position(surface)
    local expected_spawn = { x = 0.5, y = 1.5 }
    assert(spawn.x == expected_spawn.x and spawn.y == expected_spawn.y, name .. " 出生点错误")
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
    if name == "nauvis" then
      assert_spawn_market_wall(markets[1], "出生洞重建")
    end
    for _, patch in ipairs(Rules.SPAWN_PATCHES[name]) do
      local found = surface.find_entities_filtered {
        name = patch.name,
        area = { { patch.x - patch.radius - 1, patch.y - patch.radius - 1 }, { patch.x + patch.radius + 1, patch.y + patch.radius + 1 } },
      }
      assert(#found > 0, name .. " 缺少出生保底矿 " .. patch.name)
      for _, ore in ipairs(found) do assert(ore.amount == Rules.SPAWN_PATCH_AMOUNT, name .. " 出生保底被 17% 缩放") end
    end
    for _, p in ipairs(Rules.SPAWN_PILLARS) do
      local wall = assert(wall_at(surface, p[1] + 0.5, p[2] + 0.5),
        name .. " 缺少出生支柱：" .. p[1] .. "," .. p[2])
      assert(wall.quality and wall.quality.level == 0 and wall.force == game.forces.player,
        name .. " 出生支柱不是玩家阵营普通石墙")
    end
    if Rules.SPAWN_PILLAR_LAYOUT == "A" then
      for _, corner in ipairs({ { -9, -9 }, { -9, 9 }, { 9, -9 }, { 9, 9 } }) do
        local x, y = corner[1], corner[2]
        assert(not State.is_opened(ss, x, y), name .. " 四角被错误登记 opened：" .. x .. "," .. y)
        assert(state.jobs.digs_index[name .. ":" .. State.tile_key(x, y)] == nil,
          name .. " 四角出现首开 dig 任务")
      end
      assert(ss.stats.first_opens == 0, name .. " 凿角触发首开统计")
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
  assert(not Generator.spawn_allowed(0.5, 0.5), "中央支柱未进入落点避开逻辑")
  local safe_spawn = game.forces.player.get_spawn_position(nauvis)
  assert(Generator.spawn_allowed(safe_spawn.x, safe_spawn.y), "新出生点未通过落点避开逻辑")
  assert(wall_at(nauvis, safe_spawn.x, safe_spawn.y) == nil, "新出生点与中央支柱冲突")
  assert(not Generator.spawn_allowed(0.5, water.y + 0.5) and not Generator.spawn_allowed(-6.5, -4.5), "水池/矿脉被当成安全落点")
  logf("五张真实星球出生洞、半径 12/10、出生点、市场、daytime、Nauvis 保底矿/水/鱼/箱/出生支柱矩阵通过")
end

local function spawn_cells_stress(state, surface_name, radius)
  local surface = game.surfaces[surface_name]
  local ss = state.surfaces[surface_name]
  local C = Rules.STRESS
  local max_score, max_cell, warnings, hot = nil, nil, {}, {}
  local count = 0
  for cy = -radius - 2, radius + 2, 2 do
    for cx = -radius - 2, radius + 2, 2 do
      local any_open = false
      for dy = 0, 1 do
        for dx = 0, 1 do
          local x, y = cx + dx, cy + dy
          if State.is_opened(ss, x, y) then
            local tile = surface.get_tile(x, y)
            if tile.valid and tile.name ~= "out-of-map" then any_open = true end
          end
        end
      end
      if any_open then
        count = count + 1
        local score = Stress.compute_cell(surface, cx, cy)
        if not max_score or score > max_score then
          max_score, max_cell = score, { cx, cy }
        end
        if score > C.NEAR_CENTI * C.MICRO then
          warnings[#warnings + 1] = { x = cx, y = cy, score = score }
        end
        if score > C.COLLAPSE_CENTI * C.MICRO then
          hot[#hot + 1] = { x = cx, y = cy, score = score }
        end
      end
    end
  end
  table.sort(warnings, function(a, b)
    if a.score ~= b.score then return a.score > b.score end
    if a.x ~= b.x then return a.x < b.x end
    return a.y < b.y
  end)
  return { max = max_score or 0, cell = max_cell, warnings = warnings, hot = hot, count = count }
end

local function stress_number(value)
  return string.format("%.4f", value / 100000000)
end

local function warnings_text(warnings)
  if #warnings == 0 then return "无" end
  local parts = {}
  for _, item in ipairs(warnings) do
    parts[#parts + 1] = string.format("(%d,%d)=%.4f", item.x, item.y, item.score / 100000000)
  end
  return table.concat(parts, " ")
end

local function check_spawn_pillar_stress(player)
  local state = assert(State.active(false))
  local surfaces = { "nauvis", "vulcanus", "fulgora", "aquilo" }

  for _, name in ipairs(surfaces) do
    local surface = game.surfaces[name]
    for _, p in ipairs(Rules.SPAWN_PILLARS) do
      local wall = assert(wall_at(surface, p[1] + 0.5, p[2] + 0.5),
        name .. " 缺少出生支柱：" .. p[1] .. "," .. p[2])
      assert(wall.quality and wall.quality.level == 0, name .. " 出生支柱不是普通品质")
    end
    local spawn = game.forces.player.get_spawn_position(surface)
    assert(not (spawn.x == 0.5 and spawn.y == 0.5), name .. " 出生点仍在中央柱上")
    assert(wall_at(surface, spawn.x, spawn.y) == nil, name .. " 出生点与中央柱冲突")
    local positions = Reset.find_player_spawn_positions(surface, spawn, 2)
    assert(#positions >= 2, name .. " 新玩家加入可用落点不足")
    for _, pos in ipairs(positions) do
      assert(wall_at(surface, pos.x, pos.y) == nil, name .. " 新玩家落点与中央柱冲突")
    end
    local result = spawn_cells_stress(state, name, Rules.SPAWN_RADIUS[name])
    assert(#result.warnings == 0 and #result.hot == 0 and result.max <= 3.20 * 100000000,
      string.format("%s 出生洞仍有 >3.20 单元：%s", name, stress_number(result.max)))
    local hot_cell = assert(result.cell, name .. " 出生洞缺少测量单元")
    Stress.recompute(surface, hot_cell[1], hot_cell[2])
    assert(Stress.get_collapse_job(state, name, hot_cell[1], hot_cell[2]) == nil,
      name .. " 出生洞出现塌方倒计时")
    assert(state.surfaces[name].stress.warnings[State.tile_key(hot_cell[1], hot_cell[2])] == nil,
      name .. " 出生洞仍有应力警示")
    local cell = result.cell and("(" .. result.cell[1] .. "," .. result.cell[2] .. ")") or "无"
    local cell = result.cell and ("(" .. result.cell[1] .. "," .. result.cell[2] .. ")") or "无"
    logf(string.format("%s 出生洞布局 %s 实测：max=%s @%s，>3.30=%d，>3.57=%d（测量输出，非断言）",
      name, Rules.SPAWN_PILLAR_LAYOUT, stress_number(result.max), cell,
      #result.warnings, #result.hot))
  end
  logf("出生支柱列表存在性/普通品质/落点避让通过；四星出生洞均 ≤3.20、无警示/倒计时断言通过")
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
  assert(count >= 1 and count <= 3, "Gleba 应有 1～2 棵树加可选层叠石")
  local tree_set = {}
  for _, name in ipairs(Rules.THEMES.gleba.trees) do tree_set[name] = true end
  local tree_count, seam_count = 0, 0
  for _, cover in ipairs(gs.covers[State.tile_key(22, 22)] or {}) do
    if tree_set[cover.name] then tree_count = tree_count + 1 end
    if cover.name == "iron-stromatolite" or cover.name == "copper-stromatolite" then seam_count = seam_count + 1 end
  end
  local expected_trees = 1 + math.floor(Hash.unit(state.seed, "gleba", 22, 22, "tree-count") * 2)
  local expected_seam = Hash.unit(state.seed, "gleba", 22, 22, "stromatolite-present") < 0.5 and 1 or 0
  assert(tree_count == expected_trees and tree_count >= 1 and tree_count <= 2,
    "Gleba 每格树数量应为 1～2")
  assert(seam_count == expected_seam and seam_count <= 1, "Gleba 层叠石 50% 流错误")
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

  local rx, ry, rplan
  for x = 42, 220 do
    for y = -24, 24 do
      local plan = Resources.ordinary_plan(state, "nauvis", x, y, "nauvis")
      if plan and not State.is_opened(ss, x, y) and State.cover_count(ss, x, y) == 0 then
        rx, ry, rplan = x, y, plan
        break
      end
    end
    if rplan then break end
  end
  assert(rplan, "找不到机器人首开测试矿脉坐标")
  assert(Frontier.make_wall(surface, rx, ry), "机器人首开测试墙创建失败")
  covers = ss.covers[State.tile_key(rx, ry)]
  rock = covers[1].entity
  local robot = assert(surface.create_entity { name = "construction-robot", position = { 0.5, 0.5 }, force = player.force })
  local cleared = false
  local opens_before = ss.stats.first_opens
  local resources_before = ss.stats.resources_created
  local restores_before = ss.stats.robot_restores
  local event_name = defines.events.on_robot_mined_entity
  script.get_event_handler(event_name) {
    name = event_name, tick = game.tick, robot = robot, entity = rock,
    buffer = { clear = function() cleared = true end },
  }
  rock.destroy() -- 模拟引擎在 on_robot_mined_entity 返回后移除来源实体。
  Frontier.flush()
  assert(not cleared, "机器人挖掘不应清空 buffer 或产出")
  assert(ss.stats.robot_restores == restores_before, "机器人挖掘不应走覆盖物还原统计")
  assert(State.cover_count(ss, rx, ry) == 0 and State.is_opened(ss, rx, ry), "机器人挖掘未走正常首开")
  assert(ss.stats.first_opens == opens_before + 1 and ss.stats.resources_created == resources_before + 1,
    "机器人挖掘未结算首开/资源显影")
  local ore = assert(resource_at(surface, rx, ry), "机器人挖掘未显影矿脉")
  assert(ore.name == rplan.name and ore.amount == rplan.amount, "机器人挖掘显影矿脉与计划不一致")
  robot.destroy()

  -- 拆除规划器标记不再被取消，机器人可正常接单。
  assert(Frontier.make_wall(surface, 216, 200), "拆除标记测试墙创建失败")
  rock = ss.covers[State.tile_key(216, 200)][1].entity
  rock.order_deconstruction(player.force)
  local mark_event = defines.events.on_marked_for_deconstruction
  script.get_event_handler(mark_event) { name = mark_event, tick = game.tick, player_index = player.index, entity = rock }
  assert(rock.to_be_deconstructed(player.force), "前沿覆盖物拆除标记不应被取消")
  rock.cancel_deconstruction(player.force)

  -- Gleba 一格多件覆盖物：机器人逐件挖掘，最后一件才首开。
  local gleba = game.surfaces.gleba
  local gs = state.surfaces.gleba
  assert(Frontier.make_wall(gleba, 30, 30), "Gleba 机器人测试墙创建失败")
  local gkey = State.tile_key(30, 30)
  local gcount = State.cover_count(gs, 30, 30)
  assert(gcount >= 1, "Gleba 机器人测试覆盖为空")
  local gleba_opens = gs.stats.first_opens
  local gleba_robot = assert(gleba.create_entity { name = "construction-robot", position = { 0.5, 0.5 }, force = player.force })
  for i = 1, gcount do
    local entity = assert(gs.covers[gkey] and gs.covers[gkey][1].entity, "Gleba 覆盖记录缺失")
    local buffer_cleared = false
    script.get_event_handler(event_name) {
      name = event_name, tick = game.tick, robot = gleba_robot, entity = entity,
      buffer = { clear = function() buffer_cleared = true end },
    }
    entity.destroy()
    assert(not buffer_cleared, "Gleba 机器人挖掘不应清空产出")
    if i < gcount then
      assert(State.cover_count(gs, 30, 30) == gcount - i and not State.is_opened(gs, 30, 30)
        and gs.stats.first_opens == gleba_opens, "Gleba 机器人逐件挖掘提前首开")
    else
      Frontier.flush()
      assert(State.cover_count(gs, 30, 30) == 0 and State.is_opened(gs, 30, 30)
        and gs.stats.first_opens == gleba_opens + 1, "Gleba 机器人最后一件未首开")
    end
  end
  gleba_robot.destroy()
  logf("玩家手挖、伤害死亡、机器人正常首开/显影/保留产出、Gleba 逐件与保留拆除标记通过")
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

  -- A：充分开放热区，倒计时内补 12 根普通石墙，到期应重算并取消。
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
  local rescue_positions = {}
  for y = ay - 1, ay + 2 do
    for x = ax - 1, ax + 2 do
      if x == ax - 1 or x == ax + 2 or y == ay - 1 or y == ay + 2 then
        rescue_positions[#rescue_positions + 1] = { x, y }
      end
    end
  end
  for _, p in ipairs(rescue_positions) do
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
    "12 根普通石墙未把 A 降回阈值内：" .. score_a_after)

  -- B：保持热区，验证资源保留/重挖、大型 SA 敌人与飞行机器人不埋。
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
  local enemy = assert(surface.create_entity {
    name = "small-stomper-pentapod", position = { x = bx - 2.5, y = by + 0.5 }, force = "enemy",
  }, "无法创建大型 SA 敌人")
  if enemy.commandable then
    pcall(function() enemy.commandable.set_command { type = defines.command.stop } end)
  end
  local enemy_pos = { x = enemy.position.x, y = enemy.position.y }
  local construction_robot = assert(surface.create_entity {
    name = "construction-robot", position = { x = bx + 0.5, y = by + 1.5 }, force = player.force,
  }, "无法创建塌方建设机器人")
  local logistic_robot = assert(surface.create_entity {
    name = "logistic-robot", position = { x = bx + 0.5, y = by + 0.5 }, force = player.force,
  }, "无法创建塌方物流机器人")
  local combat_robot = assert(surface.create_entity {
    name = "defender", position = { x = bx + 1.5, y = by + 1.5 }, force = "neutral",
  }, "无法创建塌方战斗机器人")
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
    enemy = enemy,
    construction_robot = construction_robot, logistic_robot = logistic_robot, combat_robot = combat_robot,
    robots = {
      { entity = construction_robot, pos = { x = bx + 0.5, y = by + 1.5 } },
      { entity = logistic_robot, pos = { x = bx + 0.5, y = by + 0.5 } },
      { entity = combat_robot, pos = { x = bx + 1.5, y = by + 1.5 } },
    },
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
  assert(probe.enemy.valid and State.cover_count(ss, probe.enemy_x, probe.enemy_y) == 0, "大型 SA 敌人被埋杀")
  assert(probe.enemy.position.x == probe.enemy_pos.x and probe.enemy.position.y == probe.enemy_pos.y,
    "测试大型 SA 敌人发生移动，用例不确定")
  assert(not probe.chest.valid, "普通建筑未被塌方摧毁")
  assert(probe.construction_robot.valid and probe.logistic_robot.valid and probe.combat_robot.valid,
    "塌方误杀飞行机器人")
  assert(State.cover_count(ss, probe.tx, probe.ty + 1) > 0,
    "机器人所在空地板格未被塌方回填")

  local opens, resources = ss.stats.first_opens, ss.stats.resources_created
  local redig = Frontier.dig_tile(surface, probe.tx, probe.ty, "test")
  assert(redig == "cleared" or redig == "queued", "塌方覆盖未被清除")
  Frontier.flush()
  assert(State.cover_count(ss, probe.tx, probe.ty) == 0, "重挖后资源格仍残留覆盖")
  assert(probe.resource.valid and probe.resource.amount == 12345, "重挖重复发矿或改动原资源")
  assert(ss.stats.first_opens == opens and ss.stats.resources_created == resources,
    "塌方后重挖重复记首开/发矿")
  assert(State.is_opened(ss, probe.tx, probe.ty), "塌方重挖丢失 opened")
  logf("应力实测：150 tick 到期重算取消、16 倍扩散回填、资源保留/重挖不重复、大型 SA 敌人与飞行机器人不埋通过（普通石墙/反应堆单独支撑安全性在支撑类型测试核对）")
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
  assert(#Threats.enemy_pack(state, "nauvis", 80, 80, 1) > 0, "Nauvis 应保留普通虫")
  assert(#Threats.enemy_pack(state, "gleba", 80, 80, 1) > 0, "Gleba 应保留五足虫")
  local gleba_seen = {}
  for tier = 1, 3 do
    for i = 1, 24 do
      for _, name in ipairs(Threats.enemy_pack(state, "gleba", 60 + i * 7, 80, tier)) do
        gleba_seen[name] = true
      end
    end
  end
  assert(gleba_seen["small-wriggler-pentapod"] and gleba_seen["medium-strafer-pentapod"]
    and gleba_seen["big-stomper-pentapod"], "Gleba pack 未包含三档五足虫")
  for _, name in ipairs({ "vulcanus", "fulgora", "aquilo" }) do
    assert(Threats.tier_for(name, 100, 80) == nil, name .. " tier_for 应为 nil")
    for tier = 1, 3 do
      assert(#Threats.enemy_pack(state, name, 80, 80, tier) == 0, name .. " 不应生成普通虫 tier=" .. tier)
    end
  end
  for _, name in ipairs({ "vulcanus", "fulgora", "aquilo" }) do
    assert(Caverns.spawner_for(name, 80, 80, 100) == nil, name .. " 房间不应生成普通虫巢")
  end
  assert(Caverns.spawner_for("nauvis", 80, 80, 100) ~= nil and Caverns.spawner_for("gleba", 80, 80, 100) ~= nil,
    "Nauvis/Gleba 应保留房间虫巢")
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
  for _, name in ipairs({ "fulgora", "aquilo" }) do
    local bug_surface = game.surfaces[name]
    open_bare_zone(state, bug_surface, 100, 500, 3)
    local bug_room = Caverns.create_room(state, bug_surface, 100, 500, 3, "nest", false)
    assert(#bug_room.guards == 0, name .. " 虫巢房不应生成 Nauvis 守卫")
    assert(#bug_surface.find_entities_filtered {
      area = { { 90, 490 }, { 110, 510 } }, force = "enemy",
    } == 0, name .. " 房间不应生成任何敌人")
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

  -- Vulcanus/Fulgora/Aquilo 噪音：超阈值且有裸露岩面也不能回退生成普通虫。
  local no_threat_positions = {
    { 456.5, 295.5 }, { 459.5, 295.5 }, { 462.5, 295.5 },
    { 456.5, 298.5 }, { 459.5, 298.5 }, { 462.5, 298.5 },
  }
  for _, name in ipairs({ "vulcanus", "fulgora", "aquilo" }) do
    local no_threat_surface = game.surfaces[name]
    local no_threat_state = state.surfaces[name]
    open_bare_zone(state, no_threat_surface, 460, 300, 7)
    for i, pos in ipairs(no_threat_positions) do
      assert(no_threat_surface.create_entity {
        name = "assembling-machine-3", position = { x = pos[1], y = pos[2] }, force = player.force,
      }, name .. " 噪音测试机器创建失败 #" .. i)
    end
    assert(Frontier.make_wall(no_threat_surface, 467, 300, true), name .. " 噪音测试裸露岩面创建失败")
    for tier = 1, 3 do
      assert(#Threats.enemy_pack(state, name, 460, 300, tier) == 0,
        name .. " enemy_pack 不得回退普通虫 tier=" .. tier)
    end
    state.noise.by_surface[name] = nil
    local waves_before = no_threat_state.stats.noise_waves
    state.noise.last_scan = game.tick - Rules.THREATS.NOISE_INTERVAL
    Threats.process()
    local noise_state = state.noise.by_surface[name]
    assert(no_threat_state.stats.noise_waves == waves_before and (noise_state == nil or noise_state.waves == 0),
      name .. " 噪音超阈值仍产生普通波次")
    assert(#no_threat_surface.find_entities_filtered {
      area = { { 440, 270 }, { 480, 320 } }, force = "enemy",
    } == 0, name .. " 噪音生成了普通虫/沙虫")
  end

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
  for _, name in ipairs({ "vulcanus", "fulgora", "aquilo" }) do
    for x = 80, 120 do
      assert(Threats.rumble_plan(state, name, x, 0) == nil, name .. " 不应返回普通挖掘刷怪计划")
    end
    assert(Threats.rumble_plan(state, name, rumble_x, rumble_y) == nil, name .. " 同坐标不应有挖掘震动")
    local no_threat_surface = game.surfaces[name]
    local before_warn = state.surfaces[name].stats.rumble_warnings
    Threats.on_first_open(state, no_threat_surface, rumble_x, rumble_y)
    assert(state.surfaces[name].stats.rumble_warnings == before_warn,
      name .. " 不应产生地面震动预警")
    assert(state.jobs.rumbles_index[name .. ":" .. State.tile_key(rumble_x, rumble_y)] == nil,
      name .. " 不应登记震动任务")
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
  check_spawn_market_wall(player)
  check_spawn_pillar_stress(player)
  check_idempotent_load_and_resources()
  check_stress_math()
  check_support_calibration(assert(State.active(false)))
  check_support_types(player)
  check_gleba_rules(assert(State.active(false)), player)
  check_support_range_display(player)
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
  assert(not (pos.x == 0.5 and pos.y == 0.5), "重置后玩家落在中央支柱上")
  assert(wall_at(game.surfaces.nauvis, pos.x, pos.y) == nil, "重置后玩家落点与中央支柱/障碍冲突")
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
  assert(next(state.support_range.players) == nil, "同图重开残留支撑范围渲染")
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
  local expanse_market = storage.markets and storage.markets.nauvis and storage.markets.nauvis.entity
  assert(expanse_market and expanse_market.valid, "切回 Expanse 后出生市场缺失")
  assert(#market_wall_rows(expanse_market) == 0, "切图后 Expanse 出生市场多出石墙项")
  logf("切回 Expanse：Diggy 地图参数/daytime 冻结/敌人扩张恢复，五星市场保留且无石墙常驻项")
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
      if stress_probe and stress_probe.robots then
        for _, item in ipairs(stress_probe.robots) do
          if item.entity and item.entity.valid then item.entity.teleport(item.pos) end
        end
      end
      check_victory_probe()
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
        local player = game.players[1]
        assert(player.character and player.character.valid, "死亡重生测试缺少角色")
        assert(player.character.die(), "死亡重生模拟失败")
        player.ticks_to_respawn = 0
        stage_tick = game.tick
        stage = "respawn_wait"
      else
        wait_or_fail()
      end
    elseif stage == "respawn_wait" then
      local player = game.players[1]
      if player.character and player.character.valid then
        local pos = player.character.position
        assert(not (pos.x == 0.5 and pos.y == 0.5), "死亡重生落在中央支柱上")
        local expected_spawn = game.forces.player.get_spawn_position(game.surfaces.nauvis)
        assert(pos.x == expected_spawn.x and pos.y == expected_spawn.y, "死亡重生未落在安全出生点")
        assert(wall_at(game.surfaces.nauvis, pos.x, pos.y) == nil, "死亡重生落点与中央支柱/障碍冲突")
        logf("死亡重生落点安全：x=" .. pos.x .. " y=" .. pos.y .. "（中央支柱未阻挡）")
        run_before = storage.run.id
        stage_tick = game.tick
        assert(Reset.begin("expanse"))
        stage = 3
      else
        if game.tick - stage_tick > 120 then error("死亡重生超时", 0) end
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
