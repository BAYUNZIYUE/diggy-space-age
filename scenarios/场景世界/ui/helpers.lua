--[[
原子控件：label / button / 图标按钮 / 分隔线 / 占位 / 分组标题 / 空态。
布局代码只调用这些，不直接堆 style 魔法数字。
]]--

local T = require("ui.tokens")
local Style = require("ui.style")

local H = {}

local function apply_common(element, opts)
  if opts.name then
    element.name = opts.name
  end
  if opts.tooltip then
    element.tooltip = opts.tooltip
  end
  if opts.width then
    Style.prop(element, "minimal_width", opts.width)
    Style.prop(element, "maximal_width", opts.width)
  end
  if opts.height then
    Style.prop(element, "minimal_height", opts.height)
    Style.prop(element, "maximal_height", opts.height)
  end
  if opts.font then
    Style.prop(element, "font", opts.font)
  end
  if opts.color then
    Style.color(element, opts.color)
  end
  if opts.align then
    Style.prop(element, "horizontal_align", opts.align)
  end
end

function H.label(parent, text, opts)
  opts = opts or {}
  local label = parent.add { type = "label", caption = text }
  if opts.style then
    Style.set(label, opts.style)
  end
  apply_common(label, opts)
  if opts.wrap ~= nil then
    Style.prop(label, "single_line", not opts.wrap)
  end
  if opts.stretch then
    Style.prop(label, "horizontally_stretchable", true)
  end
  return label
end

function H.button(parent, caption, name, opts)
  opts = opts or {}
  local button = parent.add { type = "button", name = name, caption = caption }
  Style.set(button, opts.style or Style.names.button, Style.names.button)
  apply_common(button, opts)
  if opts.height then
    Style.prop(button, "minimal_height", opts.height)
  else
    Style.prop(button, "minimal_height", T.height.standard)
  end
  if opts.color then
    Style.color(button, opts.color)
  end
  button.enabled = opts.enabled ~= false
  if opts.toggled ~= nil then
    button.toggled = opts.toggled
  end
  return button
end

function H.select_button(parent, caption, name, opts)
  opts.style = Style.names.button_select
  opts.font = T.font.bold
  opts.color = T.color.text_primary
  local button = H.button(parent, caption, name, opts)
  button.style.left_padding = T.spacing.sm
  button.style.right_padding = T.spacing.sm
  if not opts.width then button.style.minimal_width = 0 end
  button.style.selected_font_color = T.color.text_black
  return button
end

function H.action_note(panel, text, color)
  return H.label(panel.action, text, {
    width = math.max(1, panel.width - T.spacing.sm * 2),
    wrap = true, color = color or T.color.text_secondary,
  })
end

function H.icon_button(parent, sprite, name, tooltip, opts)
  opts = opts or {}
  local button = parent.add {
    type = "sprite-button",
    name = name,
    sprite = sprite,
    tooltip = tooltip,
  }
  Style.set(button, opts.style or Style.names.button_icon, Style.names.button)
  local size = opts.size or T.width.close
  Style.size(button, size, size)
  button.enabled = opts.enabled ~= false
  if opts.toggled ~= nil then
    button.toggled = opts.toggled
  end
  return button
end

function H.separator(parent, opts)
  opts = opts or {}
  local line = parent.add { type = "line" }
  Style.set(line, opts.style or Style.names.separator)
  Style.prop(line, "top_margin", opts.top or T.spacing.xs)
  Style.prop(line, "bottom_margin", opts.bottom or T.spacing.xs)
  return line
end

function H.spacer(parent, width, height)
  local widget = parent.add { type = "empty-widget" }
  Style.prop(widget, "width", width or 0)
  if height then
    Style.prop(widget, "height", height)
  end
  return widget
end

--- 分组标题条：图标 + 标题 + 右侧可选说明。
--- icon 可以写 utility 短名（如 "search"），也可以写完整路径（如 "item/coin"）。
local function section_icon(icon)
  if icon:find("/", 1, true) then
    return icon
  end
  return "utility/" .. icon
end

function H.section(parent, icon, title, right, color)
  local flow = parent.add { type = "flow", direction = "horizontal" }
  Style.prop(flow, "vertical_align", "center")
  Style.prop(flow, "minimal_height", 24)
  Style.prop(flow, "top_margin", T.spacing.sm)
  Style.prop(flow, "bottom_margin", T.spacing.xs)
  Style.prop(flow, "horizontal_spacing", T.spacing.sm)

  local text = title
  if icon then
    text = "[img=" .. section_icon(icon) .. "] " .. title
  end
  local label = H.label(flow, text, {
    font = T.font.h2,
    color = color or T.color.text_primary,
    style = Style.names.section_label,
    stretch = true,
  })
  Style.prop(label, "horizontally_stretchable", true)

  if right then
    H.label(flow, right, {
      font = T.font.small,
      color = T.color.text_secondary,
      align = "right",
    })
  end
  return flow
end

--- 固定高度空态：图标 + 次级文案。
function H.empty_state(parent, icon, text, height)
  local flow = parent.add { type = "flow", direction = "vertical" }
  Style.prop(flow, "minimal_height", height or T.height.empty)
  Style.prop(flow, "maximal_height", height or T.height.empty)
  Style.prop(flow, "horizontal_align", "center")
  Style.prop(flow, "vertical_align", "center")
  Style.prop(flow, "horizontal_spacing", T.spacing.xs)

  if icon then
    H.label(flow, "[img=utility/" .. icon .. "]", {
      font = T.font.h1,
      color = T.color.text_secondary,
      align = "center",
    })
  end
  H.label(flow, text or "暂无记录", {
    font = T.font.body,
    color = T.color.text_secondary,
    align = "center",
  })
  return flow
end

--- 两列信息行。
function H.info_row(parent, label, value, opts)
  opts = opts or {}
  -- 给动态行和数值分别命名，刷新时可直接定位，保留原数值控件名。
  local flow = parent.add { type = "flow", direction = "horizontal", name = opts.name and opts.name .. "_row" }
  Style.prop(flow, "horizontal_spacing", T.spacing.sm)
  H.label(flow, label, {
    font = T.font.body,
    color = opts.label_color or T.color.text_secondary,
    width = opts.label_width or 96,
  })
  return H.label(flow, value, {
    name = opts.name,
    font = opts.bold and T.font.bold or T.font.body,
    color = opts.color or T.color.text_primary,
    stretch = true,
  })
end

function H.set_min_height(element, height)
  Style.prop(element, "minimal_height", height)
  Style.prop(element, "maximal_height", height)
end

function H.set_width(element, width)
  Style.prop(element, "minimal_width", width)
  Style.prop(element, "maximal_width", width)
end

return H
