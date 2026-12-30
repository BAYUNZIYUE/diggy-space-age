--[[
设计令牌（间距 / 尺寸 / 颜色 / 字体）。
所有布局代码只引用这里，不写魔法数字。
]]--

local T = {}

local function hex(value)
  return {
    r = tonumber(value:sub(2, 3), 16) / 255,
    g = tonumber(value:sub(4, 5), 16) / 255,
    b = tonumber(value:sub(6, 7), 16) / 255,
    a = 1,
  }
end

T.hex = hex

T.spacing = {
  xs = 4,
  sm = 8,
  md = 12,
  lg = 16,
  xl = 24,
}

T.height = {
  compact = 28,
  standard = 32,
  primary = 36,
  row = 24,
  preset = 40,
  title = 36,
  action = 44,
  empty = 96,
}

T.width = {
  panel = 640,
  leaderboard = 720,
  map_list = 280,
  minimap = 320,
  minimap_h = 180,
  rank = 48,
  time = 96,
  date = 96,
  status = 72,
  close = 32,
}

T.padding = {
  panel = 16,
}

T.font = {
  h1 = "heading-1",
  h2 = "heading-2",
  body = "default",
  bold = "default-bold",
  semibold = "default-semibold",
  small = "default-small",
  game = "default-game",
  listbox = "default-listbox",
  num = "default",
}

T.color = {
  bg_deep = hex("#1e1f1c"),
  bg_panel = hex("#2b2a28"),
  line = hex("#4a4845"),
  text_primary = hex("#e6e2da"),
  text_secondary = hex("#a8a49c"),
  text_black = hex("#1a1a1a"),
  accent = hex("#f5c775"),
  success = hex("#4bb04b"),
  danger = hex("#e05a4f"),
  info = hex("#4a90b8"),
  disabled = hex("#6b6862"),
  gold = hex("#e8c34a"),
  silver = hex("#c9c9c9"),
  bronze = hex("#c07a4a"),
  -- 里程碑玩家 ID 的富文本色值，按本次贡献排名排列。
  leaderboard_ids = { "#FFE066", "#F1F5FF", "#FFAA70", "#D6A6FF", "#74D5FF", "#83F5AD" },
  header_player = hex("#f5c775"),
  header_online = hex("#7fc8f8"),
  header_built = hex("#8bd17c"),
  header_kills = hex("#ff9a6b"),
  header_walk = hex("#7fd8c8"),
  header_mined = hex("#d9b382"),
  header_killscore = hex("#c9a7ff"),
  header_deaths = hex("#ff7b72"),
  header_coins = hex("#ffd75e"),
  -- 场景面板「加入我们」区块：比常用标题色更深、更暖。
  join_title = hex("#c98b3a"),
  join_text = hex("#d9a45b"),
}

return T
