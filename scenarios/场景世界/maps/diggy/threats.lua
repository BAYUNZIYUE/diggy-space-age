-- Diggy：§2.7 挖掘刷怪、5 秒震动预警与 48×48 机器噪音导演。
local Event = require("utils.event")
local Rules = require("maps.diggy.rules")
local Hash = require("maps.diggy.hash")
local State = require("maps.diggy.state")

local Threats = {}
local T = Rules.THREATS

local function depth(x, y) return math.sqrt(x * x + y * y) end
local function tile_key(x, y) return State.tile_key(x, y) end

local PACKS = {
  nauvis = {
    { "small-biter", "small-spitter", "small-worm-turret" },
    { "medium-biter", "medium-spitter", "medium-worm-turret" },
    { "big-biter", "big-spitter", "big-worm-turret" },
  },
  gleba = {
    { "small-wriggler-pentapod", "small-strafer-pentapod" },
    { "medium-wriggler-pentapod", "medium-strafer-pentapod", "small-stomper-pentapod" },
    { "big-wriggler-pentapod", "big-strafer-pentapod", "big-stomper-pentapod" },
  },
  fulgora = {
    { "small-biter", "small-spitter" }, { "medium-biter", "medium-spitter" }, { "big-biter", "big-spitter" },
  },
  aquilo = {
    { "small-biter", "small-spitter", "small-worm-turret" },
    { "medium-biter", "medium-spitter", "medium-worm-turret" },
    { "big-biter", "big-spitter", "big-worm-turret" },
  },
}

local function evolution_factor(surface_name)
  local surface = game.surfaces[surface_name]
  return game.forces.enemy and surface and game.forces.enemy.get_evolution_factor(surface) or 0
end

function Threats.tier_for(surface_name, x, y)
  if surface_name == "vulcanus" then return nil end
  local progress = depth(x, y) / 300 + evolution_factor(surface_name)
  if progress >= 1.25 then return 3 end
  if progress >= 0.55 then return 2 end
  return 1
end

