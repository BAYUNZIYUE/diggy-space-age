-- 地图 1：以物换地（Expanse）。
-- 核心内容来自本地场景「以物换地」的 maps/expanse，放在 maps/expanse/ 下。
-- 这里只负责把它的初始化挂到场景世界的地图重置流程里。
local UI = require("maps.expanse.ui")
local Expanse = require("maps.expanse.main")

return {
  id = "expanse",
  name = "以物换地",
  -- 原档用时（tick）及当时的贡献顺序，仅在每份存档中导入一次。
  initial_records = {
    -- 第 2 代达成时保存前四名。按指定用达成前约 3 小时 19 分的 Y 备份补第五、六名。
    first_outer_planet = {
      ticks=3546011, achieved_tick=3547011, recorded_limit=4,
      players={
        {name="RUI51", built=1902, mined=1194, walk_m=129875, kills=1741, deaths=6, kill_score=37570, online_ticks=2528114, online_total=2528166, coins=106347, score=100713},
        {name="LymBAOBEI", built=4867, mined=2927, walk_m=71304, kills=558, deaths=2, kill_score=8510, online_ticks=3163869, online_total=3164921, coins=103063, score=69401},
        {name="autospace", built=5784, mined=6745, walk_m=77872, kills=98, deaths=0, kill_score=2110, online_ticks=2504654, online_total=2504654, coins=104337, score=66290},
        {name="BlackEagleoht", built=3014, mined=1397, walk_m=35818, kills=772, deaths=0, kill_score=10465, online_ticks=1076481, online_total=1076481, coins=18893, score=52930},
        {name="hijackerfr", built=1720, mined=952, walk_m=92980, kills=174, deaths=6, kill_score=2115, online_ticks=2121483, score=26126},
        {name="aoifijspfjasfsffa", built=470, mined=541, walk_m=18859, kills=3, deaths=2, kill_score=15, online_ticks=422874, score=5700},
      },
    },
    reach_edge = {ticks=14245528, ids={"autospace", "RUI51", "hijackerfr", "BlackEagleoht"}},
    victory = {ticks=24368467, ids={"autospace", "RUI51", "hijackerfr", "BlackEagleoht", "kingvigor", "LymBAOBEI"}},
  },
  desc = "向蓝箱交货，解锁相邻地块。每块地增加 3 金/分钟，最多计 300 块。多人按有效人数分配。开局保护 4 小时后，每 10 分钟突袭出生市场。摧毁出生市场后，本地图重置。倒计时 5 秒，受损时可用维修包修复。三星各限 80×80，需前往当地挖掘解锁科技。科研产能 44 级或采矿产能 222 级即可通关。",
  intro = "从一块小岛起步，大家向蓝箱交货，一起向外拓展。",
  order = 1,
  features = { nuclear_safety = true },
  map_gen_preset = "default",
  surface_name = "nauvis",
  raid = require("maps.expanse.raids"),
  ensure_loaded = Expanse.ensure_loaded,
  tests = { expanse_check = "ui.expanse_check", world_check = "ui.world_check", rock_check = "ui.rock_check", land_check = "ui.land_check" },
  reset_command = "expanse-reset",
  economy = {
    time_income = true, research_income = false,
    kill_income = true, kill_multiplier = 10, kill_quality = false, demolisher_income = false,
    extra_income = Expanse.get_map_income_per_minute,
    extra_title = "土地收益", extra_detail = Expanse.land_detail,
    -- 以物换地专属分配：前 12 金每人全额；个人封顶 1 人 1100，每多 1 人减 60，6 人及以上 800。
    rate = function(standard, count)
      local n = math.max(1, math.min(6, tonumber(count) or 1))
      local cap = 1100 - 60 * (n - 1)
      if standard <= 12 then
        return math.max(0, math.floor(standard + 1e-9))
      end
      local share = 12 + (standard - 12) * (cap - 12) / (1100 - 12)
      return math.max(0, math.floor(math.min(cap, 1100, share) + 1e-9))
    end,
    share_rule = "前 12 金不分摊；个人封顶 1 人 1100，每多 1 人上限减 60，6 人及以上 800。",
    spend_detail = {{"重掷","reroll"},{"买地","land"}},
  },
  spawn = {
    radius = 14,
    allowed = function(x, y)
      if x < 0.5 or y < 0.5 or x > 14.5 or y > 14.5 then return false end
      -- 左上油井和右下水池留空。
      return not ((x >= 2 and x < 5 and y >= 2 and y < 5)
        or (x >= 10 and x < 13 and y >= 10 and y < 13))
    end,
  },
  market = {
    demand = Expanse.market_demand,
    spawn_offset = { x = 0, y = 3 },
    fixed_center = true,
    repairable = true,
    reset_delay_ticks = 5 * 60,
    weapon_weight = 3, quality_factor = 3, old_share = 0.5,
    extra_action = {
      kind = "land", spawn_only = true, title = "随机买地", minutes = 30,
      description = "随机解锁新地的一个可用蓝箱地块，全员共享。",
      execute = Expanse.buy_land,
      failure = "当前没有可购买的蓝箱地块。",
    },
  },
  -- 通关检测是基础 UI，默认显示；本图沿用框架通关条件。

  -- 首局和重置共用 Nauvis 出生区初始化。
  on_reset_rebuild = function(r)
    local surface = Expanse.init()
    if not surface or not surface.valid then
      return nil
    end
    local spawn = game.forces.player.get_spawn_position(surface)
    r.spawn = { x = spawn.x, y = spawn.y }
    r.surface = surface.name
    return surface
  end,

  on_leave = function()
    Expanse.restore_map_settings()
  end,

  entry_tip = "喂饱蓝色宝箱即可解锁新地块。保护 4 小时后，每 10 分钟突袭出生市场。",

  ui = {
    draw_map = UI.draw_map,
    top_buttons = {
      {
        id = "expanse_chests", update = UI.chests,
        caption = "",
        icon = "item/requester-chest",
        tooltip = "蓝箱统计",
        insert_before = "income",
      },
    },
    screens = {
      expanse_chests = "maps.01_expanse_ui",
    },
  },
}
