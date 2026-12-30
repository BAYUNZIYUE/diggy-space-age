--[[
C4 预设行：整行按钮，高 40，左侧圆点/勾选表达选中。
2.1.25 无法画 3px 左边条，这里用 ● / ○ + 强调色文字替代。
]]--

local T = require("ui.tokens")
local Style = require("ui.style")
local H = require("ui.helpers")

local PresetRow = {}

function PresetRow.create(parent, props)
  local caption = (props.selected and "● " or "○ ") .. (props.name or "")
  local button = H.select_button(parent, caption, props.name_id, {
    width = props.width or 248,
    height = T.height.primary,
    enabled = props.enabled ~= false,
    toggled = props.selected,
    tooltip = props.tooltip,
  })
  Style.prop(button, "horizontal_align", "left")
  return button
end

return PresetRow
