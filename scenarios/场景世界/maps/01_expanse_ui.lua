-- 蓝箱按发现顺序分页。倒计时单独刷新，避免滚动时每秒重建整页。
local T = require("ui.tokens")
local H = require("ui.helpers")
local Panel = require("ui.components.panel")
local Expanse = require("maps.expanse.main")
local Market = require("market")
local Economy = require("economy")

local Screen = {
  title = "[img=item/requester-chest] 以物换地 · 蓝箱",
  title_color = T.color.header_online,
  width = 648,
  content_height = 500,
}
local PAGE_SIZE = 8

local function items_text(price)
  local items = {}
  for _, item in ipairs(price) do
    local quality = item.quality ~= "normal" and (",quality=" .. item.quality) or ""
    items[#items + 1] = string.format("[item=%s%s] ×%d", item.name, quality, item.count)
  end
  return table.concat(items, "    ")
end

local function summary(player, requested_page)
  local chests, count, page, pages = Expanse.get_chests(requested_page, PAGE_SIZE)
  local rows = {}
  local parts = {page, pages, count, Economy.payout(player.force)}
  for _, chest in ipairs(chests) do
    local alternative = chest.alternative
    local row = { chest = chest, text = items_text(chest.price) }
    if alternative and alternative.entity.valid then
      local pos = alternative.entity.position
      row.other = string.format("或交普通箱（%d, %d）  %s", math.floor(pos.x), math.floor(pos.y),
        items_text(alternative.price))
    end
    rows[#rows + 1] = row
    parts[#parts + 1] = chest.unit_number .. ":" .. row.text .. ":" .. (row.other or "") .. ":" .. tostring(chest.rerolled == true)
  end
  return {page = page, pages = pages, rows = rows, count = count,
    invasion = Expanse.get_invasion_info(), signature = table.concat(parts, "|")}
end

local function refresh_warning(panel, info)
  local content = panel.content
  local invasion = content.sf_expanse_invasion_row.sf_expanse_invasion
  invasion.caption = string.format("%d / %d 可能的位置 · %d 组", info.current, info.possible, info.groups)
  local warning = content.sf_expanse_warning
  if info.seconds then
    warning.caption = string.format("入侵已锁定，距下一次冲击 %d 秒。还有 %d 波虫群。", info.seconds, info.waves)
  elseif info.waves > 0 then
    warning.caption = string.format("入侵进行中，还有 %d 波虫群。", info.waves)
  else
    warning.caption = "候选位置达到阈值后开始 120 秒倒计时。请保护出生市场。"
  end
  warning.style.font_color = info.waves > 0 and T.color.danger or T.color.text_secondary
  local hp = Market.get_spawn_state("nauvis")
  if hp then
    local label = content.sf_expanse_hp_row.sf_expanse_hp
    label.caption = string.format("%d / %d  ·  可维修 · 摧毁后 5 秒重开", math.ceil(hp.hp), hp.max_hp)
    label.style.font_color = hp.hp <= hp.max_hp * 0.3 and T.color.danger or T.color.header_built
  end
end

local function draw(panel, view)
  local content = panel.content
  content.clear()
  panel.action.clear()
  content.tags = {page = view.page, signature = view.signature}
  local width = panel.width - 62
  H.section(content, "item/defender-capsule", "虫群预警", nil, T.color.header_kills)
  H.info_row(content, "下一次虫群入侵", "", {label_width = 128, color = T.color.header_kills, name = "sf_expanse_invasion"})
  H.info_row(content, "出生市场耐久", "", {label_width = 128, name = "sf_expanse_hp"})
  H.label(content, "", {name = "sf_expanse_warning", width = width, wrap = true})
  refresh_warning(panel, view.invasion)

  H.section(content, "item/requester-chest", "宝箱需求", "最近发现优先", T.color.header_online)
  H.info_row(content, "已发现蓝箱", tostring(view.count), {bold = true, color = T.color.header_online}).name = "sf_expanse_chests"
  H.label(content, "按剩余需求交货，开关箱子时结算。双箱任选其一，进度独立。向任一箱投币只重掷本地块整组报价，费用为活跃玩家 3 分钟收益；每个蓝箱只能重掷一次，多放的金币会退回。", {
    width = width, wrap = true, color = T.color.text_secondary,
  })
  if view.count == 0 then
    H.label(content, "暂无待交货的蓝箱。", {color = T.color.text_secondary})
  end
  for _, row in ipairs(view.rows) do
    local chest = row.chest
    local pos = chest.position
    H.separator(content)
    local reroll_text = chest.rerolled
      and "已重掷（每个蓝箱限一次）"
      or string.format("重掷 [item=coin] ×%d（每个蓝箱限一次）", chest.reroll_cost)
    H.label(content, string.format("蓝箱（%d, %d）   ·   %s",
      math.floor(pos.x), math.floor(pos.y), reroll_text), {color = T.color.info, font = T.font.bold})
    H.label(content, row.text, {width = width, wrap = true, color = T.color.text_primary})
    if row.other then
      H.label(content, row.other, {width = width, wrap = true, color = T.color.text_secondary})
    end
  end
  if view.pages > 1 then
    local nav = panel.action.add{type = "flow", direction = "horizontal"}
    nav.style.vertical_align = "center"
    H.button(nav, "上一页", "sf_chests_prev").enabled = view.page > 1
    H.label(nav, string.format("  %d / %d  ", view.page, view.pages), {color = T.color.header_online})
    H.button(nav, "下一页", "sf_chests_next").enabled = view.page < view.pages
  end
end

function Screen.build(player, panel)
  draw(panel, summary(player, panel.content.tags.page))
end

function Screen.refresh(player, panel)
  local view = summary(player, panel.content.tags.page)
  if panel.content.tags.signature ~= view.signature then
    draw(panel, view)
  else
    refresh_warning(panel, view.invasion)
  end
end

function Screen.on_click(player, event)
  local name = event.element.name
  if name ~= "sf_chests_prev" and name ~= "sf_chests_next" then return false end
  local panel = Panel.parts(Panel.get(player))
  local step = name == "sf_chests_next" and 1 or -1
  panel.content.tags = {page = (panel.content.tags.page or 1) + step}
  panel.scroll.scroll_to_top()
  return true, true
end

Screen.resize = Screen.build
return Screen
