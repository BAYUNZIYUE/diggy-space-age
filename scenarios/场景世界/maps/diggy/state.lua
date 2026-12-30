-- Diggy：storage.run.diggy 的初始化、周目守卫与可序列化校验。
local Rules = require("maps.diggy.rules")

local State = {}

local function new_surface(name)
  return {
    name = name,
    built_chunks = {},
    opened = {},
    covers = {},
    cover_units = {},
    infinite_sites = {},
    next_cover_id = 0,
    spawn_ready = false,
    stress = { warnings = {} },
    stats = {
      first_opens = 0,
      resources_created = 0,
      special_created = 0,
      infinite_created = 0,
      infinite_refills = 0,
      robot_restores = 0,
      collapses = 0,
      collapses_held = 0,
      collapse_tiles = 0,
      chests = 0,
      serpent_caves = 0,
      rooms = 0,
      guards_spawned = 0,
      guards_killed = 0,
      room_collapses = 0,
      rumble_warnings = 0,
      rumble_spawned = 0,
      noise_waves = 0,
      lava_pools_created = 0,
      lava_tiles_created = 0,
      lava_waves = 0,
      lava_restored = 0,
      lava_restored_resources = 0,
      lava_rescues = 0,
      pump_rejections = 0,
      demolisher_warnings = 0,
      demolishers_awakened = 0,
    },
  }
end

function State.new(run, seed)
  local state = {
    version = Rules.VERSION,
    run_id = run.id,
    seed = seed,
    surfaces = {},
    jobs = {
      digs = {}, digs_index = {}, restores = {},
      stress_cells = {}, stress_cells_index = {}, collapses = {}, collapses_index = {},
      room_collapses = {}, room_collapses_index = {},
      rumbles = {}, rumbles_index = {},
      lava = {}, lava_index = {},
    },
    focus = {}, -- 后续主星选择的预留命名空间；当前不实现选择或任何加成。
    rooms = {},
    lava = { pools = {}, next_id = 0, last_pump_scan = 0 },
    demolishers = { entries = {}, next_id = 0, last_awaken = {}, last_guidance = -1 },
    noise = { last_scan = 0, by_surface = {} },
    victory = { last = {}, achieved = false, ready = false, anomalies = 0, last_tick = -1 },
    prune_pending = false,
    saved_settings = { surfaces = {} },
  }
  for _, name in ipairs(Rules.PLANET_ORDER) do
    state.surfaces[name] = new_surface(name)
  end
  for _, entry in ipairs(Rules.VICTORY.ITEMS) do
    state.victory.last[entry.pack] = 0
  end
  run.diggy = state
  return state
end

function State.current()
  local run = storage.run
  if not run or not run.active or run.preset_id ~= Rules.ID then return nil end
  local state = run.diggy
  if not state or state.run_id ~= run.id then return nil end
  return state, run
end

function State.active(allow_rebuild)
  local state, run = State.current()
  if not state then return nil end
  local reset = storage.reset or { state = "idle" }
  if reset.state == "idle" then return state, run end
  if allow_rebuild and reset.state == "running" and reset.preset_id == Rules.ID
    and (reset.phase == "rebuild" or reset.phase == "move_in") then
    return state, run
  end
  return nil
end

function State.get_surface(state, name)
  return state and state.surfaces and state.surfaces[name] or nil
end

function State.tile_key(x, y)
  return tostring(x) .. "," .. tostring(y)
end

function State.chunk_key(cx, cy)
  return tostring(cx) .. "," .. tostring(cy)
end

function State.is_opened(surface_state, x, y)
  if not surface_state then return false end
  local cx, cy = math.floor(x / Rules.CHUNK_SIZE), math.floor(y / Rules.CHUNK_SIZE)
  local chunk = surface_state.opened[State.chunk_key(cx, cy)]
  if not chunk then return false end
  local lx, ly = x - cx * Rules.CHUNK_SIZE, y - cy * Rules.CHUNK_SIZE
  return chunk[State.tile_key(lx, ly)] == true
end

