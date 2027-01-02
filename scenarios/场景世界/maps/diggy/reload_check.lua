-- Diggy M7 存档重载一致性：
--   1) 无头服务器准备阶段（stdin 控制台调用 start_prepare）构造有状态局面并 game.server_save("diggy-m7-reload")；
--   2) --test-save <save> --test-arg diggy_reload_check 重载后立即比对 opened/covers/rooms/jobs/stress/
--      victory/lava/demolisher home 语义快照，并继续 tick 验证 dig/塌方/熔岩任务只结算一次。
-- 外部一键复跑见 proofs/diggy/tools/reload_verify.py。
local Event = require("utils.event")
local Rules = require("maps.diggy.rules")
local State = require("maps.diggy.state")
local Generator = require("maps.diggy.generator")
local Frontier = require("maps.diggy.frontier")
local Stress = require("maps.diggy.stress")
local Caverns = require("maps.diggy.caverns")
local Lava = require("maps.diggy.lava")
local LiquidPools = require("maps.diggy.liquid_pools")
local Demolishers = require("maps.diggy.demolishers")
local Victory = require("maps.diggy.victory")
local function loaded(name)
  return package.loaded[name] or package.loaded["__level__/" .. name .. ".lua"]
end

local Reload = {}
local SAVE_NAME = "diggy-m7-reload"
local EXPECTED_KEY = "diggy_m7_reload_expected"
local PROBE_KEY = "diggy_m7_reload_probe"

local function logf(text)
  log("[diggy-reload] " .. text)
end

local function hash_string(text)
  local h = 5381
  for i = 1, #text do
    h = (h * 33 + text:byte(i)) % 2147483647
  end
  return h
end

local function split_key(key)
  local a, b = tostring(key):match("^(%-?%d+),(%-?%d+)$")
  return tonumber(a), tonumber(b)
end