function Threats.enemy_pack(state, surface_name, x, y, tier)
  -- 未配置普通噪声虫种包的星球（Vulcanus）返回空，绝不回退成 Nauvis 虫。
  local sets = PACKS[surface_name]
  if not sets or #sets == 0 then return {} end
  tier = math.max(1, math.min(#sets, tier or Threats.tier_for(surface_name, x, y) or 1))
  local set = sets[tier]
  local count = 2 + math.floor(Hash.unit(state.seed, surface_name, x, y, "spawn-count") * 2)
  local names = {}
  for i = 1, count do
    names[i] = set[Hash.index(state.seed, surface_name, x, y, "spawn-kind-" .. i, #set)]
  end
  return names
end

function Threats.rumble_plan(state, surface_name, x, y)
  if surface_name == "vulcanus" or depth(x, y) < T.RUMBLE_MIN_DEPTH then return nil end
  if Hash.unit(state.seed, surface_name, x, y, "rumble-chance") >= T.RUMBLE_CHANCE then return nil end
  local tier = Threats.tier_for(surface_name, x, y)
  return { tier = tier, names = Threats.enemy_pack(state, surface_name, x, y, tier) }
end

function Threats.queue_rumble(state, surface, x, y, plan)
  local key = surface.name .. ":" .. tile_key(x, y)
  if state.jobs.rumbles_index[key] then return nil end
  local job = {
    run_id = state.run_id, surface_name = surface.name, x = x, y = y,
    due = game.tick + T.RUMBLE_DELAY, names = plan.names,
  }
  state.jobs.rumbles[#state.jobs.rumbles + 1] = job
  state.jobs.rumbles_index[key] = job
  state.surfaces[surface.name].stats.rumble_warnings = state.surfaces[surface.name].stats.rumble_warnings + 1
  rendering.draw_text {
    text = "地面震动", surface = surface, target = { x = x + 0.5, y = y + 0.5 },
    color = { r = 1, g = 0.55, b = 0.1 }, scale = 1.8, alignment = "center", vertical_alignment = "middle",
    time_to_live = T.RUMBLE_DELAY,
  }
  return job
end

function Threats.on_first_open(state, surface, x, y)
  local plan = Threats.rumble_plan(state, surface.name, x, y)
  if plan then Threats.queue_rumble(state, surface, x, y, plan) end
end

local function remove_rumbles(state, job, index)
  state.jobs.rumbles_index[job.surface_name .. ":" .. tile_key(job.x, job.y)] = nil
  table.remove(state.jobs.rumbles, index)
end

function Threats.process_rumbles()
  local state = State.active(false)
  if not state or #state.jobs.rumbles == 0 then return end
  local sorted = {}
  for i, job in ipairs(state.jobs.rumbles) do sorted[i] = job end
  table.sort(sorted, function(a, b)
    if a.due ~= b.due then return a.due < b.due end
    if a.surface_name ~= b.surface_name then return a.surface_name < b.surface_name end
    if a.y ~= b.y then return a.y < b.y end
    return a.x < b.x
  end)
  for _, job in ipairs(sorted) do
    local surface = game.surfaces[job.surface_name]
    local index
    for i, queued in ipairs(state.jobs.rumbles) do
      if queued == job then index = i break end
    end
    if not index or job.run_id ~= state.run_id then
      if index then remove_rumbles(state, job, index) end
    elseif job.due <= game.tick then
      remove_rumbles(state, job, index)
      if surface and surface.valid and State.is_opened(state.surfaces[job.surface_name], job.x, job.y) then
        local spawned = 0
        for i, name in ipairs(job.names or {}) do
          local angle = (i - 1) * 1.7 + Hash.unit(state.seed, job.surface_name, job.x, job.y, "spawn-angle-" .. i)
          local pos = surface.find_non_colliding_position(name, {
            x = job.x + 0.5 + math.cos(angle) * 1.5,
            y = job.y + 0.5 + math.sin(angle) * 1.5,
          }, 5, 0.5) or { x = job.x + 0.5, y = job.y + 0.5 }
          local unit = surface.create_entity { name = name, position = pos, force = "enemy", raise_built = false }
          if unit then spawned = spawned + 1 end
        end
        if spawned > 0 then
          state.surfaces[job.surface_name].stats.rumble_spawned =
            state.surfaces[job.surface_name].stats.rumble_spawned + spawned
        end
      end
    end
  end
end

function Threats.entity_noise(entity)
  if not entity or not entity.valid then return 0 end
  local base = T.NOISE_MACHINE[entity.name]
  if not base then return 0 end
  local efficiency, speed = 0, 0
  local ok, inventory = pcall(function() return entity.get_module_inventory() end)
  if ok and inventory then
    for i = 1, #inventory do
      local stack = inventory[i]
      if stack and stack.valid_for_read then
        efficiency = efficiency + (T.MODULE_EFFICIENCY[stack.name] or 0) * stack.count
        speed = speed + (T.MODULE_SPEED[stack.name] or 0) * stack.count
      end
    end
  end
  return base * math.max(0.25, 1 - efficiency + speed)
end

local function nearest_rock_face(state, surface, center_x, center_y)
  local ss = state.surfaces[surface.name]
  local candidates = {}
  for radius = 1, 40 do
    for dy = -radius, radius do
      for dx = -radius, radius do
        if math.max(math.abs(dx), math.abs(dy)) == radius then
          local x, y = center_x + dx, center_y + dy
          if State.cover_count(ss, x, y) > 0 then
            candidates[#candidates + 1] = { x = x, y = y, d = dx * dx + dy * dy }
          end
        end
      end
    end
    if #candidates > 0 then break end
  end
  table.sort(candidates, function(a, b)
    if a.d ~= b.d then return a.d < b.d end
    if a.y ~= b.y then return a.y < b.y end
    return a.x < b.x
  end)
  return candidates[1]
end

local function spawn_noise_wave(state, surface, region_x, region_y, rock, scale)
  local center = { x = region_x * T.NOISE_REGION_SIZE + 24, y = region_y * T.NOISE_REGION_SIZE + 24 }
  local tier = math.min(3, scale)
  local names = Threats.enemy_pack(state, surface.name, center.x, center.y, tier)
  if #names == 0 then return 0 end
  local count = scale + 1
  local spawned = 0
  for i = 1, count do
    local name = names[((i - 1) % #names) + 1]
    local angle = (i - 1) * 1.3
    local rock_pos = { x = rock.x + 0.5, y = rock.y + 0.5 }
    local candidate = {
      x = rock_pos.x + math.cos(angle) * 1.5, y = rock_pos.y + math.sin(angle) * 1.5,
    }
    local pos = surface.find_non_colliding_position(name, candidate, 10, 0.5)
    if pos then
      local unit = surface.create_entity { name = name, position = pos, force = "enemy", raise_built = false }
      if unit then
        spawned = spawned + 1
        if unit.commandable then
          pcall(function()
            unit.commandable.set_command {
              type = defines.command.attack_area, destination = center, radius = 8,
              distraction = defines.distraction.by_enemy,
            }
          end)
        end
      end
    end
  end
  return spawned
end

function Threats.scan_surface(surface, state)
  state = state or State.active(false)
  if not state or not surface or not surface.valid then return 0 end
  local ss = state.surfaces[surface.name]
  if not ss then return 0 end
  -- Vulcanus 不吃普通机器噪音波次；该星威胁由熔岩与撼地虫承担。
  if surface.name == "vulcanus" then return 0 end
  local names = {}
  for name in pairs(T.NOISE_MACHINE) do names[#names + 1] = name end
  local regions = {}
  for _, entity in ipairs(surface.find_entities_filtered { name = names }) do
    local value = Threats.entity_noise(entity)
    if value > 0 then
      local rx = math.floor(entity.position.x / T.NOISE_REGION_SIZE)
      local ry = math.floor(entity.position.y / T.NOISE_REGION_SIZE)
      local key = tile_key(rx, ry)
      regions[key] = (regions[key] or 0) + value
    end
  end
  local noise = state.noise
  local ns = noise.by_surface[surface.name]
  if not ns then
    ns = { regions = {}, last_attack = -T.NOISE_MIN_INTERVAL, waves = 0 }
    noise.by_surface[surface.name] = ns
  end
  ns.regions = regions
  local keys = {}
  for key in pairs(regions) do keys[#keys + 1] = key end
  table.sort(keys)
  for _, key in ipairs(keys) do
    local total = regions[key]
    if total > T.NOISE_THRESHOLD and game.tick - ns.last_attack >= T.NOISE_MIN_INTERVAL then
      local rx, ry = key:match("^(-?%d+),(-?%d+)$")
      rx, ry = tonumber(rx), tonumber(ry)
      local rock = nearest_rock_face(state, surface, rx * T.NOISE_REGION_SIZE + 24, ry * T.NOISE_REGION_SIZE + 24)
      if rock then
        local scale = 1 + math.min(2, math.floor((total - T.NOISE_THRESHOLD) / T.NOISE_THRESHOLD))
        local spawned = spawn_noise_wave(state, surface, rx, ry, rock, scale)
        if spawned > 0 then
          ns.last_attack = game.tick
          ns.waves = ns.waves + 1
          ss.stats.noise_waves = ss.stats.noise_waves + 1
        end
      end
    end
  end
  return #keys
end

function Threats.scan_all()
  local state = State.active(false)
  if not state then return end
  for _, name in ipairs(Rules.PLANET_ORDER) do
    local surface = game.surfaces[name]
    if surface and surface.valid then Threats.scan_surface(surface, state) end
  end
end

function Threats.process()
  Threats.process_rumbles()
  local state = State.active(false)
  if not state then return end
  if game.tick - (state.noise.last_scan or 0) >= T.NOISE_INTERVAL then
    state.noise.last_scan = game.tick
    Threats.scan_all()
  end
end

return Threats
