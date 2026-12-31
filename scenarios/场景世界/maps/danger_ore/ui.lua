-- 危险矿场的场景页正文与专属「开地阈值」面板。
local T = require("ui.tokens")
local H = require("ui.helpers")
local Terraforming = require("maps.danger_ore.terraforming")

local Screen = {
  title = "[img=utility/side_menu_map_icon] 危险矿场 · 开地阈值",
  title_color = T.color.header_online,
  width = 648,
  content_height = 500,
}

local function build_rows(panel, info)
  local content = panel.content
  H.section(content, "side_menu_map_icon", "污染开地", nil, T.color.header_online)
  H.info_row(content, "当前开地阈值", tostring(info.threshold), { name = "sf_danger_threshold", label_width = 132, bold = true, color = T.color.header_online })
  H.info_row(content, "下一阈值", tostring(info.next_threshold), { name = "sf_danger_next_threshold", label_width = 132 })
  H.info_row(content, "阈值上限", tostring(info.cap), { name = "sf_danger_cap", label_width = 132 })
  H.info_row(content, "已解锁区块", tostring(info.unlocked), { name = "sf_danger_unlocked", label_width = 132 })
  H.info_row(content, "待解锁相邻暗区", tostring(info.queued), { name = "sf_danger_queued", label_width = 132 })

  H.section(content, "item/cliff-explosives", "污染最高的相邻黑暗区块", "前 8 个", T.color.header_kills)
  H.label(content, "只统计与已开发区块相邻的黑暗区块，按当前污染从高到低排列；点击某行发送 GPS 并移动视角。", {
    color = T.color.text_secondary, width = panel.width - 62, wrap = true,
  })
  if #info.rows == 0 then
    H.label(content, "暂无待解锁的相邻黑暗区块。", { color = T.color.text_secondary })
    return
  end
  for i, row in ipairs(info.rows) do
    local caption = string.format("(%d, %d)  ·  污染 %d / 阈值 %d", row.cx, row.cy, row.pollution, info.threshold)
    local button = H.button(content, caption, "sf_danger_chunk_" .. i, { tooltip = "点击发送 GPS 并移动视角到该区块" })
    button.style.horizontally_stretchable = true
    button.tags = { cx = row.cx, cy = row.cy }
  end
  if info.remaining and info.remaining > 0 then
    H.label(content, string.format("另有 %d 个圈外区块未显示。", info.remaining), {
      color = T.color.text_secondary, width = panel.width - 62, wrap = true,
    })
  end
end

function Screen.build(player, panel)
  panel.content.clear()
  panel.action.clear()
  local info = Terraforming.get_info()
  if not info then
    H.label(panel.content, "当前地图未运行危险矿场。", { color = T.color.text_secondary })
    return
  end
  build_rows(panel, info)
end

