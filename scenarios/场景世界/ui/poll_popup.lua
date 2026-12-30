-- 只邀请发起时在线的玩家。队列随个人窗口保存，关闭后不会被定时刷新重新打开。
local Poll = require("poll_data")
local H = require("ui.helpers")
local Style = require("ui.style")
local T = require("ui.tokens")
local Layout = require("ui.layout")

local Popup = {}
local NAME = "sf_poll_popup"

local function draw(player, frame, poll)
  frame.clear()
  local width = math.min(460, Layout.viewport(player) - 2 * T.spacing.xl)
  local header = frame.add {type="flow", name="header", direction="horizontal"}
  header.style.vertical_align = "center"
  header.style.horizontally_stretchable = true
  H.label(header, "[img=item/programmable-speaker] 投票 #" .. poll.id, {
    font=T.font.bold, color=T.color.header_player, stretch=true,
  })
  H.label(header, Poll.remaining_text(poll), {
    name="remaining", width=T.width.time, align="right", color=T.color.header_online,
  })
  H.button(header, "关闭", "sf_poll_popup_close", {
    width=64, height=T.height.compact, style=Style.names.button_secondary,
    tooltip="仅关闭这条提醒，仍可从顶栏「投票」参与。",
  })
  H.label(frame, poll.question, {
    name="question", width=width, wrap=true, font=T.font.bold, color=T.color.text_primary,
  })
  H.label(frame, poll.created_by .. " 发起 · 点击选项投票，可在顶栏改票", {
    width=width, wrap=true, font=T.font.small, color=T.color.text_secondary,
  })
  for i, option in ipairs(poll.options) do
    local button = H.button(frame, option.text, "sf_poll_pick_" .. i, {
      width=width, align="left", tooltip=option.text,
    })
    button.style.top_margin = T.spacing.xs
    Style.prop(button, "single_line", false)
  end
end

-- 仅在当前问题改变时重建选项，不打断正在操作的玩家。
local function advance(player, frame, ids)
  local previous = frame.tags.current
  while ids[1] do
    local poll = Poll.get(ids[1])
    if Poll.is_open(poll) and not poll.voters[player.name] then
      frame.tags = {current=poll.id, ids=ids}
      if poll.id ~= previous then draw(player, frame, poll) end
      return
    end
    table.remove(ids, 1)
  end
  frame.destroy()
end

function Popup.show(poll)
  for _, player in pairs(game.connected_players) do
    local screen = player.gui.screen
    local frame = screen[NAME]
    if not frame then
      frame = screen.add {type="frame", name=NAME, direction="vertical"}
      Style.pad(frame, T.spacing.md)
      -- 不设置 player.opened，避免关闭玩家正在使用的面板或背包。
      frame.auto_center = true
    end
    local ids = frame.tags.ids or {}
    ids[#ids + 1] = poll.id
    advance(player, frame, ids)
  end
end

function Popup.remove(id)
  for _, player in pairs(game.connected_players) do
    local frame = player.gui.screen[NAME]
    if frame then
      local ids = frame.tags.ids
      for i, queued in ipairs(ids) do
        if queued == id then table.remove(ids, i) break end
      end
      advance(player, frame, ids)
    end
  end
end

function Popup.update(player)
  local frame = player.gui.screen[NAME]
  if not frame then return end
  local tags = frame.tags
  local poll = Poll.get(tags.current)
  if not Poll.is_open(poll) or poll.voters[player.name] then
    advance(player, frame, tags.ids)
  else
    frame.header.remaining.caption = Poll.remaining_text(poll)
  end
end

function Popup.on_click(player, event)
  local element = event.element
  local frame = player.gui.screen[NAME]
  if not frame or not element or not element.valid then return false end
  if element == frame.header.sf_poll_popup_close then
    local ids = frame.tags.ids
    table.remove(ids, 1)
    advance(player, frame, ids)
    return true
  end
  local index = element.name:match("^sf_poll_pick_(%d+)$")
  if not index or element.parent ~= frame then return false end
  local id = frame.tags.current
  local ok, message = Poll.vote(player, id, tonumber(index))
  if ok then
    player.print("[投票] #" .. id .. " 已投票，可在顶栏「投票」中改票。")
  else
    player.print("[投票] " .. message)
    Popup.update(player)
  end
  return true
end

return Popup
