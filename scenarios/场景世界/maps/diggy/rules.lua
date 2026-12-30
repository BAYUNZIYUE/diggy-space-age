-- Diggy：纯规则常量。运行状态一律放 storage.run.diggy。
local Rules = {}

Rules.ID = "diggy"
Rules.VERSION = 1
Rules.CHUNK_SIZE = 32
Rules.DIG_BUDGET = 128
Rules.SPAWN_RADIUS = { nauvis = 12, vulcanus = 10, gleba = 10, fulgora = 10, aquilo = 10 }
Rules.PLANET_ORDER = { "nauvis", "vulcanus", "gleba", "fulgora", "aquilo" }
Rules.ALIEN_RESOURCE_SCALE = { frequency = 0.17, size = 0.17, richness = 0.17 }
Rules.INFINITE_MIN_DISTANCE = 80
Rules.INFINITE_MAX_DISTANCE = 112
Rules.INFINITE_AMOUNT = 300000
Rules.SPECIAL_CHANCE = 0.006

-- §2.6 定点应力常量。强度均为百分之一，核为 1e6 量化整数。
Rules.STRESS = {
  BASE_RADIUS = 4,
  MAX_RADIUS = 10,
  RADII = { 4, 5, 6, 7, 8, 10 },
  MICRO = 1000000,
  LOAD_CENTI = 400,
  NEAR_CENTI = 330,
  COLLAPSE_CENTI = 357,
  DELAY_TICKS = 150,
  SPREAD_FACTOR = 16,
  DIRTY_BUDGET = 8,
  COLLAPSE_BUDGET = 1,
  SUPPORT = { ["stone-wall"] = 500, gate = 200, market = 900, ["nuclear-reactor"] = 400 },
  NATURAL = {
    ["big-rock"] = 200, ["big-sand-rock"] = 200, ["huge-rock"] = 250,
    ["big-volcanic-rock"] = 200, ["huge-volcanic-rock"] = 250,
    ["big-fulgora-rock"] = 200, fulgurite = 200, ["fulgurite-small"] = 200,
    ["lithium-iceberg-big"] = 200, ["lithium-iceberg-huge"] = 250,
    ["iron-stromatolite"] = 200, ["copper-stromatolite"] = 200,
    ["vulcanus-chimney"] = 200, ["vulcanus-chimney-faded"] = 200,
    ["vulcanus-chimney-cold"] = 200, ["vulcanus-chimney-short"] = 200,
    ["vulcanus-chimney-truncated"] = 200,
    ["fulgoran-ruin-vault"] = 200, ["fulgora-sunk-ruin-big"] = 200,
    ["fulgora-sunk-ruin-medium-tall"] = 200,
  },
  TREE_STRENGTH = 50,
  TREE_CAP_PER_TILE = 200,
  FLOORS = {
    ["stone-brick"] = 3, ["stone-path"] = 3, ["frozen-stone-path"] = 3,
    concrete = 4, ["hazard-concrete-left"] = 4, ["hazard-concrete-right"] = 4,
    ["frozen-concrete"] = 4, ["frozen-hazard-concrete-left"] = 4, ["frozen-hazard-concrete-right"] = 4,
    ["refined-concrete"] = 6, ["refined-hazard-concrete-left"] = 6, ["refined-hazard-concrete-right"] = 6,
    ["frozen-refined-concrete"] = 6, ["frozen-refined-hazard-concrete-left"] = 6,
    ["frozen-refined-hazard-concrete-right"] = 6,
  },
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
  aquilo = { { name = "lithium-iceberg-big" }, { name = "lithium-brine", min_depth = 80, amount = 50000 } },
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
Rules.SPAWN_PILLARS = { { -9, 0 }, { 9, 0 }, { 0, -9 }, { 0, 9 } }
Rules.SPAWN_CHEST = { x = 2, y = 2 }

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
