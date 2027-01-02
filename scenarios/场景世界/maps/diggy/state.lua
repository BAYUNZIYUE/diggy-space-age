-- Diggy：storage.run.diggy 的初始化、周目守卫与可序列化校验。
local Rules = require("maps.diggy.rules")

local State = {}

-- 运行时只读/派生缓存：不写入 storage，读档/重建时自动重建。
-- opened 按 chunk 缓存 32×32 布尔数组；covers 按 (x,y) 缓存覆盖数量。
local opened_cache = {}
local cover_cache = {}
-- 静态液体池统计字段：旧存档可能缺失，由 State.normalize 在允许写 storage 的时机补 0。
local LIQUID_STATS = { "liquid_pools_created", "liquid_tiles_created" }

local function reset_runtime_caches()
  opened_cache = {}
  cover_cache = {}
end

local function opened_chunk_cache(surface_state)
  local cache = opened_cache[surface_state]
  if not cache then
    cache = {}
    opened_cache[surface_state] = cache
  end
  return cache
end

local function cover_rows_cache(surface_state)
  local cache = cover_cache[surface_state]
  if not cache then
    cache = {}
    cover_cache[surface_state] = cache
  end
  return cache
end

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
      liquid_pools_created = 0,
      liquid_tiles_created = 0,
    },
  }
end

--- 补齐旧存档缺失的可选字段（静态液体池 state.liquids 与两项统计）。只能在 tick/事件等允许写 storage
--- 的时机调用（主循环每 tick 在 state.liquids==nil 时调用一次）：Factorio 2.1.28 在 on_load 修改 storage
--- 会报「Detected modifications to the 'storage' table」不可恢复错误，因此 State.rebind 不补这些字段。
--- 幂等；新周目由 State.new 直接创建，调用后零写入。
function State.normalize(state)
  if not state then return false end
  local changed = false
  if state.liquids == nil then state.liquids = { pools = {}, next_id = 0 }; changed = true end
  if state.liquids.pools == nil then state.liquids.pools = {}; changed = true end
  if state.liquids.next_id == nil then state.liquids.next_id = 0; changed = true end
  for _, name in ipairs(Rules.PLANET_ORDER) do
    local ss = state.surfaces and state.surfaces[name]
    local stats = ss and ss.stats
    if stats then
      for _, field in ipairs(LIQUID_STATS) do
        if stats[field] == nil then stats[field] = 0; changed = true end
      end
    end
  end
  return changed
end

