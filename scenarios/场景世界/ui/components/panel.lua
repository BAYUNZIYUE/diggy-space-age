local T = require("ui.tokens")
local Style = require("ui.style")
local H = require("ui.helpers")
local Layout = require("ui.layout")

local Panel = {}

local HOST = "sf_panel"
local HUD = "sf_hud"

function Panel.hud(player)
  local host = player.gui.top[HUD]
  if not host then
    host = player.gui.top.add { type = "flow", name = HUD, direction = "vertical" }
    host.style.vertical_spacing = T.spacing.sm
  end
  return host
end

function Panel.get(player)
  local hud = player.gui.top[HUD]
  return player.gui.screen[HOST] or (hud and hud[HOST])
end

function Panel.close(player)
  local frame = Panel.get(player)
  if not frame then return end
  if player.opened == frame then
    player.opened = nil
  end
  if frame.valid then frame.destroy() end
end

function Panel.parts(frame)
  local body = frame.sf_panel_body
  local scroll = body.sf_panel_scroll
  return {
    frame = frame,
    controls = body.sf_panel_controls,
    scroll = scroll,
    content = scroll.sf_panel_content,
    action = body.sf_panel_action,
    width = frame.style.maximal_width,
  }
end

function Panel.resize(player, opts)
  local frame = Panel.get(player)
  if not frame then return end
  local panel = Panel.parts(frame)
  local width, content_height = Layout.panel(player, opts)
  Style.size(frame, width)
  panel.scroll.style.maximal_height = content_height
  panel.width = width
  return panel
end

function Panel.create(player, opts)
  Panel.close(player)
  local docked = opts.id == "leaderboard"
  local has_controls = docked or opts.controls == true
  local root = player.gui.screen
  local frame = root.add { type = "frame", name = HOST, direction = "vertical" }
  Style.set(frame, Style.names.panel_outer, Style.names.panel_outer_fallback)
  Style.pad(frame, T.spacing.sm)
  frame.tags = { panel_id = opts.id }

  local header = frame.add { type = "flow", name = "sf_panel_header", direction = "horizontal" }
  header.style.horizontally_stretchable = true
  header.style.vertical_align = "center"
  header.style.minimal_height = docked and T.height.compact or T.height.title
  local title = H.label(header, opts.title, {
    font = T.font.h1,
    color = opts.title_color or T.color.text_primary,
    style = Style.names.title_label,
  })
  local drag = header.add { type = "empty-widget", style = "draggable_space" }
  drag.style.horizontally_stretchable = true
  drag.style.height = T.height.row
  -- 自检里的第二套 GUI 树不是真正的顶层 screen 元素，拖动属性只做容错设置。
  pcall(function()
    title.drag_target = frame
    header.drag_target = frame
    drag.drag_target = frame
  end)

  local body = frame.add { type = "flow", name = "sf_panel_body", direction = "vertical" }
  body.style.vertical_spacing = T.spacing.xs
  body.style.horizontally_stretchable = true
  if has_controls then
    local controls = body.add { type = "flow", name = "sf_panel_controls", direction = "vertical" }
    controls.style.horizontally_stretchable = true
    controls.style.vertical_spacing = T.spacing.sm
  end

  local scroll = body.add {
    type = "scroll-pane", name = "sf_panel_scroll", direction = "vertical",
    horizontal_scroll_policy = (docked or opts.controls) and "never" or "auto",
  }
  Style.set(scroll, Style.names.content_scroll_deep, Style.names.content_scroll)
  scroll.style.horizontally_stretchable = true
  scroll.style.horizontally_squashable = true
  Style.pad(scroll, T.spacing.sm)

  local content = scroll.add { type = "flow", name = "sf_panel_content", direction = "vertical" }
  content.style.horizontally_stretchable = true
  content.style.vertical_spacing = docked and 0 or T.spacing.sm

  -- action 区默认占位；Panels 在 build/resize/refresh 后按“是否有子元素”统一隐藏/显示。
  -- 这样无底部操作的弹窗不会留空白底边（与投票面板一致）。
  local action = body.add { type = "flow", name = "sf_panel_action", direction = "vertical" }
  action.style.horizontally_stretchable = true
  action.style.minimal_height = docked and T.height.compact or T.height.action
  action.style.vertical_align = "center"
  action.style.vertical_spacing = T.spacing.xs

  local panel = Panel.resize(player, opts)
  pcall(function()
    frame.auto_center = false
    frame.location = { x = 0, y = Layout.top_offset(player) }
  end)
  if not docked then
    player.opened = frame
  end
  return panel
end

return Panel
