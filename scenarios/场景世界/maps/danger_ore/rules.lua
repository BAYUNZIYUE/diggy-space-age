-- 危险矿场本地图的规则与数据表。只含静态常量，不保存运行时状态。
local Rules = {}

Rules.ID = "danger_ore"
Rules.SURFACE = "nauvis"

-- 污染开地：初始可开发区域 512×512（原 1536×1536 的 1/3）。
Rules.START_SIZE = 8 * 64 -- 512
Rules.MIN_POLLUTION = 400
Rules.MAX_POLLUTION = 15000
Rules.POLLUTION_INCREMENT = 4
Rules.TILES_PER_TICK = 32
Rules.FISH_RATE = 0.025

-- 四主题地表。主图只使用各星球陆地地表，不含岩浆、油海、氨海、深湖。
Rules.THEMES = {
  {
    name = "earth",
    tiles = {
      "grass-1", "grass-2", "grass-3", "grass-4",
      "dirt-1", "dirt-2", "dirt-3", "dirt-4", "dirt-5", "dirt-6", "dirt-7",
      "dry-dirt", "sand-1", "sand-2", "sand-3",
      "red-desert-0", "red-desert-1", "red-desert-2", "red-desert-3",
    },
  },
  {
    name = "vulcanus",
    tiles = {
      "volcanic-soil-dark", "volcanic-soil-light", "volcanic-ash-cracks",
      "volcanic-ash-dark", "volcanic-ash-flats", "volcanic-ash-light",
      "volcanic-ash-soil", "volcanic-cracks", "volcanic-cracks-hot",
      "volcanic-cracks-warm", "volcanic-folds", "volcanic-folds-flat",
      "volcanic-folds-warm", "volcanic-jagged-ground", "volcanic-pumice-stones",
      "volcanic-smooth-stone", "volcanic-smooth-stone-warm",
    },
  },
  {
    name = "fulgora",
    tiles = {
      "fulgoran-conduit", "fulgoran-dunes", "fulgoran-dust",
      "fulgoran-machinery", "fulgoran-paving", "fulgoran-rock",
      "fulgoran-sand", "fulgoran-walls",
    },
  },
  {
    name = "gleba",
    tiles = {
      "highland-dark-rock", "highland-dark-rock-2", "highland-yellow-rock",
      "lowland-brown-blubber", "lowland-cream-cauliflower",
      "lowland-cream-cauliflower-2", "lowland-cream-red",
      "lowland-dead-skin", "lowland-dead-skin-2", "lowland-olive-blubber",
      "lowland-olive-blubber-2", "lowland-olive-blubber-3",
      "lowland-pale-green", "lowland-red-infection", "lowland-red-vein",
      "lowland-red-vein-2", "lowland-red-vein-3", "lowland-red-vein-4",
      "lowland-red-vein-dead", "midland-cracked-lichen",
      "midland-cracked-lichen-dark", "midland-cracked-lichen-dull",
      "midland-turquoise-bark", "midland-turquoise-bark-2",
      "midland-yellow-crust", "midland-yellow-crust-2",
      "midland-yellow-crust-3", "midland-yellow-crust-4",
      "natural-jellynut-soil", "natural-yumako-soil", "pit-rock",
      "wetland-blue-slime", "wetland-dead-skin", "wetland-green-slime",
      "wetland-jellynut", "wetland-light-dead-skin", "wetland-light-green-slime",
      "wetland-pink-tentacle", "wetland-red-tentacle", "wetland-yumako",
    },
  },
}

-- 树名去掉会点亮科技的 yumako-tree、jellystem、iron-stromatolite、copper-stromatolite。
Rules.TREE_NAMES = {
  "tree-01", "tree-02", "tree-02-red", "tree-03", "tree-04", "tree-05", "tree-06",
  "tree-06-brown", "tree-07", "tree-08", "tree-08-brown", "tree-08-red",
  "tree-09", "tree-09-brown", "tree-09-red",
  "ashland-lichen-tree", "ashland-lichen-tree-flaming",
  "slipstack", "funneltrunk", "hairyclubnub", "teflilly", "lickmaw",
  "stingfrond", "boompuff", "sunnycomb", "cuttlepop",
  "fulgurite", "fulgurite-small",
}

-- 地球只生成原版两种虫巢，五足虫群落不带巢。句芒虫巢在实际句芒星自然生成。
Rules.SPAWNER_NAMES = { "biter-spawner", "spitter-spawner" }
Rules.WORM_NAMES = { "small-worm-turret", "medium-worm-turret", "big-worm-turret", "behemoth-worm-turret" }
Rules.PENTAPOD_NAMES = {
  "small-wriggler-pentapod", "medium-wriggler-pentapod", "big-wriggler-pentapod",
  "small-strafer-pentapod", "medium-strafer-pentapod", "big-strafer-pentapod",
  "small-stomper-pentapod", "medium-stomper-pentapod", "big-stomper-pentapod",
}

-- 煤矿上可建白名单。
Rules.ALLOWED_ENTITIES = {
  ["pipe"] = true,
  ["pipe-to-ground"] = true,
  ["pump"] = true,
  ["transport-belt"] = true,
  ["underground-belt"] = true,
  ["resource"] = true,
  ["tile-ghost"] = true,
  ["electric-pole"] = true,
  ["mining-drill"] = true,
  ["car"] = true,
  ["spider-vehicle"] = true,
  ["curved-rail-a"] = true,
  ["curved-rail-b"] = true,
  ["elevated-curved-rail-a"] = true,
  ["elevated-curved-rail-b"] = true,
  ["elevated-half-diagonal-rail"] = true,
  ["elevated-straight-rail"] = true,
  ["half-diagonal-rail"] = true,
  ["legacy-curved-rail"] = true,
  ["legacy-straight-rail"] = true,
  ["rail-chain-signal"] = true,
  ["rail-ramp"] = true,
  ["rail-signal"] = true,
  ["rail-support"] = true,
  ["straight-rail"] = true,
  ["train-stop"] = true,
  ["locomotive"] = true,
  ["cargo-wagon"] = true,
  ["fluid-wagon"] = true,
  ["artillery-wagon"] = true,
  -- 煤矿上可建武器（炮塔）；按类型放行，任意品质均可。
  ["ammo-turret"] = true,
  ["electric-turret"] = true,
  ["fluid-turret"] = true,
  ["artillery-turret"] = true,
}

Rules.BITER_DROP = {
  ["biter-spawner"] = true,
  ["spitter-spawner"] = true,
  ["gleba-spawner"] = true,
  ["gleba-spawner-small"] = true,
}

-- 地球主图地表条件限制（与以物换地一致）。
Rules.MANUFACTURE_ONLY = {
  ["cryogenic-plant"] = true,
  ["fusion-reactor"] = true,
  ["fusion-generator"] = true,
}

return Rules
