-- Diggy：支撑范围显示。用 rendering.draw_circle 仿制雷神星避雷针蓝圈，仅当前玩家可见。
local Event = require("utils.event")
local Rules = require("maps.diggy.rules")
local State = require("maps.diggy.state")
local Stress = require("maps.diggy.stress")

local SupportRange = {}
local C = Rules.STRESS

local function player_table(create)
  local run = storage.run
  local state = run and run.diggy
  if not state then return nil end
  if state.support_range == nil then
    if not create then return nil end
    state.support_range = { players = {} }
  end
  if state.support_range.players == nil then
    if not create then return nil end
    state.support_range.players = {}
  end
  return state.support_range.players
end

local function destroy_render(entry)
  if entry and entry.render and entry.render.valid then
    entry.render.destroy()
  end
end

local function clear_selected_entry(players, index)
  local entry = players[index]
  if not entry then return end
  destroy_render(entry.selected)
  entry.selected = nil
end

local function clear_preview_entry(players, index)
  local entry = players[index]
  if not entry then return end
  destroy_render(entry.preview)
  entry.preview = nil
end

local function player_entry(players, index)
  local entry = players[index]
  if not entry then
    entry = {}
    players[index] = entry
  end
  return entry
end

function SupportRange.range_color()
  local constants = prototypes.utility_constants
  local color = constants and constants.lightning_attractor_protection_range_color
  if color then
    return { r = color.r, g = color.g, b = color.b, a = color.a }
  end
  return { r = 0, g = 0.2, b = 0.2, a = 0.2 }
end

function SupportRange.radius_for_item(item_name, quality_level)
  local spec = C.SUPPORT[item_name]
  if not spec then return nil end
  local index = 1
  if #spec.radii > 1 then index = Stress.quality_rank(quality_level) + 1 end
  if index > #spec.radii then index = #spec.radii end
  return spec.radii[index], spec.strengths[index]
end

local function item_stack_radius(stack)
  if not stack or not stack.valid or not stack.valid_for_read then return nil end
  local quality = stack.quality and stack.quality.level or 0
  return SupportRange.radius_for_item(stack.name, quality)
end

-- Factorio 2.1 LuaPlayer 未暴露光标世界坐标；优先使用未来/客户端可能提供的 cursor_position，
-- 否则退回角色位置（或物理控制器位置）作为预览圆心。
function SupportRange.cursor_position(player)
  if not player or not player.valid then return nil end
  local ok, pos = pcall(function() return player.cursor_position end)
  if ok and pos then return pos end
  local character = player.character
  if character and character.valid then return character.position end
  local ok2, physical = pcall(function() return player.physical_position end)
  if ok2 and physical then return physical end
  local ok3, fallback = pcall(function() return player.position end)
  if ok3 then return fallback end
  return nil
end

local function player_surface(player)
  local character = player and player.character
  if character and character.valid then return character.surface end
  local ok, surface = pcall(function() return player.surface end)
  if ok then return surface end
  return nil
end

local function draw_circle(player, surface, x, y, radius)
  return rendering.draw_circle {
    color = SupportRange.range_color(),
    radius = radius,
    target = { x = x, y = y },
    surface = surface,
    players = { player },
    draw_on_ground = true,
    filled = true,
  }
end

local function surface_active(state, surface)
  return surface and surface.valid and state and state.surfaces[surface.name] ~= nil
end

function SupportRange.show_selected(player, entity)
  if not player or not player.valid then return false end
  local players = player_table(false)
  local state = State.active(false)
  if not players or not state then
    if players then clear_selected_entry(players, player.index) end
    return false
  end
  clear_selected_entry(players, player.index)
  if not entity or not entity.valid then return false end
  if not surface_active(state, entity.surface) then return false end
  -- 只对 SUPPORT 表中的工程支撑画蓝圈；自然岩石与树不显示范围圈。
  local quality = entity.quality and entity.quality.level or 0
  local radius = SupportRange.radius_for_item(entity.name, quality)
  if not radius then return false end
  local entry = player_entry(players, player.index)
  entry.selected = {
    render = draw_circle(player, entity.surface, entity.position.x, entity.position.y, radius),
    entity = entity,
    radius = radius,
  }
  return true
