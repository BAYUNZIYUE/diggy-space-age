-- 地球主图的气压/建筑限制：与以物换地一致。
-- 地球忽略表面条件；脚本只额外禁止“太空专属”和“玄冥/低压专属”建筑与配方。
local Event = require("utils.event")
local Rules = require("maps.danger_ore.rules")

local Restrictions = {}

local restricted_recipes = {}
local restricted_items = {}
local restrictions_built = false
local manufacture_only = Rules.MANUFACTURE_ONLY

local function active_state()
  local run = storage.run
  if not run or not run.active or run.preset_id ~= Rules.ID or storage.reset.state ~= "idle" then
    return nil
  end
  local state = run.danger_ore
  if not state then
    return nil
  end
  return state
end

local function classify_conditions(conditions)
  if not conditions then
    return nil
  end
  local space = false
  local aquilo = false
  for _, condition in pairs(conditions) do
    if condition.property == "gravity" and condition.max == 0 then
      space = true
    elseif condition.property == "pressure" then
      if condition.max == 0 then
        space = true
      elseif condition.max and condition.max <= 600 then
        aquilo = true
      end
    end
  end
  if space then
    return "space"
  end
  if aquilo then
    return "aquilo"
  end
  return nil
end

local function build_restrictions()
  if restrictions_built then
    return
  end
  restrictions_built = true

  for name, entity_prototype in pairs(prototypes.entity) do
    local ok, conditions = pcall(function()
      return entity_prototype.surface_conditions
    end)
    if ok and classify_conditions(conditions) then
      restricted_items[name] = true
    end
  end

  for name, recipe_prototype in pairs(prototypes.recipe) do
    local ok, conditions = pcall(function()
      return recipe_prototype.surface_conditions
    end)
    local recipe_restricted = ok and classify_conditions(conditions) ~= nil
    if recipe_restricted then
      restricted_recipes[name] = true
    end

    local ok_products, products = pcall(function()
      return recipe_prototype.products or recipe_prototype.results
    end)
    if ok_products then
      for _, product in pairs(products or {}) do
        if not product.type or product.type == "item" then
          local item_prototype = prototypes.item[product.name]
          if recipe_restricted and not manufacture_only[product.name] then
            restricted_items[product.name] = true
            if item_prototype and item_prototype.place_result then
              restricted_items[item_prototype.place_result.name] = true
            end
          elseif item_prototype and item_prototype.place_result and restricted_items[item_prototype.place_result.name] then
            restricted_recipes[name] = true
            restricted_items[product.name] = true
            restricted_items[item_prototype.place_result.name] = true
          end
        end
      end
    end
  end
end

local function check_machine_recipe(entity, player_index)
  if not entity or not entity.valid then
    return
  end
  if entity.type ~= "assembling-machine" and entity.type ~= "furnace" and entity.type ~= "rocket-silo" then
    return
  end
  if entity.surface.name ~= Rules.SURFACE then
    return
  end
  build_restrictions()

  local ok, recipe = pcall(function()
    return entity.get_recipe()
  end)
  if not ok or not recipe then
    return
  end
  if not restricted_recipes[recipe.name] then
    return
  end

  local ok_set = pcall(function()
    entity.set_recipe(nil)
  end)
  if ok_set then
    local player = player_index and game.get_player(player_index)
    if player and player.valid then
      player.print("[危险矿场] 该配方需要玄冥或太空气压，不能在地球使用。")
    end
  end
end

-- 两类禁建共用退款，优先返给实际建造者，装不下的部分按原品质落地。
function Restrictions.refund(entity, event)
  if entity.has_items_inside() then
    local spill = entity.surface.spill_item_stack
    local def = {
      position = entity.position,
      enable_looted = true,
      force = entity.force,
      allow_belts = true,
      max_radius = 32,
    }
    for id = 1, entity.get_max_inventory_index() do
      local inv = entity.get_inventory(id)
      if inv and inv.valid then
        local contents = inv.get_contents()
        for _, stack in pairs(contents) do
          def.stack = stack
          spill(def)
        end
      end
    end
  end

  local items_to_place_this = entity.prototype.items_to_place_this
  if not items_to_place_this or #items_to_place_this == 0 then
    return
  end
  local stack = items_to_place_this[1]
  if stack then
    local placed = { name = stack.name, count = stack.count, quality = entity.quality.name }
    local actor = event.robot or (event.player_index and game.get_player(event.player_index))
    local inserted = actor and actor.valid and actor.insert(placed) or 0
    if inserted < placed.count then
      placed.count = placed.count - inserted
      entity.surface.spill_item_stack {
        position = entity.position, stack = placed, enable_looted = true,
        allow_belts = false, force = entity.force,
      }
    end
  end