function Screen.refresh(player, panel)
  local info = Terraforming.get_info()
  if not info then
    return
  end
  local parts = { "threshold", info.threshold, info.next_threshold, info.cap, info.unlocked, info.queued, #info.rows }
  for _, row in ipairs(info.rows) do
    parts[#parts + 1] = row.cx .. ":" .. row.cy .. ":" .. row.pollution
  end
  local signature = table.concat(parts, "|")
  if panel.content.tags and panel.content.tags.signature == signature then
    return
  end
  panel.content.clear()
  panel.action.clear()
  panel.content.tags = { signature = signature }
  build_rows(panel, info)
end

function Screen.on_click(player, event)
  local element = event.element
  if not element or not element.valid then
    return false
  end
  local name = element.name
  if name:sub(1, #"sf_danger_chunk_") ~= "sf_danger_chunk_" then
    return false
  end
  local tags = element.tags
  if tags and tags.cx and tags.cy then
    Terraforming.focus_chunk(player, tags.cx, tags.cy)
  end
  return true, false
end

Screen.resize = Screen.build

function Screen.update_button(player, button)
  local info = Terraforming.get_info()
  local caption
  local tooltip
  if info then
    caption = string.format("阈值 %d", info.threshold)
    tooltip = string.format("当前开地阈值 %d，下一阈值 %d，已解锁 %d 块，圈外待解锁 %d 块",
      info.threshold, info.next_threshold, info.unlocked, info.queued)
  else
    caption = "开地阈值"
    tooltip = "当前开地阈值与圈外区块"
  end
  if button.caption ~= caption then
    button.caption = caption
  end
  if button.tooltip ~= tooltip then
    button.tooltip = tooltip
  end
end

function Screen.draw_map(body, width, text_width, block)
  H.label(body, "地图：危险矿场改自 RedMew 的 danger-ore-space-age，在此感谢！", {
    name = "sf_map_danger_credit", width = text_width, wrap = true, color = T.color.text_primary,
  })
  local directions = { "西南", "东南", "东北", "西北" }
  local location = {}
  for i, theme in ipairs(storage.run.danger_ore.theme_order) do
    location[theme] = directions[i]
  end
  block(body, width, text_width, "item/radar", "建厂选址与外星敌人",
    string.format("建议优先在雷神（%s）和地球（%s）地形建厂。\n"
      .. "点亮祝融发现科技 600 秒后，祝融地形（%s）会出现撼地虫。\n"
      .. "点亮句芒发现科技 600 秒后，句芒地形（%s）会出现五足虫。\n"
      .. "两项倒计时独立，每分钟提醒一次。请在出虫前搬走对应地形上的建筑，以免被毁。",
      location.fulgora, location.earth, location.vulcanus, location.gleba),
    T.color.header_kills, false, "sf_map_danger_siting")
  block(body, width, text_width, "item/firearm-magazine", "虫群突袭",
    "开局保护 1 小时，之后每 20 分钟从已开边缘污染最高的区块进攻出生市场，并列随机。\n"
      .. "污染开地另有 5% 概率在新地块触发一波，不重置定时突袭。预警冲突时额外波排队。\n"
      .. "提前 60 秒锁定位置，红圈半径 8 格内的玩家建筑将被摧毁。点击顶栏突袭倒计时查看敌情和定位。\n"
      .. "突袭撕咬虫、喷吐虫按体型和品质发放赏金，突袭特殊虫无赏金。",
    T.color.header_kills, false, "sf_map_danger_raid")
  block(body, width, text_width, "item/coal", "煤海与四大地形",
    "新地星铺满煤矿，分为地球、祝融、雷神、句芒四块地形。\n四种地形都有铁石、铜石和煤石混矿，背景煤储量减半，混矿储量不减。\n句芒地形的两种天然果土分别成环。铀矿（富裕 ×5）只在地球；\n钨、方解石、硫酸泉只在祝融（钨/方解石分布各为原 2 倍，初始 512 内各有一块保底矿；\n硫酸泉分布 200%、大小 1/3）；废料（范围 ×2、富裕 ×8）只在雷神地形。\n四种地形都有虫巢和沙虫，天然分布率减半。重踏虫距出生点至少 320 格。\n地球另有纯石矿 300% 与天然油井（分布/大小 300%、富裕 400%），出生地附近固定 1000% 油井；\n全图无岩浆、油海、氨海贴图。",
    T.color.header_built, false, "sf_map_danger_terrain")
  block(body, width, text_width, "item/firearm-magazine", "煤矿建造限制",
    "新地星占地内有背景煤或混矿中的煤时，只允许放置管道/泵、传送带/地下带、电线杆、\n采矿机、车辆、铁轨/车站/信号及各类炮塔武器。\n其他建筑会被拆除并退款。采尽占地内的煤矿即可建造，其他矿物及外星煤矿不受此限制。\n所有允许建筑及采矿机都支持全部品质，退款保留品质。\n顶栏清理按钮为白色描边的 32 像素虫尸按钮，右侧仅留 4px 缝隙。",
    T.color.header_kills, false, "sf_map_danger_build")
  block(body, width, text_width, "item/cliff-explosives", "污染开地与外星",
    "起始 512×512 格，只有紧邻已开发区的黑暗区块会显示污染/阈值；\n区块污染超过阈值后解锁并扩展前沿，阈值 400 起、每块 +4、最高 15000。\n污染对进化因子的贡献降为原来的 1/5（系数 0.00000018），污染排放与扩散/吸收仍为原版默认。\n祝融、句芒、雷神、玄冥的发现科技预置 80% 进度，实际花费 2 倍。\n科技树总价仍显示 10 倍，其他科技成本不变。\n实际星球自然生成，保留各星球市场。需前往外星探索采集解锁科技。\n祝融和雷神的矿物频率、大小、富裕度均为 17%。\n雷神岛屿频率 17%、大小最低。祝融、雷神和句芒的悬崖保持默认。\n句芒五足虫巢频率和大小最高，两种天然果土各保留约 1/6。\n玄冥保留原版地形，天然矿 300%（盐水富裕 500%）。\n太空专属、玄冥/低压配方与建筑不能在地球使用；\n其他星球专属配方在地球忽略气压/磁场限制。",
    T.color.header_online, false, "sf_map_danger_terraforming")
  block(body, width, text_width, "item/coin", "收益与通关",
    "开局已研究军工学：解锁冲锋枪、霰弹枪与霰弹，并计入 3 金/分钟科技工资。\n时间工资 5 金/分钟起，每小时 +5，最高 200；\n科技工资 5 倍，科技收入上限同步提高到 1400（框架 700 的 2 倍）；\n采矿产能需先完成其余有限科技，无限科技及采矿产能 1、2、3 不计入。\n每级采矿产能 +10%，另加 10 金/分钟。只有额外金币在 50 级封顶（+500）。\n单人理论最高 2100 金/分钟，多人按框架规则分配；\n自然敌人击杀奖励（1 倍、不乘品质）：重踏五足虫 500/2500/5000，\n撼地虫 1000/5000/10000；自然生成的撕咬虫/喷吐虫不发金币。\n科研产能 44 级或采矿产能 222 级通关；出生市场被毁 5 秒后重置。",
    T.color.header_coins, false, "sf_map_danger_economy")
end

return Screen
