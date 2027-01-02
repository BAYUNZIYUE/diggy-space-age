-- Diggy：当前地图场景介绍、顶栏进度按钮与科技包消耗面板。
local Rules = require("maps.diggy.rules")
local T = require("ui.tokens")
local H = require("ui.helpers")

local V = Rules.VICTORY
local UI = {}

UI.title = "[img=item/promethium-science-pack] Diggy 科技包通关"
UI.title_color = T.color.header_built
UI.width = 648
UI.content_height = 500

local function current_progress()
  local state = storage.run and storage.run.diggy
  local values = state and state.victory and state.victory.last or {}
  local rows, total, total_target, ready = {}, 0, 0, true
  for _, entry in ipairs(V.ITEMS) do
    local current = math.max(0, math.floor((values[entry.pack] or 0) + 0.5))
    local met = current >= V.TARGET
    total_target = total_target + V.TARGET
    total = total + math.min(current, V.TARGET)
    if not met then ready = false end
    rows[#rows + 1] = {
      pack = entry.pack, label = entry.label, icon = "item/" .. entry.pack,
      current = current, target = V.TARGET, met = met,
    }
  end
  local v = state and state.victory or {}
  return {
    rows = rows, total = total, total_target = total_target, ready = ready,
    achieved = v.achieved == true,
    anomalies = v.anomalies or 0,
    last_tick = v.last_tick or -1,
    sampled = (v.last_tick or -1) >= 0,
  }
end
UI.get_info = current_progress

local function status_text(info)
  if info.achieved then return "已通关" end
  if info.ready then return "七项均达标，等待记榜" end
  return "未通关"
end

local function sampling_text(info)
  if not info.sampled then return "等待首次采样（每 60 tick）" end
  return "最近采样 tick " .. tostring(info.last_tick)
end

function UI.build(player, panel)
  panel.content.clear()
  panel.action.clear()
  local width = panel.width - 62
  H.section(panel.content, "item/promethium-science-pack", "七类科技包实际消耗", "目标 14000", T.color.header_built)
  H.label(panel.content,
    "统计玩家阵营在所有表面（含太空平台）的 production statistics output（实际消耗），每 60 tick 采样一次。\n七项必须同时各消耗 2000 个；本图不使用公共页的科研产能 44 级或采矿产能 222 级通关。",
    { color = T.color.text_secondary, width = width, wrap = true })
  for index, entry in ipairs(V.ITEMS) do
    H.info_row(panel.content,
      "[img=item/" .. entry.pack .. "] " .. entry.label .. "  " .. entry.pack,
      "0 / " .. V.TARGET,
      { name = "sf_diggy_pack_" .. index, label_width = 235 })
  end
  H.separator(panel.content, { top = T.spacing.xs, bottom = T.spacing.xs })
  H.info_row(panel.content, "七项合计", "0 / 14000", { name = "sf_diggy_total", label_width = 235, bold = true })
  H.info_row(panel.content, "通关状态", "未通关", { name = "sf_diggy_status", label_width = 235, bold = true })
  H.info_row(panel.content, "采样状态", "等待首次采样", { name = "sf_diggy_sampling", label_width = 235 })
  H.info_row(panel.content, "统计异常", "0", { name = "sf_diggy_anomaly", label_width = 235 })
  H.label(panel.content, "面板只读显示最近一次快照；实际采样与自动记榜由游戏事件完成。",
    { color = T.color.text_secondary, width = width, wrap = true })
  UI.refresh(player, panel)
end

function UI.refresh(player, panel)
  local info = current_progress()
  local function update(name, text)
    local row = panel.content[name .. "_row"]
    local label = row and row[name]
    if label and label.caption ~= text then label.caption = text end
  end
  for index, row in ipairs(info.rows) do
    update("sf_diggy_pack_" .. index, string.format("%d / %d", row.current, row.target))
  end
  update("sf_diggy_total", string.format("%d / %d", info.total, info.total_target))
  local status = status_text(info)
  update("sf_diggy_status", status)
  local status_row = panel.content.sf_diggy_status_row
  local status_label = status_row and status_row.sf_diggy_status
  if status_label then
    status_label.style.font_color = info.achieved and T.color.success or T.color.text_primary
  end
  update("sf_diggy_sampling", sampling_text(info))
  update("sf_diggy_anomaly", info.anomalies > 0 and tostring(info.anomalies) or "0")
end

UI.resize = UI.build

