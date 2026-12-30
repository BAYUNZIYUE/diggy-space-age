-- Diggy：§2.8 Vulcanus 撼地虫唤醒、固定 3×3 home、speaker 引导与死亡清理。
local Event = require("utils.event")
local Rules = require("maps.diggy.rules")
local Hash = require("maps.diggy.hash")
local State = require("maps.diggy.state")
local Frontier = require("maps.diggy.frontier")

local Demolishers = {}
local C = Rules.DEMOLISHER
local LIQUID = {
  water = true, deepwater = true, lava = true, ["lava-hot"] = true,
  ["oil-ocean-shallow"] = true, ["ammoniacal-ocean"] = true, ["wetland-green-slime"] = true,
}

local function depth(x, y) return math.sqrt(x * x + y * y) end
local function key_of(x, y) return State.tile_key(x, y) end

local function tier_for(x, y)
  local d = depth(x, y)
  if d >= C.BIG_DEPTH then return "big", "big-demolisher" end
  if d >= C.MEDIUM_DEPTH then return "medium", "medium-demolisher" end
  return "small", "small-demolisher"
end

Demolishers.tier_for = tier_for

local function open_floor(ss, surface, x, y)
  if not State.is_opened(ss, x, y) or State.cover_count(ss, x, y) > 0 then return false end
  local tile = surface.get_tile(x, y)
  return tile.valid and tile.name ~= "out-of-map" and not LIQUID[tile.name]
end

function Demolishers.measure_region(state, surface, x, y)
  local ss = state.surfaces[surface.name]
  if not open_floor(ss, surface, x, y) then return { area = 0, width = 0, ok = false } end
  local seen, queue = {}, {}
  local head, tail = 1, 1
  queue[1] = { x = x, y = y }
  seen[key_of(x, y)] = true
  local count = 0
  local max_visit = 1024
  while head <= tail and count < max_visit do
    local p = queue[head]
    head = head + 1
    count = count + 1
    local neighbors = { { p.x + 1, p.y }, { p.x - 1, p.y }, { p.x, p.y + 1 }, { p.x, p.y - 1 } }
    for _, n in ipairs(neighbors) do
      local key = key_of(n[1], n[2])
      if not seen[key] and open_floor(ss, surface, n[1], n[2]) then
        seen[key] = true
        tail = tail + 1
        queue[tail] = { x = n[1], y = n[2] }
      end
    end
  end
  -- 口径说明：width 仅从中心格沿水平/垂直正交四向向两侧统计连续开放地板，取两轴最小总长度。
  -- 这是「最窄通道≥12」的快速局部近似，不是全区域最窄截面或图论瓶颈；用于拒绝细长通道，
  -- 不保证任意异形区域都能找到真正最窄处。
  local function run(dx, dy)
    local n = 0
    local tx, ty = x, y
    while n < 64 and open_floor(ss, surface, tx, ty) do
      n = n + 1
      tx, ty = tx + dx, ty + dy
    end
    tx, ty = x - dx, y - dy
    while n < 64 and open_floor(ss, surface, tx, ty) do
      n = n + 1
      tx, ty = tx - dx, ty - dy
    end
    return n
  end
  local width = math.min(run(1, 0), run(0, 1))
  return { area = count, area_ok = count >= C.MIN_AREA, width = width, width_ok = width >= C.MIN_CHANNEL,
    ok = count >= C.MIN_AREA and width >= C.MIN_CHANNEL }
end