end

function SupportRange.update_preview(player)
  if not player or not player.valid then return false end
  local players = player_table(false)
  local state = State.active(false)
  if not players or not state then
    if players then clear_preview_entry(players, player.index) end
    return false
  end
  local radius = item_stack_radius(player.cursor_stack)
  local surface = player_surface(player)
  local pos = radius and SupportRange.cursor_position(player) or nil
  if not radius or not pos or not surface_active(state, surface) then
    clear_preview_entry(players, player.index)
    return false
  end
  local entry = player_entry(players, player.index)
  local preview = entry.preview
  if preview and preview.render and preview.render.valid and preview.surface_name == surface.name then
    if preview.radius ~= radius then
      preview.render.radius = radius
      preview.radius = radius
    end
    if preview.x ~= pos.x or preview.y ~= pos.y then
      preview.render.target = { x = pos.x, y = pos.y }
      preview.x, preview.y = pos.x, pos.y
    end
  else
    destroy_render(preview)
    entry.preview = {
      render = draw_circle(player, surface, pos.x, pos.y, radius),
      surface_name = surface.name,
      x = pos.x, y = pos.y,
      radius = radius,
    }
  end
  return true
end

function SupportRange.clear_player(player_or_index)
  local index = type(player_or_index) == "table" and player_or_index.index or player_or_index
  local players = player_table(false)
  if not players or not index then return end
  clear_selected_entry(players, index)
  clear_preview_entry(players, index)
  if not players[index] or (players[index].selected == nil and players[index].preview == nil) then
    players[index] = nil
  end
end

function SupportRange.clear()
  local players = player_table(false)
  if not players then return end
  for index, entry in pairs(players) do
    destroy_render(entry.selected)
    destroy_render(entry.preview)
    players[index] = nil
  end
end

function SupportRange.get_selected(player)
  local players = player_table(false)
  local entry = players and player and players[player.index]
  return entry and entry.selected or nil
end

function SupportRange.get_preview(player)
  local players = player_table(false)
  local entry = players and player and players[player.index]
  return entry and entry.preview or nil
end

function SupportRange.active_count()
  local players = player_table(false)
  if not players then return 0 end
  local count = 0
  for _, entry in pairs(players) do
    if entry.selected and entry.selected.render and entry.selected.render.valid then count = count + 1 end
    if entry.preview and entry.preview.render and entry.preview.render.valid then count = count + 1 end
  end
  return count
end

local function on_selected_entity_changed(event)
  local player = game.get_player(event.player_index)
  if not player then return end
  SupportRange.show_selected(player, player.selected)
end
Event.add(defines.events.on_selected_entity_changed, on_selected_entity_changed)

local function on_cursor_stack_changed(event)
  local player = game.get_player(event.player_index)
  if not player then return end
  SupportRange.update_preview(player)
end
Event.add(defines.events.on_player_cursor_stack_changed, on_cursor_stack_changed)

local function on_player_gone(event)
  if event.player_index then SupportRange.clear_player(event.player_index) end
end
Event.add(defines.events.on_player_left_game, on_player_gone)
Event.add(defines.events.on_player_died, on_player_gone)
Event.add(defines.events.on_player_removed, on_player_gone)
Event.add(defines.events.on_player_changed_surface, on_player_gone)
Event.add(defines.events.on_player_controller_changed, on_player_gone)

Event.on_nth_tick(2, function()
  local state = State.active(false)
  if not state then
    if SupportRange.active_count() > 0 then SupportRange.clear() end
    return
  end
  local players = player_table(false)
  for _, player in pairs(game.connected_players) do
    if player.valid then
      SupportRange.update_preview(player)
      if players and players[player.index] and players[player.index].selected then
        local selected = players[player.index].selected
        local quality = selected.entity and selected.entity.quality and selected.entity.quality.level or 0
        if not selected.entity or not selected.entity.valid
          or not SupportRange.radius_for_item(selected.entity.name, quality) then
          clear_selected_entry(players, player.index)
        end
      end
    end
  end
end)

return SupportRange
