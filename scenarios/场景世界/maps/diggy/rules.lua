-- Diggy：纯规则常量。运行状态一律放 storage.run.diggy。
local Rules = {}

Rules.ID = "diggy"
Rules.VERSION = 1
Rules.CHUNK_SIZE = 32
Rules.DIG_BUDGET = 128
Rules.CARVE_BUDGET = 16
Rules.COLLAPSE_FILL_BUDGET = 4
Rules.SPAWN_RADIUS = { nauvis = 12, vulcanus = 10, gleba = 10, fulgora = 10, aquilo = 10 }
Rules.PLANET_ORDER = { "nauvis", "vulcanus", "gleba", "fulgora", "aquilo" }
Rules.ALIEN_RESOURCE_SCALE = { frequency = 0.17, size = 0.17, richness = 0.17 }
Rules.INFINITE_MIN_DISTANCE = 80
Rules.INFINITE_MAX_DISTANCE = 112
Rules.INFINITE_AMOUNT = 300000
Rules.SPECIAL_CHANCE = 0.006

-- §2.6 定点应力常量。强度均为百分之一，开放度核为 1e6 量化整数。
-- 支撑判定改为“避雷针式硬圆”：2×2 单元中心到实体中心距离 <= 支撑半径即贡献全额强度。
Rules.STRESS = {
  BASE_RADIUS = 4,
  MAX_SUPPORT_RADIUS = 13,
  MAX_RADIUS = 13,
  -- 开放度核向量半径（保持与 Lean kernel 向量一致；应力不再按支撑半径采样核）。
  RADII = { 4, 5, 6, 7, 8, 10 },
  MICRO = 1000000,
  LOAD_CENTI = 400,
  NEAR_CENTI = 330,
  COLLAPSE_CENTI = 357,
  DELAY_TICKS = 150,
  SPREAD_FACTOR = 16,
  DIRTY_BUDGET = 8,
  COLLAPSE_BUDGET = 1,
  -- 句芒星无需支撑，不参与应力/塌方/热区流程。
  EXEMPT_SURFACES = { gleba = true },
  -- 品质 0..4 = 普通/精良/稀有/史诗/传说（Factorio 实际 quality.level 0/1/2/3/5 由 Stress 映射）。
  SUPPORT = {
    ["stone-wall"] = { radii = { 7, 8, 9, 11, 13 }, strengths = { 80, 95, 110, 140, 180 } },
    ["small-electric-pole"] = { radii = { 4, 5, 6, 7, 8 }, strengths = { 80, 85, 90, 100, 110 } },
    ["medium-electric-pole"] = { radii = { 5, 6, 7, 8, 9 }, strengths = { 80, 90, 100, 115, 130 } },
    ["big-electric-pole"] = { radii = { 6, 7, 8, 10, 11 }, strengths = { 80, 100, 120, 150, 180 } },
    substation = { radii = { 5, 6, 7, 8, 10 }, strengths = { 80, 90, 100, 115, 140 } },
    gate = { radii = { 4, 5, 6, 7, 8 }, strengths = { 80, 85, 90, 95, 100 } },
    market = { radii = { 5 }, strengths = { 150 } },
    ["nuclear-reactor"] = { radii = { 5 }, strengths = { 100 } },
  },
  NATURAL = {
    ["big-rock"] = 40, ["big-sand-rock"] = 40, ["big-volcanic-rock"] = 40,
    ["big-fulgora-rock"] = 40, fulgurite = 40, ["fulgurite-small"] = 40,
    ["lithium-iceberg-big"] = 40, ["iron-stromatolite"] = 40, ["copper-stromatolite"] = 40,
    ["vulcanus-chimney"] = 40, ["vulcanus-chimney-faded"] = 40,
    ["vulcanus-chimney-cold"] = 40, ["vulcanus-chimney-short"] = 40,
    ["vulcanus-chimney-truncated"] = 40,
    ["fulgoran-ruin-vault"] = 40, ["fulgora-sunk-ruin-big"] = 40,
    ["fulgora-sunk-ruin-medium-tall"] = 40,
    ["huge-rock"] = 60, ["huge-volcanic-rock"] = 60, ["lithium-iceberg-huge"] = 60,
  },
  NATURAL_PREFIXES = { ["vulcanus-chimney"] = 40, ["fulgora-sunk-ruin-"] = 40 },
  NATURAL_RADIUS = 4,
  TREE_STRENGTH = 20,
  TREE_CAP_PER_TILE = 60,
  TREE_RADIUS = 4,
  FLOORS = {
    ["stone-brick"] = 60, ["stone-path"] = 60, ["frozen-stone-path"] = 60,
    concrete = 80, ["hazard-concrete-left"] = 80, ["hazard-concrete-right"] = 80,
    ["frozen-concrete"] = 80, ["frozen-hazard-concrete-left"] = 80, ["frozen-hazard-concrete-right"] = 80,
    ["refined-concrete"] = 120, ["refined-hazard-concrete-left"] = 120, ["refined-hazard-concrete-right"] = 120,
    ["frozen-refined-concrete"] = 120, ["frozen-refined-hazard-concrete-left"] = 120,
    ["frozen-refined-hazard-concrete-right"] = 120,
  },
}

