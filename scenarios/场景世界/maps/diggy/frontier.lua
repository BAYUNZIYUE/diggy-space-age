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
local entity_listener = nil
local carve_complete_listener = nil
local first_open_hooks = {}
local geometry_batch = nil
local geometry_batch_depth = 0

function Frontier.set_geometry_listener(listener)
  geometry_listener = listener
end

function Frontier.set_entity_listener(listener)
  entity_listener = listener
end

function Frontier.set_carve_complete_listener(listener)
  carve_complete_listener = listener
end

function Frontier.add_first_open_hook(hook)
  first_open_hooks[#first_open_hooks + 1] = hook
end

function Frontier.begin_geometry_batch(surface)
  if not geometry_batch then
    geometry_batch = { surface = surface, changes = {} }
  end
  geometry_batch_depth = geometry_batch_depth + 1
end

function Frontier.flush_geometry_batch()
  if geometry_batch_depth <= 0 then return end
  geometry_batch_depth = geometry_batch_depth - 1
  if geometry_batch_depth > 0 then return end
  local batch = geometry_batch
  geometry_batch = nil
  if not batch or not geometry_listener or #batch.changes == 0 then return end
  if #batch.changes == 1 then
    local change = batch.changes[1]
    geometry_listener(batch.surface, change.x, change.y, change.radius)
  else
    geometry_listener(batch.surface, batch.changes)
  end
end

--- 错误路径强制结束批处理：清空嵌套深度并提交已收集的失效，避免后续几何变更被静默吞掉。
function Frontier.abort_geometry_batch()
  local batch = geometry_batch
  geometry_batch = nil
  geometry_batch_depth = 0
  if not batch or not geometry_listener or #batch.changes == 0 then return end
  if #batch.changes == 1 then
    local change = batch.changes[1]
    geometry_listener(batch.surface, change.x, change.y, change.radius)
  else
    geometry_listener(batch.surface, batch.changes)
  end
end

local function geometry_changed(surface, x, y, radius)
  if geometry_batch and geometry_batch.surface == surface then
    local changes = geometry_batch.changes
    changes[#changes + 1] = { x = x, y = y, radius = radius }
  elseif geometry_listener then
    geometry_listener(surface, x, y, radius)
  end
end

local function entity_changed(surface, entity, added, record)
  if entity_listener then entity_listener(surface, entity, added, record) end
end

local function tile_job_key(surface_name, x, y)
  return surface_name .. ":" .. State.tile_key(x, y)
end

--- 可存档的蛇形洞/房间分帧开凿任务：按原首开顺序保存计划格与进度，每 tick 只开有限格数。
function Frontier.enqueue_carve_task(state, surface, x, y, plan)
  if not state.jobs.carves then state.jobs.carves = {} end
  if not state.jobs.carves_index then state.jobs.carves_index = {} end
  local key = tile_job_key(surface.name, x, y)
  if state.jobs.carves_index[key] then return state.jobs.carves_index[key] end
  local coords = {}
  for i, tile in ipairs(plan.tiles or {}) do coords[i] = { x = tile.x, y = tile.y } end
  local room = nil
  if plan.room then
    room = { x = plan.room.x, y = plan.room.y, radius = plan.room.radius, kind = plan.room.kind }
  end
  local task = {
    run_id = state.run_id, surface_name = surface.name, x = x, y = y,
    phase = "serpent", coords = coords, index = 1, carved_total = 0,
    room = room, resume_hook = nil, defer_frontier = true,
  }
  state.jobs.carves[#state.jobs.carves + 1] = task
  state.jobs.carves_index[key] = task
  return task
end

local function register_cover(ss, x, y, entity, cover_id)
  if not entity then return nil end
  if cover_id then
    if (ss.next_cover_id or 0) < cover_id then ss.next_cover_id = cover_id end
  else
    ss.next_cover_id = (ss.next_cover_id or 0) + 1
    cover_id = ss.next_cover_id
  end
  local record = {
    id = cover_id,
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
  State.set_cover_count(ss, x, y, #covers)
  if record.unit then ss.cover_units[tostring(record.unit)] = key end
  return record
end

local function create_cover(surface, ss, x, y, name, px, py, cover_id)
  local entity = surface.create_entity {
    name = name,
    position = { x = px or x + 0.5, y = py or y + 0.5 },
    force = "neutral",
    raise_built = false,
    create_build_effect_smoke = false,
    spawn_decorations = false,
  }
  local record = register_cover(ss, x, y, entity, cover_id)
  if entity and entity.valid then entity_changed(surface, entity, true, record) end
  return record
end

local function wall_cover_specs(surface, state, theme, x, y)
  local specs = {}
  if surface.name == "gleba" then
    -- 句芒星前沿密度减半：每格 1～2 棵树；层叠石 50% 概率出现。
    local count = 1 + math.floor(Hash.unit(state.seed, surface.name, x, y, "tree-count") * 2)
    local offsets = { { -0.25, -0.25 }, { 0.25, -0.25 }, { -0.25, 0.25 }, { 0.25, 0.25 } }
    for i = 1, count do
      local tree = theme.trees[Hash.index(state.seed, surface.name, x, y, "tree-" .. i, #theme.trees)]
      specs[#specs + 1] = { name = tree, px = x + 0.5 + offsets[i][1], py = y + 0.5 + offsets[i][2] }
    end
    if Hash.unit(state.seed, surface.name, x, y, "stromatolite-present") < 0.5 then
      local seam = theme.seams[Hash.index(state.seed, surface.name, x, y, "stromatolite", #theme.seams)]
      specs[#specs + 1] = { name = seam, px = x + 0.5, py = y + 0.5 }
    end
  else
    local wall = Hash.weighted(theme.walls, Hash.unit(state.seed, surface.name, x, y, "wall-kind"))
    specs[#specs + 1] = { name = wall.name, px = x + 0.5, py = y + 0.5 }
    if surface.name == "vulcanus" and Hash.unit(state.seed, surface.name, x, y, "chimney") < 0.12 then
      local chimney = theme.chimneys[Hash.index(state.seed, surface.name, x, y, "chimney-kind", #theme.chimneys)]
      specs[#specs + 1] = { name = chimney, px = x + 0.5, py = y + 0.5 }
    end
  end
  return specs
end

local function create_wall_covers(surface, ss, state, theme, x, y)
  for _, spec in ipairs(wall_cover_specs(surface, state, theme, x, y)) do
    create_cover(surface, ss, x, y, spec.name, spec.px, spec.py)
  end
end

--- 在虚空格放本地地板与原生覆盖物。replace=true 仅供塌方/专项测试重建覆盖。
function Frontier.make_wall(surface, x, y, replace, skip_geometry)
  local state = State.active(true)
  local ss = state and state.surfaces[surface.name]
  if not ss then return false end
  Generator.ensure_generated_at(surface, x, y)
  local tile = surface.get_tile(x, y)
  if not tile.valid or (tile.name ~= "out-of-map" and not replace) then return false end
  if replace and State.cover_count(ss, x, y) > 0 then return false end

  surface.set_tiles({ { name = Generator.floor_tile(state, surface.name, x, y), position = { x, y } } }, true, false)
  local theme = Rules.THEMES[surface.name]
  create_wall_covers(surface, ss, state, theme, x, y)
  if not skip_geometry then
    geometry_changed(surface, x, y, Rules.STRESS.NATURAL_RADIUS or Rules.STRESS.BASE_RADIUS)
  end
  Frontier.prune_invalid_covers_near(state, surface, x, y)
  return State.cover_count(ss, x, y) > 0
end

--- 批量创建前沿覆盖物：合并 set_tiles 与几何失效，创建/清理顺序保持坐标排序。
function Frontier.make_walls(surface, targets, pre_generated)
  local state = State.active(true)
  local ss = state and state.surfaces[surface.name]
  if not ss then return {} end
  local valid = {}
  for _, target in ipairs(targets) do
    local x, y = target.x, target.y
    if not pre_generated then Generator.ensure_generated_at(surface, x, y) end
    local tile = surface.get_tile(x, y)
    if tile.valid and tile.name == "out-of-map" then
      valid[#valid + 1] = { x = x, y = y, floor = Generator.floor_tile(state, surface.name, x, y) }
    end
  end
  if #valid == 0 then return {} end
  local tiles = {}
  for i, target in ipairs(valid) do
    tiles[i] = { name = target.floor, position = { x = target.x, y = target.y } }
  end
  surface.set_tiles(tiles, true, false)
  local theme = Rules.THEMES[surface.name]
  for _, target in ipairs(valid) do
    create_wall_covers(surface, ss, state, theme, target.x, target.y)
  end
  local radius = Rules.STRESS.NATURAL_RADIUS or Rules.STRESS.BASE_RADIUS
  for _, target in ipairs(valid) do
    geometry_changed(surface, target.x, target.y, radius)
  end
  for _, target in ipairs(valid) do
    Frontier.prune_invalid_covers_near(state, surface, target.x, target.y)
  end
  return valid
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
  State.set_cover_count(ss, x, y, #covers)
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
function Frontier.dig_tile(surface, x, y, cause, source_unit, source_entity, from_event)
  local state = State.active(false)
  local ss = state and surface and surface.valid and state.surfaces[surface.name]
  if not ss then return false end
  local ss_key = State.tile_key(x, y)
  local covers = ss.covers[ss_key]
  if covers and #covers > 0 then
    local cover = remove_cover(ss, x, y, source_unit, source_entity)
    if not cover then return false end
    entity_changed(surface, cover.entity, false, cover)
    if not source_unit and not source_entity and cover.entity and cover.entity.valid then cover.entity.destroy() end
    -- 事件路径由 Stress.entity_changed 按同一支撑半径入队，避免重复遍历脏单元。
    if not from_event then geometry_changed(surface, x, y, Rules.STRESS.BASE_RADIUS) end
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
  if #targets > 0 then Frontier.make_walls(surface, targets, true) end
end

local function open_job(state, job)
  if job.run_id ~= state.run_id then return end
  local surface = game.surfaces[job.surface_name]
  local ss = state.surfaces[job.surface_name]
  if not surface or not surface.valid or not ss or State.is_opened(ss, job.x, job.y) then return end
  Generator.ensure_generated_at(surface, job.x, job.y)

  Frontier.begin_geometry_batch(surface)
  local ok, err = xpcall(function()
    -- 原子登记必须先于资源与后续队列；同格再次进入只能清塌方覆盖。
    State.mark_opened(ss, job.x, job.y)
    ss.stats.first_opens = ss.stats.first_opens + 1
    surface.set_tiles({ { name = Generator.floor_tile(state, surface.name, job.x, job.y), position = { job.x, job.y } } }, true, false)
    Resources.reveal(state, surface, job.x, job.y)
    local defer_frontier = false
    for index, hook in ipairs(first_open_hooks) do
      local result = hook(state, surface, job.x, job.y)
      if result == "defer_rest" then
        defer_frontier = true
        local task = state.jobs.carves_index and state.jobs.carves_index[tile_job_key(surface.name, job.x, job.y)]
        if task then task.resume_hook = index + 1 end
        break
      elseif result == "defer_frontier" then
        defer_frontier = true
      end
    end
    if not defer_frontier then
      advance_frontier(state, surface, job.x, job.y)
      geometry_changed(surface, job.x, job.y, Rules.STRESS.BASE_RADIUS + 2)
      -- 瓦片变更只会让相邻 1 格内跨格碰撞的覆盖物（如 Gleba 树）失效；按事件只查 3×3。
      Frontier.prune_invalid_covers_near(state, surface, job.x, job.y)
    end
  end, debug.traceback)
  -- 任何路径（含首开钩子抛错）都必须结束几何批处理，避免后续失效被静默吞掉。
  Frontier.flush_geometry_batch()
  if not ok then
    Frontier.abort_geometry_batch()
    error(err, 0)
  end
end

--- 蛇形洞/房间内部开格：同一 opened 事务与资源显影，但不递归触发随机洞/刷怪滚签。
--- skip_resources=true 时跳过资源显影（静态液体池体格用；池体将被液体覆盖，预检已保证无计划资源）。
function Frontier.open_carved_tile(state, surface, x, y, skip_resources)
  local ss = state and surface and surface.valid and state.surfaces[surface.name]
  if not ss or State.is_opened(ss, x, y) then return false end
  Generator.ensure_generated_at(surface, x, y)
  local key = State.tile_key(x, y)
  local covers = ss.covers[key]
  if covers then
    for i = #covers, 1, -1 do
      local record = table.remove(covers, i)
      entity_changed(surface, record.entity, false, record)
      if record.unit then ss.cover_units[tostring(record.unit)] = nil end
      if record.entity and record.entity.valid then record.entity.destroy() end
    end
    ss.covers[key] = nil
    State.set_cover_count(ss, x, y, 0)
  end
  State.mark_opened(ss, x, y)
  ss.stats.first_opens = ss.stats.first_opens + 1
  surface.set_tiles({ { name = Generator.floor_tile(state, surface.name, x, y), position = { x, y } } }, true, false)
  if not skip_resources then Resources.reveal(state, surface, x, y) end
  advance_frontier(state, surface, x, y)
  geometry_changed(surface, x, y, Rules.STRESS.BASE_RADIUS + 2)
  Frontier.prune_invalid_covers_near(state, surface, x, y)
  return true
end

--- 批量开凿蛇形洞/房间：合并 set_tiles、边界 advance_frontier、批量 make_wall 与几何失效。
--- 为保持存档 cover_id / next_cover_id 与逐格路径逐位一致，先按原顺序模拟边界扫描与临时墙 ID 分配，
--- 只为最终保留的边界墙创建实体；临时墙仅占 ID 与地板状态，稍后会被本次开凿覆盖。
--- skip_reveal（可选）：以 State.tile_key 为键的集合，命中的格跳过资源显影（静态液体池体格）；缺省行为不变。
function Frontier.open_carved_tiles(state, surface, coords, skip_reveal)
  local ss = state and surface and surface.valid and state.surfaces[surface.name]
  if not ss or not coords or #coords == 0 then return 0 end
  Frontier.begin_geometry_batch(surface)
  local result = 0
  local ok, err = xpcall(function()
  local carved, planned = {}, {}
  local ensured_chunks = {}
  local function ensure_chunk(x, y)
    local cx, cy = math.floor(x / Rules.CHUNK_SIZE), math.floor(y / Rules.CHUNK_SIZE)
    local chunk_key = State.chunk_key(cx, cy)
    if not ensured_chunks[chunk_key] then
      Generator.ensure_generated_at(surface, x, y)
      ensured_chunks[chunk_key] = true
    end
  end
  for _, tile in ipairs(coords) do
    local x, y = tile.x or tile[1], tile.y or tile[2]
    if not State.is_opened(ss, x, y) then
      local key = State.tile_key(x, y)
      if not planned[key] then
        planned[key] = true
        ensure_chunk(x, y)
        carved[#carved + 1] = { x = x, y = y }
      end
    end
  end
  if #carved == 0 then
    return
  end
  local theme = Rules.THEMES[surface.name]
  local tile_state = {}
  local function tile_is_out_of_map(x, y)
    local key = State.tile_key(x, y)
    local st = tile_state[key]
    if st ~= nil then return st == "out" end
    ensure_chunk(x, y)
    local name = surface.get_tile(x, y).name
    st = (name == "out-of-map") and "out" or "floor"
    tile_state[key] = st
    return st == "out"
  end
  local next_id = ss.next_cover_id or 0
  local final_walls = {}
  for _, tile in ipairs(carved) do
    local x, y = tile.x, tile.y
    tile_state[State.tile_key(x, y)] = "floor"
    local targets, seen = {}, {}
    for dy = -2, 2 do
      for dx = -2, 2 do
        local distance = math.abs(dx) + math.abs(dy)
        if distance == 1 or distance == 2 then
          local tx, ty = x + dx, y + dy
          if tile_is_out_of_map(tx, ty) then
            local tkey = State.tile_key(tx, ty)
            if not seen[tkey] then
              seen[tkey] = true
              targets[#targets + 1] = { x = tx, y = ty }
            end
          end
        end
      end
    end
    table.sort(targets, function(a, b)
      if a.y ~= b.y then return a.y < b.y end
      return a.x < b.x
    end)
    for _, target in ipairs(targets) do
      local tkey = State.tile_key(target.x, target.y)
      local specs = wall_cover_specs(surface, state, theme, target.x, target.y)
      local is_final = not planned[tkey]
      local assigned
      if is_final then assigned = {} end
      for _, spec in ipairs(specs) do
        next_id = next_id + 1
        if is_final then
          assigned[#assigned + 1] = { name = spec.name, px = spec.px, py = spec.py, id = next_id }
        end
      end
      tile_state[tkey] = "floor"
      if is_final then
        final_walls[#final_walls + 1] = { x = target.x, y = target.y, specs = assigned }
      end
    end
  end
  ss.next_cover_id = next_id

  local tiles = {}
  for _, tile in ipairs(carved) do
    tiles[#tiles + 1] = {
      name = Generator.floor_tile(state, surface.name, tile.x, tile.y),
      position = { x = tile.x, y = tile.y },
    }
  end
  for _, wall in ipairs(final_walls) do
    tiles[#tiles + 1] = {
      name = Generator.floor_tile(state, surface.name, wall.x, wall.y),
      position = { x = wall.x, y = wall.y },
    }
  end
  surface.set_tiles(tiles, true, false)

  for _, tile in ipairs(carved) do
    local key = State.tile_key(tile.x, tile.y)
    local covers = ss.covers[key]
    if covers then
      for i = #covers, 1, -1 do
        local record = table.remove(covers, i)
        entity_changed(surface, record.entity, false, record)
        if record.unit then ss.cover_units[tostring(record.unit)] = nil end
        if record.entity and record.entity.valid then record.entity.destroy() end
      end
      ss.covers[key] = nil
      State.set_cover_count(ss, tile.x, tile.y, 0)
    end
    State.mark_opened(ss, tile.x, tile.y)
    ss.stats.first_opens = ss.stats.first_opens + 1
  end
  for _, tile in ipairs(carved) do
    if not (skip_reveal and skip_reveal[State.tile_key(tile.x, tile.y)]) then
      Resources.reveal(state, surface, tile.x, tile.y)
    end
  end
  for _, wall in ipairs(final_walls) do
    for _, spec in ipairs(wall.specs) do
      create_cover(surface, ss, wall.x, wall.y, spec.name, spec.px, spec.py, spec.id)
    end
  end

  local wall_radius = Rules.STRESS.NATURAL_RADIUS or Rules.STRESS.BASE_RADIUS
  for _, wall in ipairs(final_walls) do
    geometry_changed(surface, wall.x, wall.y, wall_radius)
  end
  for _, tile in ipairs(carved) do
    geometry_changed(surface, tile.x, tile.y, Rules.STRESS.BASE_RADIUS + 2)
  end
  for _, tile in ipairs(carved) do
    local boundary = false
    for dy = -1, 1 do
      for dx = -1, 1 do
        if (dx ~= 0 or dy ~= 0) and not planned[State.tile_key(tile.x + dx, tile.y + dy)] then
          boundary = true
          break
        end
      end
      if boundary then break end
    end
    if boundary then Frontier.prune_invalid_covers_near(state, surface, tile.x, tile.y) end
  end
  for _, wall in ipairs(final_walls) do
    Frontier.prune_invalid_covers_near(state, surface, wall.x, wall.y)
  end
  result = #carved
  end, debug.traceback)
  Frontier.flush_geometry_batch()
  if not ok then
    Frontier.abort_geometry_batch()
    error(err, 0)
  end
  return result
end

local function room_circle_coords(room)
  local coords = {}
  for dy = -room.radius, room.radius do
    for dx = -room.radius, room.radius do
      if dx * dx + dy * dy <= room.radius * room.radius then
        coords[#coords + 1] = { x = room.x + dx, y = room.y + dy }
      end
    end
  end
  return coords
end

local function remove_carve_task(state, task)
  local key = tile_job_key(task.surface_name, task.x, task.y)
  if state.jobs.carves_index[key] == task then state.jobs.carves_index[key] = nil end
  for i, queued in ipairs(state.jobs.carves) do
    if queued == task then table.remove(state.jobs.carves, i) break end
  end
end

local function finish_carve_task(state, surface, ss, task)
  if (task.carved_total or 0) > 0 and task.room and carve_complete_listener then
    carve_complete_listener(state, surface, task)
  end
  if task.resume_hook then
    for i = task.resume_hook, #first_open_hooks do
      first_open_hooks[i](state, surface, task.x, task.y)
    end
  end
  if task.defer_frontier then
    Frontier.begin_geometry_batch(surface)
    local ok, err = xpcall(function()
      advance_frontier(state, surface, task.x, task.y)
      geometry_changed(surface, task.x, task.y, Rules.STRESS.BASE_RADIUS + 2)
      Frontier.prune_invalid_covers_near(state, surface, task.x, task.y)
    end, debug.traceback)
    Frontier.flush_geometry_batch()
    if not ok then
      Frontier.abort_geometry_batch()
      error(err, 0)
    end
  end
end

function Frontier.process_carves(budget)
  if geometry_batch_depth > 0 then Frontier.abort_geometry_batch() end
  local state = State.active(false)
  if not state or not state.jobs.carves or #state.jobs.carves == 0 then return 0 end
  budget = budget or Rules.CARVE_BUDGET
  local processed = 0
  while budget > 0 and #state.jobs.carves > 0 do
    local task = state.jobs.carves[1]
    local surface = game.surfaces[task.surface_name]
    local ss = state.surfaces[task.surface_name]
    if task.run_id ~= state.run_id or not surface or not surface.valid or not ss then
      remove_carve_task(state, task)
    else
      local progressed = false
      local coords = task.coords
      if coords and task.index <= #coords then
        local start = task.index
        local last = math.min(#coords, start + budget - 1)
        local slice = {}
        for i = start, last do slice[#slice + 1] = coords[i] end
        local count = Frontier.open_carved_tiles(state, surface, slice)
        task.carved_total = (task.carved_total or 0) + count
        task.index = last + 1
        local used = last - start + 1
        processed = processed + used
        budget = budget - used
        progressed = true
      end
      if task.phase == "serpent" and task.index > #(task.coords or {}) then
        if (task.carved_total or 0) > 0 then
          ss.stats.serpent_caves = ss.stats.serpent_caves + 1
          if task.room then
            task.phase = "room"
            task.coords = room_circle_coords(task.room)
            task.index = 1
          else
            task.phase = "finish"
          end
        else
          task.phase = "finish"
        end
        progressed = true
      elseif task.phase == "room" and task.index > #(task.coords or {}) then
        task.phase = "finish"
        progressed = true
      end
      if task.phase == "finish" then
        finish_carve_task(state, surface, ss, task)
        remove_carve_task(state, task)
        progressed = true
      end
      if not progressed then remove_carve_task(state, task) end
    end
  end
  return processed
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
      entity_changed(surface, record.entity, false, record)
      if record.unit then ss.cover_units[tostring(record.unit)] = nil end
      table.remove(covers, i)
      removed = removed + 1
    end
  end
  if #covers == 0 then ss.covers[key] = nil end
  if removed > 0 then
    local tx, ty = key:match("^(%-?%d+),(%-?%d+)$")
    tx, ty = tonumber(tx), tonumber(ty)
    if tx and ty then State.set_cover_count(ss, tx, ty, #covers) end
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
  if geometry_batch_depth > 0 then Frontier.abort_geometry_batch() end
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
  while true do
    local state = State.active(false)
    if not state then break end
    if state.jobs.carves and #state.jobs.carves > 0 then
      total = total + Frontier.process_carves(1000000000)
    elseif #state.jobs.digs > 0 then
      total = total + Frontier.process(1)
    else
      break
    end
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
          entity_changed(surface, entity, true, record)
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
  Frontier.dig_tile(entity.surface, x, y, "player", entity.unit_number, entity, true)
end
Event.add(defines.events.on_player_mined_entity, on_player_mined)

local function on_entity_died(event)
  local state, ss, x, y, entity = event_cover(event)
  if not state then return end
  Frontier.dig_tile(entity.surface, x, y, "damage", entity.unit_number, entity, true)
end
Event.add(defines.events.on_entity_died, on_entity_died)

Event.add(defines.events.script_raised_destroy, function(event)
  local state, ss, x, y, entity = event_cover(event)
  if not state then return end
  Frontier.dig_tile(entity.surface, x, y, "script", entity.unit_number, entity, true)
end)

Event.add(defines.events.on_robot_mined_entity, function(event)
  local state, ss, x, y, entity = event_cover(event)
  if not state then return end
  -- 机器人正常挖掘前沿覆盖物：保留机器人 buffer 与产出，不还原覆盖物，
  -- 走 dig_tile 完成记录移除、首开结算、资源显影与后续随机事件。
  Frontier.dig_tile(entity.surface, x, y, "robot", entity.unit_number, entity, true)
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
