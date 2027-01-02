-- Diggy：§2.7 宝箱、蛇形洞、房间、沙虫守卫与绿洲稳定。
local Event = require("utils.event")
local Safety = require("nuclear_safety")
local Rules = require("maps.diggy.rules")
local Hash = require("maps.diggy.hash")
local State = require("maps.diggy.state")
local Frontier = require("maps.diggy.frontier")
local Stress = require("maps.diggy.stress")

local Caverns = {}
local C = Rules.CAVERNS
local DIRS = { { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 } }
local MERGE = { "iron-ore", "copper-ore", "coal", "stone" }
local ALIEN_MERGE = {
  vulcanus = { "coal", "calcite", "tungsten-ore" },
  gleba = { "stone", "iron-ore", "copper-ore" },
  fulgora = { "scrap", "stone" },
  aquilo = { "stone" },
}

local function depth(x, y) return math.sqrt(x * x + y * y) end
local function tile_key(x, y) return State.tile_key(x, y) end

local function chest_tier(d)
  if d >= 240 then return "steel-chest" end
  if d >= 100 then return "iron-chest" end
  return "wooden-chest"
end

local function chest_items(state, surface_name, x, y, d)
  local items = {}
  local function add(name, min_count, max_count, stream)
    local roll = Hash.unit(state.seed, surface_name, x, y, stream)
    local count = min_count + math.floor(roll * (max_count - min_count + 1))
    items[#items + 1] = { name = name, count = math.max(1, count) }
  end
  if Hash.unit(state.seed, surface_name, x, y, "chest-wall") < 0.8 then
    add("stone-wall", 8, 24, "chest-wall-count")
  end
  local ores = ALIEN_MERGE[surface_name] or MERGE
  local ore = ores[Hash.index(state.seed, surface_name, x, y, "chest-ore-kind", #ores)]
  add(ore, 20, 80, "chest-ore-count")
  if Hash.unit(state.seed, surface_name, x, y, "chest-ammo") < 0.75 then
    add(d >= 120 and "piercing-rounds-magazine" or "firearm-magazine", 8, 30, "chest-ammo-count")
  end
  if Hash.unit(state.seed, surface_name, x, y, "chest-circuit") < 0.7 then
    add(d >= 160 and "advanced-circuit" or "electronic-circuit", 4, 20, "chest-circuit-count")
  end
  if d >= 150 and Hash.unit(state.seed, surface_name, x, y, "chest-turret") < 0.55 then
    add(d >= 320 and "laser-turret" or "gun-turret", 1, 2, "chest-turret-count")
  end
  if #items < 2 then add("stone-wall", 6, 12, "chest-fallback") end
  return items
end

function Caverns.chest_plan(state, surface_name, x, y, force)
  local d = depth(x, y)
  if d < C.CHEST_MIN_DEPTH then return nil end
  if not force and Hash.unit(state.seed, surface_name, x, y, "chest-chance") >= C.CHEST_CHANCE then return nil end
  return { tier = chest_tier(d), items = chest_items(state, surface_name, x, y, d), depth = d }
end

function Caverns.spawn_chest(state, surface, x, y, plan)
  plan = plan or Caverns.chest_plan(state, surface.name, x, y, true)
  if not plan then return nil end
  local chest = surface.create_entity {
    name = plan.tier, position = { x = x + 0.5, y = y + 0.5 }, force = "neutral",
    raise_built = false, create_build_effect_smoke = false,
  }
  if not chest then return nil end
  for _, item in ipairs(plan.items) do chest.insert(item) end
  state.surfaces[surface.name].stats.chests = state.surfaces[surface.name].stats.chests + 1
  return chest
end

local function room_kind(state, surface_name, x, y, d)
  local entries, total = {}, 0
  for _, entry in ipairs(C.ROOM_TYPES) do
    if d >= entry.min_depth then
      entries[#entries + 1] = entry
      total = total + entry.weight
    end
  end
  local cursor = Hash.unit(state.seed, surface_name, x, y, "room-kind") * total
  for _, entry in ipairs(entries) do
    cursor = cursor - entry.weight
    if cursor < 0 then return entry.kind end
  end
  return entries[#entries].kind
end
Caverns.room_kind = room_kind

function Caverns.serpent_plan(state, surface_name, x, y, force)
  local d = depth(x, y)
  if d < C.SERPENT_MIN_DEPTH then return nil end
  if not force and Hash.unit(state.seed, surface_name, x, y, "serpent-chance") >= C.SERPENT_CHANCE then return nil end
  local length = C.SERPENT_MIN_LENGTH + math.floor(Hash.unit(state.seed, surface_name, x, y, "serpent-length")
    * (C.SERPENT_MAX_LENGTH - C.SERPENT_MIN_LENGTH + 1))
  local dir = Hash.index(state.seed, surface_name, x, y, "serpent-dir", #DIRS)
  local cx, cy = x, y
  local tiles, seen = {}, {}
  local function add(tx, ty)
    local key = tile_key(tx, ty)
    if not seen[key] then
      seen[key] = true
      tiles[#tiles + 1] = { x = tx, y = ty }
    end
  end
  add(cx, cy)
  for i = 1, length - 1 do
    if i > 1 and Hash.unit(state.seed, surface_name, x, y, "serpent-turn-" .. i) < 0.22 then
      local turn = Hash.unit(state.seed, surface_name, x, y, "serpent-turn-dir-" .. i) < 0.5 and 1 or 3
      dir = ((dir - 1 + turn) % #DIRS) + 1
    end
    local dx, dy = DIRS[dir][1], DIRS[dir][2]
    cx, cy = cx + dx, cy + dy
    local px, py = -dy, dx
    local width = C.SERPENT_WIDTH
    local lo = -math.floor(width / 2)
    for off = lo, lo + width - 1 do add(cx + px * off, cy + py * off) end
  end
  table.sort(tiles, function(a, b)
    if a.y ~= b.y then return a.y < b.y end
    return a.x < b.x
  end)
  local room
  if Hash.unit(state.seed, surface_name, x, y, "serpent-room-chance") < C.ROOM_CHANCE then
    local radius = C.ROOM_MIN_RADIUS + math.floor(Hash.unit(state.seed, surface_name, x, y, "room-radius")
      * (C.ROOM_MAX_RADIUS - C.ROOM_MIN_RADIUS + 1))
    room = {
      x = cx, y = cy, radius = radius,
      kind = room_kind(state, surface_name, cx, cy, depth(cx, cy)),
    }
  end
  return { length = length, tiles = tiles, room = room, x = x, y = y }
end

local function worm_name(d)
  if d >= 300 then return "big-worm-turret" end
  if d >= 120 then return "medium-worm-turret" end
  return "small-worm-turret"
end

local function in_room_circle(room, x, y)
  local tx, ty = math.floor(x) - room.x, math.floor(y) - room.y
  return tx * tx + ty * ty <= room.radius * room.radius
end

local function find_room_position(state, surface, room, name, attempt)
  local angle = Hash.unit(state.seed, surface.name, room.x + attempt, room.y, "room-pos-angle") * math.pi * 2
  local distance = room.radius * (0.25 + 0.5 * Hash.unit(state.seed, surface.name, room.x, room.y + attempt, "room-pos-dist"))
  local target = {
    x = room.x + 0.5 + math.cos(angle) * distance,
    y = room.y + 0.5 + math.sin(angle) * distance,
  }
  local ok = surface.find_non_colliding_position(name, target, 4, 0.5)
  if ok and in_room_circle(room, ok.x, ok.y) then return ok end
  -- 所有房内实体落点限定在已开凿房间圆内；无法在原位放下的实体仍由脚本创建在圆内。
  return target
end

local NO_NATIVE_BUG_SURFACES = { fulgora = true, aquilo = true }

local function spawner_for(surface_name, x, y, d)
  if NO_NATIVE_BUG_SURFACES[surface_name] then return nil end
  if surface_name == "gleba" then
    return d >= 200 and "gleba-spawner" or "gleba-spawner-small"
  elseif surface_name ~= "vulcanus" then
    return (x + y) % 2 == 0 and "biter-spawner" or "spitter-spawner"
  end
  return nil
end
Caverns.spawner_for = spawner_for

local function register_room(state, surface, room)
  local id = #state.rooms + 1
  local record = {
    id = id, surface_name = surface.name, x = room.x, y = room.y, radius = room.radius,
    kind = room.kind, stable = room.kind == "oasis", guards = {},
    collapse_scheduled = false, guards_dead_tick = nil,
  }
  state.rooms[id] = record
  local ss = state.surfaces[surface.name]
  ss.stats.rooms = ss.stats.rooms + 1

  if room.kind == "oasis" then
    -- 绿洲永久稳定；3×3 小水池与两条鱼作为安全房地标。
    -- 已是液体地皮的格（静态液体池：油海/氨海/熔岩取液池、动态熔岩等）保持原样，不用水覆盖。
    local tiles, water_tiles = {}, 0
    for dy = -1, 1 do
      for dx = -1, 1 do
        local tx, ty = room.x + dx, room.y + dy
        local tile = surface.get_tile(tx, ty)
        if not (tile and tile.valid and Rules.LIQUID_TILES[tile.name]) then
          tiles[#tiles + 1] = { name = "water", position = { x = tx, y = ty } }
          water_tiles = water_tiles + 1
        end
      end
    end
    if #tiles > 0 then surface.set_tiles(tiles, true, false) end
    if water_tiles == 9 then
      surface.create_entity { name = "fish", position = { x = room.x - 0.5, y = room.y + 0.5 }, force = "neutral" }
      surface.create_entity { name = "fish", position = { x = room.x + 1.5, y = room.y - 0.5 }, force = "neutral" }
    end
    return record
  end

  if room.kind == "treasury" then
    local chest_plan = Caverns.chest_plan(state, surface.name, room.x, room.y, true)
    Caverns.spawn_chest(state, surface, room.x, room.y, chest_plan)
  elseif room.kind == "nest" then
    local spawner = spawner_for(surface.name, room.x, room.y, depth(room.x, room.y))
    if spawner then
      surface.create_entity {
        name = spawner, position = find_room_position(state, surface, room, spawner, 1),
        force = "enemy", raise_built = false,
      }
    end
  end

  if (room.kind == "nest" or room.kind == "treasury") and not NO_NATIVE_BUG_SURFACES[surface.name] then
    local count = 1 + math.floor(Hash.unit(state.seed, surface.name, room.x, room.y, "room-guard-count") * 3)
    local name = worm_name(depth(room.x, room.y))
    for i = 1, count do
      local pos = find_room_position(state, surface, room, name, 10 + i)
      local guard = surface.create_entity { name = name, position = pos, force = "enemy", raise_built = false }
      if guard then
        record.guards[#record.guards + 1] = guard
        ss.stats.guards_spawned = ss.stats.guards_spawned + 1
      end
    end
  end
  return record
end

function Caverns.create_room(state, surface, x, y, radius, kind, carve)
  local room = { x = x, y = y, radius = radius, kind = kind }
  if carve then
    local coords = {}
    for dy = -radius, radius do
      for dx = -radius, radius do
        if dx * dx + dy * dy <= radius * radius then
          coords[#coords + 1] = { x = x + dx, y = y + dy }
        end
      end
    end
    Frontier.open_carved_tiles(state, surface, coords)
  end
  return register_room(state, surface, room)
end

function Caverns.apply_serpent(state, surface, plan)
  local carved = Frontier.open_carved_tiles(state, surface, plan.tiles)
  if carved == 0 then return 0, nil end
  local ss = state.surfaces[surface.name]
  ss.stats.serpent_caves = ss.stats.serpent_caves + 1
  local room = nil
  if plan.room then
    room = Caverns.create_room(state, surface, plan.room.x, plan.room.y, plan.room.radius, plan.room.kind, true)
  end
  return carved, room
end

function Caverns.on_first_open(state, surface, x, y)
  local chest_plan = Caverns.chest_plan(state, surface.name, x, y)
  if chest_plan then Caverns.spawn_chest(state, surface, x, y, chest_plan) end
  local serpent = Caverns.serpent_plan(state, surface.name, x, y)
  if serpent then
    Frontier.enqueue_carve_task(state, surface, x, y, serpent)
    -- Vulcanus 后续 Lava/Demolishers 钩子依赖开凿后的 opened 区域，延迟到开凿完成再按原顺序触发。
    if surface.name == "vulcanus" then return "defer_rest" end
    return "defer_frontier"
  end
end

function Caverns.room_is_stable(surface_name, cell_x, cell_y)
  local state = State.current()
  if not state then return false end
  local px, py = cell_x + 1, cell_y + 1
  for _, room in ipairs(state.rooms) do
    if room.kind == "oasis" and room.surface_name == surface_name then
      local dx, dy = px - (room.x + 0.5), py - (room.y + 0.5)
      if dx * dx + dy * dy <= room.radius * room.radius then return true end
    end
  end
  return false
end

Stress.set_room_stability(Caverns.room_is_stable)

function Caverns.get_room_collapse_job(state, room_id)
  return state.jobs.room_collapses_index[tostring(room_id)]
end

local function schedule_room_collapse(state, room)
  if room.collapse_scheduled or room.kind == "oasis" then return end
  if Rules.STRESS.EXEMPT_SURFACES[room.surface_name] then return end
  room.collapse_scheduled = true
  room.guards_dead_tick = game.tick
  local job = {
    run_id = state.run_id, room_id = room.id, surface_name = room.surface_name,
    x = room.x, y = room.y, due = game.tick + C.GUARD_COLLAPSE_DELAY,
  }
  state.jobs.room_collapses[#state.jobs.room_collapses + 1] = job
  state.jobs.room_collapses_index[tostring(room.id)] = job
end

local function on_guard_died(event)
  local state = State.active(false)
  local entity = event.entity
  if not state or not entity then return end
  local unit = entity.unit_number
  for _, room in ipairs(state.rooms) do
    if room.kind ~= "oasis" then
      local matched = false
      for i, guard in ipairs(room.guards) do
        if guard and ((unit and guard.unit_number == unit) or guard == entity) then
          room.guards[i] = false
          matched = true
          break
        end
      end
      if matched then
        state.surfaces[room.surface_name].stats.guards_killed = state.surfaces[room.surface_name].stats.guards_killed + 1
        local alive = false
        for _, guard in ipairs(room.guards) do
          if guard and guard.valid then alive = true break end
        end
        if not alive then schedule_room_collapse(state, room) end
        return
      end
    end
  end
end
Event.add(defines.events.on_entity_died, on_guard_died)
Event.add(defines.events.script_raised_destroy, on_guard_died)

function Caverns.process_room_collapses()
  local state = State.active(false)
  if not state or #state.jobs.room_collapses == 0 then return 0 end
  local due = {}
  for _, job in ipairs(state.jobs.room_collapses) do
    if job.run_id ~= state.run_id or job.due <= game.tick then due[#due + 1] = job end
  end
  table.sort(due, function(a, b)
    if a.due ~= b.due then return a.due < b.due end
    return a.room_id < b.room_id
  end)
  for _, job in ipairs(due) do
    if state.jobs.room_collapses_index[tostring(job.room_id)] == job then
      state.jobs.room_collapses_index[tostring(job.room_id)] = nil
    end
    for i, queued in ipairs(state.jobs.room_collapses) do
      if queued == job then table.remove(state.jobs.room_collapses, i) break end
    end
    if job.run_id == state.run_id then
      local room = state.rooms[job.room_id]
      local surface = game.surfaces[job.surface_name]
      if room and surface and surface.valid and not room.stable and room.kind ~= "oasis" then
        local rocks = Stress.sparse_collapse(surface, room.x, room.y, room.radius)
        if rocks > 0 then
          state.surfaces[job.surface_name].stats.room_collapses =
            state.surfaces[job.surface_name].stats.room_collapses + 1
        end
      end
    end
  end
  return #due
end

function Caverns.process()
  Caverns.process_room_collapses()
end

function Caverns.leave(state)
  -- 渲染与守卫实体由框架清图；这里只确认无脚本侧待办需保留。
  if state and state.jobs and state.jobs.carves then
    state.jobs.carves, state.jobs.carves_index = {}, {}
  end
end

Frontier.set_carve_complete_listener(function(state, surface, task)
  if task and task.room then register_room(state, surface, task.room) end
end)

return Caverns
