-- 虫尸和建筑残骸都是 corpse。玩家遗体、重建幽灵和掉落物不属于该类型。
local Cleanup = {}
local Style = require("ui.style")
local T = require("ui.tokens")
local FRAME = "sf_cleanup_dock"
local RADIUS = 128
local WHITE_BORDER_SPRITE = "utility/white_square"

local function add_border(parent, name, width, height)
  local sprite = parent.add { type = "sprite", name = name, sprite = WHITE_BORDER_SPRITE }
  Style.size(sprite, width, height)
  Style.prop(sprite, "stretch_image_to_widget_size", true)
  sprite.ignored_by_interaction = true
  return sprite
end

function Cleanup.build(player, status)
  local legacy = player.gui.screen[FRAME]
  if legacy then legacy.destroy() end
  -- 用四边白色像素条把按钮围成 32×32 外框，白色描边比默认深色边框更显眼。
  local outer = T.height.standard
  local inner = outer - 2
  local frame = status.add { type = "flow", name = "sf_cleanup_frame", direction = "vertical" }
  frame.style.vertical_spacing = 0
  frame.style.left_margin = T.spacing.xs
  add_border(frame, "sf_cleanup_border_top", outer, 1)
  local middle = frame.add { type = "flow", name = "sf_cleanup_middle", direction = "horizontal" }
  middle.style.horizontal_spacing = 0
  add_border(middle, "sf_cleanup_border_left", 1, inner)
  local button = middle.add {
    type = "sprite-button", name = "sf_top_cleanup", sprite = "entity/big-biter",
    tooltip = "清理周围上下左右各 128 格内的虫尸和建筑残骸。\n保留重建任务、蓝图、玩家遗体、地面物品和活虫。",
  }
  Style.set(button, Style.names.button_select, Style.names.button)
  Style.size(button, inner, inner)
  for _, edge in ipairs({ "left_padding", "right_padding", "top_padding", "bottom_padding" }) do
    Style.prop(button, edge, 0)
  end
  add_border(middle, "sf_cleanup_border_right", 1, inner)
  add_border(frame, "sf_cleanup_border_bottom", outer, 1)
end

local function is_debris(e)
  if not e.valid or e.type ~= "corpse" or e.name == "character-corpse" then return false end
  if e.name:find("character",1,true) or e.name:find("player",1,true) then return false end
  return e.name:match("%-remnants$") or e.name:match("%-corpse$")
end

function Cleanup.click(player, event)
  local hud = player.gui.top.sf_hud
  local bar = hud and hud.sf_top_bar
  local status = bar and bar.sf_top_status
  local frame = status and status.sf_cleanup_frame
  local middle = frame and frame.sf_cleanup_middle
  if not middle or event.element ~= middle.sf_top_cleanup then return false end
  if event.button and event.button ~= defines.mouse_button_type.left then return true end
  local run = storage.run
  if not run or not run.active or storage.reset.state ~= "idle" then return true end
  local pos, surface = player.position, player.surface
  local area = {{pos.x-RADIUS,pos.y-RADIUS},{pos.x+RADIUS,pos.y+RADIUS}}
  local corpses = 0
  for _, e in pairs(surface.find_entities_filtered{area=area,type="corpse"}) do
    if is_debris(e) and e.destroy() then corpses=corpses+1 end
  end
  player.print("已清理 "..corpses.." 处尸骸和建筑残骸。")
  return true
end

return Cleanup