-- 地板变体成片选择的低频值噪声尺度（格）；避免逐格随机抽变体出现棋盘格。
Rules.FLOOR_PATCH_SCALE = 14

-- 句芒天然土：两条独立低频值噪声流分别成片生成 natural-yumako-soil / natural-jellynut-soil，
-- 让原版农业塔可直接种植；同时过阈值取较大者，未过阈值回退 THEMES.gleba.floors。
-- 阈值按 24 个种子 128×128 离线采样标定：每种土约占 2%～15%（均值约 8.5%），
-- 128×128 内至少 2～3 个 ≥25 格连通块、最大块 ≥124 格。
-- STARTERS 为出生洞东西两侧的保底土斑（圆内直接返回对应土，半径 3 = 7×7 圆 29 格）。
Rules.GLEBA_SOIL = {
  noise_scale = 20,
  yumako_threshold = 0.80,
  jellynut_threshold = 0.80,
  STARTERS = {
    { name = "natural-yumako-soil", x = 15, y = 0, radius = 3 },
    { name = "natural-jellynut-soil", x = -15, y = 0, radius = 3 },
  },
}

-- 统一液体地皮集合：Factorio 2.1.28 全部 25 个带 fluid 的地皮（base + space-age）。
-- 应力不计开放负载、塌方不填格、动态熔岩不流入、救援不落点、撼地虫不计开放面积；静态液体池写入的地皮均在此集合内。
Rules.LIQUID_TILES = {
  water = true, ["water-green"] = true, ["water-mud"] = true, ["water-shallow"] = true,
  deepwater = true, ["deepwater-green"] = true,
  ["wetland-green-slime"] = true, ["wetland-light-green-slime"] = true, ["wetland-yumako"] = true,
  ["wetland-jellynut"] = true, ["wetland-dead-skin"] = true, ["wetland-light-dead-skin"] = true,
  ["wetland-blue-slime"] = true, ["wetland-pink-tentacle"] = true, ["wetland-red-tentacle"] = true,
  ["gleba-deep-lake"] = true,
  ["oil-ocean-shallow"] = true, ["oil-ocean-shallow-2"] = true,
  ["oil-ocean-deep"] = true, ["oil-ocean-deep-2"] = true,
  ["ammoniacal-ocean"] = true, ["ammoniacal-ocean-2"] = true, ["brash-ice"] = true,
  lava = true, ["lava-hot"] = true,
}

-- §2.9 静态液体取液池：首开钩子用独立 Hash 流抽签，开一个小腔室并写入 21 格永久液体地块。
-- 池体 = {dx²+dy² ≤ 5}（21 格，含完整 3×3 中心），可被 offshore-pump 抽取对应流体；
-- Nauvis chance=0.001 高于设计的 0.0004：Nauvis 普通矿多，21 格池体预检通过率仅约一成，调后实测密度接近设计意图。
-- 四星池补齐原版缺失的湖泊/湿地/油海/氨海，Vulcanus 条目为静态熔岩取液池（永久、不扩散、不冷却，
-- 干岸允许 offshore-pump 抽 lava；动态熔岩池的泵禁令保持不变）。静态池无任务、无扩散、无冷却。
Rules.LIQUID_POOLS = {
  nauvis = { tile = "water", min_depth = 20, chance = 0.001, spacing = 16 },
  gleba = { tile = "wetland-green-slime", min_depth = 20, chance = 0.0005, spacing = 14 },
  fulgora = { tile = "oil-ocean-shallow", min_depth = 20, chance = 0.0005, spacing = 14 },
  aquilo = { tile = "ammoniacal-ocean", min_depth = 25, chance = 0.0005, spacing = 14 },
  vulcanus = { tile = "lava", min_depth = 30, chance = 0.0008, spacing = 24 },
}
Rules.LIQUID_POOL = {
  BODY_RADIUS2 = 5, -- 21 格
  CHAMBER_RADIUS2 = 9, -- 29 格圆腔室，池体外 8 格干岸
  -- 四个主方向干岸泵位 (0,±3)/(±3,0) 各向外延伸的干岸码头：宽 2×PIER_HALF_WIDTH+1、长 PIER_LENGTH。
  -- offshore-pump 碰撞箱宽 1.2 格；两侧/后方紧邻的前沿覆盖物会挡住真实放置（big-rock 碰撞半宽 1、
  -- huge-rock 1.5、lithium-iceberg-huge 达 1.85），另需避开前沿 fulgurite 墙 created_effect 散落的小石。
  -- 码头让出两侧与后方干地、配合 start_pool 的非覆盖物碎石清理后，实测五池四个主方向均 4/4 可放泵。
  -- 腔室总格数因此为 29 圆腔 + 4×14 码头 = 85 格（比设计原估的 29 格多，详见 README/HANDOVER 说明）。
  PIER_HALF_WIDTH = 2,
  PIER_LENGTH = 3,
  -- Vulcanus 静态熔岩池与动态熔岩池中心的最小间距（沿用 Lava.active_pool_near 的 12 格）。
  LAVA_CLEARANCE = 12,
}

