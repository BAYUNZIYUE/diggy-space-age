-- 框架独立突袭面板和顶栏共用同一份在线时钟。界面不推进波次。
local Maps = require("maps.init")
local Raid = require("raid.main")
local H = require("ui.helpers")
local T = require("ui.tokens")

local UI = {
  title = "[img=entity/medium-biter] 虫群突袭",
  title_color = T.color.header_kills,
  width = 620,
  content_height = 360,
}

local function clock(seconds)
  return string.format("%02d:%02d", math.floor(seconds / 60), seconds % 60)
end

local function timer()
  local r = storage.run and storage.run.raid
  if r then return r end
  -- 重置收尾重建顶栏时，首个在线 tick 可能尚未初始化突袭。
  local cfg = Maps.active().raid
  return { protection = cfg.protection or 3600, left = cfg.first or cfg.interval or 600, number = 0 }
end

local function phase(r)
  if r.protection > 0 then return "开局保护", r.protection, T.color.header_built end
  if r.lock then return "突袭预警", r.left, T.color.header_deaths end
  if r.search then return "确认进攻路线", r.left, T.color.header_kills end
  return "距离突袭", r.left, T.color.accent
end

function UI.button_caption()
  local r = timer()
  return clock(r.protection + r.left)
end

local function update_links(box, lock)
  local points = lock and lock.points or {}
  local links = box.links
  if #links.children ~= #points then
    links.clear()
    for i = 1, #points do
      links.add { type = "button", name = "sf_raid_point_" .. i }
    end
  end
  for i, p in ipairs(points) do
    local button = links.children[i]
    local gps = Raid.gps(p, lock.surface)
    if button.tooltip ~= gps then
      button.caption = string.format("定位 %d    (%.1f, %.1f)", i, p.x, p.y)
      button.tooltip = gps
    end
  end
end

function UI.refresh(player, panel)
  local box = panel.content.sf_raid
  local r = timer()
  local state, seconds, color = phase(r)
  local cfg = Maps.active().raid
  local extra = r.regular_due
  box.timer.caption = (extra and "额外突袭 · " or "") .. state .. "    " .. clock(seconds)
  box.timer.style.font_color = color
  local lock = r.lock
  local plan = lock or r.preview
  local number = r.number + 1
  if plan then
    box.info.caption = string.format("第 %d 波    %s %d 只    特殊敌人  %s\n进化 %.2f%%    科技阶段 %d    进度 %.2f%%    普通虫品质提升约 %d%%",
      number, lock and "已锁定" or "预计", plan.count + #plan.extra, Raid.special(plan),
      plan.evolution * 100, plan.stage, plan.progress * 100, plan.weights and 10 or 0)
  elseif r.protection > 0 then
    box.info.caption = "保护结束后，首波倒计时 " .. clock(cfg.first or cfg.interval or 600)
  else
    box.info.caption = "第 " .. number .. " 波"
  end
  box.regular.visible = extra ~= nil
  if extra then box.regular.caption = "定时突袭    " .. clock(math.max(0, extra - r.clock)) end
  box.waiting.caption = lock and ("请撤离红圈内的建筑，清除半径 " .. lock.radius .. " 格。点击坐标发送 GPS 并查看位置。")
    or "等待锁定进攻位置。预警开始后可点击坐标定位。"
  box.waiting.style.font_color = lock and T.color.header_deaths or T.color.text_secondary
  update_links(box, lock)
end

function UI.build(player, panel)
  panel.content.clear()
  local cfg = Maps.active().raid
  local box = panel.content.add { type = "flow", name = "sf_raid", direction = "vertical" }
  box.style.vertical_spacing = T.spacing.sm
  local width = math.max(1, panel.width - 62)
  H.label(box, "", { name = "timer", font = T.font.h1, wrap = true, width = width })
  H.label(box, "", { name = "regular", font = T.font.bold, color = T.color.accent })
  H.label(box, "", { name = "info", font = T.font.body, wrap = true, width = width })
  H.label(box, string.format("定时间隔 %s    提前 %d 秒预警    无人在线时暂停", clock(cfg.interval or 600), cfg.warning or 60),
    { color = T.color.text_secondary, wrap = true, width = width })
  H.section(box, "utility/side_menu_map_icon", "进攻位置", nil, T.color.header_online)
  H.label(box, "", { name = "waiting", wrap = true, width = width })
  box.add { type = "flow", name = "links", direction = "vertical" }
  UI.refresh(player, panel)
end

function UI.on_click(player, event)
  local index = tonumber(event.element.name:match("^sf_raid_point_(%d+)$"))
  if not index then return false end
  local r = storage.run and storage.run.raid
  local p = r and r.lock and r.lock.points[index]
  if p then
    player.print(Raid.gps(p, r.lock.surface))
    pcall(function()
      player.set_controller { type = defines.controllers.remote, surface = game.surfaces[r.lock.surface], position = p, zoom = 1 }
    end)
  end
  return true
end

return UI
