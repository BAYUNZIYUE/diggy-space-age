-- 危险矿场专项测试（仅 --test-arg danger_ore_check 加载）。
local Event = require("utils.event")
local Reset = require("reset")
local Maps = require("maps.init")
local Market = require("market")
local Economy = require("economy")
local MapEconomy = require("maps.danger_ore.extra_income")
local Generator = require("maps.danger_ore.generator")
local Shape = require("maps.danger_ore.shape")
local Rules = require("maps.danger_ore.rules")
local Terraforming = require("maps.danger_ore.terraforming")
local Enemies = require("maps.danger_ore.enemies")
local KillRewards = require("kill_rewards")
local Restrictions = require("maps.danger_ore.restrictions")
local Panels = require("ui.panels")
local Panel = require("ui.components.panel")
local Topbar = require("ui.topbar")
local Sites = require("raid.sites")

local stage = 0
local run_before = 0
local start_tick = 0
local old_run_id = 0
local early_probes = 0

-- 模拟清图后、重建前引擎已生成出生区及外圈。它们不会再次触发 on_chunk_generated。
Event.add(defines.events.on_tick, function()
  local r = storage.reset
  if r.state ~= "running" or r.phase ~= "rebuild" or r.preset_id ~= Rules.ID then return end
  local s = game.surfaces.nauvis
  s.request_to_generate_chunks({ 0, 0 }, 0)
  s.request_to_generate_chunks({ 496, 16 }, 0)
  s.force_generate_chunk_requests()
  s.set_tiles({ { name = "grass-1", position = { 6, 6 } }, { name = "grass-1", position = { 496, 16 } } })
  early_probes = early_probes + 1
end)

local function check_early_chunks(expected)
  local s = game.surfaces.nauvis
  assert(early_probes == expected, "未触发提前生成测试")
  assert(s.get_tile(6, 6).name == "water", "提前生成的出生区未恢复水池")
  assert(s.get_tile(496, 16).name == "out-of-map", "提前生成的圈外区块未恢复虚空")
end

local function logf(msg)
  log("[danger_ore] " .. msg)
end

local function wait_or_fail()
  if game.tick - (storage.reset.started_tick or start_tick) > 3600 then
    error("重置超时 stage=" .. stage)
  end
end

local function top_group(player)
  return player.gui.top.sf_hud.sf_top_bar.sf_top_main.sf_top_group
end

local function top_button(player, id)
  return Topbar.button(top_group(player), id)
end

local function send_gui_click(player, element)
  local ev = defines.events.on_gui_click
  script.get_event_handler(ev) {
    name = ev,
    tick = game.tick,
    player_index = player.index,
    element = element,
    button = defines.mouse_button_type.left,
  }
end

local function raise_built(entity, player)
  local ev = defines.events.on_built_entity
  script.get_event_handler(ev) {
    name = ev,
    tick = game.tick,
    entity = entity,
    player_index = player and player.index or nil,
  }
end

local function near_free_position(surface, name, center, radius)
  return surface.find_non_colliding_position(name, center, radius or 16, 0.5)
end

local function assert_serializable(value, path, seen)
  seen = seen or {}
  local t = type(value)
  assert(t ~= "function", "存档状态含函数：" .. tostring(path))
  if t == "table" and not seen[value] then
    seen[value] = true
    for k, v in pairs(value) do
      assert_serializable(k, path .. ".key", seen)
      assert_serializable(v, path .. "." .. tostring(k), seen)
    end
  end
end

local function coal_amount_expected(x, y)
  local r = math.sqrt(x * x + y * y)
  if r < 256 then
    return 40 + 0.15 * (r - 128)
  elseif r < 512 then
    return 59 + 0.08 * (r - 256)
  elseif r < 1024 then
    return 80 + 0.04 * (r - 512)
  end
  return 100
end

