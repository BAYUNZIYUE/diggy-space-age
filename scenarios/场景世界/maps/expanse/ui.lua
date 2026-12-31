local Expanse = require("maps.expanse.main")
local T = require("ui.tokens")
local H = require("ui.helpers")
local UI = {}

function UI.chests(player, chest_button)
  local invasion = Expanse.get_invasion_info()
  local caption = string.format("[img=item/requester-chest] %d/%d", invasion.current, invasion.possible)
  if chest_button.caption ~= caption then chest_button.caption = caption end
  local chest_tooltip = string.format("蓝箱统计：下一次虫群入侵 %d/%d 可能位置，%d 组",
    invasion.current, invasion.possible, invasion.groups)
  if invasion.seconds then
    chest_tooltip = chest_tooltip .. string.format("\n已锁定入侵，距冲击 %d 秒", invasion.seconds)
  elseif invasion.waves > 0 then
    chest_tooltip = chest_tooltip .. string.format("\n入侵中，还剩 %d 波", invasion.waves)
  end
  chest_button.style.font_color = invasion.waves > 0 and T.color.danger or T.color.header_online
  if chest_button.tooltip ~= chest_tooltip then chest_button.tooltip = chest_tooltip end
end

function UI.draw_map(body, width, text_width, block)
  -- 以物换地当前地图页面的第一行：来源致谢介绍。
  H.label(body, "地图：以物换地改自comfy的expanse，在此感谢！", {
    name = "sf_map_expanse_credit", width = text_width, wrap = true, color = T.color.text_primary,
  })
  -- 每段正文按语义手动断成等宽短行，避免数字和单位被拆到两行、行尾留下大片空白。
  block(body, width, text_width, "item/requester-chest", "交货开地",
    "向边界蓝箱分批交货，解锁相邻的 16×16 地块。\n主副箱任选其一。向任一箱投入 3 分钟收益，\n可重掷该地块的整组报价，每个蓝箱限重掷一次。",
    T.color.header_built, false, "sf_map_delivery")
  local dirs = Expanse.get_directions()
  local compass = dirs and ("新地向"..dirs[5].."，祝融向"..dirs[6].."，雷神向"..dirs[7].."，句芒向"..dirs[8].."。\n") or ""
  block(body, width, text_width, "item/rocket-silo", "探索三星",
    compass .. "150～192 格分方向找井，6、7、8 号井分别开启对应大陆。\n224 格起按大陆交货，9、10 号井开放混合及终局需求。\n三星各限 80×80，挖掘科技需前往当地解锁。",
    T.color.header_online, false, "sf_map_planets")
  block(body, width, text_width, "item/coin", "土地与收益",
    "每块地增加 3 金/分钟，最多计入 300 块。\n多人按有效在线人数分配。水下矿可填海开采，出生市场常驻木材。\n换货花费 1 分钟个人收益，仅出生市场可花 30 分钟收益买地。\n无限科技每升一级自动赠地一块，同样可能触发入侵。\n击杀沙虫、虫巢、重踏可得金币，炮塔奖励由活跃玩家均分。",
    T.color.header_coins, false, "sf_map_land")
  block(body, width, text_width, "item/repair-pack", "保护出生市场",
    "突袭保护 4 小时，首波约在 4 小时 10 分钟后，之后每 10 分钟一波。\n虫群从紧邻外侧虚空的已开地块进攻。预警后请撤走红圈内的建筑。\n开地入侵另计。及时用维修包修复市场。\n摧毁出生市场后，本地图将在 5 秒后重置。",
    T.color.header_deaths, false, "sf_map_protect")
end

return UI