Rules.THEMES = {
  nauvis = {
    floors = { "dirt-1", "dirt-2", "dirt-3", "dirt-4", "dirt-5", "dirt-6", "dirt-7" },
    walls = { { name = "big-rock", weight = 65 }, { name = "huge-rock", weight = 20 }, { name = "big-sand-rock", weight = 15 } },
    liquid = "water",
  },
  vulcanus = {
    floors = { "volcanic-ash-flats", "volcanic-ash-light", "volcanic-cracks", "volcanic-smooth-stone", "volcanic-folds-flat", "volcanic-ash-dark" },
    walls = { { name = "big-volcanic-rock", weight = 75 }, { name = "huge-volcanic-rock", weight = 25 } },
    chimneys = { "vulcanus-chimney", "vulcanus-chimney-faded", "vulcanus-chimney-cold" },
    liquid = "lava",
  },
  gleba = {
    floors = { "midland-turquoise-bark", "midland-cracked-lichen", "lowland-olive-blubber", "midland-yellow-crust" },
    trees = { "funneltrunk", "hairyclubnub", "teflilly", "water-cane" },
    seams = { "iron-stromatolite", "copper-stromatolite" },
    liquid = "wetland-green-slime",
  },
  fulgora = {
    floors = { "fulgoran-dust", "fulgoran-sand", "fulgoran-rock", "fulgoran-dunes" },
    walls = { { name = "big-fulgora-rock", weight = 80 }, { name = "fulgurite", weight = 20 } },
    liquid = "oil-ocean-shallow",
  },
  aquilo = {
    floors = { "snow-flat", "snow-patchy", "snow-crests", "snow-lumpy" },
    walls = { { name = "lithium-iceberg-big", weight = 75 }, { name = "lithium-iceberg-huge", weight = 25 } },
    liquid = "ammoniacal-ocean",
  },
}

-- 每 48×48 单元最多一条矿脉；频率、半径和储量分别应用 0.17。
-- 坐标哈希和二维值噪声共同决定矿心与脉缘，不依赖共享 math.random。
Rules.ORE = {
  cell_size = 48,
  cell_probability = 0.42,
  min_radius = 7,
  max_radius = 13,
  base_amount = 600,
  depth_amount = 4,
  noise_scale = 9,
}

Rules.ORDINARY = {
  nauvis = {
    { name = "iron-ore", weight = 30 },
    { name = "copper-ore", weight = 27 },
    { name = "coal", weight = 24 },
    { name = "stone", weight = 19 },
    { name = "crude-oil", weight = 8, min_depth = 120, fluid = true },
    { name = "uranium-ore", weight = 5, min_depth = 250 },
  },
  vulcanus = {
    { name = "tungsten-ore", weight = 42 },
    { name = "calcite", weight = 30 },
    { name = "coal", weight = 28 },
  },
  gleba = {
    { name = "stone", weight = 50 },
    { name = "iron-ore", weight = 25 },
    { name = "copper-ore", weight = 25 },
  },
  fulgora = { { name = "scrap", weight = 100 } },
  aquilo = {
    { name = "stone", weight = 75 },
    { name = "lithium-brine", weight = 25, min_depth = 80, fluid = true },
  },
}

