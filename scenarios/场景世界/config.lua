--[[
场景世界 · 多地图场景框架的常量。

顶部栏基础顺序：火箭图标 / 场景 / 投票 / 在线 / 地图重置 / 排行榜 / 进化因子 / 游戏时间 / 清理。
地图专属按钮由 maps/<地图>.lua 提供，Topbar 在切换地图后自动重建。
]]--

local Maps = require("maps.init")

local Config = {}

Config.version = "1.9.7"

-- 顶栏基础按钮。地图专属按钮放在 maps/<地图>.lua 的 ui.top_buttons。
Config.top_buttons = {
  { id = "scene", caption = "场景", icon = "utility/bookmark", tooltip = "场景介绍与当前状态" },
  { id = "poll", caption = "投票", icon = "item/programmable-speaker", tooltip = "让你的问题被听见！" },
  { id = "online", caption = "在线", icon = "utility/side_menu_players_icon", tooltip = "在线统计" },
  { id = "map_reset", caption = "地图重置", icon = "utility/side_menu_map_icon", tooltip = "选择地图并重置" },
  -- 通关检测属于场景世界基础 UI；地图可通过 features.victory_check = false 显式隐藏。
  { id = "detect_victory", caption = "通关检测", icon = "item/promethium-science-pack", tooltip = "点击检测当前地图的通关条件" },
  { id = "income", caption = "0/m", icon = "item/coin", tooltip = "每分钟收入、分配与本局收支" },
  { id = "raid", caption = "--:--", icon = "entity/medium-biter", tooltip = "虫群突袭 · 查看倒计时、敌情和进攻位置" },
  { id = "leaderboard", caption = "排行榜", icon = "utility/side_menu_achievements_icon", tooltip = "排行榜" },
}

-- 地图来自 maps/ 目录；Config.presets 保持旧接口，重置/排行榜/下拉框都直接用它。
Config.maps = Maps
Config.presets = Maps.all
Config.preset_by_id = Maps.by_id
Config.preset_ids = Maps.ids

Config.categories = {
  { id = "first_outer_planet", name = "抵达外星" },
  { id = "reach_edge", name = "抵达边缘" },
  { id = "victory", name = "通关达成" },
}

Config.category_by_id = {}
for _, category in ipairs(Config.categories) do
  Config.category_by_id[category.id] = category
end

-- 框架默认通关条件：地图没有写 victory.conditions 时使用。
-- 地图可以写自己的 victory.conditions 覆盖；写 features.victory_check = false 可隐藏检测 UI。
Config.victory_defaults = {
  conditions = {
    {
      technologies = { "mining-productivity-3", "mining-productivity-4", "mining-productivity" },
      name = "采矿产能",
      level = 222,
    },
    {
      technology = "research-productivity",
      name = "科研产能",
      level = 44,
    },
  },
}

-- 击杀分值参考「坦克保卫战」的 entity_score_values。
Config.kill_values = {
  ["behemoth-biter"] = 100,
  ["behemoth-spitter"] = 100,
  ["behemoth-worm-turret"] = 300,
  ["big-biter"] = 30,
  ["big-spitter"] = 30,
  ["big-worm-turret"] = 300,
  ["biter-spawner"] = 200,
  ["spitter-spawner"] = 200,
  ["medium-biter"] = 15,
  ["medium-spitter"] = 15,
  ["medium-worm-turret"] = 150,
  ["small-biter"] = 5,
  ["small-spitter"] = 5,
  ["small-worm-turret"] = 50,
  ["gun-turret"] = 50,
  ["laser-turret"] = 150,
  ["flamethrower-turret"] = 300,
}

Config.poll = {
  duration_ticks = 5 * 60 * 60,
  max_open = 5,
  max_open_per_player = 1,
  max_records = 20,
  max_options = 4,
  max_question_chars = 80,
  max_option_chars = 40,
}

Config.score = {
  weights = {
    {"built", 35}, {"active_ticks", 35}, {"kill_score", 20}, {"mined", 5}, {"walk_m", 5},
  },
  pool = 1000000,
  interval = 60 * 60,
  afk_after = 5 * 60 * 60,
  active_threshold_ticks = 30 * 60 * 60,
}

Config.walk = {
  interval = 5,
  teleport_threshold = 30,
}

-- 通关条件由 maps/<地图>.lua 的 victory.conditions 声明，每张地图可以不同。
Config.reset = {
  countdown_ticks = 10 * 60,
  -- 每个 tick 清理几个表面；每个表面用 surface.clear(true) 批量删区块，
  -- 不再逐个 delete_chunk。表面数量很少，默认每 tick 一个。
  batch_surfaces = 1,
  lobby_surface = "dlc_lobby",
  lobby_size = 32,
  default_surface = "nauvis",
}

-- 与 base/script/freeplay/freeplay.lua 的 created_items 一致。
-- 新角色创建时、以及每次地图重置后，按“缺多少补多少”发放一次。
Config.starting_items = {
  { name = "iron-plate", count = 8 },
  { name = "wood", count = 1 },
  { name = "pistol", count = 1 },
  { name = "firearm-magazine", count = 10 },
  { name = "burner-mining-drill", count = 1 },
  { name = "stone-furnace", count = 1 },
}

Config.leaderboard = {
  max_records = 66,
  top_players = 6,
  -- 入榜门槛：按本局 run 用时计算，低于门槛仍算里程碑，但不写排行榜。
  min_ticks = {
    first_outer_planet = 1 * 60 * 60 * 60,
    reach_edge = 5 * 60 * 60 * 60,
    victory = 10 * 60 * 60 * 60,
  },
  min_labels = {
    first_outer_planet = "1h",
    reach_edge = "5h",
    victory = "10h",
  },
}

Config.ui = {
  -- 所有顶栏面板统一使用排行榜的宽度。
  panel_width = 648,
  leaderboard_width = 648,
  online_column_width = 112,
  top_bar_height = 40,
  top_bar_padding = 2,
  -- 与保卫战面板一致：按 1 秒（60 tick）刷新在线读数。
  score_refresh_ticks = 60,
  -- 阶段完成时屏幕中央红色公告的持续时间。
  stage_banner_ticks = 10 * 60,
}

return Config
