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
    },
    focus = {}, -- 后续主星选择的预留命名空间；当前不实现选择或任何加成。
    rooms = {}, demolishers = {}, noise = {},
    victory = { last = {}, achieved = false },
    saved_settings = { surfaces = {} },
  }
  for _, name in ipairs(Rules.PLANET_ORDER) do
    state.surfaces[name] = new_surface(name)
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
  if allow_rebuild and reset.state == "running" and reset.phase == "rebuild" and reset.preset_id == Rules.ID then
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
  for _, field in ipairs({ "digs", "restores", "stress_cells", "collapses" }) do
    state.jobs[field] = state.jobs[field] or {}
    state.jobs[field .. "_index"] = state.jobs[field .. "_index"] or {}
  end
  state.jobs.respawns, state.jobs.respawns_index = nil, nil
  for _, name in ipairs(Rules.PLANET_ORDER) do
    local ss = state.surfaces[name]
    ss.stress = ss.stress or { warnings = {} }
    ss.stress.warnings = ss.stress.warnings or {}
    ss.stats.infinite_refills = ss.stats.infinite_refills or 0
    ss.stats.collapses = ss.stats.collapses or 0
    ss.stats.collapses_held = ss.stats.collapses_held or 0
    ss.stats.collapse_tiles = ss.stats.collapse_tiles or 0
  end
  return true
end

function State.assert_valid(state)
  assert(type(state) == "table" and state.version == Rules.VERSION, "Diggy 状态版本错误")
  assert(type(state.run_id) == "number" and type(state.seed) == "number", "Diggy 周目或种子错误")
  assert(type(state.surfaces) == "table" and type(state.jobs) == "table", "Diggy 状态缺少表面或队列")
  for _, name in ipairs(Rules.PLANET_ORDER) do
    local s = state.surfaces[name]
    assert(s and s.name == name and type(s.opened) == "table" and type(s.covers) == "table", "Diggy 表面状态错误：" .. name)
    assert(#s.infinite_sites == 1, "Diggy 无限矿点数量错误：" .. name)
    local site = s.infinite_sites[1]
    assert(type(site.x) == "number" and type(site.y) == "number" and type(site.name) == "string", "Diggy 无限矿点字段错误：" .. name)
  end
  for _, field in ipairs({ "digs", "restores", "stress_cells", "collapses" }) do
    local queue = state.jobs[field]
    assert(type(queue) == "table", "Diggy 队列错误：" .. field)
    for i, job in ipairs(queue) do
      assert(job.run_id == state.run_id and type(job.surface_name) == "string", "Diggy 旧周目任务：" .. field .. ":" .. i)
      assert(type(job.x) == "number" and type(job.y) == "number", "Diggy 任务坐标错误：" .. field .. ":" .. i)
      if field == "collapses" then assert(type(job.due) == "number" and job.due >= 0, "Diggy 塌方时刻错误") end
    end
  end
  return true
end

return State