function UI.update_button(player, button)
  local info = current_progress()
  local caption = string.format("%d/%d", info.total, info.total_target)
  if button.caption ~= caption then button.caption = caption end
  local tooltip = string.format("Diggy 科技包实际消耗：%d / %d\n状态：%s",
    info.total, info.total_target, status_text(info))
  if info.anomalies > 0 then tooltip = tooltip .. "\n统计异常次数：" .. info.anomalies end
  if button.tooltip ~= tooltip then button.tooltip = tooltip end
  button.style.font_color = info.achieved and T.color.success or T.color.header_built
end

function UI.draw_map(body, width, text_width, block)
  H.label(body, "Diggy 地心掘进：在五颗真实星球的无限洞穴中挖开岩层、建立支撑并消耗七类科技包通关。", {
    name = "sf_map_diggy_lead", width = text_width, wrap = true, color = T.color.text_primary,
  })
  block(body, width, text_width, "side_menu_map_icon", "五星洞穴与无限矿",
    "在 Nauvis、Vulcanus、Gleba、Fulgora、Aquilo 五颗真实星球挖开前沿墙体。\n"
      .. "爆炸、火焰、车辆与敌人摧毁也能开格；每格只首开一次。\n"
      .. "地下没有日照；每颗星各有一处无限矿，出生洞保留保底资源与市场。\n"
      .. "深度 20（冰星 25、祝融 30）后偶尔挖到永久小液体池：Nauvis 湖泊、Gleba 湿地、Fulgora 油海、\n"
      .. "Aquilo 氨海与 Vulcanus 熔岩取液池，干岸可放海上泵抽取；Gleba 有成片天然玉玛果/果冻茎土\n"
      .. "（出生洞东西各有保底土斑）可直接用农业塔种植，Aquilo 另有氟泉与原油。",
    T.color.header_online, false, "sf_map_diggy_planets")
  block(body, width, text_width, "item/stone-wall", "支撑、9×9 应力与塌方",
    "石墙、四种电线杆、门、市场、核反应堆与自然岩柱提供圆形硬支撑，石砖与混凝土地坪辅助。\n"
      .. "普通石墙范围 7、强度 0.04，品质依次扩大到范围 7/8/9/11/13、强度 0.04～0.10。\n"
      .. "应力超过 3.30 警示、超过 3.57 进入 2.5 秒塌方倒计时；句芒星无需支撑。\n"
      .. "补上支撑可取消倒计时，否则扩散回填并掩埋普通建筑与敌人。",
    T.color.header_built, false, "sf_map_diggy_support")
  block(body, width, text_width, "fluid/lava", "Vulcanus：熔岩与撼地虫",
    "祝融熔岩池先预警 3 秒，再每 30 tick 扩散 8～12 格；墙、门、水与岩石可阻挡。\n"
      .. "停止后 10 分钟冷却，逆序恢复地板并返还 50% 原矿；动态熔岩池旁禁止用泵抽熔岩，\n"
      .. "深度 30 后的小片静态熔岩取液池永久可抽 lava（干岸可放海上泵）。\n"
      .. "深度 64 后空间足够会唤醒撼地虫，固定 3×3 领地；\n"
      .. "可用 programmable-speaker 作为震源引导它啃岩，注意会摧毁支撑。",
    T.color.header_kills, false, "sf_map_diggy_vulcanus")
  block(body, width, text_width, "item/promethium-science-pack", "七类科技包各 2000 通关",
    "红瓶、绿瓶、蓝瓶，以及冶金瓶、电磁瓶、农业瓶、低温瓶各消耗 2000 个，合计 14000。\n"
      .. "只按所有表面（含平台）的实际消耗 output 统计，生产、存箱、丢弃或市场购买不算。\n"
      .. "七项全部达标后自动记入通关里程碑与榜单。\n"
      .. "注意：本图不使用公共「场景世界」页写的科研产能 44 级或采矿产能 222 级通关条件。",
    T.color.header_coins, false, "sf_map_diggy_victory")
  block(body, width, text_width, "item/coin", "洞穴威胁与经济",
    "宝箱、蛇形洞、守卫房、绿洲、挖掘刷怪与机器噪音会增加扩张风险；\n"
      .. "Nauvis 为普通虫、Gleba 为五足虫；Fulgora/Aquilo 无普通虫，仅环境威胁。\n"
      .. "效率模块降噪、速度模块增噪，噪音过高会从裸露岩面引来攻击。\n"
      .. "继承场景世界时间工资、统一市场与击杀奖励；出生市场被毁 5 秒后重置。",
    T.color.header_walk, false, "sf_map_diggy_economy")
end

return UI
