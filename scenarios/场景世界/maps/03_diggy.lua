-- 地图 3：Diggy 地心掘进。静态入口不包含局内状态。
local Main = require("maps.diggy.main")
local UI = require("maps.diggy.ui")
local Rules = require("maps.diggy.rules")

return {
  id = "diggy",
  name = "Diggy 地心掘进",
  order = 3,
  surface_name = "nauvis",
  map_gen_preset = "default",
  desc = "五颗星球都要挖岩开图。布置支撑防塌方，寻找每星无限矿。红/绿/蓝瓶各消耗 2000，冶金/电磁/农业/低温瓶各消耗 2000 后通关。出生市场被毁 5 秒后重置。",
  intro = "在五颗无限延伸的洞穴星球里边挖边建厂，用支撑对抗塌方，以真实科技包消耗完成通关。",
  entry_tip = "挖前沿墙开图并寻找每星无限矿；石墙和地板可支撑洞穴。宝箱、蛇形洞、守卫与挖掘刷怪会出现，机器噪音会引来洞穴敌人。",
  reset_command = "diggy-reset",
  spawn = {
    radius = 12,
    allowed = function(x, y) return Main.spawn_allowed(x, y) end,
  },
  economy = {
    time_income = true,
    research_income = false,
    kill_income = true,
    kill_multiplier = 1,
    kill_quality = false,
    demolisher_income = true,
    time_multiplier = 1,
    research_multiplier = 1,
    multiplayer = true,
    afk_penalty = true,
    panel = true,
  },
  market = (function()
    local cfg = {
      spawn_offset = { x = 0, y = 4 },
      fixed_center = true,
      repairable = true,
      reset_delay_ticks = 5 * 60,
    }
    -- 常驻石墙开启时，同时把 stone-wall 从随机轮换池排除，避免重复行或空耗轮换位。
    local wall = Rules.SPAWN_MARKET_WALL
    if wall and wall.enabled then
      cfg.disabled = { [wall.item or "stone-wall"] = true }
    end
    return cfg
  end)(),
  -- 保留框架公共突袭接口：需要时把 enabled 改为 true；本图事件不依赖 raid 永久关闭。
  raid = { enabled = false },
  features = { nuclear_safety = true, victory_check = false },
  on_reset_rebuild = Main.rebuild,
  on_leave = Main.leave,
  ensure_loaded = Main.ensure_loaded,
  tests = {
    diggy_check = "maps.diggy.check",
    diggy_perf_check = "maps.diggy.perf_check",
    diggy_reload_check = "maps.diggy.reload_check",
  },
  ui = {
    draw_map = UI.draw_map,
    top_buttons = {
      {
        id = "diggy_status",
        caption = "0/14000",
        icon = "utility/side_menu_map_icon",
        tooltip = "Diggy 七类科技包实际消耗进度",
        insert_before = "leaderboard",
        update = UI.update_button,
      },
    },
    screens = { diggy_status = "maps.diggy.ui" },
  },
}