Rules.SPECIALS = {
  nauvis = { { name = "crude-oil", min_depth = 120, amount = 300000 } },
  vulcanus = { { name = "sulfuric-acid-geyser", min_depth = 30, amount = 300000 } },
  gleba = {
    { name = "iron-stromatolite" }, { name = "copper-stromatolite" },
    { name = "yumako-tree" }, { name = "jellystem" },
  },
  fulgora = { { name = "fulgoran-ruin-vault", min_depth = 25 } },
  -- 带 extra_chance 的条目走独立抽签流（见 Resources.special_plan）：不改变无 extra_chance 旧条目的
  -- SPECIAL_CHANCE 抽取结果与密度；只在旧条目未命中时按条目顺序再抽。
  aquilo = {
    { name = "lithium-iceberg-big" }, { name = "lithium-brine", min_depth = 80, amount = 50000 },
    { name = "fluorine-vent", min_depth = 30, amount = 100000, extra_chance = 0.0006 },
    { name = "crude-oil", min_depth = 30, amount = 300000, extra_chance = 0.0008 },
  },
}

Rules.INFINITE = {
  nauvis = { name = "crude-oil", radius = 0 },
  vulcanus = { name = "sulfuric-acid-geyser", radius = 0 },
  gleba = { name = "stone", radius = 2 },
  fulgora = { name = "scrap", radius = 2 },
  aquilo = { name = "lithium-brine", radius = 0 },
}

Rules.SPAWN_PATCHES = {
  nauvis = {
    { name = "iron-ore", x = -7, y = -5, radius = 2 },
    { name = "copper-ore", x = 6, y = -5, radius = 2 },
    { name = "coal", x = -7, y = 5, radius = 2 },
    { name = "stone", x = 6, y = 5, radius = 2 },
  },
  vulcanus = {
    { name = "coal", x = -6, y = -4, radius = 2 },
    { name = "tungsten-ore", x = 5, y = -4, radius = 2 },
    { name = "calcite", x = -6, y = 5, radius = 2 },
  },
  gleba = {
    { name = "stone", x = -6, y = -4, radius = 2 },
    { name = "iron-ore", x = 5, y = -4, radius = 2 },
    { name = "copper-ore", x = -6, y = 5, radius = 2 },
  },
  fulgora = {
    { name = "scrap", x = -6, y = -4, radius = 2 },
    { name = "stone", x = 5, y = -4, radius = 2 },
  },
  aquilo = {
    { name = "stone", x = -6, y = -4, radius = 2 },
    { name = "lithium-brine", x = 5, y = -4, radius = 1 },
  },
}
Rules.SPAWN_PATCH_AMOUNT = 5000
Rules.SPAWN_WATER = { x = 0, y = -7, size = 3 }
-- 出生支柱布局。默认 A：与现有四根同网格（间距 9）补满 3×3；
-- B：现有四根不动，出生点正中再补 3×3。每项为 {x,y}，可选 quality（默认普通）。
Rules.SPAWN_PILLAR_LAYOUT = "A"
Rules.SPAWN_PILLAR_LAYOUTS = {
  A = {
    { -9, -9 }, { 0, -9 }, { 9, -9 },
    { -9, 0 }, { 0, 0 }, { 9, 0 },
    { -9, 9 }, { 0, 9 }, { 9, 9 },
  },
  -- B：现有四向柱不动，出生点正中紧挨 3×3，共 13 根（不含四角）。
  B = {
    { 0, -9 }, { -9, 0 }, { 9, 0 }, { 0, 9 },
    { -1, -1 }, { 0, -1 }, { 1, -1 },
    { -1, 0 }, { 0, 0 }, { 1, 0 },
    { -1, 1 }, { 0, 1 }, { 1, 1 },
  },
}
Rules.SPAWN_PILLARS = Rules.SPAWN_PILLAR_LAYOUTS[Rules.SPAWN_PILLAR_LAYOUT]
Rules.SPAWN_CHEST = { x = 2, y = 2 }

-- Diggy 出生点市场常驻石墙（仅登记的出生市场；不参与随机轮换，不随刷新浮动）。
-- 普通品质；count/price 为整组件数与总价，默认沿用框架 stone-wall 报价：
-- 可放置物 1 件/组，普通基础价 10.7696 固定向上取整为 11 金，折扣口径同框架常驻商品。
Rules.SPAWN_MARKET_WALL = {
  enabled = true,
  item = "stone-wall",
  quality = "normal",
  count = 1,
  price = 11,
}