local function sorted_keys(tbl)
  local keys = {}
  for k in pairs(tbl or {}) do keys[#keys + 1] = tostring(k) end
  table.sort(keys)
  return keys
end

local function canonical(value)
  local kind = type(value)
  if kind == "table" then
    local parts = {}
    for _, key in ipairs(sorted_keys(value)) do
      local child = value[key] ~= nil and value[key] or value[tonumber(key)]
      parts[#parts + 1] = key .. ":" .. canonical(child)
    end
    return "{" .. table.concat(parts, ",") .. "}"
  elseif kind == "string" then
    return string.format("%q", value)
  elseif kind == "number" then
    return string.format("%.17g", value)
  elseif kind == "boolean" then
    return value and "true" or "false"
  end
  return "<" .. kind .. ">"
end

local function deep_equal(a, b, path)
  path = path or "snapshot"
  if type(a) ~= type(b) then
    return false, path .. " 类型不同：" .. type(a) .. " vs " .. type(b)
  end
  if type(a) ~= "table" then
    if a == b then return true end
    return false, path .. " 值不同：" .. tostring(a) .. " vs " .. tostring(b)
  end
  for key, value in pairs(a) do
    local ok, err = deep_equal(value, b[key], path .. "." .. tostring(key))
    if not ok then return false, err end
  end
  for key in pairs(b) do
    if a[key] == nil then return false, path .. "." .. tostring(key) .. " 重载后多出字段" end
  end
  return true
end

local function snapshot_surface(state, name)
  local ss = assert(state.surfaces[name], "快照缺少表面：" .. name)
  local opened = {}
  for chunk_key, chunk in pairs(ss.opened) do
    local cx, cy = split_key(chunk_key)
    for local_key, flag in pairs(chunk) do
      if flag == true then
        local lx, ly = split_key(local_key)
        opened[#opened + 1] = string.format("%d,%d", cx * Rules.CHUNK_SIZE + lx, cy * Rules.CHUNK_SIZE + ly)
      end
    end
  end
  table.sort(opened)

  local covers, cover_count = {}, 0
  for _, key in ipairs(sorted_keys(ss.covers)) do
    local records = {}
    for _, record in ipairs(ss.covers[key] or {}) do
      cover_count = cover_count + 1
      records[#records + 1] = string.format("%d:%s:%s:%s:%s:%s:%s",
        record.id or -1, tostring(record.name), tostring(record.health),
        tostring(record.px), tostring(record.py), tostring(record.unit or -1),
        record.restoring and "1" or "0")
    end
    table.sort(records)
    covers[#covers + 1] = key .. "=" .. table.concat(records, ",")
  end
  table.sort(covers)

  local stats = {}
  for _, key in ipairs(sorted_keys(ss.stats)) do stats[key] = ss.stats[key] end
  local warnings = sorted_keys(ss.stress.warnings)
  local sites = {}
  for i, site in ipairs(ss.infinite_sites or {}) do
    sites[i] = string.format("%s:%s:%s:%s:%s", tostring(site.name), tostring(site.x), tostring(site.y),
      tostring(site.radius), tostring(site.amount or ""))
  end
  return {
    opened_count = #opened,
    opened_hash = hash_string(table.concat(opened, ";")),
    cover_count = cover_count,
    cover_hash = hash_string(table.concat(covers, "|")),
    stats = stats,
    warning_keys = table.concat(warnings, ","),
    infinite_sites = table.concat(sites, "|"),
  }
end

local function snapshot_rooms(state)
  local rows = {}
  for _, room in ipairs(state.rooms or {}) do
    local guards = {}
    for _, guard in ipairs(room.guards or {}) do
      if guard and guard.valid then
        guards[#guards + 1] = string.format("%s:%s:%s:%s", guard.name,
          tostring(guard.position.x), tostring(guard.position.y), tostring(guard.unit_number))
      else
        guards[#guards + 1] = "invalid"
      end
    end
    table.sort(guards)
    rows[#rows + 1] = string.format("%s:%s:%s:%s:%s:%s:%s:%s:%s",
      tostring(room.id), tostring(room.surface_name), tostring(room.x), tostring(room.y),
      tostring(room.radius), tostring(room.kind), tostring(room.stable),
      tostring(room.collapse_scheduled), tostring(room.guards_dead_tick)) .. ":" .. table.concat(guards, "|")
  end
  return table.concat(rows, ";")
end

local function snapshot_jobs(state)
  local out = {}
  for _, field in ipairs({ "digs", "carves", "restores", "stress_cells", "collapses", "room_collapses", "rumbles", "lava" }) do
    local rows = {}
    for _, job in ipairs(state.jobs[field] or {}) do rows[#rows + 1] = canonical(job) end
    table.sort(rows)
    out[field] = { count = #rows, hash = hash_string(table.concat(rows, "|")) }
  end
  return out
end

local function snapshot_victory(state)
  local last = {}
  for _, entry in ipairs(Rules.VICTORY.ITEMS) do
    last[entry.pack] = state.victory.last[entry.pack] or 0
  end
  return {
    last = last,
    achieved = state.victory.achieved == true,
    ready = state.victory.ready == true,
    anomalies = state.victory.anomalies or 0,
    last_tick = state.victory.last_tick or -1,
  }
end

local function snapshot_lava(state)
  local pools = {}
  for id = 1, state.lava.next_id or 0 do
    local pool = state.lava.pools[id]
    if pool then
      local tiles = {}
      for key in pairs(pool.tiles or {}) do tiles[#tiles + 1] = key end
      table.sort(tiles)
      pools[#pools + 1] = table.concat({
        tostring(id), tostring(pool.surface_name), tostring(pool.x), tostring(pool.y),
        tostring(pool.active), tostring(pool.restored), tostring(pool.expanding),
        tostring(#(pool.order or {})), tostring(#tiles), tostring(pool.wave_count or 0),
        tostring(pool.created_tick), tostring(pool.cooldown_due),
        hash_string(table.concat(pool.order or {}, ";")),
        hash_string(table.concat(tiles, ";")),
      }, ":")
    end
  end
  table.sort(pools)
  return {
    next_id = state.lava.next_id or 0,
    pool_count = #pools,
    pools = table.concat(pools, "|"),
  }
end

local function snapshot_demolishers(state)
  local entries = {}
  for id = 1, state.demolishers.next_id or 0 do
    local entry = state.demolishers.entries[id]
    if entry then
      local chunks = {}
      for _, chunk in ipairs(entry.chunks or {}) do
        chunks[#chunks + 1] = string.format("%s,%s", tostring(chunk.x), tostring(chunk.y))
      end
      table.sort(chunks)
      local territory_chunks = {}
      if entry.territory and entry.territory.valid then
        for _, chunk in ipairs(entry.territory.get_chunks()) do
          territory_chunks[#territory_chunks + 1] = string.format("%d,%d", chunk.x, chunk.y)
        end
        table.sort(territory_chunks)
      end
      entries[#entries + 1] = table.concat({
        tostring(id), tostring(entry.status), tostring(entry.surface_name), tostring(entry.x), tostring(entry.y),
        tostring(entry.tier), tostring(entry.unit_name), tostring(entry.due),
        tostring(entry.unit_number), table.concat(chunks, ","), table.concat(territory_chunks, ","),
      }, ":")
    end
  end
  table.sort(entries)
  local awakened = {}
  for _, name in ipairs(Rules.PLANET_ORDER) do
    awakened[#awakened + 1] = tostring(name) .. "=" .. tostring((state.demolishers.last_awaken or {})[name])
  end
  return {
    next_id = state.demolishers.next_id or 0,
    entries = table.concat(entries, "|"),
    last_awaken = table.concat(awakened, ";"),
  }
end

local function snapshot_liquids(state)
  local pools = {}
  for id, pool in pairs(state.liquids and state.liquids.pools or {}) do
    local tiles = {}
    for key, tile in pairs(pool.tiles or {}) do tiles[#tiles + 1] = key .. "=" .. tostring(tile) end
    table.sort(tiles)
    pools[#pools + 1] = table.concat({
      tostring(id), tostring(pool.surface_name), tostring(pool.x), tostring(pool.y),
      tostring(pool.tile), tostring(pool.created_tick), tostring(#tiles),
      hash_string(table.concat(tiles, ";")),
    }, ":")
  end
  table.sort(pools)
  return {
    next_id = (state.liquids and state.liquids.next_id) or 0,
    pool_count = #pools,
    pools = table.concat(pools, "|"),
  }
end

local function snapshot_state(state)
  local surfaces = {}
  for _, name in ipairs(Rules.PLANET_ORDER) do surfaces[name] = snapshot_surface(state, name) end
  return {
    version = state.version,
    run_id = state.run_id,
    seed = state.seed,
    prune_pending = state.prune_pending == true,
    surfaces = surfaces,
    rooms = snapshot_rooms(state),
    jobs = snapshot_jobs(state),
    victory = snapshot_victory(state),
    lava = snapshot_lava(state),
    liquids = snapshot_liquids(state),
    demolishers = snapshot_demolishers(state),
    noise_last_scan = state.noise.last_scan or 0,
  }
end

local function open_rect_zone(state, surface, x0, x1, y0, y1)
  local ss = state.surfaces[surface.name]
  for y = y0, y1 do
    for x = x0, x1 do
      Generator.ensure_generated_at(surface, x, y)
      surface.set_tiles({ { name = Generator.floor_tile(state, surface.name, x, y), position = { x, y } } }, true, false)
      State.mark_opened(ss, x, y)
    end
  end
end

local function open_bare_zone(state, surface, cell_x, cell_y, half)
  local ss = state.surfaces[surface.name]
  for y = cell_y - half, cell_y + half + 1 do
    for x = cell_x - half, cell_x + half + 1 do
      Generator.ensure_generated_at(surface, x, y)
      surface.set_tiles({ { name = Generator.floor_tile(state, surface.name, x, y), position = { x, y } } }, true, false)
      State.mark_opened(ss, x, y)
    end
  end
end

local function build_prepared_state()
  local LB = assert(loaded("leaderboard"), "leaderboard 模块未加载")
  local state = assert(State.active(false))
  local surface = game.surfaces.nauvis
  local ss = state.surfaces.nauvis

  -- opened/covers：先真实首开两格，再留下一格前沿挖掘任务在存档中等待重载后结算。
  for _, point in ipairs({ { 0, 13 }, { 0, -13 } }) do
    if State.cover_count(ss, point[1], point[2]) == 0 then
      assert(Frontier.make_wall(surface, point[1], point[2]))
    end
    local covers = State.cover_count(ss, point[1], point[2])
    for i = 1, covers do
      assert(Frontier.dig_tile(surface, point[1], point[2], "test"))
    end
    Frontier.flush()
    assert(State.is_opened(ss, point[1], point[2]))
  end
  local dig_x, dig_y = 13, 0
  assert(not State.is_opened(ss, dig_x, dig_y), "重载测试待挖格已开放")
  assert(State.cover_count(ss, dig_x, dig_y) == 1, "重载测试待挖格覆盖数不为 1")
  assert(Frontier.dig_tile(surface, dig_x, dig_y, "test") == "queued", "重载测试未能登记待挖任务")
  assert(#state.jobs.digs == 1, "重载测试待挖任务队列数量错误")
  local dig_probe = {
    surface_name = "nauvis", x = dig_x, y = dig_y,
    first_opens_before = ss.stats.first_opens,
  }

  -- rooms：真实开凿 nest（守卫）与 oasis（稳定、水池）房间。
  local nest = Caverns.create_room(state, surface, 40, 40, 5, "nest", true)
  local oasis = Caverns.create_room(state, surface, 40, -40, 5, "oasis", true)
  assert(#nest.guards > 0 and oasis.stable and not nest.stable, "重载测试房间创建异常")

  -- stress：构造热区并登记 150 tick 后到期塌方任务。
  local hx, hy = 120, 120
  open_bare_zone(state, surface, hx, hy, 5)
  local score = Stress.compute_cell(surface, hx, hy)
  assert(score > Rules.STRESS.COLLAPSE_CENTI * Rules.STRESS.MICRO, "重载测试热区应力不足：" .. score)
  Stress.recompute(surface, hx, hy)
  local collapse_job = assert(Stress.get_collapse_job(state, "nauvis", hx, hy), "重载测试未建立塌方任务")
  local collapse_probe = {
    surface_name = "nauvis", x = hx, y = hy, due = collapse_job.due,
    collapses_before = ss.stats.collapses, held_before = ss.stats.collapses_held,
  }

  -- lava：Vulcanus 活跃池 + 180 tick 预警波次任务。
  local vulcanus = game.surfaces.vulcanus
  local vss = state.surfaces.vulcanus
  open_rect_zone(state, vulcanus, 110, 133, 300, 323)
  local pool = assert(Lava.start_pool(state, vulcanus, 121, 311), "重载测试熔岩池启动失败")
  assert(pool.active and pool.expanding and #pool.order >= 9, "重载测试熔岩池初始状态错误")
  -- 静态熔岩取液池 + 干岸 offshore-pump：验证快照与重载后泵豁免仍生效。
  local static_pool = LiquidPools.start_pool(state, vulcanus, 420, 420)
  if not static_pool then
    for r = 1, 80 do
      for dx = -r, r do
        for _, dy in ipairs({ -r, r }) do
          if not static_pool then static_pool = LiquidPools.start_pool(state, vulcanus, 420 + dx, 420 + dy) end
          if not static_pool then static_pool = LiquidPools.start_pool(state, vulcanus, 420 + dy, 420 + dx) end
        end
      end
    end
  end
  assert(static_pool and static_pool.tile == "lava", "重载测试静态熔岩取液池创建失败")
  local pump_spot = LiquidPools.PUMP_SPOTS[1] -- N 岸 (0,-3) 朝 S
  local sp_x, sp_y = static_pool.x + pump_spot.dx, static_pool.y + pump_spot.dy
  local static_pump = assert(vulcanus.create_entity {
    name = "offshore-pump", position = { x = sp_x + 0.5, y = sp_y + 0.5 },
    direction = pump_spot.direction, force = game.forces.player, raise_built = false,
  }, "静态池干岸泵创建失败")
  assert(Lava.is_pump_banned(vulcanus, static_pump, state) == false, "静态池干岸泵被判禁")

  local liquid_probe = {
    pool_id = static_pool.id, surface_name = "vulcanus", tile = "lava",
    pump_position = { x = sp_x + 0.5, y = sp_y + 0.5 },
  }
  local lava_probe = {
    surface_name = "vulcanus", pool_id = pool.id, order_before = #pool.order,
    tiles_before = #pool.tiles, waves_before = vss.stats.lava_waves,
    created_before = vss.stats.lava_tiles_created,
  }

  -- demolisher home：真实唤醒形成固定 3x3 领地。
  open_rect_zone(state, vulcanus, 190, 209, 93, 106)
  vulcanus.request_to_generate_chunks({ 6 * 32 + 16, 3 * 32 + 16 }, 1)
  vulcanus.force_generate_chunk_requests()
  Generator.prepare_early_chunks(vulcanus)
  local warning = assert(Demolishers.begin_warning(state, vulcanus, 200, 100), "重载测试撼地虫预警失败")
  warning.due = game.tick
  Demolishers.process(state, true)
  local entry = assert(state.demolishers.entries[warning.id], "重载测试撼地虫未激活")
  assert(entry.status == "active" and entry.unit and entry.unit.valid and entry.territory and entry.territory.valid,
    "重载测试撼地虫实体/领地缺失")
  assert(#entry.territory.get_chunks() == 9, "重载测试 home 不是 3x3")
  local demolisher_probe = {
    entry_id = entry.id, unit_number = entry.unit.unit_number,
    awakened_before = vss.stats.demolishers_awakened,
  }

  -- victory：七项均 1999（接近通关、尚未 ready/achieved）；把周目开始 tick 置于 10h 门槛前以验证真实记榜。
  storage.run.start_tick = math.min(storage.run.start_tick or game.tick, game.tick - 10 * 60 * 60 * 60 - 10)
  local near = {}
  for _, item in ipairs(Rules.VICTORY.ITEMS) do near[item.pack] = Rules.VICTORY.TARGET - 1 end
  local eval = Victory.apply_snapshot(state, near, game.tick)
  assert(eval and not eval.ready and not state.victory.ready and not state.victory.achieved,
    "重载测试接近通关快照状态错误")
  local victory_probe = {
    values = near,
    records_before = #LB.get_records("diggy", "victory"),
  }

  -- 其他房间/区域准备也会改变 first_opens；在快照前记录待挖任务的精确基线。
  dig_probe.first_opens_before = ss.stats.first_opens
  State.assert_valid(state)
  storage[EXPECTED_KEY] = snapshot_state(state)
  storage[PROBE_KEY] = {
    liquids = liquid_probe,
    dig = dig_probe, collapse = collapse_probe, lava = lava_probe,
    demolisher = demolisher_probe, victory = victory_probe,
    room_ids = { nest.id, oasis.id },
  }
  logf(string.format("prepared tick=%d seed=%d opened_nauvis=%d covers_nauvis=%d rooms=%d digs=%d collapses=%d lava_jobs=%d",
    game.tick, state.seed, storage[EXPECTED_KEY].surfaces.nauvis.opened_count,
    storage[EXPECTED_KEY].surfaces.nauvis.cover_count, #state.rooms, #state.jobs.digs,
    #state.jobs.collapses, #state.jobs.lava))
end

-- 准备阶段：通过无头服务器 stdin 调用；等待 Reset 进入 Diggy 后构造并保存。
local prep_stage = "idle"
local prepare_started = false
local prepare_run_before = 0

local function prepare_tick()
  if prep_stage == "idle" or prep_stage == "done" or prep_stage == "failed" then return end
  local Reset = assert(loaded("reset"), "reset 模块未加载")
  local ok, err = xpcall(function()
    if prep_stage == "reset" then
      if Reset.get_state() == "idle" then
        prepare_run_before = storage.run.id
        assert(Reset.begin("diggy"))
        prep_stage = "wait"
        logf("preparing reset-begin tick=" .. game.tick)
      end
    elseif prep_stage == "wait" then
      local state = storage.run and storage.run.diggy
      if Reset.get_state() == "idle" and storage.run.preset_id == "diggy"
        and storage.run.id > prepare_run_before and state and not state.prune_pending then
        -- 避开 Victory 60 tick 采样点，保证重载后的首 tick 可稳定验证接近通关快照。
        local phase = game.tick % Rules.VICTORY.SAMPLE_INTERVAL
        if phase >= 2 and phase <= 15 then
          assert(State.active(false))
          build_prepared_state()
          game.server_save(SAVE_NAME)
          logf("saved save=" .. SAVE_NAME .. " tick=" .. game.tick)
          prep_stage = "done"
        end
      end
    end
  end, debug.traceback)
  if not ok then
    logf("prepare failed " .. tostring(err))
    prep_stage = "failed"
  end
end

function Reload.start_prepare()
  if prepare_started then return end
  prepare_started = true
  prep_stage = "reset"
  logf("prepare-requested")
end

local onload_result = nil
local reload_checked = false
local verify_ready_ticks = 0

local function verify_entities(state)
  local cover_count, guard_count, pool_count, home_count = 0, 0, 0, 0
  for _, name in ipairs(Rules.PLANET_ORDER) do
    local ss = state.surfaces[name]
    local surface = assert(game.surfaces[name], "重载后缺少表面：" .. name)
    for key, covers in pairs(ss.covers) do
      for _, record in ipairs(covers) do
        if not record.restoring then
          assert(record.entity and record.entity.valid, "重载后覆盖物实体无效：" .. name .. ":" .. key)
          assert(record.entity.name == record.name, "重载后覆盖物名称变化：" .. tostring(record.name))
          assert((record.unit == nil) or record.unit == record.entity.unit_number, "重载后覆盖物 unit 变化")
          local tx, ty = math.floor(record.entity.position.x), math.floor(record.entity.position.y)
          assert(State.tile_key(tx, ty) == key, "重载后覆盖物坐标漂移：" .. key)
          assert(math.abs((record.entity.health or 0) - (record.health or 0)) < 1e-6, "重载后覆盖物血量变化")
          cover_count = cover_count + 1
        end
      end
    end
    assert(ss.next_cover_id >= 0, "重载后覆盖物 ID 计数器缺失")
  end
  for _, room in ipairs(state.rooms or {}) do
    for _, guard in ipairs(room.guards or {}) do
      assert(guard and guard.valid, "重载后房间守卫无效")
      local tx, ty = math.floor(guard.position.x) - room.x, math.floor(guard.position.y) - room.y
      assert(tx * tx + ty * ty <= room.radius * room.radius, "重载后守卫越出房间圆")
      guard_count = guard_count + 1
    end
  end
  for id = 1, state.lava.next_id or 0 do
    local pool = state.lava.pools[id]
    if pool and pool.active then
      pool_count = pool_count + 1
      local surface = game.surfaces[pool.surface_name]
      for _, key in ipairs(pool.order or {}) do
        local x, y = split_key(key)
        local tile = surface.get_tile(x, y)
        assert(tile.valid and (tile.name == "lava" or tile.name == "lava-hot"), "重载后熔岩池 tiles 丢失：" .. key)
      end
    end
  end
  for _, entry in pairs(state.demolishers.entries or {}) do
    if entry.status == "active" then
      assert(entry.unit and entry.unit.valid, "重载后撼地虫实体无效")
      assert(entry.unit.unit_number == entry.unit_number, "重载后撼地虫 unit_number 变化")
      assert(entry.territory and entry.territory.valid, "重载后撼地虫领地无效")
      local chunks = entry.territory.get_chunks()
      assert(#chunks == 9, "重载后 home 领地不是 3x3")
      for _, chunk in ipairs(chunks) do
        assert(Demolishers.in_home(entry, chunk.x * Rules.CHUNK_SIZE, chunk.y * Rules.CHUNK_SIZE),
          "重载后 home chunk 越出 3x3")
      end
      home_count = home_count + 1
    end
  end
  local static_pools = 0
  for _, pool in pairs(state.liquids and state.liquids.pools or {}) do
    local surface = game.surfaces[pool.surface_name]
    assert(surface and surface.valid, "重载后静态池表面缺失")
    for key, tile_name in pairs(pool.tiles or {}) do
      local x, y = split_key(key)
      local tile = surface.get_tile(x, y)
      assert(tile.valid and tile.name == tile_name, "重载后静态液体池地皮丢失：" .. tostring(key))
    end
    static_pools = static_pools + 1
  end
  return cover_count, guard_count, pool_count, home_count, static_pools
end

local function verify_before_main_tick()
  if script.test_arg ~= "diggy_reload_check" or reload_checked then return end
  reload_checked = true
  local ok, result = xpcall(function()
    local state = assert(State.current(), "重载后 Diggy 状态缺失")
    State.rebind(state)
    State.assert_valid(state)
    local expected = storage[EXPECTED_KEY]
    assert(expected, "重载后缺少存档前语义快照")
    local current = snapshot_state(state)
    local equal, err = deep_equal(expected, current)
    assert(equal, "重载后语义快照不一致：" .. tostring(err))
    local market_entry = storage.markets and storage.markets.nauvis
    local market = market_entry and market_entry.entity
    assert(market and market.valid, "重载后出生市场缺失")
    local wall_rows = 0
    for _, row in ipairs(market.get_market_items() or {}) do
      if row.offer and row.offer.item == Rules.SPAWN_MARKET_WALL.item then
        wall_rows = wall_rows + 1
        assert(row.offer.type == "give-item" and row.offer.count == Rules.SPAWN_MARKET_WALL.count,
          "重载后出生市场石墙数量错误")
        local paid = 0
        for _, price in ipairs(row.price or {}) do paid = paid + price.count end
        assert(paid == Rules.SPAWN_MARKET_WALL.price, "重载后出生市场石墙价格错误")
      end
    end
    assert(wall_rows == 1, "重载后出生市场石墙项缺失或重复：" .. wall_rows)
    local covers, guards, pools, homes, static_pools = verify_entities(state)
    logf(string.format("load-snapshot ok opened_nauvis=%d covers=%d rooms=%d guards=%d lava_pools=%d homes=%d static_pools=%d",
      current.surfaces.nauvis.opened_count, covers, #state.rooms, guards, pools, homes, static_pools))
    return true
  end, debug.traceback)
  onload_result = { ok = ok, err = result }
  if not ok then logf("load-snapshot failed " .. tostring(result)) end
end

local function verify_tick_handler()
  local Milestones = assert(loaded("milestones"), "milestones 模块未加载")
  local LB = assert(loaded("leaderboard"), "leaderboard 模块未加载")
  local ok, err = xpcall(function()
    if onload_result == nil then return end
    if not onload_result.ok then
      error("重载瞬间快照校验失败：" .. tostring(onload_result.err), 0)
    end
    local state = assert(State.active(false))
    local probe = assert(storage[PROBE_KEY], "重载测试探头缺失")

    if verify_ready_ticks == 0 then
      -- victory：接近通关快照已持久化；跨阈值只记榜一次。
      for _, item in ipairs(Rules.VICTORY.ITEMS) do
        assert(state.victory.last[item.pack] == Rules.VICTORY.TARGET - 1,
          "重载后科技包快照丢失：" .. item.pack)
      end
      assert(not state.victory.ready and not state.victory.achieved, "重载后接近通关状态错误")
      local full = {}
      for _, item in ipairs(Rules.VICTORY.ITEMS) do full[item.pack] = Rules.VICTORY.TARGET end
      local eval = Victory.apply_snapshot(state, full, game.tick)
      assert(eval and eval.ready and state.victory.ready and state.victory.achieved,
        "重载后首次达标未通关")
      local records_once = #LB.get_records("diggy", "victory")
      assert(records_once == probe.victory.records_before + 1, "重载后达标未恰新增 1 条榜单")
      Victory.apply_snapshot(state, full, game.tick + 1)
      assert(#LB.get_records("diggy", "victory") == records_once and Milestones and storage.milestones.victory == true,
        "重载后重复检测重复记榜或里程碑丢失")
      logf("victory reload ready/achieved + once-record ok")

      -- digs：存档中的待挖任务由主循环结算一次，重挖不重复计首开。
      local ss = state.surfaces[probe.dig.surface_name]
      local surface = game.surfaces[probe.dig.surface_name]
      assert(State.is_opened(ss, probe.dig.x, probe.dig.y), "重载后待挖任务未到期结算")
      assert(ss.stats.first_opens == probe.dig.first_opens_before + 1, "重载后待挖首开计数不是 +1")
      assert(Frontier.dig_tile(surface, probe.dig.x, probe.dig.y, "test") == "cleared", "重载后已开格重挖返回错误")
      Frontier.flush()
      assert(ss.stats.first_opens == probe.dig.first_opens_before + 1, "重载后重挖重复计首开")
      logf("dig reload queued-once ok")
      -- 静态熔岩取液池：重载后干岸泵仍豁免，forbid_pumps 不移除；相邻非静态熔岩仍禁。
      local lprobe = assert(probe.liquids, "缺少静态池探头")
      local vsurf = game.surfaces[lprobe.surface_name]
      local pump
      for _, e in ipairs(vsurf.find_entities_filtered {
        name = "offshore-pump", area = { { lprobe.pump_position.x - 1, lprobe.pump_position.y - 1 }, { lprobe.pump_position.x + 1, lprobe.pump_position.y + 1 } },
      }) do pump = e end
      assert(pump and pump.valid, "重载后静态池干岸泵丢失（可能被误删）")
      assert(Lava.is_pump_banned(vsurf, pump, state) == false, "重载后静态池干岸泵仍被判禁")
      assert(Lava.reject_pump(state, vsurf, pump) == false, "重载后 reject_pump 误拒静态池泵")
      Lava.forbid_pumps(state, vsurf)
      assert(pump.valid, "重载后 forbid_pumps 误删静态池泵")
      assert(Lava.adjacent_to_lava(vsurf, pump.position, state) == false, "静态池泵周围仍被判为邻接动态熔岩")
      local dynamic_pool = state.lava.pools[probe.lava.pool_id]
      assert(dynamic_pool and dynamic_pool.x, "重载后动态熔岩池记录丢失")
      assert(Lava.adjacent_to_lava(vsurf, { x = dynamic_pool.x + 0.5, y = dynamic_pool.y + 1.5 }, state) == true,
        "重载后动态熔岩邻接格不再被判禁")
      State.normalize(state)
      State.assert_valid(state)
      logf("liquids reload ok：静态池格与泵豁免/forbid_pumps 保留、动态熔岩邻接仍禁")
      verify_ready_ticks = 1
      return
    end

    local cprobe = probe.collapse
    local cstate = state.surfaces[cprobe.surface_name]
    local lava_probe = probe.lava
    local vstate = state.surfaces[lava_probe.surface_name]
    local pool = state.lava.pools[lava_probe.pool_id]
    local collapse_done = Stress.get_collapse_job(state, cprobe.surface_name, cprobe.x, cprobe.y) == nil
      and cstate.stats.collapses >= cprobe.collapses_before + 1
    local lava_done = pool ~= nil and vstate.stats.lava_waves >= lava_probe.waves_before + 1
      and (#pool.order > lava_probe.order_before or vstate.stats.lava_tiles_created > lava_probe.created_before)
    local demolisher = state.demolishers.entries[probe.demolisher.entry_id]
    assert(demolisher and demolisher.status == "active" and demolisher.unit_number == probe.demolisher.unit_number,
      "重载后撼地虫条目丢失或重复唤醒")
    assert(state.demolishers.next_id == probe.demolisher.entry_id, "重载后撼地虫被重复创建")
    assert(vstate.stats.demolishers_awakened == probe.demolisher.awakened_before, "重载后重复计唤醒")
    if collapse_done and lava_done then
      logf(string.format("tasks reload ok collapse_tiles=%d lava_waves=%d pool_tiles=%d home_chunks=9",
        cstate.stats.collapses, vstate.stats.lava_waves, #pool.order))
      logf("全部通过")
      script.finish_test(true)
      verify_ready_ticks = 2
      return
    end
    verify_ready_ticks = verify_ready_ticks + 1
    if verify_ready_ticks > 1800 then error("重载后任务等待超时", 0) end
  end, debug.traceback)
  if not ok then
    logf("失败 " .. tostring(err))
    script.finish_test(false)
  end
end

function Reload.before_main_tick()
  verify_before_main_tick()
end

function Reload.register_events()
  Event.on_nth_tick(1, function()
    if prep_stage ~= "idle" then prepare_tick() end
    if script.test_arg == "diggy_reload_check" and onload_result ~= nil then
      verify_tick_handler()
    end
  end)
end

return Reload
