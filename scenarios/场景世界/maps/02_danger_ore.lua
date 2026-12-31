-- 地图 2：危险矿场（移植自本地 danger-ore-space-age，按场景世界规则重写）。
local Main = require("maps.danger_ore.main")
local Rules = require("maps.danger_ore.rules")
local Economy = require("maps.danger_ore.extra_income")
-- 开地面板在地图注册完成后由 ui_loader 加载。
local screens = { danger_threshold = "maps.danger_ore.ui" }

return {
  id = Rules.ID,
  name = "危险矿场",
  initial_records = require("maps.danger_ore.initial_records"),
  order = 2,
  features = { nuclear_safety = true },
  desc = "建议在雷神和地球地形建厂。祝融、句芒各自发现 600 秒后，对应地形出现撼地虫、五足虫。新地星铺满煤矿，分地球/祝融/雷神/句芒四地形，背景煤减半，新增煤石混矿，两种煤均限制建造，外星煤矿不受限。污染开地 400 起每块 +4 最高 15000。保护 1 小时后每 20 分钟突袭，开地另有 5% 概率触发。星球发现 ×2，其他科研 ×10；时间工资与 5 倍科技工资（上限 1400），完成其余有限科技后可研究采矿产能，每级 +10% 产能、+10 金/分钟（金币最高 +500），开启全部杀虫奖励。外星自然生成，保留各星球市场，需前往外星探索解锁科技；科研产能 44 级或采矿产能 222 级通关。",
  intro = "建议在雷神和地球地形建厂。发现祝融或句芒 600 秒后，对应地形会出现外星敌人。靠污染开地，前往外星采集天然资源。",
  map_gen_preset = "default",
  surface_name = "nauvis",
  raid = require("maps.danger_ore.raids"),
  economy = {
    time_income = true,
    research_income = true,
    kill_income = true,
    kill_multiplier = 1,
    kill_quality = false,
    demolisher_income = true,
    time_multiplier = 1,
    research_multiplier = 5,
    extra_income = Economy.extra_income,
    extra_title = "地图额外收益",
    extra_detail = Economy.extra_detail,
    multiplayer = true,
    afk_penalty = true,
    panel = true,
  },
  market = {
    spawn_offset = { x = 0, y = 0 },
    fixed_center = true,
    repairable = true,
    reset_delay_ticks = 5 * 60,
  },
  on_reset_rebuild = Main.rebuild,
  on_leave = Main.leave,
  entry_tip = "建议优先在雷神和地球地形建厂。发现祝融 600 秒后，祝融地形出现撼地虫。发现句芒 600 秒后，句芒地形出现五足虫。新地星背景煤和煤石混矿中的煤均限制建造，外星煤矿不受限。星球发现 2 倍，其他科技 10 倍。保护 1 小时后每 20 分钟突袭，污染开地另有 5% 概率触发。",
  ensure_loaded = Main.ensure_loaded,
  tests = { danger_ore_check = "maps.danger_ore.check" },
  ui = {
    draw_map = function(...) return screens.danger_threshold.draw_map(...) end,
    top_buttons = {
      {
        id = "danger_threshold",
        caption = "开地阈值",
        icon = "utility/side_menu_map_icon",
        tooltip = "当前开地阈值与圈外区块",
        insert_before = "leaderboard",
        update = function(...) return screens.danger_threshold.update_button(...) end,
      },
    },
    screens = screens,
  },
}