-- §2.7 宝箱、蛇形洞、房间与守卫。
Rules.CAVERNS = {
  CHEST_MIN_DEPTH = 25,
  CHEST_CHANCE = 0.005,
  SERPENT_MIN_DEPTH = 30,
  SERPENT_CHANCE = 0.02,
  SERPENT_MIN_LENGTH = 12,
  SERPENT_MAX_LENGTH = 40,
  SERPENT_WIDTH = 3,
  ROOM_CHANCE = 0.4,
  ROOM_MIN_RADIUS = 6,
  ROOM_MAX_RADIUS = 14,
  GUARD_COLLAPSE_DELAY = 15 * 60,
  ROOM_TYPES = {
    { kind = "empty", weight = 50, min_depth = 0 },
    { kind = "nest", weight = 30, min_depth = 40 },
    { kind = "treasury", weight = 15, min_depth = 50 },
    { kind = "oasis", weight = 8, min_depth = 60 },
  },
}

-- §2.7 挖掘刷怪与 48×48 机器噪音。
Rules.THREATS = {
  RUMBLE_MIN_DEPTH = 40,
  RUMBLE_CHANCE = 0.02,
  RUMBLE_DELAY = 5 * 60,
  NOISE_INTERVAL = 300,
  NOISE_REGION_SIZE = 48,
  NOISE_THRESHOLD = 24,
  NOISE_MIN_INTERVAL = 90 * 60,
  NOISE_SCAN_RADIUS = 96,
  NOISE_MACHINE = {
    ["burner-mining-drill"] = 3, ["electric-mining-drill"] = 4,
    ["assembling-machine-1"] = 3, ["assembling-machine-2"] = 4, ["assembling-machine-3"] = 5,
    ["stone-furnace"] = 2, ["steel-furnace"] = 3, ["electric-furnace"] = 4,
    boiler = 4, ["steam-engine"] = 3, ["steam-turbine"] = 4,
    lab = 6, ["rocket-silo"] = 20,
  },
  MODULE_EFFICIENCY = { ["efficiency-module"] = 0.15, ["efficiency-module-2"] = 0.25, ["efficiency-module-3"] = 0.35 },
  MODULE_SPEED = { ["speed-module"] = 0.2, ["speed-module-2"] = 0.35, ["speed-module-3"] = 0.5 },
}

-- §2.10 实际科技包消耗目标；所有七项同时达到才通关。
Rules.VICTORY = {
  SAMPLE_INTERVAL = 60,
  TARGET = 2000,
  ITEMS = {
    { pack = "automation-science-pack", label = "红瓶" },
    { pack = "logistic-science-pack", label = "绿瓶" },
    { pack = "chemical-science-pack", label = "蓝瓶" },
    { pack = "metallurgic-science-pack", label = "冶金瓶" },
    { pack = "electromagnetic-science-pack", label = "电磁瓶" },
    { pack = "agricultural-science-pack", label = "农业瓶" },
    { pack = "cryogenic-science-pack", label = "低温瓶" },
  },
}

-- §2.8 Vulcanus 有限熔岩池。每圈新增 8～12 格，停止后 10 分钟冷却恢复。
Rules.LAVA = {
  POOL_MIN_DEPTH = 30,
  POOL_CHANCE = 0.006,
  INITIAL_RADIUS = 1,
  WARN_TICKS = 3 * 60,
  WAVE_INTERVAL = 30,
  WAVE_MIN = 8,
  WAVE_MAX = 12,
  COOLDOWN_TICKS = 10 * 60 * 60,
  PUMP_SCAN_INTERVAL = 30,
  TILES = { lava = true, ["lava-hot"] = true },
}

-- §2.8 Vulcanus 撼地虫：地块连通/通道、3×3 固定 home 与 speaker 引导。
Rules.DEMOLISHER = {
  MIN_DEPTH = 64,
  MIN_AREA = 256,
  MIN_CHANNEL = 12,
  SPACING = 128,
  MARKET_EXCLUSION = 96,
  AWAKEN_CHANCE = 0.004,
  WARNING_TICKS = 5 * 60,
  AWAKEN_COOLDOWN = 90 * 60,
  HOME_CHUNK_RADIUS = 1,
  CHAMBER_RADIUS = 8,
  MEDIUM_DEPTH = 300,
  BIG_DEPTH = 800,
  SPEAKER_RANGE = 96,
  ROCK_RANGE = 32,
  GUIDANCE_INTERVAL = 30,
}

return Rules
