-- Diggy：纯规则常量。运行状态一律放 storage.run.diggy。
local Rules = {}

Rules.ID = "diggy"
Rules.VERSION = 1
Rules.CHUNK_SIZE = 32
Rules.DIG_BUDGET = 128
Rules.RESPAWN_BUDGET = 16
Rules.SPAWN_RADIUS = { nauvis = 12, vulcanus = 10, gleba = 10, fulgora = 10, aquilo = 10 }
Rules.PLANET_ORDER = { "nauvis", "vulcanus", "gleba", "fulgora", "aquilo" }
Rules.ALIEN_RESOURCE_SCALE = { frequency = 0.17, size = 0.17, richness = 0.17 }
Rules.RESPAWN_TICKS = 60 * 60
Rules.INFINITE_MIN_DISTANCE = 80
Rules.INFINITE_MAX_DISTANCE = 112
Rules.INFINITE_AMOUNT = 300000
Rules.SPECIAL_CHANCE = 0.006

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

return Rules
