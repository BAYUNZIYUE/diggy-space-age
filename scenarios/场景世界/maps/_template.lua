-- 新地图模板。
-- 按 world-new-map 技能顺延编号。当前第三张为 03_xxx.lua，在 maps/init.lua 的 list 里加：
--   require("maps.03_xxx")
--
-- 地图文件只放数据/UI 声明；玩家、统计、排行榜等状态放 storage。

return {
  id = "my_map",
  name = "我的地图",
  desc = "地图重置页显示的说明。",
  intro = "场景世界页显示的一句话简介；不写则显示 desc。",
  order = 3, -- 示例。实际取已注册地图最大编号和 order 的较大值加一。
  map_gen_preset = "default", -- default / rich-resources / lakes / island ...

  -- 新图先询问是否开启突袭。开启后框架自动显示突袭倒计时和独立面板，关闭时隐藏。保留 ID raid。
  -- 秒数。首波从保护结束时起算，省略 first 时跟随 interval。
  raid = {
    enabled = false, protection = 3600, interval = 600, warning = 60,
    points = 1, radius = 8, building_distance = 64, market_distance = 128,
    ranges = {512, 768, 1024, 1536, 2048}, lifetime = 1800, worm_lifetime = 3600,
    -- positions = function(ctx) return {{x=80,y=0}} end, -- 指定点无效取消整波
    -- valid_site = function(surface,point) return true end, -- 预警到期，清场前复核每个点
    -- before_warning = function(ctx) return nil end, -- "defer" 暂缓或 "skip" 跳过
    -- take_extra = function(ctx) return nil end, -- 从本图队列取一波的坐标数组，空队列返回 nil
    -- allow_unit = function(ctx, name) return true end,
  },

  -- 通关检测、核安全默认开启。仅明确关闭某项时才写对应字段。
  -- features = { victory_check = false, nuclear_safety = false },

  -- 通关条件：满足任意一项即可。每张地图可以写不同的科技/等级。
  -- level 是“已研发级数”，未研发时为 0，不含科技原型自带的等级。
  -- 科技可以写 technology = "..."，也可以写 technologies = { ... } 做多版本兼容。
  victory = {
    conditions = {
      -- { technology = "research-productivity", name = "科研产能", level = 44 },
      -- { technology = "mining-productivity-3", name = "采矿产能", level = 222 },
    },
  },

  -- 可选：地图进入/离开时的逻辑。框架已按 order 和 name 发送首次欢迎语及群邀请。
  -- 如需介绍，文件顶部先写 local EntryNotice = require("ui.entry_notice")
  -- on_enter = function() EntryNotice.introduce("你已进入我的地图。") end,
  -- on_leave = function() end,

  -- 时间与科技工资分别确认。上限 200 + 700，默认只发时间工资。
  economy = {
    time_income = true, research_income = false,
    kill_income = false, kill_multiplier = 1, kill_quality = false, demolisher_income = true,
    time_multiplier = 1, research_multiplier = 1,
    multiplayer = true, afk_penalty = true, panel = true,
  },

  -- 可选：市场配置。默认继承框架定价、品质和刷新，附加操作参考 01_expanse.lua。
  -- market = {
  --   spawn_offset = { x = 0, y = 4 },
  --   disabled = { ["raw-fish"] = true },
  -- },

  ui = {
    top_buttons = {
      -- 地图专属按钮；id 要有同名 screen：
      -- {
      --   id = "my_map_panel",
      --   caption = "地图功能",
      --   icon = "utility/side_menu_map_icon", -- 由顶栏单独绘制，动态标题只写文字。
      --   tooltip = "我的地图专属面板",
      --   insert_before = "leaderboard",
      -- },
    },
    screens = {
      -- my_map_panel = "maps.03_xxx_ui",
    },
  },
}
