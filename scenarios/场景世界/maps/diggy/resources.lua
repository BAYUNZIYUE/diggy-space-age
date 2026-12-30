-- Diggy：坐标矿脉、特殊发现、出生保底与每星无限矿点。
local Rules = require("maps.diggy.rules")
local Hash = require("maps.diggy.hash")
local State = require("maps.diggy.state")

local Resources = {}

local function depth(x, y)
  return math.sqrt(x * x + y * y)
end

local function resource_scale(name)
  if name == "nauvis" then return 1, 1, 1 end
  local scale = Rules.ALIEN_RESOURCE_SCALE
  return scale.frequency, scale.size, scale.richness
end

local function eligible(entries, at_depth)
  local result = {}
  for _, entry in ipairs(entries) do
    if at_depth >= (entry.min_depth or 0) then result[#result + 1] = entry end
  end
  return result
end

--- 纯函数：同一 (run.seed, surface, x, y) 永远得到同一矿种与储量。
function Resources.ordinary_plan(state, surface_name, x, y, _selected)
  local theme = Rules.ORDINARY[surface_name]
  if not state or not theme then return nil end
  local frequency_scale, size_scale, richness_scale = resource_scale(surface_name)
  local cell_size = Rules.ORE.cell_size
  local cx0, cy0 = math.floor(x / cell_size), math.floor(y / cell_size)
  local best, best_score
  for cy = cy0 - 1, cy0 + 1 do
    for cx = cx0 - 1, cx0 + 1 do
      local active = Hash.unit(state.seed, surface_name, cx, cy, "ore-cell-frequency")
      if active < Rules.ORE.cell_probability * frequency_scale then
        local center_x = cx * cell_size + math.floor(Hash.unit(state.seed, surface_name, cx, cy, "ore-center-x") * cell_size)
        local center_y = cy * cell_size + math.floor(Hash.unit(state.seed, surface_name, cx, cy, "ore-center-y") * cell_size)
        local entries = eligible(theme, depth(center_x, center_y))
        if #entries > 0 then
          local radius_roll = Hash.unit(state.seed, surface_name, cx, cy, "ore-radius")
          local radius = (Rules.ORE.min_radius + (Rules.ORE.max_radius - Rules.ORE.min_radius) * radius_roll) * size_scale
          local noise = Hash.noise2(state.seed, surface_name, x, y, Rules.ORE.noise_scale * size_scale, "ore-edge")
          local effective_radius = math.max(0.65, radius * (0.78 + noise * 0.44))
          local dx, dy = x - center_x, y - center_y
          local score = math.sqrt(dx * dx + dy * dy) / effective_radius
          if score <= 1 and (not best_score or score < best_score) then
            local entry = Hash.weighted(entries, Hash.unit(state.seed, surface_name, cx, cy, "ore-kind"))
            local d = depth(x, y)
            local base = Rules.ORE.base_amount + Rules.ORE.depth_amount * d
            if entry.fluid then base = base * 1000 end
            local amount = math.max(1, math.floor(base * richness_scale + 0.5))
            best = { name = entry.name, amount = amount, cell_x = cx, cell_y = cy, radius = radius }
            best_score = score
          end
        end
      end
    end
  end
  return best
end

function Resources.special_plan(state, surface_name, x, y)
  local entries = Rules.SPECIALS[surface_name]
  if not state or not entries or depth(x, y) < 20 then return nil end
  if Hash.unit(state.seed, surface_name, x, y, "special-chance") >= Rules.SPECIAL_CHANCE then return nil end
  local available = eligible(entries, depth(x, y))
  if #available == 0 then return nil end
  local entry = available[Hash.index(state.seed, surface_name, x, y, "special-kind", #available)]
  return { name = entry.name, amount = entry.amount }
end

function Resources.richness_example(surface_name, at_depth)
  local _, _, richness = resource_scale(surface_name)
  return math.floor((Rules.ORE.base_amount + Rules.ORE.depth_amount * at_depth) * richness + 0.5)
end

function Resources.init(state)
  for _, name in ipairs(Rules.PLANET_ORDER) do
    local definition = Rules.INFINITE[name]
    local d = Rules.INFINITE_MIN_DISTANCE + math.floor(Hash.unit(state.seed, name, 0, 0, "infinite-distance")
      * (Rules.INFINITE_MAX_DISTANCE - Rules.INFINITE_MIN_DISTANCE + 1))
    local angle = Hash.unit(state.seed, name, 0, 0, "infinite-angle") * math.pi * 2
    state.surfaces[name].infinite_sites[1] = {
      name = definition.name,
      radius = definition.radius,
      x = math.floor(math.cos(angle) * d),
      y = math.floor(math.sin(angle) * d),
    }
  end
end

local function resource_in_tile(surface, x, y)
  local found = surface.find_entities_filtered {
    type = "resource",
    area = { { x + 0.02, y + 0.02 }, { x + 0.98, y + 0.98 } },
  }
  for _, entity in ipairs(found) do
    if math.floor(entity.position.x) == x and math.floor(entity.position.y) == y then return entity end
  end
  return nil
end

local function create_resource(surface, x, y, name, amount)
  if resource_in_tile(surface, x, y) then return nil end
  return surface.create_entity {
    name = name,
    position = { x = x + 0.5, y = y + 0.5 },
    amount = amount,
    force = "neutral",
    raise_built = false,
    create_build_effect_smoke = false,
  }
end

local function site_contains(site, x, y)
  return math.abs(x - site.x) <= site.radius and math.abs(y - site.y) <= site.radius
end

--- 首开时实体化。无限矿优先于普通脉；保底与无限矿豁免 17%，M1 没有主星倍率。
function Resources.reveal(state, surface, x, y)
  local ss = state.surfaces[surface.name]
  local site = ss.infinite_sites[1]
  if site and site_contains(site, x, y) then
    local entity = create_resource(surface, x, y, site.name, Rules.INFINITE_AMOUNT)
    if entity then ss.stats.infinite_created = ss.stats.infinite_created + 1 end
    return entity
  end

  local plan = Resources.ordinary_plan(state, surface.name, x, y)
  local entity
  if plan then
    entity = create_resource(surface, x, y, plan.name, plan.amount)
    if entity then ss.stats.resources_created = ss.stats.resources_created + 1 end
  end
  if not resource_in_tile(surface, x, y) then
    local special = Resources.special_plan(state, surface.name, x, y)
    if special then
      local spec = {
        name = special.name,
        position = { x = x + 0.5, y = y + 0.5 },
        amount = special.amount,
        force = "neutral",
        raise_built = false,
        create_build_effect_smoke = false,
      }
      local discovered = surface.create_entity(spec)
      if discovered then ss.stats.special_created = ss.stats.special_created + 1 end
    end
  end
  return entity
end

function Resources.populate_spawn(surface, name)
  local state = State.active(true)
  if not state then return end
  for _, patch in ipairs(Rules.SPAWN_PATCHES[name]) do
    for y = patch.y - patch.radius, patch.y + patch.radius do
      for x = patch.x - patch.radius, patch.x + patch.radius do
        if (x - patch.x) ^ 2 + (y - patch.y) ^ 2 <= patch.radius ^ 2 then
          create_resource(surface, x, y, patch.name, Rules.SPAWN_PATCH_AMOUNT)
        end
      end
    end
  end

  for _, p in ipairs(Rules.SPAWN_PILLARS) do
    surface.create_entity {
      name = "stone-wall", position = { x = p[1] + 0.5, y = p[2] + 0.5 },
      force = "player", raise_built = false, create_build_effect_smoke = false,
    }
  end

  if name ~= "nauvis" then return end
  local water = Rules.SPAWN_WATER
  surface.create_entity { name = "fish", position = { x = water.x - 0.5, y = water.y + 0.5 }, force = "neutral" }
  surface.create_entity { name = "fish", position = { x = water.x + 1.5, y = water.y - 0.5 }, force = "neutral" }
  local chest_pos = Rules.SPAWN_CHEST
  local chest = surface.create_entity {
    name = "wooden-chest", position = { x = chest_pos.x + 0.5, y = chest_pos.y + 0.5 },
    force = "neutral", raise_built = false, create_build_effect_smoke = false,
  }
  if chest then
    chest.insert { name = "stone-wall", count = 20 }
    chest.insert { name = "stone-brick", count = 50 }
    chest.insert { name = "firearm-magazine", count = 50 }
    chest.insert { name = "iron-gear-wheel", count = 50 }
  end
end

function Resources.on_resource_depleted(event)
  local state = State.active(false)
  local entity = event.entity
  if not state or not entity or not entity.valid then return end
  local name = entity.surface.name
  local ss = state.surfaces[name]
  local site = ss and ss.infinite_sites[1]
  if not site or site.name ~= entity.name or site.radius == nil then return end
  -- 原油与硫酸泉使用原生 infinite，不进入模拟重建队列。
  if name == "nauvis" or name == "vulcanus" then return end
  local x, y = math.floor(entity.position.x), math.floor(entity.position.y)
  if not site_contains(site, x, y) then return end
  local key = name .. ":" .. State.tile_key(x, y)
  if state.jobs.respawns_index[key] then return end
  local delay = Rules.RESPAWN_TICKS
  local job = {
    run_id = state.run_id, surface_name = name, x = x, y = y,
    name = site.name, due = game.tick + delay,
  }
  state.jobs.respawns[#state.jobs.respawns + 1] = job
  state.jobs.respawns_index[key] = job
end

local function respawn_less(a, b)
  if a.due ~= b.due then return a.due < b.due end
  return Hash.position_less(a, b)
end

local function blocked(surface, job)
  local tile = surface.get_tile(job.x, job.y)
  if not tile.valid or tile.name == "out-of-map" or tile.name == "lava" or tile.name == "lava-hot" then return true end
  local entities = surface.find_entities_filtered {
    area = { { job.x + 0.02, job.y + 0.02 }, { job.x + 0.98, job.y + 0.98 } },
  }
  for _, entity in ipairs(entities) do
    if entity.valid and math.floor(entity.position.x) == job.x and math.floor(entity.position.y) == job.y
      and entity.type ~= "resource" and entity.type ~= "character" and entity.type ~= "item-on-ground" then
      return true
    end
  end
  return false
end

function Resources.process_respawns()
  local state = State.active(false)
  if not state or #state.jobs.respawns == 0 then return end
  table.sort(state.jobs.respawns, respawn_less)
  local processed = 0
  local index = 1
  while index <= #state.jobs.respawns and processed < Rules.RESPAWN_BUDGET do
    local job = state.jobs.respawns[index]
    if job.run_id ~= state.run_id then
      local key = job.surface_name .. ":" .. State.tile_key(job.x, job.y)
      state.jobs.respawns_index[key] = nil
      table.remove(state.jobs.respawns, index)
    elseif job.due > game.tick then
      break
    else
      processed = processed + 1
      local surface = game.surfaces[job.surface_name]
      if surface and surface.valid and not blocked(surface, job) then
        local entity = create_resource(surface, job.x, job.y, job.name, Rules.INFINITE_AMOUNT)
        if entity then
          local key = job.surface_name .. ":" .. State.tile_key(job.x, job.y)
          state.jobs.respawns_index[key] = nil
          table.remove(state.jobs.respawns, index)
          state.surfaces[job.surface_name].stats.infinite_created = state.surfaces[job.surface_name].stats.infinite_created + 1
        else
          job.due = game.tick + 60
          index = index + 1
        end
      else
        -- 不挪到别处；建筑/熔岩/新墙挡住时保留同一格任务。
        job.due = game.tick + 60
        index = index + 1
      end
    end
  end
end

return Resources