function State.mark_opened(surface_state, x, y)
  local cx, cy = math.floor(x / Rules.CHUNK_SIZE), math.floor(y / Rules.CHUNK_SIZE)
  local ck = State.chunk_key(cx, cy)
  local chunk = surface_state.opened[ck]
  if not chunk then
    chunk = {}
    surface_state.opened[ck] = chunk
  end
  local lx, ly = x - cx * Rules.CHUNK_SIZE, y - cy * Rules.CHUNK_SIZE
  chunk[State.tile_key(lx, ly)] = true
end

function State.cover_count(surface_state, x, y)
  local covers = surface_state and surface_state.covers[State.tile_key(x, y)]
  return covers and #covers or 0
end

function State.rebind(state)
  if not state then return false end
  state.jobs = state.jobs or {}
  for _, field in ipairs({ "digs", "restores", "stress_cells", "collapses", "room_collapses", "rumbles", "lava" }) do
    state.jobs[field] = state.jobs[field] or {}
    state.jobs[field .. "_index"] = state.jobs[field .. "_index"] or {}
  end
  state.jobs.respawns, state.jobs.respawns_index = nil, nil
  state.jobs.rumbles_index = state.jobs.rumbles_index or {}
  state.rooms = state.rooms or {}
  state.lava = state.lava or {}
  state.lava.pools = state.lava.pools or {}
  state.lava.next_id = state.lava.next_id or 0
  state.lava.last_pump_scan = state.lava.last_pump_scan or 0
  state.demolishers = state.demolishers or {}
  state.demolishers.entries = state.demolishers.entries or {}
  state.demolishers.next_id = state.demolishers.next_id or 0
  state.demolishers.last_awaken = state.demolishers.last_awaken or {}
  state.demolishers.last_guidance = state.demolishers.last_guidance or -1
  state.victory = state.victory or { last = {}, achieved = false }
  state.victory.last = state.victory.last or {}
  state.victory.achieved = state.victory.achieved == true
  state.victory.ready = state.victory.ready == true
  state.victory.anomalies = state.victory.anomalies or 0
  state.victory.last_tick = state.victory.last_tick or -1
  for _, entry in ipairs(Rules.VICTORY.ITEMS) do
    state.victory.last[entry.pack] = state.victory.last[entry.pack] or 0
  end
  state.prune_pending = state.prune_pending == true
  for _, room in ipairs(state.rooms) do
    if room.stable == nil then room.stable = room.kind == "oasis" end
  end
  state.noise = state.noise or {}
  state.noise.by_surface = state.noise.by_surface or {}
  state.noise.last_scan = state.noise.last_scan or 0
  for _, name in ipairs(Rules.PLANET_ORDER) do
    local ss = state.surfaces[name]
    ss.stress = ss.stress or { warnings = {} }
    ss.stress.warnings = ss.stress.warnings or {}
    ss.next_cover_id = ss.next_cover_id or 0
    for _, covers in pairs(ss.covers or {}) do
      for _, record in ipairs(covers) do
        if not record.id then
          ss.next_cover_id = ss.next_cover_id + 1
          record.id = ss.next_cover_id
        end
      end
    end
    for key in pairs({
      infinite_refills = true, collapses = true, collapses_held = true, collapse_tiles = true,
      chests = true, serpent_caves = true, rooms = true, guards_spawned = true, guards_killed = true,
      room_collapses = true, rumble_warnings = true, rumble_spawned = true, noise_waves = true,
      lava_pools_created = true, lava_tiles_created = true, lava_waves = true, lava_restored = true,
      lava_restored_resources = true, lava_rescues = true, pump_rejections = true,
      demolisher_warnings = true, demolishers_awakened = true,
    }) do
      ss.stats[key] = ss.stats[key] or 0
    end
  end
  return true
end