local function home_chunks_available(surface, x, y)
  local cx, cy = math.floor(x / Rules.CHUNK_SIZE), math.floor(y / Rules.CHUNK_SIZE)
  local chunks = {}
  for dy = -C.HOME_CHUNK_RADIUS, C.HOME_CHUNK_RADIUS do
    for dx = -C.HOME_CHUNK_RADIUS, C.HOME_CHUNK_RADIUS do
      local chunk = { x = cx + dx, y = cy + dy }
      if not surface.is_chunk_generated(chunk) then return nil end
      if surface.get_territory_for_chunk(chunk) then return nil end
      chunks[#chunks + 1] = { x = chunk.x, y = chunk.y }
    end
  end
  return chunks, cx, cy
end

local function head_position(surface, entry)
  if entry.unit and entry.unit.valid then
    local ok, nodes = pcall(function() return entry.unit.get_body_nodes() end)
    if ok and nodes and nodes[1] then return nodes[1] end
  end
  return { x = entry.x + 0.5, y = entry.y + 0.5 }
end

local function spacing_ok(state, surface, x, y, ignore_id)
  local r2 = C.SPACING * C.SPACING
  for id, entry in pairs(state.demolishers.entries) do
    if id ~= ignore_id and (entry.status == "warning" or entry.status == "active") then
      local p = entry.surface_name == surface.name and head_position(surface, entry)
        or { x = entry.x + 0.5, y = entry.y + 0.5 }
      local dx, dy = p.x - (x + 0.5), p.y - (y + 0.5)
      if dx * dx + dy * dy < r2 then return false end
    end
  end
  return true
end

function Demolishers.can_wake(state, surface, x, y, ignore_cooldown, ignore_id)
  if not state or not surface or not surface.valid or surface.name ~= "vulcanus" then return false, "surface" end
  if depth(x, y) < C.MIN_DEPTH then return false, "depth" end
  local mx, my = x + 0.5 - 0.5, y + 0.5 - 4.5
  if mx * mx + my * my < C.MARKET_EXCLUSION * C.MARKET_EXCLUSION then return false, "market" end
  local region = Demolishers.measure_region(state, surface, x, y)
  if not region.ok then return false, "region" end
  local chunks = home_chunks_available(surface, x, y)
  if not chunks then return false, "home" end
  if not spacing_ok(state, surface, x, y, ignore_id) then return false, "spacing" end
  local last = state.demolishers.last_awaken.vulcanus
  if not ignore_cooldown and last and game.tick - last < C.AWAKEN_COOLDOWN then return false, "cooldown" end
  return true, region, chunks
end

function Demolishers.begin_warning(state, surface, x, y)
  local ok, region, chunks = Demolishers.can_wake(state, surface, x, y)
  if not ok then return nil end
  local tier, unit_name = tier_for(x, y)
  local id = (state.demolishers.next_id or 0) + 1
  state.demolishers.next_id = id
  local entry = {
    id = id, status = "warning", surface_name = surface.name, x = x, y = y,
    tier = tier, unit_name = unit_name, chunks = chunks,
    due = game.tick + C.WARNING_TICKS, area = region.area, channel = region.width,
  }
  state.demolishers.entries[id] = entry
  state.demolishers.last_awaken.vulcanus = game.tick
  state.surfaces.vulcanus.stats.demolisher_warnings =
    state.surfaces.vulcanus.stats.demolisher_warnings + 1
  rendering.draw_text {
    text = "大地震动", surface = surface, target = { x = x + 0.5, y = y + 0.5 },
    color = { r = 1, g = 0.25, b = 0.05 }, scale = 2, alignment = "center",
    vertical_alignment = "middle", time_to_live = C.WARNING_TICKS,
  }
  return entry
end

local function open_chamber(state, surface, x, y)
  local radius = C.CHAMBER_RADIUS
  for dy = -radius, radius do
    for dx = -radius, radius do
      if dx * dx + dy * dy <= radius * radius then
        local tx, ty = x + dx, y + dy
        local ss = state.surfaces[surface.name]
        if not State.is_opened(ss, tx, ty) then
          Frontier.open_carved_tile(state, surface, tx, ty)
        else
          while State.cover_count(ss, tx, ty) > 0 do
            Frontier.dig_tile(surface, tx, ty, "script")
          end
        end
      end
    end
  end
end

local function in_home(entry, x, y)
  local cx, cy = math.floor(x / Rules.CHUNK_SIZE), math.floor(y / Rules.CHUNK_SIZE)
  local hx, hy = math.floor(entry.x / Rules.CHUNK_SIZE), math.floor(entry.y / Rules.CHUNK_SIZE)
  return math.abs(cx - hx) <= C.HOME_CHUNK_RADIUS and math.abs(cy - hy) <= C.HOME_CHUNK_RADIUS
end

local function awaken_entry(state, surface, entry)
  open_chamber(state, surface, entry.x, entry.y)
  local territory = surface.create_territory { chunks = entry.chunks }
  if not territory then entry.due = game.tick + 60; return false end
  pcall(function() territory.visibility_condition = "always" end)
  local pos = surface.find_non_colliding_position(entry.unit_name, { x = entry.x + 0.5, y = entry.y + 0.5 }, C.CHAMBER_RADIUS, 0.5)
  pos = pos or { x = entry.x + 0.5, y = entry.y + 0.5 }
  local unit = surface.create_segmented_unit {
    name = entry.unit_name, position = pos, force = "enemy", territory = territory,
  }
  if not unit then
    if territory.valid then territory.destroy() end
    entry.due = game.tick + 60
    return false
  end
  entry.status = "active"
  entry.due = nil
  entry.territory = territory
  entry.unit = unit
  entry.unit_number = unit.unit_number
  entry.target = nil
  entry.target_speaker = nil
  state.surfaces.vulcanus.stats.demolishers_awakened =
    state.surfaces.vulcanus.stats.demolishers_awakened + 1
  return true
end

local function patrol(entry, unit)
  if unit and unit.valid then
    local ok = pcall(function()
      unit.set_ai_state { type = defines.segmented_unit_ai_state.patrolling, waypoint = 0 }
    end)
    if not ok then
      pcall(function()
        unit.set_ai_state { type = defines.segmented_unit_ai_state.patrolling, waypoint = 1 }
      end)
    end
  end
  entry.target = nil
  entry.target_speaker = nil
end

local function find_rock_near(state, surface, entry, speaker)
  local ss = state.surfaces[surface.name]
  local candidates, seen = {}, {}
  local max_d2 = C.ROCK_RANGE * C.ROCK_RANGE
  for tile_key, covers in pairs(ss.covers) do
    local tx, ty = tile_key:match("^(%-?%d+),(%-?%d+)$")
    tx, ty = tonumber(tx), tonumber(ty)
    if tx and in_home(entry, tx, ty) then
      for _, cover in ipairs(covers) do
        if cover.entity and cover.entity.valid and cover.name:find("rock", 1, true) and not seen[cover.id] then
          local dx, dy = tx + 0.5 - speaker.position.x, ty + 0.5 - speaker.position.y
          local d2 = dx * dx + dy * dy
          if d2 <= max_d2 then
            seen[cover.id] = true
            candidates[#candidates + 1] = { entity = cover.entity, d = d2, x = tx, y = ty, id = cover.id }
          end
        end
      end
    end
  end
  table.sort(candidates, function(a, b)
    if a.d ~= b.d then return a.d < b.d end
    if a.y ~= b.y then return a.y < b.y end
    if a.x ~= b.x then return a.x < b.x end
    return a.id < b.id
  end)
  return candidates[1] and candidates[1].entity or nil
end

function Demolishers.guide_entry(state, entry, surface)
  if entry.status ~= "active" or not entry.unit or not entry.unit.valid then return false end
  local head = head_position(surface, entry)
  local speakers = {}
  local max_d2 = C.SPEAKER_RANGE * C.SPEAKER_RANGE
  for _, speaker in ipairs(surface.find_entities_filtered { name = "programmable-speaker" }) do
    if speaker.valid and in_home(entry, math.floor(speaker.position.x), math.floor(speaker.position.y)) then
      local dx, dy = speaker.position.x - head.x, speaker.position.y - head.y
      local d2 = dx * dx + dy * dy
      if d2 <= max_d2 then
        speakers[#speakers + 1] = { entity = speaker, d = d2, y = speaker.position.y, x = speaker.position.x }
      end
    end
  end
  table.sort(speakers, function(a, b)
    if a.d ~= b.d then return a.d < b.d end
    if a.y ~= b.y then return a.y < b.y end
    return a.x < b.x
  end)
  local speaker = speakers[1] and speakers[1].entity or nil
  if not speaker then
    patrol(entry, entry.unit)
    return false
  end
  if entry.target and entry.target.valid and entry.target_speaker == speaker then return true end
  local rock = find_rock_near(state, surface, entry, speaker)
  if not rock then
    patrol(entry, entry.unit)
    return false
  end
  local ok = pcall(function()
    entry.unit.set_ai_state {
      type = defines.segmented_unit_ai_state.enraged_at_target,
      target = rock, last_damage_time = game.tick, attacked_me = false,
    }
  end)
  if ok then
    entry.target = rock
    entry.target_speaker = speaker
    return true
  end
  return false
end

function Demolishers.process_guidance(state, force)
  if not force and game.tick - (state.demolishers.last_guidance or -1) < C.GUIDANCE_INTERVAL then return 0 end
  state.demolishers.last_guidance = game.tick
  local count = 0
  for id = 1, state.demolishers.next_id do
    local entry = state.demolishers.entries[id]
    if entry and entry.status == "active" then
      local surface = game.surfaces[entry.surface_name]
      if surface and surface.valid then
        if Demolishers.guide_entry(state, entry, surface) then count = count + 1 end
      end
    end
  end
  return count
end

function Demolishers.process_warnings(state)
  for id = 1, state.demolishers.next_id do
    local entry = state.demolishers.entries[id]
    if entry and entry.status == "warning" and entry.due and entry.due <= game.tick then
      local surface = game.surfaces[entry.surface_name]
      if surface and surface.valid then
        local ok = Demolishers.can_wake(state, surface, entry.x, entry.y, true, entry.id)
        if ok then
          awaken_entry(state, surface, entry)
        else
          entry.due = game.tick + 60
        end
      end
    end
  end
end

function Demolishers.process(state, force_guidance)
  state = state or State.active(false)
  if not state then return end
  Demolishers.cleanup_dead(state)
  Demolishers.process_warnings(state)
  Demolishers.process_guidance(state, force_guidance)
end

function Demolishers.on_first_open(state, surface, x, y)
  if surface.name ~= "vulcanus" then return end
  if depth(x, y) < C.MIN_DEPTH then return end
  if Hash.unit(state.seed, surface.name, x, y, "demolisher-wake") >= C.AWAKEN_CHANCE then return end
  if Demolishers.can_wake(state, surface, x, y) then Demolishers.begin_warning(state, surface, x, y) end
end

function Demolishers.head_position(surface, entry)
  return head_position(surface, entry)
end

function Demolishers.in_home(entry, x, y)
  return in_home(entry, x, y)
end

local function on_unit_died(event)
  local state = State.active(false)
  local unit = event.segmented_unit or event.entity
  if not state or not unit then return end
  local unit_number = unit.unit_number
  for id = 1, state.demolishers.next_id do
    local entry = state.demolishers.entries[id]
    if entry and entry.status == "active" and (entry.unit == unit or (unit_number and entry.unit_number == unit_number)) then
      entry.status = "dead"
      entry.dead_tick = game.tick
      entry.unit = nil
      entry.target = nil
      entry.target_speaker = nil
      return
    end
  end
end
Event.add(defines.events.on_segmented_unit_died, on_unit_died)

function Demolishers.cleanup_dead(state)
  if not state or not state.demolishers then return end
  for _, entry in pairs(state.demolishers.entries) do
    if entry.status == "dead" and entry.territory then
      if entry.territory.valid then pcall(function() entry.territory.destroy() end) end
      entry.territory = nil
    end
  end
end

function Demolishers.leave(state)
  if not state or not state.demolishers then return end
  for _, entry in pairs(state.demolishers.entries or {}) do
    if entry.unit and entry.unit.valid then entry.unit.destroy() end
    if entry.territory and entry.territory.valid then entry.territory.destroy() end
  end
  state.demolishers.entries = {}
  state.demolishers.next_id = 0
  state.demolishers.last_awaken = {}
  state.demolishers.last_guidance = -1
end

return Demolishers
