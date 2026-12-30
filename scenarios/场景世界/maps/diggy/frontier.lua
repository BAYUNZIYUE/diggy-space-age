-- Diggy：原生覆盖物、首开事务、两层前沿与机器人防绕过。
local Event = require("utils.event")
local Rules = require("maps.diggy.rules")
local Hash = require("maps.diggy.hash")
local State = require("maps.diggy.state")
local Generator = require("maps.diggy.generator")
local Resources = require("maps.diggy.resources")

local Frontier = {}
local CAUSE_ID = { player = 1, damage = 2, script = 3, robot = 4, test = 5 }
local geometry_listener = nil
local first_open_hooks = {}

function Frontier.set_geometry_listener(listener)
  geometry_listener = listener
end

function Frontier.add_first_open_hook(hook)
  first_open_hooks[#first_open_hooks + 1] = hook
end

local function geometry_changed(surface, x, y, radius)
  if geometry_listener then geometry_listener(surface, x, y, radius) end
end

local function tile_job_key(surface_name, x, y)
  return surface_name .. ":" .. State.tile_key(x, y)
end

local function register_cover(ss, x, y, entity)
  if not entity then return nil end
  ss.next_cover_id = (ss.next_cover_id or 0) + 1
  local record = {
    id = ss.next_cover_id,
    entity = entity,
    unit = entity.unit_number,
    name = entity.name,
    px = entity.position.x,
    py = entity.position.y,
    health = entity.health,
  }
  local key = State.tile_key(x, y)
  local covers = ss.covers[key]
  if not covers then
    covers = {}
    ss.covers[key] = covers
  end
  covers[#covers + 1] = record
  if record.unit then ss.cover_units[tostring(record.unit)] = key end
  return record
end

local function create_cover(surface, ss, x, y, name, px, py)
  local entity = surface.create_entity {
    name = name,
    position = { x = px or x + 0.5, y = py or y + 0.5 },
    force = "neutral",
    raise_built = false,
    create_build_effect_smoke = false,
    spawn_decorations = false,
  }
  return register_cover(ss, x, y, entity)
end

--- 在虚空格放本地地板与原生覆盖物。replace=true 仅供塌方/专项测试重建覆盖。
function Frontier.make_wall(surface, x, y, replace)
  local state = State.active(true)
  local ss = state and state.surfaces[surface.name]
  if not ss then return false end
  Generator.ensure_generated_at(surface, x, y)
  local tile = surface.get_tile(x, y)
  if not tile.valid or (tile.name ~= "out-of-map" and not replace) then return false end
  if replace and State.cover_count(ss, x, y) > 0 then return false end

  surface.set_tiles({ { name = Generator.floor_tile(state, surface.name, x, y), position = { x, y } } }, false, false)
  local theme = Rules.THEMES[surface.name]
  if surface.name == "gleba" then
    local count = 2 + math.floor(Hash.unit(state.seed, surface.name, x, y, "tree-count") * 3)
    local offsets = { { -0.25, -0.25 }, { 0.25, -0.25 }, { -0.25, 0.25 }, { 0.25, 0.25 } }
    for i = 1, count do
      local tree = theme.trees[Hash.index(state.seed, surface.name, x, y, "tree-" .. i, #theme.trees)]
      create_cover(surface, ss, x, y, tree, x + 0.5 + offsets[i][1], y + 0.5 + offsets[i][2])
    end
    local seam = theme.seams[Hash.index(state.seed, surface.name, x, y, "stromatolite", #theme.seams)]
    create_cover(surface, ss, x, y, seam)
  else
    local wall = Hash.weighted(theme.walls, Hash.unit(state.seed, surface.name, x, y, "wall-kind"))
    create_cover(surface, ss, x, y, wall.name)
    if surface.name == "vulcanus" and Hash.unit(state.seed, surface.name, x, y, "chimney") < 0.12 then
      local chimney = theme.chimneys[Hash.index(state.seed, surface.name, x, y, "chimney-kind", #theme.chimneys)]
      create_cover(surface, ss, x, y, chimney)
    end
  end
  geometry_changed(surface, x, y, Rules.STRESS.BASE_RADIUS)
  Frontier.prune_invalid_covers_near(state, surface, x, y)
  return State.cover_count(ss, x, y) > 0
end

function Frontier.build_spawn_frontier(surface, name)
  local radius = Rules.SPAWN_RADIUS[name]
  for y = -radius - 2, radius + 2 do
    for x = -radius - 2, radius + 2 do
      local d2 = x * x + y * y
      if d2 >= radius * radius and d2 < (radius + 2) * (radius + 2) then
        Frontier.make_wall(surface, x, y)
      end
    end
  end
end

local function remove_cover(ss, x, y, source_unit, source_entity)
  local key = State.tile_key(x, y)
  local covers = ss.covers[key]
  if not covers or #covers == 0 then return nil end
  local index = 1
  if source_unit or source_entity then
    index = nil
    for i, cover in ipairs(covers) do
      if (source_unit and cover.unit == source_unit) or (source_entity and cover.entity == source_entity) then
        index = i
        break
      end
    end
    if not index then return nil end
  end
  local cover = table.remove(covers, index)
  if cover.unit then ss.cover_units[tostring(cover.unit)] = nil end
  if #covers == 0 then ss.covers[key] = nil end
  return cover
end

local function queue_open(state, surface_name, x, y, cause)
  if State.is_opened(state.surfaces[surface_name], x, y) then return false end
  local key = tile_job_key(surface_name, x, y)
  if state.jobs.digs_index[key] then return false end
  local job = {
    run_id = state.run_id, surface_name = surface_name, x = x, y = y,
    cause = cause or "script", cause_id = CAUSE_ID[cause or "script"] or 99,
  }
  state.jobs.digs[#state.jobs.digs + 1] = job
  state.jobs.digs_index[key] = job
  return true
end

--- 一格只登记一次首开。事件路径传 source_unit，避免引擎回调中重复销毁来源实体。
function Frontier.dig_tile(surface, x, y, cause, source_unit, source_entity)
  local state = State.active(false)
  local ss = state and surface and surface.valid and state.surfaces[surface.name]
  if not ss then return false end
  local ss_key = State.tile_key(x, y)
  local covers = ss.covers[ss_key]
  if covers and #covers > 0 then
    local cover = remove_cover(ss, x, y, source_unit, source_entity)
    if not cover then return false end
    if not source_unit and not source_entity and cover.entity and cover.entity.valid then cover.entity.destroy() end
    geometry_changed(surface, x, y, Rules.STRESS.BASE_RADIUS)
    if State.cover_count(ss, x, y) > 0 then return "cover" end
  elseif not state.jobs.digs_index[tile_job_key(surface.name, x, y)] then
    return State.is_opened(ss, x, y) and "cleared" or false
  end

  if State.is_opened(ss, x, y) then return "cleared" end
  queue_open(state, surface.name, x, y, cause)
  return "queued"
end

local function advance_frontier(state, surface, x, y)
  local targets, seen = {}, {}
  for dy = -2, 2 do
    for dx = -2, 2 do
      local distance = math.abs(dx) + math.abs(dy)
      if distance == 1 or distance == 2 then
        local tx, ty = x + dx, y + dy
        Generator.ensure_generated_at(surface, tx, ty)
        if surface.get_tile(tx, ty).name == "out-of-map" then
          local key = State.tile_key(tx, ty)
          if not seen[key] then
            seen[key] = true
            targets[#targets + 1] = { surface_name = surface.name, x = tx, y = ty, cause_id = 0 }
          end
        end
      end
    end
  end
  table.sort(targets, Hash.position_less)
  for _, target in ipairs(targets) do Frontier.make_wall(surface, target.x, target.y) end
end

local function open_job(state, job)
  if job.run_id ~= state.run_id then return end
  local surface = game.surfaces[job.surface_name]
  local ss = state.surfaces[job.surface_name]
  if not surface or not surface.valid or not ss or State.is_opened(ss, job.x, job.y) then return end
  Generator.ensure_generated_at(surface, job.x, job.y)

  -- 原子登记必须先于资源与后续队列；同格再次进入只能清塌方覆盖。
  State.mark_opened(ss, job.x, job.y)
  ss.stats.first_opens = ss.stats.first_opens + 1
  surface.set_tiles({ { name = Generator.floor_tile(state, surface.name, job.x, job.y), position = { job.x, job.y } } }, false, false)
  Resources.reveal(state, surface, job.x, job.y)
  for _, hook in ipairs(first_open_hooks) do hook(state, surface, job.x, job.y) end
  advance_frontier(state, surface, job.x, job.y)
  geometry_changed(surface, job.x, job.y, Rules.STRESS.BASE_RADIUS + 2)
  -- 瓦片变更只会让相邻 1 格内跨格碰撞的覆盖物（如 Gleba 树）失效；按事件只查 3×3。
  Frontier.prune_invalid_covers_near(state, surface, job.x, job.y)
end

--- 蛇形洞/房间内部开格：同一 opened 事务与资源显影，但不递归触发随机洞/刷怪滚签。
function Frontier.open_carved_tile(state, surface, x, y)
  local ss = state and surface and surface.valid and state.surfaces[surface.name]
  if not ss or State.is_opened(ss, x, y) then return false end
  Generator.ensure_generated_at(surface, x, y)
  local key = State.tile_key(x, y)
  local covers = ss.covers[key]
  if covers then
    for i = #covers, 1, -1 do
      local record = table.remove(covers, i)
      if record.unit then ss.cover_units[tostring(record.unit)] = nil end
      if record.entity and record.entity.valid then record.entity.destroy() end
    end
    ss.covers[key] = nil
  end
  State.mark_opened(ss, x, y)
  ss.stats.first_opens = ss.stats.first_opens + 1
  surface.set_tiles({ { name = Generator.floor_tile(state, surface.name, x, y), position = { x, y } } }, false, false)
  Resources.reveal(state, surface, x, y)
  advance_frontier(state, surface, x, y)
  geometry_changed(surface, x, y, Rules.STRESS.BASE_RADIUS + 2)
  Frontier.prune_invalid_covers_near(state, surface, x, y)
  return true
end

function Frontier.sort_jobs(jobs)
  local sorted = {}
  for i, job in ipairs(jobs) do sorted[i] = job end
  table.sort(sorted, Hash.position_less)
  return sorted
end

local function prune_cover_list(state, surface, ss, key, covers)
  local removed = 0
  for i = #covers, 1, -1 do
    local record = covers[i]
    if not record.restoring and not (record.entity and record.entity.valid) then
      if record.unit then ss.cover_units[tostring(record.unit)] = nil end
      table.remove(covers, i)
      removed = removed + 1
    end
  end
  if #covers == 0 then ss.covers[key] = nil end
  if removed > 0 then
    local tx, ty = key:match("^(%-?%d+),(%-?%d+)$")
    tx, ty = tonumber(tx), tonumber(ty)
    if tx and not State.is_opened(ss, tx, ty) then
      local tile = surface.get_tile(tx, ty)
      if tile.valid and tile.name ~= "out-of-map" then Frontier.make_wall(surface, tx, ty, true) end
    end
  end
  return removed
end

function Frontier.prune_invalid_covers(state)
  if not state then return 0 end
  local removed = 0
  for _, name in ipairs(Rules.PLANET_ORDER) do
    local ss = state.surfaces[name]
    local surface = game.surfaces[name]
    if surface and surface.valid then
      local pending = {}
      for key, covers in pairs(ss.covers) do pending[#pending + 1] = { key = key, covers = covers } end
      for _, item in ipairs(pending) do
        removed = removed + prune_cover_list(state, surface, ss, item.key, item.covers)
      end
    end
  end
  return removed
end

local repairing_covers = false

-- 事件局部修复：瓦片写入只会误删相邻 1 格内跨格碰撞的覆盖物（如 Gleba 树）。
-- 仅检查变更格周围 3×3，替代原先每格 37×37 扫描；递归恢复由 repairing_covers 截断。
function Frontier.prune_invalid_covers_near(state, surface, x, y)
  if repairing_covers then return 0 end
  local ss = state and state.surfaces[surface.name]
  if not ss or not surface.valid then return 0 end
  repairing_covers = true
  local ok, result = pcall(function()
    local removed = 0
    for ty = y - 1, y + 1 do
      for tx = x - 1, x + 1 do
        local key = State.tile_key(tx, ty)
        local covers = ss.covers[key]
        if covers then removed = removed + prune_cover_list(state, surface, ss, key, covers) end
      end
    end
    return removed
  end)
  repairing_covers = false
  if not ok then error(result, 0) end
  return result
end

function Frontier.process(budget)
  local state = State.active(false)
  if not state or #state.jobs.digs == 0 then return 0 end
  local sorted = Frontier.sort_jobs(state.jobs.digs)
  local count = math.min(budget or #sorted, #sorted)
  for i = 1, count do
    local job = sorted[i]
    open_job(state, job)
    local key = tile_job_key(job.surface_name, job.x, job.y)
    state.jobs.digs_index[key] = nil
    for index, queued in ipairs(state.jobs.digs) do
      if queued == job then table.remove(state.jobs.digs, index) break end
    end
  end
  return count
end

function Frontier.flush()
  local total = 0
  while storage.run and storage.run.diggy and #storage.run.diggy.jobs.digs > 0 do
    total = total + Frontier.process(#storage.run.diggy.jobs.digs)
  end
  return total
end

function Frontier.process_restores()
  local state = State.active(false)
  if not state or #state.jobs.restores == 0 then return end
  for index = #state.jobs.restores, 1, -1 do
    local job = state.jobs.restores[index]
    local surface = game.surfaces[job.surface_name]
    local ss = state.surfaces[job.surface_name]
    if job.run_id ~= state.run_id or not surface or not surface.valid or not ss then
      table.remove(state.jobs.restores, index)
    else
      local covers = ss.covers[State.tile_key(job.x, job.y)]
      local record
      for _, cover in ipairs(covers or {}) do
        if cover.id == job.cover_id then record = cover break end
      end
      if not record or record.name ~= job.name then
        table.remove(state.jobs.restores, index)
      else
        local entity = surface.create_entity {
          name = record.name, position = { record.px, record.py }, force = "neutral",
          raise_built = false, create_build_effect_smoke = false, spawn_decorations = false,
        }
        if entity then
          local health = job.health or record.health or entity.max_health
          entity.health = math.min(health, entity.max_health)
          record.health = entity.health
          record.entity, record.unit, record.restoring = entity, entity.unit_number, nil
          if record.unit then ss.cover_units[tostring(record.unit)] = State.tile_key(job.x, job.y) end
          table.remove(state.jobs.restores, index)
        end
      end
    end
  end
end

local function event_cover(event)
  local entity = event.entity
  if not entity then return nil end
  local state = State.active(false)
  local ss = state and state.surfaces[entity.surface.name]
  if not ss then return nil end
  local unit = entity.unit_number
  local key = unit and ss.cover_units[tostring(unit)]
    or State.tile_key(math.floor(entity.position.x), math.floor(entity.position.y))
  if not key or not ss.covers[key] then return nil end
  local x, y = key:match("^(-?%d+),(-?%d+)$")
  return state, ss, tonumber(x), tonumber(y), entity
end

local function on_player_mined(event)
  local state, ss, x, y, entity = event_cover(event)
  if not state then return end
  Frontier.dig_tile(entity.surface, x, y, "player", entity.unit_number, entity)
end
Event.add(defines.events.on_player_mined_entity, on_player_mined)

local function on_entity_died(event)
  local state, ss, x, y, entity = event_cover(event)
  if not state then return end
  Frontier.dig_tile(entity.surface, x, y, "damage", entity.unit_number, entity)
end
Event.add(defines.events.on_entity_died, on_entity_died)

Event.add(defines.events.script_raised_destroy, function(event)
  local state, ss, x, y, entity = event_cover(event)
  if not state then return end
  Frontier.dig_tile(entity.surface, x, y, "script", entity.unit_number, entity)
end)

Event.add(defines.events.on_marked_for_deconstruction, function(event)
  local state = event_cover(event)
  if not state then return end
  local player = event.player_index and game.get_player(event.player_index)
  local force = player and player.force or game.forces.player
  if event.entity.to_be_deconstructed(force) then event.entity.cancel_deconstruction(force) end
end)

Event.add(defines.events.on_robot_mined_entity, function(event)
  local state, ss, x, y, entity = event_cover(event)
  if not state then return end
  if event.buffer then event.buffer.clear() end
  local key = State.tile_key(x, y)
  local covers = ss.covers[key]
  local index, record
  for i, cover in ipairs(covers or {}) do
    if (entity.unit_number and cover.unit == entity.unit_number) or (not entity.unit_number and cover.entity == entity) then
      record = cover
      break
    end
  end
  if not record then return end
  if record.unit then ss.cover_units[tostring(record.unit)] = nil end
  local health = entity.health
  local surface = entity.surface
  local surface_name = surface.name
  entity.destroy()
  local replacement = surface.create_entity {
    name = record.name, position = { record.px, record.py }, force = "neutral",
    raise_built = false, create_build_effect_smoke = false, spawn_decorations = false,
  }
  if replacement then
    replacement.health = math.min(health, replacement.max_health)
    record.health = replacement.health
    record.entity, record.unit = replacement, replacement.unit_number
    if record.unit then ss.cover_units[tostring(record.unit)] = key end
  else
    record.health = health
    record.entity, record.unit, record.restoring = nil, nil, true
    state.jobs.restores[#state.jobs.restores + 1] = {
      run_id = state.run_id, surface_name = surface_name, x = x, y = y,
      name = record.name, cover_id = record.id, health = health,
    }
  end
  ss.stats.robot_restores = ss.stats.robot_restores + 1
  -- 不调用 dig_tile、不登记 opened；机器人永远不是常规挖矿路径。
end)

-- §6.2 Lean 对齐用纯函数：给定 opened/newly_opened 列表，返回按 (x,y) 字典序的完整前沿写入列表。
function Frontier.canonical_frontier(opened, newly_opened)
  local is_open = {}
  for _, point in ipairs(opened or {}) do
    is_open[tostring(point[1]) .. "," .. tostring(point[2])] = true
  end
  local out = {}
  local function add(x, y)
    if not is_open[tostring(x) .. "," .. tostring(y)] then
      out[#out + 1] = { x, y }
    end
  end
  for _, q in ipairs(newly_opened or {}) do
    local x, y = q[1], q[2]
    add(x + 1, y); add(x - 1, y); add(x, y + 1); add(x, y - 1)
    add(x + 2, y); add(x - 2, y); add(x, y + 2); add(x, y - 2)
    add(x + 1, y + 1); add(x + 1, y - 1); add(x - 1, y + 1); add(x - 1, y - 1)
  end
  table.sort(out, function(a, b)
    if a[1] ~= b[1] then return a[1] < b[1] end
    return a[2] < b[2]
  end)
  return out
end

-- §6.2 Lean 对齐用纯函数：首开状态机（新点置前登记，已开点幂等不奖励）。
function Frontier.first_open_pure(state, point)
  local function contains(list, target)
    for _, item in ipairs(list or {}) do
      if item[1] == target[1] and item[2] == target[2] then return true end
    end
    return false
  end
  if contains(state.opened, point) then
    return { opened = state.opened, awarded = state.awarded }, false
  end
  local opened, awarded = { point }, { point }
  for _, item in ipairs(state.opened or {}) do opened[#opened + 1] = item end
  for _, item in ipairs(state.awarded or {}) do awarded[#awarded + 1] = item end
  return { opened = opened, awarded = awarded }, true
end

return Frontier