end

local function on_built_entity(event)
  local state = active_state()
  if not state then
    return
  end
  local entity = event.entity
  if not entity or not entity.valid then
    return
  end
  build_restrictions()
  if entity.surface.name ~= Rules.SURFACE then
    return
  end

  local ghost = entity.type == "entity-ghost"
  if restricted_items[ghost and entity.ghost_name or entity.name] then
    local player = event.player_index and game.get_player(event.player_index)
    if not ghost then Restrictions.refund(entity, event) end
    entity.destroy()
    if player and player.valid then
      player.print("[危险矿场] 该建筑需要玄冥或太空气压，不能在地球放置。")
    else
      game.print("[危险矿场] 已拦截地球上的受限建筑。")
    end
    return
  end

  check_machine_recipe(entity, event.player_index)
end

local function on_pre_player_crafted_item(event)
  local state = active_state()
  if not state then
    return
  end
  local player = game.get_player(event.player_index)
  if not player or not player.valid or player.surface.name ~= Rules.SURFACE then
    return
  end
  build_restrictions()
  local recipe = event.recipe
  if recipe and restricted_recipes[recipe.name] then
    for i, queued in ipairs(player.crafting_queue or {}) do
      if queued.recipe == recipe.name then
        player.cancel_crafting { index = i, count = math.min(queued.count, event.queued_count or queued.count) }
        break
      end
    end
    player.print("[危险矿场] 该配方需要玄冥或太空气压，不能在地球手搓。")
  end
end

local function on_entity_settings_pasted(event)
  if not active_state() then
    return
  end
  check_machine_recipe(event.destination, event.player_index)
end

local function scan_open_machine_guis()
  if not active_state() then
    return
  end
  for _, player in pairs(game.connected_players) do
    if player.surface.name == Rules.SURFACE then
      local opened = player.opened
      if opened and opened.valid and opened.object_name == "LuaEntity" then
        check_machine_recipe(opened, player.index)
      end
    end
  end
end

local function scan_earth_machines()
  local state = active_state()
  if not state then
    return
  end
  local surface = game.surfaces[Rules.SURFACE]
  if not surface or not surface.valid then
    return
  end
  state.restrictions = state.restrictions or {}
  if not state.restrictions.machine_scan or game.tick % 3600 == 0 then
    state.restrictions.machine_scan = surface.find_entities_filtered { type = { "assembling-machine", "furnace", "rocket-silo" } }
  end
  local queue = state.restrictions.machine_scan
  if #queue == 0 then
    return
  end
  local remaining_batches = 360 - math.floor(game.tick % 3600 / 10)
  local batch = math.max(32, math.ceil(#queue / remaining_batches))
  for _ = 1, math.min(#queue, batch) do
    check_machine_recipe(table.remove(queue))
  end
end

function Restrictions.enter(state)
  local surface = game.surfaces[Rules.SURFACE]
  state.restrictions = state.restrictions or {}
  if surface and surface.valid then
    state.restrictions.previous_ignore_surface_conditions = surface.ignore_surface_conditions
    surface.ignore_surface_conditions = true
  end
  state.restrictions.machine_scan = {}
end

function Restrictions.leave(state)
  if not state or not state.restrictions then
    return
  end
  local surface = game.surfaces[Rules.SURFACE]
  if surface and surface.valid and state.restrictions.previous_ignore_surface_conditions ~= nil then
    surface.ignore_surface_conditions = state.restrictions.previous_ignore_surface_conditions
  end
  state.restrictions.machine_scan = nil
end

Event.add(defines.events.on_built_entity, on_built_entity)
Event.add(defines.events.on_robot_built_entity, on_built_entity)
Event.add(defines.events.on_pre_player_crafted_item, on_pre_player_crafted_item)
Event.add(defines.events.on_entity_settings_pasted, on_entity_settings_pasted)
Event.on_nth_tick(10, function()
  if active_state() then
    scan_open_machine_guis()
    scan_earth_machines()
  end
end)

return Restrictions