local function check_basic(player)
  local map = Maps.active()
  assert(map.id == "danger_ore", "当前地图不是危险矿场")
  assert(not player.gui.screen.sf_entry_notice, "危险矿场不应弹出进图提示")
  assert(map.name == "危险矿场" and map.order == 2, "地图名称或顺序错误")
  assert(map.map_gen_preset == "default", "生成预设错误")
  assert(map.victory == nil, "应使用框架默认通关条件")
  assert(Maps.entry_message(map) == "你已进入地图 2「危险矿场」。建议优先在雷神和地球地形建厂。发现祝融 600 秒后，祝融地形出现撼地虫。发现句芒 600 秒后，句芒地形出现五足虫。新地星背景煤和煤石混矿中的煤均限制建造，外星煤矿不受限。星球发现 2 倍，其他科技 10 倍。保护 1 小时后每 20 分钟突袭，污染开地另有 5% 概率触发。",
    "进入地图介绍文本错误")
  assert(map.economy.time_income == true and map.economy.research_income == true, "金币收益开关错误")
  assert(map.economy.research_multiplier == 5, "科技倍率错误")
  assert(map.economy.kill_income == true, "应开启杀虫奖励")
  assert(map.economy.kill_multiplier == 1 and map.economy.kill_quality == false, "杀虫奖励默认倍率/品质错误")
  assert(map.economy.demolisher_income == true, "危险矿场应开启全部击杀奖励（含撼地虫）")
  assert(map.market.repairable == true and map.market.reset_delay_ticks == 300, "出生市场规则错误")
  assert(map.ui.draw_map and map.ui.top_buttons[1].id == "danger_threshold", "专属 UI 未接入")

  local state = storage.run and storage.run.danger_ore
  assert(state and state.seed and #state.theme_order == 4, "缺少危险矿场状态")
  local seen = {}
  for _, name in ipairs(state.theme_order) do
    assert(not seen[name], "主题重复")
    seen[name] = true
  end
  for _, name in ipairs({ "earth", "vulcanus", "fulgora", "gleba" }) do
    assert(seen[name], "缺少主题 " .. name)
  end

  local s = game.surfaces.nauvis
  local f = player.force
  assert(storage.run.active and Reset.get_state() == "idle")
  assert(s.map_gen_settings.seed == state.seed)
  assert(s.always_day == false, "昼夜应按原版默认交替")
  assert(s.peaceful_mode == false, "和平模式应关闭")
  assert(game.difficulty_settings.technology_price_multiplier == 10, "科研倍率不是 10")
  for _, planet in ipairs({ "vulcanus", "gleba", "fulgora", "aquilo" }) do
    local tech = f.technologies["planet-discovery-" .. planet]
    local remaining = tech.research_unit_count * (1 - tech.saved_progress)
    assert(not tech.researched and math.abs(remaining - (planet == "aquilo" and 6000 or 2000)) < 0.001,
      "发现科技实际成本错误：" .. planet .. " " .. remaining)
  end
  assert(f.technologies["space-platform-thruster"].saved_progress == 0, "星球发现折扣影响前置科技")
  assert(f.manual_mining_speed_modifier == 1 and f.manual_crafting_speed_modifier == 1, "手工速度修正错误")
  assert(math.abs(f.character_running_speed_modifier - 0.1) < 1e-6, "跑速修正错误")
  assert(f.character_inventory_slots_bonus == 20, "背包加成错误")
  assert(f.mining_drill_productivity_bonus == 0 and state.mining_remaining > 0, "开局采矿产能门槛错误")
  assert(f.technologies["military"] and f.technologies["military"].researched == true,
    "开局应已研究军工学（military）")
  assert(f.recipes["submachine-gun"] and f.recipes["submachine-gun"].enabled == true,
    "军工学研究后未解锁冲锋枪配方")
  local evo = game.map_settings.enemy_evolution
  assert(evo and math.abs(evo.pollution_factor - state.saved.enemy_pollution_factor / 5) < 1e-12
    and math.abs(evo.pollution_factor - 0.00000018) < 1e-12,
    "污染对进化因子的贡献未降为原来的 1/5")
  assert(math.abs(state.saved.enemy_pollution_factor - 0.0000009) < 1e-12,
    "污染进化原始系数应为原版默认 0.0000009")
  local pollution = game.map_settings.pollution
  assert(pollution.enabled == true and pollution.diffusion_ratio == 0.02 and pollution.ageing == 1,
    "污染扩散/吸收设置不应被修改")
  assert(s.ignore_surface_conditions == true, "地球未忽略表面条件")
  local scontrols = s.map_gen_settings.autoplace_controls
  local sentities = s.map_gen_settings.autoplace_settings
    and s.map_gen_settings.autoplace_settings.entity
    and s.map_gen_settings.autoplace_settings.entity.settings
  assert(scontrols["crude-oil"] and scontrols["crude-oil"].frequency == 3
    and scontrols["crude-oil"].size == 3 and scontrols["crude-oil"].richness == 4,
    "石油控制应为分布/大小 300%、富裕 400%")
  assert(sentities and sentities["crude-oil"] and sentities["crude-oil"].frequency == 3
    and sentities["crude-oil"].size == 3 and sentities["crude-oil"].richness == 4,
    "石油实体设置应为分布/大小 300%、富裕 400%")
  assert(scontrols.stone and scontrols.stone.richness == 3 and sentities.stone and sentities.stone.richness == 3,
    "纯石矿应保持 300%")

  local spawn = f.get_spawn_position(s)
  assert(spawn.x == 0.5 and spawn.y == 0.5, "出生点错误")
  local oil = s.find_entity("crude-oil", { -11.5, 0.5 })
  assert(oil and oil.amount == 3000000, "1000% 出生油井错误")
  assert(state.spawn_oil and state.spawn_oil.valid, "出生油井未登记")

  local markets = s.find_entities_filtered { name = "market", position = spawn, radius = 12 }
  assert(#markets == 1, "出生市场数量错误")
  assert(math.abs(markets[1].position.x - 0.5) < 0.01 and math.abs(markets[1].position.y - 0.5) < 0.01,
    "出生市场应位于地图中央 (0.5, 0.5)，实际 " .. tostring(markets[1].position.x) .. "," .. tostring(markets[1].position.y))
  local ms = Market.get_spawn_state("nauvis")
  assert(ms and ms.repairable and ms.max_hp == markets[1].max_health * 100, "出生市场状态错误")

  -- 初始可开发边界缩为 512×512（原 1536×1536 的 1/3 边长）。
  assert(Terraforming.chunk_in_initial(7, 7) and not Terraforming.chunk_in_initial(8, 7),
    "初始开发区边界不是 512×512")
  assert(s.is_chunk_generated({ 0, 0 }) and s.get_tile(0, 0).name ~= "out-of-map", "出生点区块未生成")

  local terra = state.terra
  assert(terra.min_pollution == 400 and terra.max_pollution == 15000 and terra.increment == 4,
    "开地阈值初始化错误")
  assert(terra.unlocked == 0 and #terra.queue == 64, "初始前沿队列应为 64 块，实际 " .. tostring(#terra.queue))
  -- 前沿 64 块全部是与 512×512 已开发区相邻的黑暗区块，已生成虚空并带有污染数值标记。
  local frontier_seen = {}
  for _, entry in ipairs(terra.queue) do
    local cx, cy = math.floor(entry.x / 32), math.floor(entry.y / 32)
    local key = cx .. "," .. cy
    assert(not frontier_seen[key], "前沿区块重复：" .. key)
    frontier_seen[key] = true
    assert(not Terraforming.chunk_in_initial(cx, cy), "前沿区块不应在初始开发区内")
    assert((Terraforming.is_developed(state, cx + 1, cy) or Terraforming.is_developed(state, cx - 1, cy)
      or Terraforming.is_developed(state, cx, cy + 1) or Terraforming.is_developed(state, cx, cy - 1)),
      "前沿区块不与已开发区相邻：" .. key)
    assert(s.get_tile(entry.x, entry.y).name == "out-of-map", "前沿区块未置为虚空")
    assert(entry.obj and entry.obj.valid, "前沿区块缺少污染数值标记")
    assert(tostring(entry.obj.text) == "0 / 400", "前沿区块初始标记文本错误：" .. tostring(entry.obj.text))
  end


  local near = s.find_entities_filtered { type = "resource", area = { { -128, -128 }, { 128, 128 } } }
  for _, e in ipairs(near) do
    local d = math.sqrt(e.position.x * e.position.x + e.position.y * e.position.y)
    if d < 127 then
      if e.name ~= "crude-oil" or math.abs(e.position.x + 11.5) > 1 or math.abs(e.position.y - 0.5) > 1 then
        error("出生圈内出现矿：" .. e.name .. " @" .. e.position.x .. "," .. e.position.y)
      end
    end
  end

  -- 地球主图无外星科技自动解锁，也不放置固定的外星采集样本。
  local forbidden_entities = {
    "fulgoran-ruin-vault", "big-volcanic-rock", "huge-volcanic-rock",
    "yumako-tree", "jellystem", "iron-stromatolite", "copper-stromatolite",
  }
  assert(#s.find_entities_filtered { name = forbidden_entities } == 0, "主图出现会点亮科技的实体")
  for _, name in ipairs({ "oil-processing", "uranium-processing", "calcite-processing", "agriculture",
    "yumako", "jellynut", "lithium-processing", "recycling", "tungsten-carbide", "heating-tower" }) do
    local tech = f.technologies[name]
    assert(tech and not tech.researched, "科技不应自动点亮：" .. name)
  end

  -- 额外金币公式：科技 5 倍、上限为框架 700 的 2 倍（1400）。开局军工学 60×5/100 = 3 金/分钟，加时间工资 5 共 8。
  assert(math.abs(Economy.research_rate(f) - 3) < 1e-6, "开局军工学科技工资应为 3 金/分钟")
  assert(math.abs(Economy.income_per_minute(f) - 8) < 1e-6 and Economy.payout(f) == 8,
    "开局每分钟收益应为 5 时间 + 3 科技，实际发放 8")
  assert(MapEconomy.research_bonus_cents(0) == 0, "零科技补足应为 0")
  assert(math.abs(MapEconomy.research_bonus_cents(14000)) < 1e-6, "未超 700 上限时不应补足")
  assert(math.abs(MapEconomy.research_bonus_cents(21000) - 350) < 1e-6, "700~1400 区间应按倍率补足")
  assert(math.abs(MapEconomy.research_bonus_cents(28000) - 700) < 1e-6, "科技 1400 上限补足错误")
  assert(math.abs(MapEconomy.research_bonus_cents(200000) - 700) < 1e-6, "科技补足封顶错误")
  local function mock_force(level, researched)
    return { technologies = { ["mining-productivity-3"] = { level = level, prototype = { level = 1 }, researched = researched } } }
  end
  assert(MapEconomy.mining_levels(mock_force(1, false)) == 0, "未研究不应计采矿产能等级")
  assert(MapEconomy.mining_bonus(mock_force(11, true)) == 110, "采矿产能每级 +10 计算错误")
  assert(MapEconomy.mining_bonus(mock_force(80, true)) == 500, "采矿产能 +500 封顶错误")

  assert_serializable(state, "run.danger_ore")
  logf("基础设置/出生点/市场/油井/科技无自动解锁/收益公式/存档可序列化通过")
end

local function check_control(planet, key, frequency, size, richness)
  local entry = game.surfaces[planet].map_gen_settings.autoplace_controls[key]
  assert(entry and math.abs(entry.frequency - frequency) < 1e-6
    and math.abs(entry.size - size) < 1e-6 and math.abs(entry.richness - richness) < 1e-6,
    planet .. " 自动放置参数错误 " .. key .. " " .. serpent.line(entry))
end

local function check_planets()
  for _, name in ipairs({ "vulcanus", "fulgora", "gleba", "aquilo" }) do
    local s = game.surfaces[name]
    assert(s and s.valid, "缺少星球表面 " .. name)
    local mgs = s.map_gen_settings
    assert(mgs.width >= 2000000 and mgs.height >= 2000000, name .. " 应为原版尺寸 " .. mgs.width .. "×" .. mgs.height)
    s.request_to_generate_chunks({ 256, 0 }, 0)
    s.force_generate_chunk_requests()
    assert(s.get_tile(256, 0).name ~= "out-of-map", name .. " 远处区块未自然生成")
    local markets = s.find_entities_filtered { name = "market" }
    assert(#markets == 1 and markets[1].operable and not markets[1].destructible, name .. " 市场异常")
  end
  for _, key in ipairs({ "vulcanus_coal", "calcite", "tungsten_ore", "sulfuric_acid_geyser" }) do
    check_control("vulcanus", key, 0.17, 0.17, 0.17)
  end
  check_control("fulgora", "scrap", 0.17, 0.17, 0.17)
  check_control("fulgora", "fulgora_islands", 0.17, 1 / 6, 1)
  check_control("gleba", "gleba_enemy_base", 6, 6, 1)
  check_control("vulcanus", "vulcanus_volcanism", 1, 1, 1)
  for _, key in ipairs({ "gleba_stone", "gleba_water", "gleba_plants" }) do
    check_control("gleba", key, 1, 1, 1)
  end
  local gleba = game.surfaces.gleba
  gleba.request_to_generate_chunks({0,0}, 12)
  gleba.force_generate_chunk_requests()
  for _, pair in ipairs({{"natural-yumako-soil","yumako-tree"}, {"natural-jellynut-soil","jellystem"}}) do
    local total = 0
    for chunk in gleba.get_chunks() do
      if gleba.is_chunk_generated(chunk) then
        local n = gleba.count_tiles_filtered { area=chunk.area, name=pair[1] }
        assert(n <= 171, "单块果土超出六分之一：" .. pair[1])
        total = total + n
      end
    end
    local plants = gleba.find_entities_filtered { name=pair[2] }
    assert(total > 0 and #plants > 0, "句芒出生地缺少天然果土或果树：" .. pair[1])
    for _, plant in ipairs(plants) do
      assert(gleba.get_tile(plant.position).name == pair[1], "果树与土壤不匹配：" .. pair[2])
    end
  end

  -- 玄冥：原生可去，不限制尺寸，所有资源控制 300%，无额外翻倍。
  local a = game.surfaces.aquilo
  assert(a and a.valid, "缺少玄冥表面")
  local amgs = a.map_gen_settings
  local resource_controls = 0
  local saw_lithium_control = false
  for cname, fsr in pairs(amgs.autoplace_controls) do
    local control = prototypes.autoplace_control[cname]
    if control and control.category == "resource" then
      resource_controls = resource_controls + 1
      local expected_richness = cname == "lithium_brine" and 5 or 3
      if cname == "lithium_brine" then saw_lithium_control = true end
      assert(fsr.frequency == 3 and fsr.size == 3 and fsr.richness == expected_richness,
        "玄冥资源控制不是 300%（盐水富裕 500%）：" .. cname .. " richness=" .. tostring(fsr.richness))
    end
  end
  assert(resource_controls >= 3 and saw_lithium_control, "玄冥资源控制数量异常")
  local ase = amgs.autoplace_settings and amgs.autoplace_settings.entity
  assert(ase and ase.settings, "玄冥缺少实体自动放置设置")
  local entity_resources = 0
  local saw_lithium_entity = false
  for ename, entry in pairs(ase.settings) do
    local proto = prototypes.entity[ename]
    if proto and proto.type == "resource" then
      entity_resources = entity_resources + 1
      local expected_richness = ename == "lithium-brine" and 5 or 3
      if ename == "lithium-brine" then saw_lithium_entity = true end
      assert(entry.frequency == 3 and entry.size == 3 and entry.richness == expected_richness,
        "玄冥实体资源不是 300%（盐水富裕 500%）：" .. ename .. " richness=" .. tostring(entry.richness))
    end
  end
  assert(entity_resources >= 1 and saw_lithium_entity, "玄冥缺少资源实体设置")
  logf("实际星球（自然生成/矿物 17%/岛屿与五足虫巢/玄冥 300%、盐水 500%/市场）通过")
end

local function check_terrain_and_resources(player, state)
  local s = game.surfaces.nauvis
  local shape_obj = assert(Generator.current_shape(), "shape 未绑定")

  -- 生成整个初始 512×512 开发区（chunk -8..7），检查四主题贴图、矿种归属与储量。
  s.request_to_generate_chunks({ 0, 0 }, 8)
  s.force_generate_chunk_requests()

  -- 本局祝融扇区在初始开发区内的硫酸泉候选点数量（size=1/3 时局部可能为 0）。
  local vx, vy = -1, 1
  for i, name in ipairs(state.theme_order) do
    if name == "vulcanus" then
      if i == 2 then vx, vy = 1, 1
      elseif i == 3 then vx, vy = 1, -1
      elseif i == 4 then vx, vy = -1, -1
      else vx, vy = -1, 1 end
      break
    end
  end
  local sulfur_seed = state.seed * 9
  local sulfur_spots = 0
  for rx = -2, 2 do
    for ry = -2, 2 do
      for _, spot in ipairs(Shape.region_spots(sulfur_seed, rx, ry)) do
        if spot.x * vx > 0 and spot.y * vy > 0 and math.abs(spot.x) < 256 and math.abs(spot.y) < 256 then
          sulfur_spots = sulfur_spots + 1
        end
      end
    end
  end

  local area = { { -256, -256 }, { 256, 256 } }
  local seen = {}
  local rich_coal, background = 0, 0
  local sulfur_count = 0
  local forbidden = {
    "lava", "lava-hot", "oil-ocean-shallow", "oil-ocean-deep", "oil-ocean-shallow-2", "oil-ocean-deep-2",
    "ammoniacal-ocean", "ammoniacal-ocean-2", "gleba-deep-lake",
  }
  assert(s.count_tiles_filtered { area = area, name = forbidden } == 0, "主图出现岩浆/油海/氨海/深湖贴图")

  local theme_tile_ok = {}
  for _, theme in ipairs(Rules.THEMES) do
    theme_tile_ok[theme.name] = {}
    for _, tile in ipairs(theme.tiles) do
      theme_tile_ok[theme.name][tile] = true
    end
  end
  local checked_tiles = 0
  for cx = -8, 7 do
    for cy = -8, 7 do
      if s.is_chunk_generated({ cx, cy }) then
        for x = cx * 32, cx * 32 + 31, 8 do
          for y = cy * 32, cy * 32 + 31, 8 do
            local tile = s.get_tile(x, y).name
            if tile ~= "grass-1" and tile ~= "water" and tile ~= "deepwater" and tile ~= "out-of-map" then
              local px, py = x + 0.5, y + 0.5
              if not shape_obj.in_spawn(px, py) then
                local th = shape_obj.theme_at(px, py)
                local tile_ok = theme_tile_ok[th] and theme_tile_ok[th][tile]
                assert(tile_ok, "主题贴图错误：" .. th .. " 出现 " .. tile .. " @" .. x .. "," .. y)
                checked_tiles = checked_tiles + 1
              end
            end
          end
        end
      end
    end
  end
  assert(checked_tiles > 0, "未检查到主题贴图")

  for _, e in ipairs(s.find_entities_filtered { type = "resource", area = area }) do
    local name = e.name
    local th = shape_obj.theme_at(e.position.x, e.position.y)
    local key = name .. "@" .. th
    seen[key] = (seen[key] or 0) + 1
    if name == "tungsten-ore" or name == "calcite" or name == "sulfuric-acid-geyser" then
      assert(th == "vulcanus", name .. " 出现在非祝融地形：" .. th)
    elseif name == "uranium-ore" then
      assert(th == "earth", "铀矿出现在非地球地形：" .. th)
      local d = math.sqrt(e.position.x ^ 2 + e.position.y ^ 2)
      local expected = (100 + 10 * d) * 5
      assert(math.abs(e.amount - expected) <= expected * 0.02 + 2,
        "铀矿富裕应为原来的 5 倍：@" .. e.position.x .. "," .. e.position.y
        .. " got=" .. tostring(e.amount) .. " expect=" .. tostring(expected))
    elseif name == "scrap" then
      assert(th == "fulgora", "废料出现在非雷神地形：" .. th)
      local d = math.sqrt(e.position.x ^ 2 + e.position.y ^ 2)
      local expected = (100 + 80 * d) * 8
      assert(math.abs(e.amount - expected) <= expected * 0.02 + 2,
        "废料富裕应为原来的 8 倍：@" .. e.position.x .. "," .. e.position.y
        .. " got=" .. tostring(e.amount) .. " expect=" .. tostring(expected))
    elseif name == "lithium-brine" or name == "fluorine-vent" or name == "holmium-ore" then
      error("主图出现已删除的玄冥/直接钬矿：" .. name)
    end
    if name == "crude-oil" then
      local is_spawn_oil = math.abs(e.position.x + 11.5) < 0.1 and math.abs(e.position.y - 0.5) < 0.1
      if not is_spawn_oil then
        assert(th == "earth", "天然原油出现在非地球地形：" .. th)
        local px, py = e.position.x, e.position.y
        assert(not shape_obj.in_spawn(px, py), "天然原油出现在出生圈")
        assert(not shape_obj.water_at(px, py), "天然原油出现在水域")
      end
    end
    if name == "stone" and e.amount < 5000 then
      assert(th == "earth" and not shape_obj.in_spawn(e.position.x, e.position.y), "天然石矿出现在非地球地形")
    end
    if name == "sulfuric-acid-geyser" then
      sulfur_count = sulfur_count + 1
      local d = math.sqrt(e.position.x ^ 2 + e.position.y ^ 2)
      local factor = (6 + d / 10000)
      local lo = math.floor(0.5 * 80000 * 40 * factor * 3) - 1
      local hi = math.floor(1.0 * 80000 * 40 * factor * 3) + 1
      assert(e.amount >= lo and e.amount <= hi, "硫酸泉储量不符合 size=1/3 公式：" .. tostring(e.amount))
    end
    if name == "coal" then
      local x, y = math.floor(e.position.x), math.floor(e.position.y)
      local expected = coal_amount_expected(x,y) / 2
      if e.amount > 50 then
        expected = 1.5 * (x*x+y*y)^0.85
        rich_coal = rich_coal + 1
      else
        background = background + 1
      end
      assert(math.abs(e.amount - expected) <= 2, "煤矿分段储量错误 @" .. e.position.x .. "," .. e.position.y
        .. " got=" .. tostring(e.amount) .. " expect=" .. tostring(expected))
    end
  end

  assert(rich_coal > 0 and background > 0, "初始区未同时生成煤石混矿和减半的背景煤")
  -- 只检查完整落在初始开发区的 80 格区域，跨区块的同一圆环不能断开或混色。
  local rings = {}
  for _, tile in ipairs(s.find_tiles_filtered{area=area,name={"natural-yumako-soil","natural-jellynut-soil"}}) do
    local p = tile.position
    assert(shape_obj.theme_at(p.x+0.5,p.y+0.5)=="gleba", "其他地形出现果土")
    local x, y = math.floor(p.x/80), math.floor(p.y/80)
    if x >= -3 and x < 3 and y >= -3 and y < 3 then
      local key = x .. ":" .. y
      local ring = rings[key] or {name=tile.name, count=0}
      assert(tile.name == ring.name, "两种果土在同一环中混合")
      ring.count = ring.count + 1
      rings[key] = ring
    end
  end
  assert(next(rings), "新地星句芒地形没有独立果土环")
  for _, ring in pairs(rings) do assert(ring.count == 280, "果土环不完整：" .. ring.count) end
  logf("煤石混矿与背景煤分开计量、两种果土独立成环通过")

  -- 初始 512×512 的祝融地形必须有钨矿与方解石保底矿（不依赖 Perlin 概率）。
  assert((seen["tungsten-ore@vulcanus"] or 0) > 0, "初始祝融地形缺少保底钨矿")
  assert((seen["calcite@vulcanus"] or 0) > 0, "初始祝融地形缺少保底方解石")
  assert(shape_obj.guaranteed and shape_obj.guaranteed.tungsten and shape_obj.guaranteed.calcite,
    "缺少祝融保底矿位置定义")
  for _, key in ipairs({ "tungsten", "calcite" }) do
    local g = shape_obj.guaranteed[key]
    local name = key == "tungsten" and "tungsten-ore" or "calcite"
    local px, py = g.x + 0.5, g.y + 0.5
    assert(shape_obj.theme_at(px, py) == "vulcanus", "保底矿不在祝融地形：" .. key)
    assert(not shape_obj.in_spawn(px, py), "保底矿在出生圈内：" .. key)
    assert(math.abs(px) <= 256 and math.abs(py) <= 256, "保底矿不在初始 512×512 内：" .. key)
    local found = s.find_entities_filtered {
      name = name,
      area = {
        { g.x - g.radius - 1, g.y - g.radius - 1 },
        { g.x + g.radius + 1, g.y + g.radius + 1 },
      },
    }
    local near_center = 0
    for _, e in ipairs(found) do
      local dx, dy = e.position.x - px, e.position.y - py
      if dx * dx + dy * dy <= (g.radius + 0.6) * (g.radius + 0.6) then
        near_center = near_center + 1
      end
    end
    assert(near_center >= 20, "祝融保底矿格数过少：" .. key .. " count=" .. tostring(near_center))
  end

  local function has(prefix)
    for k, v in pairs(seen) do
      if k:sub(1, #prefix) == prefix and v > 0 then
        return true
      end
    end
    return false
  end
  for _, theme in ipairs({ "earth", "vulcanus", "fulgora", "gleba" }) do
    for _, ore in ipairs({ "coal", "iron-ore", "copper-ore", "stone" }) do
      assert((seen[ore .. "@" .. theme] or 0) > 0, theme .. " 缺少混矿/煤矿 " .. ore)
    end
  end
  -- 初始 512×512 内专属矿受 Perlin 切片影响可能不出现（污染开地后会进入外圈），
  -- 这里直接用本局形状的矿层在对应主题扇区取样，验证矿种、富裕倍率与归属。
  local theme_dir = {}
  for i, name in ipairs(state.theme_order) do
    if i == 1 then theme_dir[name] = { -1, 1 }
    elseif i == 2 then theme_dir[name] = { 1, 1 }
    elseif i == 3 then theme_dir[name] = { 1, -1 }
    else theme_dir[name] = { -1, -1 } end
  end
  local function probe_layer(ore_name, theme, check_amount)
    local layer = assert(shape_obj.ore_layers[ore_name], "缺少矿层引用：" .. ore_name)
    local dir = theme_dir[theme]
    for step = 1, 8 do
      local radius = 160 + step * 160
      for ix = 0, 24 do
        for iy = 0, 24 do
          local px = dir[1] * (radius * ix / 24 + 64)
          local py = dir[2] * (radius * iy / 24 + 64)
          if shape_obj.theme_at(px, py) == theme and not shape_obj.in_spawn(px, py)
            and not shape_obj.water_at(px, py) then
            local x, y = math.floor(px), math.floor(py)
            local e = layer(x + 0.5, y + 0.5, { x = x, y = y })
            if e and e.name == ore_name then
              check_amount(e, x, y)
              return true
            end
          end
        end
      end
    end
    return false
  end
  local x5_ok = probe_layer("uranium-ore", "earth", function(e, x, y)
    local d = math.sqrt(x * x + y * y)
    local expected = (100 + 10 * d) * 5
    assert(math.abs(e.amount - expected) <= expected * 0.02 + 2,
      "铀矿层富裕不是 5 倍：got=" .. tostring(e.amount) .. " expect=" .. tostring(expected))
  end)
  assert(x5_ok, "本局形状在地球扇区找不到铀矿层样本")
  local x10_ok = probe_layer("scrap", "fulgora", function(e, x, y)
    local d = math.sqrt(x * x + y * y)
    local expected = (100 + 80 * d) * 8
    assert(math.abs(e.amount - expected) <= expected * 0.02 + 2,
      "废料层富裕不是 8 倍：got=" .. tostring(e.amount) .. " expect=" .. tostring(expected))
  end)
  assert(x10_ok, "本局形状在雷神扇区找不到废料层样本")

  -- 固定种子直接验证泉群层：候选点附近会出泉，储量符合原版默认/3 公式。
  local test_seed = 12345
  local layer = Shape.make_sulfur_layer(test_seed)
  local rng = game.create_random_generator(test_seed)
  local direct = 0
  local test_spots = 0
  for rx = -1, 1 do
    for ry = -1, 1 do
      for _, test_spot in ipairs(Shape.region_spots(test_seed, rx, ry)) do
        test_spots = test_spots + 1
        for x = math.floor(test_spot.x - 12), math.ceil(test_spot.x + 12) do
          for y = math.floor(test_spot.y - 12), math.ceil(test_spot.y + 12) do
            local e = layer(x + 0.5, y + 0.5, { x = x, y = y, random = rng })
            if e then
              direct = direct + 1
              assert(e.name == "sulfuric-acid-geyser", "泉群层矿种错误")
              local d = math.sqrt(x * x + y * y)
              local expected_mid = 0.75 * 80000 * 40 * (6 + d / 10000) * 3
              assert(e.amount > expected_mid * 0.5 and e.amount < expected_mid * 1.5, "泉群层储量公式错误")
            end
          end
        end
      end
    end
  end
  assert(direct > 0, "固定种子泉群层没有生成硫酸泉")
  logf("本局祝融硫泉候选点=" .. sulfur_spots .. " 已生成地图硫泉=" .. sulfur_count
    .. " 固定种子泉数=" .. direct .. "/" .. test_spots .. "簇")
  local natural_oil = 0
  for k, v in pairs(seen) do
    if k == "crude-oil@earth" then natural_oil = v end
  end
  assert(natural_oil > 1, "地球地形未生成天然原油井")

  -- 引擎原生 300% 纯石矿：用同一地图参数生成临时表面验证。
  local temp = game.create_surface("ore_native_probe", s.map_gen_settings)
  temp.request_to_generate_chunks({ 0, 0 }, 2)
  temp.force_generate_chunk_requests()
  assert(#temp.find_entities_filtered { type = "resource", name = "stone" } > 0, "原生 300% 石矿设置未生效")
  game.delete_surface(temp)

  logf("四主题贴图/煤矿分段/专属矿归属/天然石油石矿/硫酸泉(size=1/3)通过")
end

local function check_enemy_biomes(player, state)
  local s = game.surfaces.nauvis
  local shape_obj = assert(Generator.current_shape(), "shape 未绑定")
  local area = { { -256, -256 }, { 256, 256 } }
  local function theme_dir(theme)
    for i, name in ipairs(state.theme_order) do
      if name == theme then
        if i == 1 then return { -1, 1 }
        elseif i == 2 then return { 1, 1 }
        elseif i == 3 then return { 1, -1 }
        end
        return { -1, -1 }
      end
    end
    error("缺少地形主题：" .. tostring(theme))
  end

  local spawners = s.find_entities_filtered { area = area, type = "unit-spawner" }
  local other = 0
  for _, e in ipairs(spawners) do
    if shape_obj.theme_at(e.position.x, e.position.y) ~= "earth" then other = other + 1 end
    assert(e.name == "biter-spawner" or e.name == "spitter-spawner", "主图出现非地球虫巢：" .. e.name)
  end
  assert(other > 0, "其他地形没有自然虫巢")
  local function count_pods()
    return s.count_entities_filtered { name = Rules.PENTAPOD_NAMES }
  end
  assert(#s.get_territories() == 0 and #s.get_segmented_units() == 0 and count_pods() == 0,
    "科技完成前已有外星敌人")
  local v, g = state.waves.vulcanus, state.waves.gleba
  local function discover(name)
    player.force.technologies["planet-discovery-" .. name].researched = true
  end
  discover("fulgora")
  discover("aquilo")
  assert(not v.deadline and not g.deadline, "雷神或玄冥触发了预警")
  discover("vulcanus")
  assert(v.deadline == game.tick + 36000 and not g.deadline, "祝融计时错误")
  local tick = v.deadline
  Enemies.tick(state, tick - 1, shape_obj)
  assert(#s.get_territories() == 0 and #s.get_segmented_units() == 0, "祝融提前出虫")
  Enemies.tick(state, tick, shape_obj)
  assert(v.active and not v.deadline and count_pods() == 0, "祝融和句芒未独立开放")
  discover("gleba")
  assert(g.deadline == game.tick + 36000, "句芒计时错误")
  Enemies.tick(state, g.deadline - 1, shape_obj)
  assert(count_pods() == 0, "句芒提前出虫")
  Enemies.tick(state, g.deadline, shape_obj)
  local n = count_pods()
  assert(g.active and not g.deadline, "句芒未开放")
  for _, wave in ipairs({ v, g }) do
    for _, cell in pairs(wave.cells) do
      Enemies.on_chunk_ready(s, { x = cell.x * 128 + 64, y = cell.y * 128 + 64 }, shape_obj, state)
    end
  end
  assert(count_pods() == n and #s.get_segmented_units() == table_size(v.cells), "补刷遗漏或重复")

  -- 祝融地形：领地 + 撼地虫。
  local territories = s.get_territories()
  local units = s.get_segmented_units()
  assert(#territories >= 1, "祝融地形没有生成撼地虫领地")
  assert(#units >= 1, "祝融地形没有生成撼地虫")
  local guarded_numbers = {}
  for _, territory in ipairs(territories) do
    assert(territory.valid, "领地无效")
    assert(territory.visibility_condition == "always", "领地可见性不是 always：" .. tostring(territory.visibility_condition))
    local chunks = territory.get_chunks()
    assert(#chunks >= 1, "领地没有任何区块")
    for _, c in ipairs(chunks) do
      local px, py = c.x * 32 + 16, c.y * 32 + 16
      local th = shape_obj.theme_at(px, py)
      assert(th == "vulcanus", "领地包含非祝融地形区块：" .. c.x .. "," .. c.y .. " " .. tostring(th))
      assert(s.get_territory_for_chunk({ x = c.x, y = c.y }) == territory, "区块未归属对应领地")
    end
    local path = territory.get_patrol_path()
    assert(path and #path >= 1, "领地缺少巡逻路径")
    local guards = territory.get_segmented_units()
    assert(#guards >= 1, "领地没有撼地虫守卫")
    for _, u in ipairs(guards) do
      guarded_numbers[u.unit_number] = true
      assert(u.territory and u.territory.valid, "撼地虫领地引用无效")
    end
  end
  for _, u in ipairs(units) do
    assert(u.valid, "撼地虫无效")
    local name = u.prototype.name
    assert(name == "small-demolisher" or name == "medium-demolisher" or name == "big-demolisher",
      "非撼地虫分段单位：" .. tostring(name))
    assert(guarded_numbers[u.unit_number], "撼地虫未归属祝融领地")
  end

  -- 句芒地形：五足虫群落（wriggler / strafer / stomper，无虫巢）。
  local pentapods = s.find_entities_filtered {
    area = area,
    force = "enemy",
    name = Rules.PENTAPOD_NAMES,
  }
  local kinds = {}
  local stomper_count = 0
  for _, u in ipairs(pentapods) do
    assert(shape_obj.theme_at(u.position.x, u.position.y) == "gleba",
      "五足虫出现在非句芒地形：" .. u.name)
    if u.name:find("wriggler", 1, true) then kinds.wriggler = true end
    if u.name:find("strafer", 1, true) then kinds.strafer = true end
    if u.name:find("stomper", 1, true) then
      kinds.stomper = true
      stomper_count = stomper_count + 1
      assert(Enemies.stomper_allowed_at(u.position.x, u.position.y),
        "重踏虫出生距离小于 " .. tostring(Enemies.STOMPER_MIN_DISTANCE) .. "：" .. u.name)
    end
  end
  assert(#pentapods > 0, "句芒地形没有五足虫群落")
  assert(kinds.wriggler and kinds.strafer, "五足虫群落缺少 wriggler/strafer 系列")
  assert(Enemies.STOMPER_MIN_DISTANCE == Enemies.SPAWN_SAFE_RADIUS * 2
    and Enemies.STOMPER_MIN_DISTANCE == 320, "重踏虫出生最小距离未翻倍到 320")
  assert(not Enemies.stomper_allowed_at(319, 0) and Enemies.stomper_allowed_at(320, 0),
    "重踏虫出生距离边界判断错误")

  -- 四种地形都允许扩张。
  local function find_theme_pos(theme, name)
    local dir = theme_dir(theme)
    for _, r in ipairs({ 150, 180, 210, 120, 240 }) do
      local pos = s.find_non_colliding_position(name, { x = dir[1] * (r + 0.5), y = dir[2] * (r + 0.5) }, 24, 0.5)
      if pos and shape_obj.theme_at(pos.x, pos.y) == theme then
        return pos
      end
    end
  end
  local ev_name = defines.events.on_biter_base_built
  local function raise_base(entity)
    script.raise_event(ev_name, { entity = entity })
  end
  for _, theme in ipairs(state.theme_order) do
    local pos = assert(find_theme_pos(theme, "biter-spawner"), "缺少建巢测试点 " .. theme)
    local nest = assert(s.create_entity { name = "biter-spawner", position = pos, force = "enemy" })
    raise_base(nest)
    assert(nest.valid, theme .. " 地形扩张巢被误拆")
    nest.destroy()
  end
  logf("敌人分工（四地形建巢/独立预警/到期补刷/重踏虫最小距离）通过 nests="
    .. tostring(#spawners) .. " territories=" .. tostring(#territories) .. " demolishers=" .. tostring(#units)
    .. " pentapods=" .. tostring(#pentapods) .. " stompers=" .. tostring(stomper_count))
end

local function check_build_on_resources(player)
  local s, force = game.surfaces.nauvis, player.force
  local pos = { 16.5, 12.5 }
  local machine = "assembling-machine-2"
  local before = player.get_item_count(machine)
  local vulcanus = game.surfaces.vulcanus
  local site = assert(vulcanus.find_non_colliding_position(machine, {0,0}, 64, 1))
  local remote_coal = assert(vulcanus.create_entity{name="coal", position=site, amount=5000})
  local remote_machine = assert(vulcanus.create_entity{name=machine, position=site, force=force})
  raise_built(remote_machine, player)
  assert(remote_machine.valid and remote_coal.valid and player.get_item_count(machine)==before,
    "实际祝融星煤矿仍然禁建或误退款")
  remote_machine.destroy()
  remote_coal.destroy()
  for _, name in ipairs({ "copper-ore", "stone", "uranium-ore", "tungsten-ore", "calcite", "scrap",
      "crude-oil", "sulfuric-acid-geyser" }) do
    local ore = assert(s.create_entity { name = name, position = pos, amount = 10000 })
    local ent = assert(s.create_entity { name = machine, position = pos, force = force })
    raise_built(ent, player)
    assert(ent.valid and ore.valid and player.get_item_count(machine) == before, name .. " 上误拦截或误退款")
    ent.destroy()
    ore.destroy()
  end

  -- 中心是铁矿，只有建筑边角压煤。采掉这一格煤后原地重建。
  local iron = assert(s.create_entity { name = "iron-ore", position = pos, amount = 1000 })
  local coal = assert(s.create_entity { name = "coal", position = { 17.5, 13.5 }, amount = 25000 })
  local blocked = assert(s.create_entity { name = machine, position = pos, force = force })
  raise_built(blocked, player)
  assert(not blocked.valid and player.get_item_count(machine) == before + 1, "混合矿区边角压煤未拦截退款")
  coal.destroy()
  local ghost = assert(s.create_entity { name = "entity-ghost", inner_name = machine, position = pos, force = force })
  raise_built(ghost, player)
  assert(ghost.valid, "铁矿上的组装机幽灵被误删")
  ghost.destroy()
  local bot = assert(s.create_entity { name = "construction-robot", position = pos, force = force })
  local built = assert(s.create_entity { name = machine, position = pos, force = force })
  local ev = defines.events.on_robot_built_entity
  script.get_event_handler(ev) { name = ev, tick = game.tick, robot = bot, entity = built }
  assert(built.valid and iron.valid and bot.get_item_count(machine) == 0, "铁矿上机器人建造被误拦截或退款")
  built.destroy()
  bot.destroy()
  iron.destroy()
end

local function check_chest_destruction(player)
  local f = player.force
  local robots = f.technologies["construction-robotics"]
  local previous = robots.researched
  robots.researched = true
  local function check(surface, name, mode)
    local pos = assert(near_free_position(surface, name, { 7.5, 0.5 }, 18))
    assert(not surface.find_entity("coal", pos), "箱子测试点已有煤矿")
    local chest = assert(surface.create_entity { name = name, position = pos, force = f })
    assert(chest.insert { name = "iron-plate", count = 50 } == 50)
    if mode == "raid" then
      Sites.buildings(surface, pos, 1, true)
    elseif mode == "player" then
      chest.damage(5000, f, "explosion", player.character)
    else
      chest.die("enemy")
    end
    assert(not chest.valid and not surface.find_entity("coal", pos), "箱子被毁生成了煤矿：" .. name)
    local ghost = assert(surface.find_entity("entity-ghost", pos), "重建幽灵丢失：" .. name)
    assert(ghost.ghost_name == name)
    ghost.destroy()
    local rebuilt = assert(surface.create_entity { name = name, position = pos, force = f })
    raise_built(rebuilt, player)
    assert(rebuilt.valid, "箱子无法原地重建：" .. name)
    rebuilt.destroy()
  end
  check(game.surfaces.nauvis, "wooden-chest", "player")
  check(game.surfaces.nauvis, "storage-chest", "raid")
  check(game.surfaces.vulcanus, "requester-chest", "enemy")
  robots.researched = previous
end

local function check_behavior(player, state)
  local s = game.surfaces.nauvis
  local f = player.force
  check_build_on_resources(player)

  -- 煤矿上禁建：组装机被炸毁退款，传送带允许
  local coal = assert(s.find_entities_filtered { name = "coal", area = { { 130, 130 }, { 150, 150 } }, limit = 1 }[1],
    "找不到测试用煤矿")
  local coal_pos = coal.position
  local before = player.get_item_count("assembling-machine-2")
  local ent = s.create_entity { name = "assembling-machine-2", position = coal_pos, force = f }
  assert(ent, "无法在煤矿上创建测试建筑")
  raise_built(ent, player)
  assert(not ent.valid, "煤矿上违规建筑未被销毁")
  assert(player.get_item_count("assembling-machine-2") == before + 1, "煤矿上违规建筑未退款")
  local belt = s.create_entity { name = "transport-belt", position = coal_pos, force = f }
  assert(belt, "无法在煤矿上创建传送带")
  raise_built(belt, player)
  assert(belt.valid, "允许的传送带被误删")
  belt.destroy()

  -- 煤矿上可放武器（炮塔）；白名单建筑的所有品质均可放置，违规建筑按原品质退款。
  local function assert_allowed_on_coal(name, quality)
    local e = assert(s.create_entity { name = name, position = coal_pos, force = f, quality = quality },
      "无法在煤矿上创建 " .. name)
    raise_built(e, player)
    assert(e.valid, "煤矿上应允许放置 " .. name .. "（品质 " .. tostring(quality) .. "）")
    assert(e.quality.name == quality, "品质未保留：" .. name)
    e.destroy()
  end
  local weapon_names = {
    "gun-turret", "laser-turret", "flamethrower-turret", "artillery-turret",
    "rocket-turret", "tesla-turret", "railgun-turret",
  }
  for _, name in ipairs(weapon_names) do
    if prototypes.entity[name] then
      assert_allowed_on_coal(name, "normal")
      assert_allowed_on_coal(name, "legendary")
    end
  end
  local qualities = { "normal", "uncommon", "rare", "epic", "legendary" }
  local allowed_names = {
    "transport-belt", "underground-belt", "pipe", "pipe-to-ground", "pump",
    "small-electric-pole", "medium-electric-pole", "electric-mining-drill", "burner-mining-drill",
  }
  for _, q in ipairs(qualities) do
    for _, name in ipairs(allowed_names) do
      assert_allowed_on_coal(name, q)
    end
  end
  -- 允许建筑的传说品质蓝图幽灵不取消；违规建筑幽灵被清除。
  local allowed_ghost = assert(s.create_entity {
    name = "entity-ghost", inner_name = "transport-belt", position = coal_pos, force = f, quality = "legendary",
  }, "无法创建传说传送带幽灵")
  raise_built(allowed_ghost, player)
  assert(allowed_ghost.valid, "允许建筑的传说品质蓝图幽灵被误删")
  allowed_ghost.destroy()
  local denied_ghost = assert(s.create_entity {
    name = "entity-ghost", inner_name = "assembling-machine-2", position = coal_pos, force = f, quality = "epic",
  }, "无法创建违规建筑幽灵")
  raise_built(denied_ghost, player)
  assert(not denied_ghost.valid, "违规建筑的优质蓝图幽灵未被清除")
  -- 违规的传说组装机被炸毁后按传说品质退款。
  local function inventory_count(name, quality)
    local inv = player.get_main_inventory()
    local total = 0
    for i = 1, #inv do
      local stack = inv[i]
      if stack.valid_for_read and stack.name == name and stack.quality.name == quality then
        total = total + stack.count
      end
    end
    return total
  end
  local legendary_before = inventory_count("assembling-machine-2", "legendary")
  local legendary_ent = assert(s.create_entity {
    name = "assembling-machine-2", position = coal_pos, force = f, quality = "legendary",
  })
  raise_built(legendary_ent, player)
  assert(not legendary_ent.valid, "煤矿上传说组装机未被销毁")
  assert(inventory_count("assembling-machine-2", "legendary") == legendary_before + 1,
    "煤矿上传说组装机退款未保留传说品质")

  -- 太空/玄冥受限建筑；普通品质限制不存在，所有品质采矿机可放
  local pos = near_free_position(s, "crusher", { 8.5, -6.5 }, 12)
  assert(pos, "找不到测试空位")
  local crusher_count = player.get_item_count("crusher")
  local crusher = assert(s.create_entity { name = "crusher", position = pos, force = f })
  raise_built(crusher, player)
  assert(not crusher.valid, "太空建筑 crusher 未被拦截")
  assert(player.get_item_count("crusher") == crusher_count + 1, "crusher 未退款")
  local ghost = assert(s.create_entity { name = "entity-ghost", inner_name = "crusher", position = pos, force = f })
  raise_built(ghost, player)
  assert(not ghost.valid and player.get_item_count("crusher") == crusher_count + 1, "受限幽灵未清除或产生退款")

  local filled = player.insert { name = "stone", count = 100000 }
  local full = assert(s.create_entity { name = "assembling-machine-3", position = coal_pos, force = f, quality = "epic" })
  raise_built(full, player)
  assert(not full.valid and player.remove_item { name = "stone", count = filled } == filled)
  local function count_ground(position, name, quality)
    local count = 0
    for _, drop in ipairs(s.find_entities_filtered { position = position, radius = 12, type = "item-entity" }) do
      if drop.stack.name == name and drop.stack.quality.name == quality then count = count + drop.stack.count end
    end
    return count
  end
  assert(count_ground(coal_pos, "assembling-machine-3", "epic") == 1, "满包时煤矿上禁建退款丢失")
  local bot = assert(s.create_entity { name = "construction-robot", position = pos, force = f })
  local denied = assert(s.create_entity { name = "crusher", position = pos, force = f, quality = "rare" })
  local ev = defines.events.on_robot_built_entity
  script.get_event_handler(ev) { name = ev, tick = game.tick, robot = bot, entity = denied }
  local returned = bot.get_item_count { name = "crusher", quality = "rare" } + count_ground(pos, "crusher", "rare")
  assert(not denied.valid and returned == 1, "机器人受限建筑退款丢失或重复")
  bot.destroy()

  local cryo_pos = near_free_position(s, "cryogenic-plant", { 8.5, -8.5 }, 12)
  local cryo = assert(s.create_entity { name = "cryogenic-plant", position = cryo_pos, force = f })
  raise_built(cryo, player)
  assert(cryo.valid, "低温工厂成品应允许放置在地球")
  local foundry_pos = near_free_position(s, "foundry", { 9.5, -8.5 }, 12)
  local foundry = assert(s.create_entity { name = "foundry", position = foundry_pos, force = f })
  raise_built(foundry, player)
  assert(foundry.valid, "祝融专属配方建筑应忽略气压限制可放地球")
  cryo.destroy()
  foundry.destroy()

  -- 优质采矿机可正常放置（无品质限制）
  local drill_pos = near_free_position(s, "electric-mining-drill", { 10.5, -6.5 }, 12)
  local drill = s.create_entity { name = "electric-mining-drill", position = drill_pos, force = f, quality = "rare" }
  assert(drill, "无法创建优质采矿机")
  raise_built(drill, player)
  assert(drill.valid, "优质采矿机不应被销毁")
  drill.destroy()

  -- 受限配方在机器中被清空
  local recipe = f.recipes["quantum-processor"]
  recipe.enabled = true
  local machine_pos = near_free_position(s, "assembling-machine-3", { 11.5, -9.5 }, 12)
  local machine = assert(s.create_entity { name = "assembling-machine-3", position = machine_pos, force = f })
  assert(machine.set_recipe("quantum-processor"), "无法设置测试配方")
  raise_built(machine, player)
  assert(machine.get_recipe() == nil, "受限配方未被清空")
  machine.destroy()

  check_chest_destruction(player)

  -- 虫巢掉生鱼（含两种句芒虫巢）与杀虫奖励（基础倍率 1、不乘品质、撼地虫暂不计）。
  local coin_before = player.get_item_count("coin")
  local kills_before = storage.run.kill_income and storage.run.kill_income.total or 0
  local drop_pos = near_free_position(s, "biter-spawner", { 20.5, 0.5 }, 24)
  local spawner = assert(s.create_entity { name = "biter-spawner", position = drop_pos, force = "enemy" })
  assert(spawner.die(f, player.character), "测试虫巢击杀失败")
  assert(player.get_item_count("coin") == coin_before + 10, "撕咬虫巢击杀应奖励 10 金")
  local gpos = near_free_position(s, "gleba-spawner-small", { drop_pos.x + 8, drop_pos.y }, 12)
    or { x = drop_pos.x + 8, y = drop_pos.y }
  local gspawner = assert(s.create_entity { name = "gleba-spawner-small", position = gpos, force = "enemy" },
    "无法创建句芒虫巢")
  assert(gspawner.die(f, player.character), "测试句芒虫巢击杀失败")
  assert(player.get_item_count("coin") == coin_before + 10, "未列入赏金表的句芒小虫巢不应发金币")
  local spitter_pos = near_free_position(s, "spitter-spawner", { 32.5, 0.5 }, 24)
  local spitter_spawner = assert(s.create_entity { name = "spitter-spawner", position = spitter_pos, force = "enemy" })
  assert(spitter_spawner.die(f, player.character), "测试喷吐虫巢击杀失败")
  assert(player.get_item_count("coin") == coin_before + 20, "喷吐虫巢击杀应奖励 10 金")
  local worm_pos = near_free_position(s, "small-worm-turret", { 40.5, 0.5 }, 24)
  local small_worm = assert(s.create_entity { name = "small-worm-turret", position = worm_pos, force = "enemy" })
  assert(small_worm.die(f, player.character), "测试小型沙虫击杀失败")
  assert(player.get_item_count("coin") == coin_before + 22, "小型沙虫击杀应奖励 2 金")
  local stomper_pos = near_free_position(s, "small-stomper-pentapod", { 48.5, 0.5 }, 24)
  local small_stomper = assert(s.create_entity { name = "small-stomper-pentapod", position = stomper_pos, force = "enemy" })
  assert(small_stomper.die(f, player.character), "测试小型重踏虫击杀失败")
  assert(player.get_item_count("coin") == coin_before + 522, "小型重踏虫击杀应奖励 500 金")
  local medium_stomper_pos = near_free_position(s, "medium-stomper-pentapod", { 56.5, 0.5 }, 24)
  local medium_stomper = assert(s.create_entity {
    name = "medium-stomper-pentapod", position = medium_stomper_pos, force = "enemy",
  })
  assert(medium_stomper.die(f, player.character), "测试中型重踏虫击杀失败")
  assert(player.get_item_count("coin") == coin_before + 3022, "中型重踏虫击杀应奖励 2500 金")
  local big_stomper_pos = near_free_position(s, "big-stomper-pentapod", { 64.5, 0.5 }, 24)
  local big_stomper = assert(s.create_entity { name = "big-stomper-pentapod", position = big_stomper_pos, force = "enemy" })
  assert(big_stomper.die(f, player.character), "测试大型重踏虫击杀失败")
  assert(player.get_item_count("coin") == coin_before + 8022, "大型重踏虫击杀应奖励 5000 金")
  -- 危险矿场开启全部击杀奖励：小/中/大撼地虫 1000/5000/10000（整虫死亡结算一次）。
  local demolisher_before = coin_before + 8022
  local small_demolisher
  for _, unit in ipairs(s.get_segmented_units()) do
    if unit.valid and unit.prototype.name == "small-demolisher" then
      small_demolisher = unit
      break
    end
  end
  assert(small_demolisher, "找不到用于测试的小型撼地虫")
  small_demolisher.die(f, player.character)
  assert(player.get_item_count("coin") == demolisher_before + 1000, "小型撼地虫击杀应奖励 1000 金")
  KillRewards.on_segmented_death {
    segmented_unit = { valid = true, force = game.forces.enemy, prototype = { name = "medium-demolisher" } },
    cause = player.character,
  }
  assert(player.get_item_count("coin") == demolisher_before + 6000, "中型撼地虫击杀应奖励 5000 金")
  KillRewards.on_segmented_death {
    segmented_unit = { valid = true, force = game.forces.enemy, prototype = { name = "big-demolisher" } },
    cause = player.character,
  }
  assert(player.get_item_count("coin") == demolisher_before + 16000, "大型撼地虫击杀应奖励 10000 金")
  local total_before_mobile = player.get_item_count("coin")
  -- 主框架坚决禁止可移动的撕咬虫/喷吐虫击杀奖励（小/中/大/巨兽均不发金币）。
  for _, name in ipairs({
    "small-biter", "medium-biter", "big-biter", "behemoth-biter",
    "small-spitter", "medium-spitter", "big-spitter", "behemoth-spitter",
  }) do
    local pos = near_free_position(s, name, { 72.5, 0.5 }, 24)
    local bug = assert(s.create_entity { name = name, position = pos, force = "enemy" }, "无法创建测试虫 " .. name)
    assert(bug.die(f, player.character), "测试可移动虫击杀失败 " .. name)
    assert(player.get_item_count("coin") == total_before_mobile, "可移动虫子不应发金币：" .. name)
  end
  assert(storage.run.kill_income and storage.run.kill_income.total == kills_before + 24022,
    "kill_income 统计不正确：" .. tostring(storage.run.kill_income and storage.run.kill_income.total))

  -- 填埋场上铺精炼混凝土会变成蓝色精炼混凝土
  local concrete_pos = near_free_position(s, "character", { 4.5, -6.5 }, 16)
  assert(concrete_pos, "找不到混凝土测试空位")
  local tx, ty = math.floor(concrete_pos.x), math.floor(concrete_pos.y)
  s.set_tiles({ { name = "landfill", position = { x = tx, y = ty } } }, true, false, false)
  local evt = defines.events.on_player_built_tile
  script.get_event_handler(evt) {
    name = evt,
    tick = game.tick,
    player_index = player.index,
    surface_index = s.index,
    item = { name = "refined-concrete" },
    tiles = { { position = { x = tx, y = ty }, old_tile = { name = "landfill" }, new_tile = { name = "refined-concrete" } } },
  }
  assert(s.get_tile(tx, ty).name == "blue-refined-concrete", "填埋场精炼混凝土转换未生效")

  logf("仅煤矿禁建/混合矿区/其他资源放行/炮塔武器/全品质/气压建筑限制/受限配方/炸箱无煤与原地重建/虫巢掉鱼/杀虫奖励/填埋混凝土通过")
end

local lab
local function prepare_mining(f)
  local state = storage.run.danger_ore
  local t = f.technologies
  for name, tech in pairs(t) do
    if tech.enabled and not tech.prototype.hidden and tech.prototype.max_level < 4294967295
        and name ~= "atomic-bomb" and not name:match("^mining%-productivity") then
      tech.researched = true
    end
  end
  assert(state.mining_remaining == 1, "应只剩最后一项有限科技：" .. tostring(state.mining_remaining))
  local first = t["mining-productivity-1"]
  assert(f.add_research(first) and not f.current_research, "空队列未拦截采矿产能")
  local evt = defines.events.on_research_queued
  script.get_event_handler(evt){name=evt, tick=game.tick, force=f, research=first, player_index=1}
  assert(state.mining_notice_player==1 and state.mining_notice_tick==game.tick, "未向操作玩家提示")
  assert(f.add_research("atomic-bomb"))
  f.research_progress=0.4
  assert(f.add_research(first) and #f.research_queue==1 and f.current_research.name=="atomic-bomb")
  assert(math.abs(f.research_progress-0.4)<1e-6, "误改其他科技进度")
  f.research_queue={}
  t["atomic-bomb"].researched=true
  assert(state.mining_remaining==0 and not t["mining-productivity-3"].researched)
  assert(f.add_research(first) and f.current_research==first)
  f.research_progress=0.35
  t["atomic-bomb"].researched=false
  assert(state.mining_remaining==1 and not f.current_research and math.abs(first.saved_progress-0.35)<1e-6,
    "撤回有限科技后研究未中止或已投入进度丢失")
  t["atomic-bomb"].researched=true
  local s = game.surfaces.nauvis
  lab = assert(s.create_entity{name="lab",position={32.5,32.5},force=f})
end

local function check_mining(f)
  local levels = MapEconomy.mining_levels(f)
  assert(math.abs(f.mining_drill_productivity_bonus-levels*0.1)<1e-6,
    "采矿产能等级与实际加成不符 "..levels.." / "..f.mining_drill_productivity_bonus)
  assert(MapEconomy.mining_bonus(f)==levels*10)
  if levels>=4 then
    f.reset_technology_effects()
    assert(math.abs(f.mining_drill_productivity_bonus-0.4)<1e-6 and MapEconomy.mining_bonus(f)==40)
    logf("有限科技门槛、队列拦截、撤销、进度保留、实验室采矿产能 1～4 级和金币收益通过")
    return true
  end
  if not f.current_research then
    local tech=f.technologies["mining-productivity-"..math.min(levels+1,3)]
    lab.clear_items_inside()
    for _,pack in pairs(tech.research_unit_ingredients) do
      assert(lab.insert{name=pack.name,count=4}>0)
    end
    assert(f.add_research(tech) and f.current_research==tech)
    if levels==0 then assert(math.abs(f.research_progress-0.35)<1e-6) end
  end
  lab.energy=100000
  f.research_progress=0.9999999999
end

local function check_panel_and_queue(player, state)
  local s = game.surfaces.nauvis
  local terra = state.terra
  assert(#terra.queue == 64, "开地前前沿队列应为 64 块，实际 " .. tostring(#terra.queue))

  -- 远处被雷达/命令生成的黑暗区块（不邻接已开发区）不应入队、不应有标记。
  s.request_to_generate_chunks({ 400, 16 }, 0)
  s.force_generate_chunk_requests()
  assert(s.is_chunk_generated({ 12, 0 }), "远处圈外区块未生成")
  assert(s.get_tile(384, 0).name == "out-of-map" and s.get_tile(415, 31).name == "out-of-map",
    "远处圈外区块未置为虚空")
  assert(not Terraforming.is_frontier(state, 12, 0), "非相邻黑暗区块被错误标记入队")
  assert(#terra.queue == 64, "非相邻黑暗区块改变了待解锁队列")
  -- 半径 8 请求时生成的 (8,8) 角落区块同样不与已开发区 4 邻接，不应入队。
  assert(not Terraforming.is_frontier(state, 8, 8), "对角黑暗区块被错误标记入队")
  -- 边界外相邻前沿区块 (8,0) 已在队列中并带污染标记。
  assert(Terraforming.is_frontier(state, 8, 0), "相邻黑暗区块 (8,0) 未进入前沿队列")

  local info = Terraforming.get_info()
  assert(info.threshold == 400 and info.next_threshold == 404 and info.cap == 15000, "面板阈值信息错误")
  assert(info.unlocked == 0 and info.queued == 64 and #info.rows == 8 and info.remaining == 56,
    "面板队列信息错误")
  assert(info.rows[1].cx == -272 and info.rows[1].cy == -240, "面板区块坐标错误")

  -- 顶栏按钮与面板
  Topbar.update_displays(player)
  local raid = assert(top_button(player, "raid"), "启用突袭应有独立按钮")
  assert(raid.caption == "[img=entity/medium-biter]  80:00" and Panels.has_screen("raid"))
  assert(top_button(player, "income").caption:match("^%[img=item/coin%]%d+/m$"), "收益按钮刷新后缺少金币图标")
  send_gui_click(player, raid)
  assert(Panels.get_open_panel(player) == "raid" and raid.toggled)
  assert(Panel.parts(Panel.get(player)).content.sf_raid.timer.caption:find("开局保护", 1, true))
  Panels.resize(player)
  assert(Panel.parts(Panel.get(player)).content.sf_raid.timer.valid)
  send_gui_click(player, raid)
  assert(not Panel.get(player) and not raid.toggled)
  local btn = top_button(player, "danger_threshold")
  assert(btn and btn.caption == "阈值 400", "顶栏按钮未显示当前阈值或重复绘制图标")
  send_gui_click(player, btn)
  local frame = Panel.get(player)
  assert(frame and frame.tags.panel_id == "danger_threshold", "开地阈值面板未打开")
  local parts = Panel.parts(frame)
  assert(not parts.content.sf_raid, "开地阈值面板不应再嵌入突袭")
  local label = parts.content.sf_danger_threshold_row.sf_danger_threshold
  assert(label and label.caption == "400", "面板当前阈值错误")
  local row = parts.content.sf_danger_chunk_1
  assert(row and row.caption:find("-272, -240", 1, true), "面板未显示相邻黑暗区块行")
  send_gui_click(player, row)
  assert(player.controller_type == defines.controllers.remote, "点击区块行未移动视角")
  player.set_controller { type = defines.controllers.character, character = player.character }
  Panels.close(player)

  -- 场景页「当前地图」专属正文
  Topbar.update_displays(player)
  send_gui_click(player, top_button(player, "scene"))
  local scene_frame = Panel.get(player)
  assert(scene_frame and scene_frame.tags.panel_id == "scene", "场景面板未打开")
  local scene_parts = Panel.parts(scene_frame)
  assert(scene_parts.content.sf_map_danger_credit, "场景页缺少危险矿场来源致谢")
  local advice = scene_parts.content.sf_map_danger_siting.children[2].caption
  local shape = Generator.current_shape()
  local compass = {}
  for _, p in ipairs({ { -180, 180, "西南" }, { 180, 180, "东南" }, { 180, -180, "东北" }, { -180, -180, "西北" } }) do
    compass[shape.theme_at(p[1], p[2])] = p[3]
  end
  assert(advice:find("雷神（" .. compass.fulgora .. "）和地球（" .. compass.earth .. "）地形建厂", 1, true)
    and advice:find("600 秒后，祝融地形（" .. compass.vulcanus .. "）会出现撼地虫", 1, true)
    and advice:find("600 秒后，句芒地形（" .. compass.gleba .. "）会出现五足虫", 1, true), "选址建议与地形不符")
  for _, name in ipairs({ "sf_map_danger_terrain", "sf_map_danger_build", "sf_map_danger_terraforming", "sf_map_danger_raid",
    "sf_map_danger_economy" }) do
    assert(scene_parts.content[name], "场景页缺少危险矿场区块：" .. name)
  end
  assert(scene_parts.controls and scene_parts.controls.sf_scene_tabs, "场景页双标签缺失")
  send_gui_click(player, top_button(player, "scene"))
  assert(not Panel.get(player), "场景面板未关闭")

  -- 给相邻前沿区块 (8,0) 加污染；远处 (12,0) 也加高污染，验证只有前沿会解锁。
  s.pollute({ x = 256, y = 0 }, 500)
  s.pollute({ x = 400, y = 0 }, 5000)
  logf("污染开地/前沿标记/面板/顶栏按钮通过")
end

local function check_unlocked(player, state)
  local s = game.surfaces.nauvis
  local terra = state.terra
  assert(terra.unlocked == 1, "开地计数错误 " .. tostring(terra.unlocked))
  assert(terra.min_pollution == 404, "开地阈值未 +4：" .. tostring(terra.min_pollution))
  for _, entry in ipairs(terra.queue) do
    assert(not (entry.x == 256 and entry.y == 0), "已解锁区块未从队列移除")
    assert(not (entry.x == 384 and entry.y == 0), "非相邻远处区块不应入队")
  end
  assert((state.gen_queue or {}) and #state.gen_queue == 0, "区块生成队列未完成")
  assert(s.get_tile(256, 0).name ~= "out-of-map" and s.get_tile(287, 31).name ~= "out-of-map",
    "解锁区块仍为虚空")
  assert(Terraforming.is_developed(state, 8, 0) and not Terraforming.is_frontier(state, 8, 0),
    "解锁区块状态错误")
  -- 新前沿 (9,0) 自动生成虚空、带标记并进入队列；旧远处 (12,0) 仍无标记。
  assert(s.is_chunk_generated({ 9, 0 }), "新前沿区块 (9,0) 未生成")
  assert(Terraforming.is_frontier(state, 9, 0), "新前沿区块 (9,0) 未入队")
  assert(s.get_tile(288, 0).name == "out-of-map" and s.get_tile(319, 31).name == "out-of-map",
    "新前沿区块未置为虚空")
  assert(#terra.queue == 64, "解锁后前沿队列数量错误 " .. tostring(#terra.queue))
  assert(not Terraforming.is_frontier(state, 12, 0), "远处高污染区块被错误入队")
  assert(s.get_tile(384, 0).name == "out-of-map" and s.get_tile(415, 31).name == "out-of-map",
    "远处高污染区块不应被解锁")
  local info = Terraforming.get_info()
  assert(info.threshold == 404 and info.next_threshold == 408 and info.unlocked == 1, "解锁后面板信息错误")

  -- 验证所有队列区块都与已开发区相邻、带有效标记；(9,0) 标记存在。
  local new_entry
  for _, entry in ipairs(terra.queue) do
    local cx, cy = math.floor(entry.x / 32), math.floor(entry.y / 32)
    assert(not Terraforming.is_developed(state, cx, cy), "队列中包含已开发区块")
    assert((Terraforming.is_developed(state, cx + 1, cy) or Terraforming.is_developed(state, cx - 1, cy)
      or Terraforming.is_developed(state, cx, cy + 1) or Terraforming.is_developed(state, cx, cy - 1)),
      "队列区块不与已开发区相邻：" .. cx .. "," .. cy)
    assert(entry.obj and entry.obj.valid, "队列区块缺少污染标记")
    if cx == 9 and cy == 0 then new_entry = entry end
  end
  assert(new_entry, "新前沿 (9,0) 缺少队列条目")
  assert(tostring(new_entry.obj.text):find("/ 404", 1, true), "新前沿标记文本错误：" .. tostring(new_entry.obj.text))

  -- 10 个前沿区块污染为 900..810：面板只显示前 8 个并提示剩余 56 个，按污染降序。
  local picked = {}
  for i = 1, #terra.queue do
    local entry = terra.queue[i]
    if #picked < 10 then
      local amount = 900 - (#picked) * 10
      s.set_pollution({ x = entry.x, y = entry.y }, amount)
      entry.pollution = amount
      picked[#picked + 1] = entry
    end
  end
  assert(#picked == 10, "前沿区块数量不足 10")
  local top = Terraforming.get_info()
  assert(#top.rows == 8 and top.remaining == #terra.queue - 8 and top.queued == #terra.queue,
    "前 8 个/剩余数量错误")
  assert(top.rows[1].pollution == 900 and top.rows[8].pollution == 830, "面板前 8 污染值错误")
  for i = 2, #top.rows do
    assert(top.rows[i - 1].pollution >= top.rows[i].pollution, "面板未按污染降序排序")
  end
  logf("污染解锁/前沿扩张/阈值递增/区块生成/前 8 排序与剩余提示通过")
end

local function check_fish_drops(player)
  local s = game.surfaces.nauvis
  local fish_total = 0
  for _, e in ipairs(s.find_entities_filtered { name = "item-on-ground", area = { { 0, -32 }, { 64, 64 } } }) do
    if e.stack and e.stack.name == "raw-fish" then
      fish_total = fish_total + e.stack.count
    end
  end
  assert(fish_total >= 10, "两种虫巢应各掉 5 条生鱼，实际 " .. tostring(fish_total))
end

local function check_new_run(player)
  check_early_chunks(2)
  local state = storage.run and storage.run.danger_ore
  assert(state and state.run_id == storage.run.id, "同图重开后缺少新状态")
  assert(storage.run.id > old_run_id, "周目未递增")
  for _, wave in pairs(state.waves) do
    assert(not wave.deadline and not wave.active, "跨局残留外星敌人状态")
  end
  assert(#game.surfaces.nauvis.get_territories() == 0 and #game.surfaces.nauvis.get_segmented_units() == 0,
    "跨局残留撼地虫领地或单位")
  local s = game.surfaces.nauvis
  assert(state.terra.min_pollution == 400 and state.terra.unlocked == 0 and #state.terra.queue == 64,
    "同图重开后开地状态未重置")
  assert(#(state.gen_queue or {}) == 0, "同图重开后生成队列未清空")
  local spawn = player.force.get_spawn_position(s)
  assert(spawn.x == 0.5 and spawn.y == 0.5, "同图重开出生点错误")
  local oil = s.find_entity("crude-oil", { -11.5, 0.5 })
  assert(oil and oil.amount == 3000000, "同图重开出生油井错误")
  local markets = s.find_entities_filtered { name = "market", position = spawn, radius = 12 }
  assert(#markets == 1, "同图重开出生市场数量错误")
  assert(math.abs(markets[1].position.x - 0.5) < 0.01 and math.abs(markets[1].position.y - 0.5) < 0.01,
    "同图重开出生市场不在中央")
  assert(game.difficulty_settings.technology_price_multiplier == 10 and s.ignore_surface_conditions == true,
    "同图重开设置错误")
  assert(player.force.technologies["military"].researched == true, "同图重开军工学未保持已研究")
  assert(storage.run.danger_ore.mining_remaining>0 and MapEconomy.mining_levels(player.force)==0
    and player.force.mining_drill_productivity_bonus==0, "同图重开采矿产能未重置")
  assert(player.force.technologies["planet-discovery-vulcanus"].saved_progress == 0.8, "重开未重置发现科技进度")
  local f = player.force
  local discovery = f.technologies["planet-discovery-vulcanus"]
  f.technologies["space-platform-thruster"].researched = true
  assert(f.add_research(discovery) and f.research_progress == 0.8, "开始研究时没有应用折扣")
  f.research_progress = 0.87
  f.cancel_current_research()
  assert(f.add_research(discovery) and f.research_progress == 0.87, "继续研究时进度异常")
  assert(math.abs(game.map_settings.enemy_evolution.pollution_factor - 0.00000018) < 1e-12,
    "同图重开污染进化系数未保持默认的 1/5")
  check_planets()
  -- 上一局解锁/远处生成的区块已清掉；初始前沿环本身仍会重新生成。
  assert(not s.is_chunk_generated({ 9, 0 }) and not s.is_chunk_generated({ 12, 0 }),
    "同图重开后旧区块仍存在")
  assert(s.get_tile(256, 0).name == "out-of-map", "同图重开后旧解锁区块未恢复虚空")
  logf("同图重开（周目递增/状态清零/星球与市场重建）通过")
end

local function check_restore(player)
  assert(Maps.active_id() == "expanse", "未切回以物换地")
  assert(not storage.run.danger_ore, "切回后仍残留危险矿场状态")
  assert(game.difficulty_settings.technology_price_multiplier == 1, "离场未恢复科研倍率")
  assert(player.force.technologies["planet-discovery-aquilo"].saved_progress == 0, "星球发现进度串到以物换地")
  local s = game.surfaces.nauvis
  -- 以物换地自己也会把新地星的 ignore_surface_conditions 设为 true；这里核对状态确实已切换到以物换地。
  assert(game.surfaces.expanse_source ~= nil, "未切换到以物换地状态")
  assert(s.ignore_surface_conditions == true, "以物换地的新地星表面条件设置缺失")
  local f = player.force
  assert(f.manual_mining_speed_modifier == 0 and f.manual_crafting_speed_modifier == 0, "离场未恢复手工速度修正")
  assert(f.technologies["military"].researched == false, "离场未恢复军工学研究状态")
  -- 切回以物换地后，以物换地自己的 main.lua 会把全局污染进化系数设为 6e-7。
  assert(math.abs(game.map_settings.enemy_evolution.pollution_factor - 0.0000006) < 1e-12,
    "切回以物换地后污染进化系数错误：actual=" .. tostring(game.map_settings.enemy_evolution.pollution_factor))
  assert(math.abs(f.character_running_speed_modifier) < 1e-6 and f.character_inventory_slots_bonus == 0,
    "离场未恢复跑速/背包")
  local a = game.surfaces.aquilo
  local amgs = a.map_gen_settings
  assert(amgs.width >= 2000000 and amgs.height >= 2000000, "离场后玄冥尺寸错误")
  for cname, fsr in pairs(amgs.autoplace_controls) do
    local control = prototypes.autoplace_control[cname]
    if control and control.category == "resource" then
      assert(fsr.frequency == 1 and fsr.size == 1 and fsr.richness == 1, "离场未恢复玄冥资源控制：" .. cname)
    end
  end
  local aase = amgs.autoplace_settings and amgs.autoplace_settings.entity
  if aase and aase.settings then
    for ename, entry in pairs(aase.settings) do
      local proto = prototypes.entity[ename]
      if proto and proto.type == "resource" then
        assert(entry.frequency == 1 and entry.size == 1 and entry.richness == 1, "离场未恢复玄冥实体资源：" .. ename)
      end
    end
  end
  local v = game.surfaces.vulcanus
  local vmgs = v.map_gen_settings
  assert(vmgs.width == 80 and vmgs.height == 80, "以物换地应把祝融限为 80×80")
  for _, key in ipairs({ "vulcanus_coal", "calcite", "tungsten_ore", "sulfuric_acid_geyser" }) do
    check_control("vulcanus", key, 1, 1, 1)
  end
  check_control("fulgora", "scrap", 1, 1, 1)
  check_control("fulgora", "fulgora_islands", 1, 1, 1)
  check_control("gleba", "gleba_enemy_base", 1, 1, 1)
  logf("切回以物换地（全局设置/星球尺寸与资源控制恢复）通过")
end

local function prepare_raids()
  local run = storage.run
  local state, r = run.danger_ore, run.raid
  local cfg, s = Maps.active().raid, game.surfaces.nauvis
  assert(r and r.protection == 3600 and r.left == 1200 and cfg.interval == 1200)
  local block = {x=256,y=0}
  Terraforming.roll_raid(run, block, 1)
  assert(#state.terra.extra_raids == 0, "保护期不能积攒突袭")
  s.request_to_generate_chunks({144,16},4)
  s.force_generate_chunk_requests()
  s.set_pollution(block,500)
  for i,dark in ipairs(state.terra.queue) do
    if dark.x==block.x and dark.y==block.y then state.terra.index=i break end
  end
end

local function check_raids()
  local run, s = storage.run, game.surfaces.nauvis
  local state, r, cfg = run.danger_ore, run.raid, Maps.active().raid
  local ctx = {surface=s}
  local block = {x=256,y=0}
  assert(#state.terra.extra_raids==0 and not cfg.allow_unit(ctx,"small-demolisher")
    and not cfg.allow_unit(ctx,"small-strafer-pentapod"))
  -- 打通测试走廊，排除不同地形种子对寻路的影响。
  local tiles={}
  for x=10,287 do for y=8,56 do
    if x<256 or y<32 then tiles[#tiles+1]={name="grass-1",position={x,y}} end
  end end
  s.set_tiles(tiles,true,true,true)
  s.set_pollution({240,16},2000) -- 开地后成为内地
  s.set_pollution({288,16},300) -- 未开暗区
  s.set_pollution({272,16},105.2)
  s.set_pollution({240,48},105.8)
  local p=cfg.positions(ctx)[1]
  assert(p.x==240 and p.y==48,"应按边缘已开区块的原始污染值选点")
  s.set_pollution({272,16},105.8)
  local seen={}
  for _=1,64 do
    p=cfg.positions(ctx)[1]
    assert(p.x==240 or p.x==272)
    seen[p.x]=true
  end
  assert(seen[240] and seen[272],"同污染未随机抽取")
  s.set_pollution({272,16},100)
  r.protection,r.left,r.ticks=0,61,59
  Terraforming.roll_raid(run,block,6)
  assert(#state.terra.extra_raids==0)
  Terraforming.roll_raid(run,block,5)
  assert(#state.terra.extra_raids==1)
end

local function run_stage1(player)
  check_early_chunks(1)
  local state = storage.run.danger_ore
  check_basic(player)
  check_planets()
  check_terrain_and_resources(player, state)
  check_enemy_biomes(player, state)
  check_behavior(player, state)
  check_panel_and_queue(player, state)
end

Event.on_nth_tick(1, function()
  local ok, err = xpcall(function()
    if stage == 0 then
      if game.tick >= 30 and Reset.get_state() == "idle" then
        start_tick = game.tick
        run_before = storage.run.id
        assert(Reset.begin("danger_ore"))
        stage = 1
      end
    elseif stage == 1 then
      if Reset.get_state() == "idle" and storage.run.id > run_before then
        local player = game.players[1]
        run_stage1(player)
        stage = 2
      else
        wait_or_fail()
      end
    elseif stage == 2 then
      local state = storage.run and storage.run.danger_ore
      if state and state.terra.unlocked >= 1 and (#(state.gen_queue or {}) == 0) and Reset.get_state() == "idle" then
        local player = game.players[1]
        assert(player.force.is_chunk_charted(game.surfaces.nauvis, { x = -5, y = -9 }),
          "前沿区块的污染数值标记未在地图上显示")
        check_unlocked(player, state)
        check_fish_drops(player)
        -- 跳到封顶前一块，连续两次走真实污染解锁，再带着未完成的生成队列重开。
        local terra = state.terra
        terra.unlocked = 3649
        terra.min_pollution = Rules.MIN_POLLUTION + terra.unlocked * terra.increment
        assert(terra.min_pollution == 14996 and Terraforming.get_info().next_threshold == 15000)
        terra.index = 1
        game.surfaces.nauvis.set_pollution(terra.queue[1], 20000)
        stage = "cap"
      else
        wait_or_fail()
      end
    elseif stage == "cap" or stage == "over_cap" then
      local terra = storage.run.danger_ore.terra
      local info = Terraforming.get_info()
      assert(info.threshold == 15000 and info.next_threshold == 15000 and info.cap == 15000, "污染封顶错误")
      if stage == "cap" then
        assert(terra.unlocked == 3650, "第 3650 块未封顶")
        terra.index = 1
        game.surfaces.nauvis.set_pollution(terra.queue[1], 20000)
        stage = "over_cap"
      else
        assert(terra.unlocked == 3651, "封顶后未继续开地")
        logf("污染门槛 400 → 404，第 3650 块封顶 15000，封顶后仍可开地")
        prepare_mining(game.forces.player)
        start_tick=game.tick
        stage="mining"
      end
    elseif stage=="mining" then
      assert(game.tick-start_tick<1000, "采矿产能实验室研究超时")
      if check_mining(game.forces.player) then
        old_run_id = storage.run.id
        assert(Reset.begin("danger_ore"))
        start_tick = game.tick
        stage = 3
      end
    elseif stage == 3 then
      if Reset.get_state() == "idle" and storage.run.id > old_run_id then
        local player = game.players[1]
        check_new_run(player)
        prepare_raids()
        start_tick=game.tick
        stage="raid_open"
      else
        wait_or_fail()
      end
    elseif stage=="raid_open" then
      local state=storage.run.danger_ore
      if state.terra.unlocked==1 and not Generator.has_pending_jobs() then
        check_raids()
        stage="raid_regular"
      else wait_or_fail() end
    elseif stage=="raid_regular" then
      local r=storage.run.raid
      if r.lock then
        assert(r.lock.points[1].x==240 and r.left==60 and not r.regular_due)
        game.surfaces.nauvis.set_pollution({272,16},350)
        assert(#storage.run.danger_ore.terra.extra_raids==1)
        r.left,r.ticks=1,59
        stage="raid_first"
      else wait_or_fail() end
    elseif stage=="raid_first" then
      local r=storage.run.raid
      assert(r.number==1 and r.left==1200 and next(r.units))
      for _,entry in pairs(r.units) do assert(entry.entity.position.x<256) end
      r.ticks=59
      stage="raid_bonus"
    elseif stage=="raid_bonus" then
      local r=storage.run.raid
      if r.lock then
        assert(r.regular_due and r.left==60 and r.lock.points[1].x==272 and r.lock.points[1].y==16)
        assert(#storage.run.danger_ore.terra.extra_raids==0)
        local player=game.players[1]
        Topbar.update_displays(player)
        local raid = top_button(player,"raid")
        assert(raid.caption=="[img=entity/medium-biter]  01:00")
        send_gui_click(player,raid)
        local box=Panel.parts(Panel.get(player)).content.sf_raid
        assert(box.timer.caption:find("额外突袭",1,true) and box.regular.visible and #box.links.children==1)
        send_gui_click(player,box.links.children[1])
        assert(player.controller_type==defines.controllers.remote)
        player.set_controller{type=defines.controllers.character,character=player.character}
        Panels.close(player)
        r.left,r.ticks=1,59
        stage="raid_complete"
      else wait_or_fail() end
    elseif stage=="raid_complete" then
      local r=storage.run.raid
      assert(r.number==2 and r.left==1198 and not r.regular_due,"额外波重置了定时波")
      logf("20 分钟定时突袭、边缘选址、5% 开地额外波、保护、锁点、排队及定位通过")
      run_before = storage.run.id
      assert(Reset.begin("expanse"))
      start_tick = game.tick
      stage = 4
    elseif stage == 4 then
      if Reset.get_state() == "idle" and storage.run.id > run_before then
        local r = assert(storage.run.raid)
        assert(not storage.run.danger_ore and not r.lock and not r.regular_due and r.number == 0)
        assert(r.protection == 14400 and r.left == 600 and Panels.has_screen("raid"))
        assert(top_button(game.players[1], "raid").caption == "[img=entity/medium-biter]  250:00")
        check_restore(game.players[1])
        logf("全部通过")
        script.finish_test(true)
      else
        wait_or_fail()
      end
    end
  end, debug.traceback)
  if not ok then
    log("[danger_ore] 失败 " .. tostring(err))
    script.finish_test(false)
  end
end)

return {}
