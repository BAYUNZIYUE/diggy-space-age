-- 危险矿场原图保留的附加机制：煤矿上禁建、填埋/精炼混凝土转换、虫巢掉生鱼。
local Event = require("utils.event")
local Rules = require("maps.danger_ore.rules")

local Restrictions = require("maps.danger_ore.restrictions")

local Gameplay = {}

local function active_state()
  local run = storage.run
  if not run or not run.active or run.preset_id ~= Rules.ID or storage.reset.state ~= "idle" then
    return nil
  end
  return run.danger_ore
end

------------------------------------------------------------------------
-- 煤矿上禁建
------------------------------------------------------------------------
local allowed_message = nil

local function build_allowed_message()
  if allowed_message then
    return allowed_message
  end
  local types = Rules.ALLOWED_ENTITIES
  local items = {}
  local entities = prototypes.get_entity_filtered
  for type_name, allowed in pairs(types) do
    if allowed then
      local filter = { { filter = "type", type = { type_name } } }
      local ok, list = pcall(entities, filter)
      if ok and list then
        for entity_name in pairs(list) do
          items[entity_name] = true
        end
      end
    end
  end
  local names = {}
  for entity_name in pairs(items) do
    local item = prototypes.item[entity_name]
    if item then
      names[#names + 1] = "[img=item." .. entity_name .. "]"
    end
  end
  table.sort(names)
  allowed_message = "[color=black][DangerOres][/color] 该建筑占地内有煤矿。煤矿上只允许建造 " .. table.concat(names, " ")
  return allowed_message
end

local function get_entity_info(entity)
  local ghost = (entity.name == "entity-ghost")
  return {
    name = (ghost and entity.ghost_name) or entity.name,
    type = (ghost and entity.ghost_type) or entity.type,
    ghost = ghost,
  }
end

local function overlaps_coal(entity)
  local area = entity.bounding_box
  local left_top, right_bottom = area.left_top, area.right_bottom
  if left_top.x == right_bottom.x and left_top.y == right_bottom.y then
    return false
  end
  local count = entity.surface.count_entities_filtered { area = area, name = "coal", limit = 1 }
  return count > 0
end

local explosions = {
  "explosion",
  "land-mine-explosion",
  "grenade-explosion",
  "medium-explosion",
  "big-explosion",
  "massive-explosion",
  "big-artillery-explosion",
  "nuke-explosion",
}

local function allowed_on_built(event)
  if not active_state() then
    return
  end
  local entity = event.entity
  if not (entity and entity.valid) or entity.surface.name ~= Rules.SURFACE then
    return
  end
  local e = get_entity_info(entity)
  if Rules.ALLOWED_ENTITIES[e.name] or Rules.ALLOWED_ENTITIES[e.type] then
    return
  end
  if not overlaps_coal(entity) then
    return
  end
  local random = math.random
  entity.surface.create_entity {
    name = (e.ghost and "water-splash") or explosions[random(#explosions)],
    position = entity.position,
  }
  local player = event.player_index and game.get_player(event.player_index)
  if not e.ghost then
    Restrictions.refund(entity, event)
  end
  if player and player.valid then
    player.print(build_allowed_message(), { color = { r = 1, g = random(1, 100) * 0.01, b = 0 } })
  end
  entity.destroy { raise_destroy = true }
end

Event.add(defines.events.on_built_entity, allowed_on_built)
Event.add(defines.events.on_robot_built_entity, allowed_on_built)

------------------------------------------------------------------------
-- 填埋/精炼混凝土转换（与危险矿场原图一致）
------------------------------------------------------------------------
local concrete_replace_tile = "blue-refined-concrete"
local concrete_refund_tile = "refined-concrete"
local concrete_replace_tiles = { ["landfill"] = true, [concrete_replace_tile] = true }
local concrete_brush_tools = { [concrete_refund_tile] = true }

local function concrete_refund_tiles(surface, inventory, tiles)
  local refund_count = 0
  for i = 1, #tiles do
    local tile = tiles[i]
    local old_name = tile.old_tile.name
    if concrete_replace_tiles[old_name] then
      surface.set_hidden_tile(tile.position, "landfill")
    end
    if old_name == concrete_replace_tile then
      refund_count = refund_count + 1
    end
  end
  if inventory and inventory.valid and refund_count > 0 then
    inventory.insert { name = concrete_refund_tile, count = refund_count }
  end
end

local function concrete_change_tiles(surface, inventory, tiles)
  local new_tiles = {}
  local refund_count = 0
  for i = 1, #tiles do
    local tile = tiles[i]
    local position = tile.position
    local old_name = tile.old_tile.name
    if concrete_replace_tiles[old_name] or concrete_replace_tiles[surface.get_hidden_tile(position)] then
      new_tiles[#new_tiles + 1] = { name = concrete_replace_tile, position = position }
      surface.set_hidden_tile(position, "landfill")
    end
    if old_name == concrete_replace_tile then
      refund_count = refund_count + 1
    end
  end
  surface.set_tiles(new_tiles)
  if inventory and inventory.valid and refund_count > 0 then
    inventory.insert { name = concrete_refund_tile, count = refund_count }
  end
end

local function concrete_on_tile_built(event, inventory)
  if not active_state() then
    return
  end
  local item = event.item
  if not item then
    return
  end
  local surface = game.get_surface(event.surface_index)
  if not surface or not surface.valid then
    return
  end
  local tiles = event.tiles
  if not concrete_brush_tools[item.name] then
    concrete_refund_tiles(surface, inventory, tiles)
    return
  end
  concrete_change_tiles(surface, inventory, tiles)
end

Event.add(defines.events.on_player_built_tile, function(event)
  local player = game.get_player(event.player_index)
  if not player or not player.valid then
    return
  end
  concrete_on_tile_built(event, player.get_inventory(defines.inventory.character_main))
end)

Event.add(defines.events.on_robot_built_tile, function(event)
  local robot = event.robot
  if not robot or not robot.valid then
    return
  end
  concrete_on_tile_built(event, robot.get_inventory(defines.inventory.robot_cargo))
end)

Event.add(defines.events.on_built_entity, function(event)
  if not active_state() then
    return
  end
  local entity = event.entity
  if not entity or not entity.valid or entity.name ~= "tile-ghost" or not concrete_brush_tools[entity.ghost_name] then
    return
  end
  local tile = entity.surface.get_tile(entity.position)
  if tile and tile.valid and tile.name == concrete_replace_tile then
    entity.destroy()
  end
end)

------------------------------------------------------------------------
-- 虫巢掉落生鱼（含两种句芒虫巢），原版五足虫卵掉落不受影响
------------------------------------------------------------------------
local function queue_fish_drop(event)
  local state = active_state()
  if not state then
    return
  end
  local entity = event.entity
  if not entity or not entity.valid or not Rules.BITER_DROP[entity.name] then
    return
  end
  state.fish_drops = state.fish_drops or {}
  state.fish_drops[#state.fish_drops + 1] = {
    surface = entity.surface,
    position = { x = entity.position.x, y = entity.position.y },
    stack = { name = "raw-fish", count = 5 },
  }
end

local function flush_fish_drops()
  local state = active_state()
  if not state or not state.fish_drops or #state.fish_drops == 0 then
    return
  end
  local drops = state.fish_drops
  state.fish_drops = {}
  for _, drop in ipairs(drops) do
    local surface = drop.surface
    if surface and surface.valid then
      surface.spill_item_stack {
        position = drop.position,
        stack = drop.stack,
        enable_looted = true,
      }
    end
  end
end

Event.add(defines.events.on_entity_died, queue_fish_drop)
Event.on_nth_tick(1, flush_fish_drops)

return Gameplay