function State.new(run, seed)
  local state = {
    version = Rules.VERSION,
    run_id = run.id,
    seed = seed,
    surfaces = {},
    jobs = {
      digs = {}, digs_index = {}, restores = {},
      carves = {}, carves_index = {},
      stress_cells = {}, stress_cells_index = {}, collapses = {}, collapses_index = {},
      room_collapses = {}, room_collapses_index = {},
      rumbles = {}, rumbles_index = {},
      lava = {}, lava_index = {},
    },
    focus = {}, -- 后续主星选择的预留命名空间；当前不实现选择或任何加成。
    rooms = {},
    lava = { pools = {}, next_id = 0, last_pump_scan = 0 },
    -- 静态液体池（Nauvis 湖泊/Gleba 湿地/Fulgora 油海/Aquilo 氨海/Vulcanus 熔岩取液池）；旧存档缺省由 State.normalize 补。
    liquids = { pools = {}, next_id = 0 },
    demolishers = { entries = {}, next_id = 0, last_awaken = {}, last_guidance = -1 },
    noise = { last_scan = 0, by_surface = {} },
    victory = { last = {}, achieved = false, ready = false, anomalies = 0, last_tick = -1 },
    support_range = { players = {} },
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
  reset_runtime_caches()
  return state
end

function State.clear_runtime()
  reset_runtime_caches()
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
  local cache = opened_chunk_cache(surface_state)
  local row = cache[cx]
  local chunk = row and row[cy]
  if chunk == nil then
    if not row then
      row = {}
      cache[cx] = row
    end
    local persistent = surface_state.opened[State.chunk_key(cx, cy)]
    if persistent then
      chunk = {}
      for key, flag in pairs(persistent) do
        if flag == true then
          local lx, ly = key:match("^(%-?%d+),(%-?%d+)$")
          if lx then
            chunk[(tonumber(ly) or 0) * Rules.CHUNK_SIZE + (tonumber(lx) or 0) + 1] = true
          end
        end
      end
    else
      chunk = false
    end
    row[cy] = chunk
  end
  if chunk == false then return false end
  local lx, ly = x - cx * Rules.CHUNK_SIZE, y - cy * Rules.CHUNK_SIZE
  return chunk[ly * Rules.CHUNK_SIZE + lx + 1] == true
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
  local cache = opened_cache[surface_state]
  local row = cache and cache[cx]
  local cached = row and row[cy]
  if cached == false then
    cached = {}
    row[cy] = cached
  end
  if cached then
    cached[ly * Rules.CHUNK_SIZE + lx + 1] = true
  end
end

function State.set_cover_count(surface_state, x, y, count)
  if not surface_state then return end
  local rows = cover_rows_cache(surface_state)
  local row = rows[x]
  if not row then
    row = {}
    rows[x] = row
  end
  row[y] = count or 0
end

function State.cover_count(surface_state, x, y)
  if not surface_state then return 0 end
  local rows = cover_rows_cache(surface_state)
  local row = rows[x]
  local cached = row and row[y]
  if cached ~= nil then return cached end
  local covers = surface_state.covers[State.tile_key(x, y)]
  local count = covers and #covers or 0
  if not row then
    row = {}
    rows[x] = row
  end
  row[y] = count
  return count
end

function State.rebind(state)
  if not state then return false end
  -- 只在字段确实缺失时补齐；on_load 严格检查 storage 不被改写，已规范化状态必须零写入。
  -- 注意：引擎在 on_load 期间检测到 storage 变化会直接报不可恢复错误（2.1.28 实测），
  -- 因此旧存档可能缺失的新字段（state.liquids、liquid_* 统计）不在这里补，由 State.normalize 在首个 tick 补。
  if state.jobs == nil then state.jobs = {} end
  for _, field in ipairs({ "digs", "stress_cells", "collapses", "room_collapses", "rumbles", "lava" }) do
    if state.jobs[field] == nil then state.jobs[field] = {} end
    if state.jobs[field .. "_index"] == nil then state.jobs[field .. "_index"] = {} end
  end
  if state.jobs.restores == nil then state.jobs.restores = {} end
  if state.jobs.respawns ~= nil then state.jobs.respawns = nil end
  if state.jobs.respawns_index ~= nil then state.jobs.respawns_index = nil end
  if state.rooms == nil then state.rooms = {} end
  if state.lava == nil then state.lava = {} end
  if state.lava.pools == nil then state.lava.pools = {} end
  if state.lava.next_id == nil then state.lava.next_id = 0 end
  if state.lava.last_pump_scan == nil then state.lava.last_pump_scan = 0 end
  if state.demolishers == nil then state.demolishers = {} end
  if state.demolishers.entries == nil then state.demolishers.entries = {} end
  if state.demolishers.next_id == nil then state.demolishers.next_id = 0 end
  if state.demolishers.last_awaken == nil then state.demolishers.last_awaken = {} end
  if state.demolishers.last_guidance == nil then state.demolishers.last_guidance = -1 end
  if state.victory == nil then state.victory = { last = {}, achieved = false } end
  if state.victory.last == nil then state.victory.last = {} end
  if type(state.victory.achieved) ~= "boolean" then state.victory.achieved = false end
  if type(state.victory.ready) ~= "boolean" then state.victory.ready = false end
  if state.victory.anomalies == nil then state.victory.anomalies = 0 end
  if state.victory.last_tick == nil then state.victory.last_tick = -1 end
  for _, entry in ipairs(Rules.VICTORY.ITEMS) do
    if state.victory.last[entry.pack] == nil then state.victory.last[entry.pack] = 0 end
  end
  if type(state.prune_pending) ~= "boolean" then state.prune_pending = false end
  if state.support_range == nil then state.support_range = { players = {} } end
  if state.support_range.players == nil then state.support_range.players = {} end
  for _, room in ipairs(state.rooms) do
    if room.stable == nil then room.stable = room.kind == "oasis" end
  end
  if state.noise == nil then state.noise = {} end
  if state.noise.by_surface == nil then state.noise.by_surface = {} end
  if state.noise.last_scan == nil then state.noise.last_scan = 0 end
  for _, name in ipairs(Rules.PLANET_ORDER) do
    local ss = state.surfaces[name]
    if ss.stress == nil then ss.stress = { warnings = {} } end
    if ss.stress.warnings == nil then ss.stress.warnings = {} end
    if ss.next_cover_id == nil then ss.next_cover_id = 0 end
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
      if ss.stats[key] == nil then ss.stats[key] = 0 end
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
    -- 静态液体池统计：旧存档在首个 tick 规范化前允许缺失，存在时必须是数字。
    for _, field in ipairs(LIQUID_STATS) do
      assert(s.stats[field] == nil or type(s.stats[field]) == "number", "Diggy 液体池统计字段错误：" .. name .. ":" .. field)
    end
    assert(type(s.stress.warnings) == "table", "Diggy 应力告警表错误：" .. name)
  end
  -- 静态液体池：旧存档允许为 nil（State.normalize 在首个 tick 补齐）；存在时逐池校验。
  if state.liquids ~= nil then
    assert(type(state.liquids) == "table" and type(state.liquids.pools) == "table"
      and type(state.liquids.next_id) == "number" and state.liquids.next_id >= 0, "Diggy 液体池状态错误")
    for id, pool in pairs(state.liquids.pools) do
      assert(type(id) == "number" and pool.id == id and id <= state.liquids.next_id, "Diggy 液体池索引错误")
      assert(type(pool.surface_name) == "string" and Rules.LIQUID_POOLS[pool.surface_name] ~= nil
        and pool.tile == Rules.LIQUID_POOLS[pool.surface_name].tile, "Diggy 液体池星球/地皮错误：" .. tostring(id))
      assert(type(pool.x) == "number" and type(pool.y) == "number" and type(pool.created_tick) == "number",
        "Diggy 液体池字段错误：" .. tostring(id))
      assert(type(pool.tiles) == "table" and next(pool.tiles) ~= nil, "Diggy 液体池格表为空：" .. tostring(id))
      for key, tile in pairs(pool.tiles) do
        assert(type(key) == "string" and key:match("^%-?%d+,%-?%d+$") and tile == pool.tile
          and Rules.LIQUID_TILES[tile] == true, "Diggy 液体池格记录错误：" .. tostring(id) .. ":" .. tostring(key))
      end
    end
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
  if state.jobs.carves ~= nil or state.jobs.carves_index ~= nil then
    assert_queue_index(state, "carves", cell_job_key, false)
    for i, task in ipairs(state.jobs.carves or {}) do
      assert(task.run_id == state.run_id and type(task.surface_name) == "string"
        and type(task.x) == "number" and type(task.y) == "number",
        "Diggy 开凿任务字段错误：" .. i)
      assert(task.phase == "serpent" or task.phase == "room" or task.phase == "finish",
        "Diggy 开凿任务阶段错误：" .. tostring(task.phase))
      assert(type(task.coords) == "table" and type(task.index) == "number"
        and type(task.carved_total) == "number", "Diggy 开凿任务进度错误：" .. i)
    end
  end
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
