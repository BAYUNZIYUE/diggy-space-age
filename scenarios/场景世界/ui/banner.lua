-- 屏幕中央阶段公告：自动居中、可点「关闭」立即消失，或到时间自动消失。
local Config = require("config")
local T = require("ui.tokens")
local Style = require("ui.style")
local H = require("ui.helpers")

local Banner = {}
local NAME = "sf_stage_banner"
local ACTIONS_NAME = "sf_stage_banner_actions"
local CLOSE_NAME = "sf_stage_banner_close"

function Banner.show(player, title, subtitle)
  if not player or not player.valid then return end
  local old = player.gui.screen[NAME]
  if old then old.destroy() end

  local frame = player.gui.screen.add { type = "frame", name = NAME, direction = "vertical" }
  Style.set(frame, Style.names.message_error)
  Style.pad(frame, T.spacing.lg)
  frame.auto_center = true
  -- 有关闭按钮，所以外框必须接收点击；内部的文字仍然点击穿透。
  frame.ignored_by_interaction = false
  frame.style.minimal_width = 460
  frame.style.maximal_width = 540
  Style.prop(frame, "horizontal_align", "center")
  frame.tags = { hide_at = game.tick + (Config.ui.stage_banner_ticks or 10 * 60) }

  H.label(frame, title, {
    name = "sf_stage_banner_title",
    font = T.font.h1,
    color = T.color.danger,
    align = "center",
    width = 440,
    wrap = true,
  }).ignored_by_interaction = true

  if subtitle and subtitle ~= "" then
    H.label(frame, subtitle, {
      name = "sf_stage_banner_subtitle",
      font = T.font.body,
      color = T.color.text_primary,
      align = "center",
      width = 440,
      wrap = true,
    }).ignored_by_interaction = true
  end

  local actions = frame.add { type = "flow", name = ACTIONS_NAME, direction = "horizontal" }
  actions.style.horizontal_align = "center"
  actions.style.top_margin = T.spacing.sm
  H.button(actions, "关闭", CLOSE_NAME, {
    style = Style.names.button_secondary,
    width = 96,
    height = T.height.standard,
  })
end

function Banner.on_click(player, event)
  local element = event.element
  if not element or not element.valid or element.name ~= CLOSE_NAME then
    return false
  end
  local frame = player.gui.screen[NAME]
  if not frame or not frame.valid then
    return false
  end
  local actions = frame[ACTIONS_NAME]
  if not actions or actions[CLOSE_NAME] ~= element then
    return false
  end
  frame.destroy()
  return true
end

function Banner.announce(title, subtitle)
  for _, player in pairs(game.connected_players) do
    Banner.show(player, title, subtitle)
  end
end

function Banner.update()
  for _, player in pairs(game.connected_players) do
    local frame = player.gui.screen[NAME]
    if frame and frame.valid and game.tick >= (frame.tags.hide_at or 0) then
      frame.destroy()
    end
  end
end

return Banner