local function assert_queue_index(state, field, key_of, due_required)
  local queue = state.jobs[field]
  local index = state.jobs[field .. "_index"]
  assert(type(queue) == "table" and type(index) == "table", "Diggy 队列/索引错误：" .. field)
  local seen = {}
  for i, job in ipairs(queue) do
    assert(job.run_id == state.run_id and type(job.surface_name) == "string", "Diggy 旧周目任务：" .. field .. ":" .. i)
    assert(type(job.x) == "number" and type(job.y) == "number", "Diggy 任务坐标错误：" .. field .. ":" .. i)
    if due_required then assert(type(job.due) == "number" and job.due >= 0, "Diggy 任务时刻错误：" .. field) end
    local key = key_of(job)
    assert(not seen[key], "Diggy 队列重复键：" .. field .. ":" .. key)
    seen[key] = true
    assert(index[key] == job, "Diggy 队列索引失配：" .. field .. ":" .. key)
  end
  for key, job in pairs(index) do
    assert(seen[key] and job == index[key], "Diggy 孤立队列索引：" .. field .. ":" .. tostring(key))
  end
end

function State.assert_valid(state)
  assert(type(state) == "table" and state.version == Rules.VERSION, "Diggy 状态版本错误")
  assert(type(state.run_id) == "number" and type(state.seed) == "number", "Diggy 周目或种子错误")
  assert(type(state.surfaces) == "table" and type(state.jobs) == "table" and type(state.rooms) == "table",
    "Diggy 状态缺少表面/队列/房间表")
  assert(type(state.noise) == "table" and type(state.noise.by_surface) == "table", "Diggy 噪音状态错误")
  for _, name in ipairs(Rules.PLANET_ORDER) do
    local s = assert(state.surfaces[name], "Diggy 表面状态缺失：" .. name)
    assert(s.name == name and type(s.opened) == "table" and type(s.covers) == "table"
      and type(s.cover_units) == "table" and type(s.stats) == "table" and type(s.stress) == "table",
      "Diggy 表面状态错误：" .. name)
    assert(type(s.next_cover_id) == "number" and s.next_cover_id >= 0, "Diggy 覆盖物 ID 计数器错误：" .. name)
    assert(#s.infinite_sites == 1, "Diggy 无限矿点数量错误：" .. name)
    local site = s.infinite_sites[1]
    assert(type(site.x) == "number" and type(site.y) == "number" and type(site.name) == "string", "Diggy 无限矿点字段错误：" .. name)
    for ck, chunk in pairs(s.opened) do
      assert(type(ck) == "string" and ck:match("^%-?%d+,%-?%d+$") and type(chunk) == "table",
        "Diggy opened 分块键错误：" .. name .. ":" .. tostring(ck))
      for key, flag in pairs(chunk) do
        assert(type(key) == "string" and key:match("^%-?%d+,%-?%d+$") and flag == true,
          "Diggy opened 局部格错误：" .. name)
      end
    end
    for key, covers in pairs(s.covers) do
      assert(key:match("^%-?%d+,%-?%d+$") and type(covers) == "table" and #covers > 0,
        "Diggy 覆盖物格键错误：" .. name)
      for _, cover in ipairs(covers) do
        assert(type(cover.id) == "number" and cover.id > 0 and cover.id <= s.next_cover_id,
          "Diggy 覆盖物稳定 ID 错误")
        assert(type(cover.name) == "string" and type(cover.px) == "number" and type(cover.py) == "number",
          "Diggy 覆盖物记录字段错误")
        if cover.restoring then
          assert(cover.entity == nil, "Diggy 待恢复覆盖物仍持有实体")
        else
          assert(cover.entity and cover.entity.valid and cover.entity.name == cover.name,
            "Diggy 覆盖物实体无效：" .. name .. ":" .. key .. " name=" .. tostring(cover.name))
        end
      end
    end
    for unit_key, tile_key in pairs(s.cover_units) do
      assert(type(unit_key) == "string" and s.covers[tile_key], "Diggy 覆盖物单位索引孤立：" .. name)
      local found = false
      for _, cover in ipairs(s.covers[tile_key]) do
        if tostring(cover.unit) == unit_key then found = true break end
      end
      assert(found, "Diggy 覆盖物单位索引未指向记录：" .. name .. ":" .. unit_key)
    end
    for _, field in ipairs({ "first_opens", "resources_created", "special_created", "infinite_created",
      "infinite_refills", "collapses", "collapses_held", "collapse_tiles", "chests", "serpent_caves",
      "rooms", "guards_spawned", "guards_killed", "room_collapses", "rumble_warnings", "rumble_spawned",
      "noise_waves", "lava_pools_created", "lava_tiles_created", "lava_waves", "lava_restored",
      "lava_restored_resources", "lava_rescues", "pump_rejections", "demolisher_warnings",
      "demolishers_awakened" }) do
      assert(type(s.stats[field]) == "number", "Diggy 统计字段错误：" .. name .. ":" .. field)
    end
    assert(type(s.stress.warnings) == "table", "Diggy 应力告警表错误：" .. name)
  end
  assert(type(state.lava) == "table" and type(state.lava.pools) == "table", "Diggy 熔岩状态错误")
  for id, pool in pairs(state.lava.pools) do
    assert(type(id) == "number" and pool.id == id and type(pool.surface_name) == "string", "Diggy 熔岩池索引错误")
    assert(type(pool.x) == "number" and type(pool.y) == "number" and type(pool.tiles) == "table"
      and type(pool.order) == "table" and type(pool.expanding) == "boolean", "Diggy 熔岩池字段错误")
    for key, tile in pairs(pool.tiles) do
      assert(type(key) == "string" and key:match("^%-?%d+,%-?%d+$") and type(tile.floor) == "string"
        and type(tile.x) == "number" and type(tile.y) == "number", "Diggy 熔岩格记录错误")
      if tile.resource then
        assert(type(tile.resource.name) == "string" and type(tile.resource.amount) == "number",
          "Diggy 熔岩原矿记录错误")
      end
    end
  end
  assert(type(state.demolishers) == "table" and type(state.demolishers.entries) == "table"
    and type(state.demolishers.last_awaken) == "table", "Diggy 撼地虫状态错误")
  for id, entry in pairs(state.demolishers.entries) do
    assert(type(id) == "number" and entry.id == id and type(entry.status) == "string", "Diggy 撼地虫索引错误")
    assert(type(entry.tier) == "string" and type(entry.x) == "number" and type(entry.y) == "number"
      and type(entry.chunks) == "table" and #entry.chunks == 9, "Diggy 撼地虫字段/home 错误")
    if entry.status == "warning" then assert(type(entry.due) == "number", "Diggy 撼地虫预警时刻错误") end
  end
  local function tile_job_key(job) return job.surface_name .. ":" .. State.tile_key(job.x, job.y) end
  local function cell_job_key(job) return job.surface_name .. ":" .. State.tile_key(job.x, job.y) end
  assert_queue_index(state, "digs", tile_job_key, false)
  assert_queue_index(state, "stress_cells", cell_job_key, false)
  assert_queue_index(state, "collapses", cell_job_key, true)
  assert_queue_index(state, "rumbles", cell_job_key, true)
  assert_queue_index(state, "lava", tile_job_key, true)
  for i, job in ipairs(state.jobs.restores) do
    assert(job.run_id == state.run_id and type(job.surface_name) == "string", "Diggy 旧恢复任务:" .. i)
    assert(type(job.x) == "number" and type(job.y) == "number" and type(job.cover_id) == "number",
      "Diggy 恢复任务字段错误:" .. i)
  end
  for i, room in ipairs(state.rooms) do
    assert(type(room.id) == "number" and type(room.surface_name) == "string" and type(room.kind) == "string"
      and type(room.x) == "number" and type(room.y) == "number" and type(room.radius) == "number"
      and type(room.guards) == "table", "Diggy 房间状态错误:" .. i)
  end
  for i, job in ipairs(state.jobs.room_collapses) do
    assert(job.run_id == state.run_id and type(job.room_id) == "number" and type(job.due) == "number",
      "Diggy 房间塌方任务错误:" .. i)
  end
  assert(type(state.victory) == "table" and type(state.victory.last) == "table"
    and type(state.victory.achieved) == "boolean" and type(state.victory.ready) == "boolean"
    and type(state.victory.anomalies) == "number" and type(state.victory.last_tick) == "number"
    and type(state.prune_pending) == "boolean",
    "Diggy 消耗通关/清障状态错误")
  for _, entry in ipairs(Rules.VICTORY.ITEMS) do
    assert(type(state.victory.last[entry.pack]) == "number" and state.victory.last[entry.pack] >= 0,
      "Diggy 科技包快照错误：" .. entry.pack)
  end
  return true
end

return State
