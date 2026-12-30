--[[
C6 按钮三档：primary / secondary / danger。
primary 一屏最多一个；danger 必须二次确认。
]]--

local T = require("ui.tokens")
local Style = require("ui.style")
local H = require("ui.helpers")

local Buttons = {}

function Buttons.primary(parent, caption, name, opts)
  opts = opts or {}
  opts.style = opts.style or Style.names.button_primary
  opts.width = opts.width or 120
  opts.height = opts.height or T.height.primary
  return H.button(parent, caption, name, opts)
end

function Buttons.secondary(parent, caption, name, opts)
  opts = opts or {}
  opts.style = opts.style or Style.names.button_secondary
  opts.width = opts.width or 96
  opts.height = opts.height or T.height.primary
  return H.button(parent, caption, name, opts)
end

function Buttons.danger(parent, caption, name, opts)
  opts = opts or {}
  opts.style = opts.style or Style.names.button_danger
  opts.width = opts.width or 120
  opts.height = opts.height or T.height.primary
  return H.button(parent, caption, name, opts)
end

function Buttons.icon(parent, sprite, name, tooltip, opts)
  return H.icon_button(parent, sprite, name, tooltip, opts)
end

return Buttons
