-- Diggy：§2.8 Vulcanus 有限熔岩池、预警、有界扩散、冷却逆序恢复与熔岩泵禁令。
-- 动态熔岩池（本模块 state.lava.pools）会扩散并冷却恢复，不是资源：与其相邻的 offshore-pump 一律拒绝/退款。
-- 静态熔岩取液池（LiquidPools，state.liquids.pools）永久可抽：仅当泵相邻的 lava/lava-hot 格全部属于静态池时豁免。
local Event = require("utils.event")
local Safety = require("nuclear_safety")
local Rules = require("maps.diggy.rules")
local Hash = require("maps.diggy.hash")
local State = require("maps.diggy.state")
local Stress = require("maps.diggy.stress")
local LiquidPools = require("maps.diggy.liquid_pools")

local Lava = {}
local C = Rules.LAVA
-- 统一液体地皮集合：动态熔岩不流入任何液体格（含四星静态池与静态熔岩池），救援不落液体格。
local LIQUID_TILES = Rules.LIQUID_TILES

local function depth(x, y) return math.sqrt(x * x + y * y) end
local function key_of(x, y) return State.tile_key(x, y) end
local function job_key(surface_name, x, y) return surface_name .. ":" .. key_of(x, y) end

local function active_pool_near(state, x, y, radius)
  for _, pool in pairs(state.lava.pools) do
    if pool.active and pool.surface_name == "vulcanus" then
      local dx, dy = pool.x - x, pool.y - y
      if dx * dx + dy * dy <= radius * radius then return pool end
    end
  end
  return nil
end
Lava.active_pool_near = active_pool_near

function Lava.pool_plan(state, surface_name, x, y)
  if surface_name ~= "vulcanus" or depth(x, y) < C.POOL_MIN_DEPTH then return nil end
  if Hash.unit(state.seed, surface_name, x, y, "lava-pool-chance") >= C.POOL_CHANCE then return nil end
  if active_pool_near(state, x, y, 12) then return nil end
  -- 动态池不在静态熔岩取液池 12 格内生成（双向互斥的另一侧在 LiquidPools.plan）。
  if LiquidPools.pool_near(state, surface_name, x, y, Rules.LIQUID_POOL.LAVA_CLEARANCE) then return nil end
  return { x = x, y = y }
end

local function entity_blocks(entity)
  local spec = Stress.support_for(entity)
  if not spec then return false end
  -- 核反应堆/普通建筑允许被熔岩覆盖并先执行核安全降温；工程支撑阻挡。
  return entity.name ~= "nuclear-reactor"
end

local function flowable(state, surface, x, y)
  local ss = state.surfaces[surface.name]
  if not State.is_opened(ss, x, y) or State.cover_count(ss, x, y) > 0 then return false end
  local tile = surface.get_tile(x, y)
  if not tile.valid or tile.name == "out-of-map" or LIQUID_TILES[tile.name] then return false end
  local entities = surface.find_entities_filtered {
    area = { { x + 0.02, y + 0.02 }, { x + 0.98, y + 0.98 } },
  }
  for _, entity in ipairs(entities) do
    if entity.valid and math.floor(entity.position.x) == x and math.floor(entity.position.y) == y
      and entity_blocks(entity) then return false end
  end
  return true
end
Lava.flowable = flowable

local function find_safe_dry_tile(state, surface, cx, cy, target_keys)
  local ss = state.surfaces[surface.name]
  for radius = 1, 64 do
    for dy = -radius, radius do
      for dx = -radius, radius do
        if math.max(math.abs(dx), math.abs(dy)) == radius then
          local x, y = math.floor(cx) + dx, math.floor(cy) + dy
          if not target_keys[key_of(x, y)] and State.is_opened(ss, x, y) and State.cover_count(ss, x, y) == 0 then
            local tile = surface.get_tile(x, y)
            if tile.valid and tile.name ~= "out-of-map" and not LIQUID_TILES[tile.name]
              and surface.can_place_entity { name = "character", position = { x + 0.5, y + 0.5 }, force = game.forces.player } then
              return x, y
            end
          end
        end
      end
    end
  end
end
Lava.find_safe_dry_tile = find_safe_dry_tile

--- 遍历所有玩家角色（含离线未连接但角色仍有效者），而不是仅 connected_players。
--- players 参数仅供测试注入离线/多角色列表，生产默认使用 game.players。
local function rescue_players(state, surface, target_keys, players)
  local ss = state.surfaces[surface.name]
  local moved = 0
  for _, player in pairs(players or game.players) do
    local character = player.character
    if character and character.valid and character.surface == surface then
      local tx, ty = math.floor(character.position.x), math.floor(character.position.y)
      if target_keys[key_of(tx, ty)] then
        local x, y = find_safe_dry_tile(state, surface, tx, ty, target_keys)
        if x and character.teleport({ x = x + 0.5, y = y + 0.5 }, surface) then
          ss.stats.lava_rescues = ss.stats.lava_rescues + 1
          moved = moved + 1
        end
      end
    end
  end
  return moved
end
Lava.rescue_players = rescue_players

local function resource_in_tile(surface, x, y)
  for _, entity in ipairs(surface.find_entities_filtered {
    type = "resource", area = { { x + 0.02, y + 0.02 }, { x + 0.98, y + 0.98 } },
  }) do
    if math.floor(entity.position.x) == x and math.floor(entity.position.y) == y then return entity end
  end
end

local function convert_tile(state, surface, pool, x, y, tile_name)
  local key = key_of(x, y)
  if pool.tiles[key] then return false end
  local tile = surface.get_tile(x, y)
  if not tile.valid then return false end
  local original = { x = x, y = y, floor = tile.name }
  local res = resource_in_tile(surface, x, y)
  if res then original.resource = { name = res.name, amount = res.amount } end
  rescue_players(state, surface, { [key] = true })
  local entities = surface.find_entities_filtered {
    area = { { x + 0.02, y + 0.02 }, { x + 0.98, y + 0.98 } },
  }
  for _, entity in ipairs(entities) do
    if entity.valid and math.floor(entity.position.x) == x and math.floor(entity.position.y) == y
      and entity.type == "character" then
      -- 救援失败或非 player 角色仍在格内时跳过本格转换，绝不销毁角色。
      return false
    end
  end
  for _, entity in ipairs(entities) do
    if entity.valid and math.floor(entity.position.x) == x and math.floor(entity.position.y) == y
      and entity.type ~= "character" then
      if entity.type == "reactor" then
        if entity.temperature > 900 then pool.cooled_reactors = (pool.cooled_reactors or 0) + 1 end
        Safety.cool(entity)
      end
      -- entity.destroy() 默认不 raise；先显式撤销支撑索引并按支撑半径入队，
      -- 避免熔岩吞没核反应堆等支撑物后索引永久残留。
      Stress.index_remove_entity(surface, entity)
      Stress.invalidate_entity(entity)
      entity.destroy()
    end
  end
  local tiles = { { name = tile_name, position = { x = x, y = y } } }
  -- 目标格中心实体已显式清除；不要求引擎按碰撞箱清邻近格阻挡物。
  surface.set_tiles(tiles, true, false)
  pool.tiles[key] = original
  pool.order[#pool.order + 1] = key
  state.surfaces[surface.name].stats.lava_tiles_created = state.surfaces[surface.name].stats.lava_tiles_created + 1
  Stress.invalidate(surface, x, y, Rules.STRESS.BASE_RADIUS)
  return true
end
Lava.convert_tile = convert_tile

local function clear_warnings(pool)
  for _, id in ipairs(pool.warning_renders or {}) do
    if id and id.valid then id.destroy() end
  end
  pool.warning_renders = {}
end

local function draw_warnings(pool, surface, candidates)
  clear_warnings(pool)
  for i = 1, math.min(#candidates, 24) do
    local t = candidates[i]
    pool.warning_renders[#pool.warning_renders + 1] = rendering.draw_text {
      text = "熔岩预警", surface = surface, target = { x = t.x + 0.5, y = t.y + 0.5 },
      color = { r = 1, g = 0.35, b = 0.05 }, scale = 1.3, alignment = "center",
      vertical_alignment = "middle", time_to_live = C.WARN_TICKS,
    }
  end
end

local function remove_lava_job(state, job)
  local key = job_key(job.surface_name, job.x, job.y)
  if state.jobs.lava_index[key] == job then state.jobs.lava_index[key] = nil end
  for i, queued in ipairs(state.jobs.lava) do
    if queued == job then table.remove(state.jobs.lava, i) break end
  end
end

local function remove_wave_job(state, pool)
  local key = job_key(pool.surface_name, pool.x, pool.y)
  local job = state.jobs.lava_index[key]
  if job then remove_lava_job(state, job) end
end

local function schedule_wave(state, pool, due, phase)
  remove_wave_job(state, pool)
  local job = {
    run_id = state.run_id, surface_name = pool.surface_name, x = pool.x, y = pool.y,
    pool_id = pool.id, due = due, phase = phase,
  }
  state.jobs.lava[#state.jobs.lava + 1] = job
  state.jobs.lava_index[job_key(pool.surface_name, pool.x, pool.y)] = job
  return job
end

local function adjacent_candidates(state, surface, pool)
  local seen, list = {}, {}
  local function consider(x, y)
    local key = key_of(x, y)
    if seen[key] or pool.tiles[key] then return end
    if flowable(state, surface, x, y) then
      seen[key] = true
      local dx, dy = x - pool.x, y - pool.y
      list[#list + 1] = { x = x, y = y, d = dx * dx + dy * dy }
    end
  end
  for _, key in ipairs(pool.order) do
    local t = pool.tiles[key]
    if t then
      consider(t.x + 1, t.y)
      consider(t.x - 1, t.y)
      consider(t.x, t.y + 1)
      consider(t.x, t.y - 1)
    end
  end
  table.sort(list, function(a, b)
    if a.d ~= b.d then return a.d < b.d end
    if a.y ~= b.y then return a.y < b.y end
    return a.x < b.x
  end)
  return list
end

function Lava.candidates(state, surface, pool)
  return adjacent_candidates(state, surface, pool)
end

function Lava.stop_pool(state, surface, pool)
  if not pool or not pool.active or not pool.expanding then return end
  remove_wave_job(state, pool)
  clear_warnings(pool)
  pool.expanding = false
  pool.cooldown_due = game.tick + C.COOLDOWN_TICKS
end

local function expand_pool(state, surface, pool)
  local candidates = adjacent_candidates(state, surface, pool)
  if #candidates == 0 then
    Lava.stop_pool(state, surface, pool)
    return 0
  end
  local wave_index = (pool.wave_count or 0) + 1
  local wanted = C.WAVE_MIN + math.floor(
    Hash.unit(state.seed, pool.surface_name, pool.x, pool.y, "lava-wave-count-" .. wave_index)
    * (C.WAVE_MAX - C.WAVE_MIN + 1))
  local count = math.min(wanted, #candidates)
  local target_keys = {}
  for i = 1, count do target_keys[key_of(candidates[i].x, candidates[i].y)] = true end
  rescue_players(state, surface, target_keys)
  for i = 1, count do
    convert_tile(state, surface, pool, candidates[i].x, candidates[i].y, "lava")
  end
  pool.wave_count = wave_index
  state.surfaces[pool.surface_name].stats.lava_waves =
    state.surfaces[pool.surface_name].stats.lava_waves + 1
  local remaining = adjacent_candidates(state, surface, pool)
  if #remaining == 0 or count < C.WAVE_MIN then
    Lava.stop_pool(state, surface, pool)
  else
    schedule_wave(state, pool, game.tick + C.WAVE_INTERVAL, "expand")
  end
  return count
end

function Lava.start_pool(state, surface, x, y)
  if not state or not surface or not surface.valid or surface.name ~= "vulcanus" then return nil end
  local id = (state.lava.next_id or 0) + 1
  state.lava.next_id = id
  local pool = {
    id = id, surface_name = surface.name, x = x, y = y,
    active = true, restored = false, expanding = true,
    tiles = {}, order = {}, warning_renders = {}, wave_count = 0,
    created_tick = game.tick,
  }
  state.lava.pools[id] = pool
  local body = {}
  for dy = -C.INITIAL_RADIUS, C.INITIAL_RADIUS do
    for dx = -C.INITIAL_RADIUS, C.INITIAL_RADIUS do
      local tx, ty = x + dx, y + dy
      if flowable(state, surface, tx, ty) then body[#body + 1] = { x = tx, y = ty, d = dx * dx + dy * dy } end
    end
  end
  table.sort(body, function(a, b)
    if a.d ~= b.d then return a.d < b.d end
    if a.y ~= b.y then return a.y < b.y end
    return a.x < b.x
  end)
  if not flowable(state, surface, x, y) then
    state.lava.pools[id] = nil
    state.lava.next_id = id - 1
    return nil
  end
  local body_keys = {}
  for _, t in ipairs(body) do body_keys[key_of(t.x, t.y)] = true end
  rescue_players(state, surface, body_keys)
  for _, t in ipairs(body) do
    local name = (t.x == x and t.y == y) and "lava-hot" or "lava"
    convert_tile(state, surface, pool, t.x, t.y, name)
  end
  state.surfaces[surface.name].stats.lava_pools_created =
    state.surfaces[surface.name].stats.lava_pools_created + 1
  local candidates = adjacent_candidates(state, surface, pool)
  draw_warnings(pool, surface, candidates)
  schedule_wave(state, pool, game.tick + C.WARN_TICKS, "warn")
  return pool
end

function Lava.restore_pool(state, surface, pool)
  if not pool or not pool.active or pool.expanding then return 0 end
  clear_warnings(pool)
  remove_wave_job(state, pool)
  local ss = state.surfaces[pool.surface_name]
  local restored_order = {}
  local tiles_restored = 0
  for i = #pool.order, 1, -1 do
    local key = pool.order[i]
    local t = pool.tiles[key]
    if t then
      surface.set_tiles({ { name = t.floor, position = { x = t.x, y = t.y } } }, true, false)
      if t.resource and t.resource.amount > 0 and not resource_in_tile(surface, t.x, t.y) then
        local amount = math.max(1, math.floor(t.resource.amount * 0.5))
        surface.create_entity {
          name = t.resource.name, position = { x = t.x + 0.5, y = t.y + 0.5 },
          amount = amount, force = "neutral", raise_built = false,
        }
        ss.stats.lava_restored_resources = ss.stats.lava_restored_resources + 1
      end
      pool.tiles[key] = nil
      restored_order[#restored_order + 1] = key
      tiles_restored = tiles_restored + 1
      Stress.invalidate(surface, t.x, t.y, Rules.STRESS.BASE_RADIUS)
    end
  end
  pool.restored_order = restored_order
  pool.active = false
  pool.restored = true
  ss.stats.lava_restored = ss.stats.lava_restored + tiles_restored
  return tiles_restored
end

--- 泵中心 3×3 内相邻的 lava/lava-hot 格里，只要有一格不属于静态熔岩取液池（即动态熔岩）就视为违禁；
--- 只有相邻熔岩格全部属于 state.liquids.pools 记录的静态池时才豁免。state 缺省时 is_static_tile 恒为 false，
--- 等价于旧的「相邻任意熔岩即禁」保守行为。
local function adjacent_to_lava(surface, position, state)
  local tx, ty = math.floor(position.x), math.floor(position.y)
  for dy = -1, 1 do
    for dx = -1, 1 do
      local tile = surface.get_tile(tx + dx, ty + dy)
      if tile.valid and (tile.name == "lava" or tile.name == "lava-hot")
        and not LiquidPools.is_static_tile(state, surface.name, tx + dx, ty + dy) then
        return true
      end
    end
  end
  return false
end
Lava.adjacent_to_lava = adjacent_to_lava

--- state 可选：传入时静态熔岩取液池干岸的泵不算违禁；缺省按旧逻辑保守禁泵。
function Lava.is_pump_banned(surface, entity, state)
  return entity and entity.valid and entity.name == "offshore-pump" and adjacent_to_lava(surface, entity.position, state)
end

local function refund_pump(surface, entity, player, robot)
  local stack = { name = "offshore-pump", count = 1, quality = entity.quality and entity.quality.name or "normal" }
  local position = { x = entity.position.x, y = entity.position.y }
  Safety.cool(entity)
  entity.destroy()
  if player and player.valid then
    if player.insert(stack) == 1 then return end
  end
  if robot and robot.valid then
    local inventory = robot.get_inventory(defines.inventory.robot_cargo)
    if inventory and inventory.insert(stack) == 1 then return end
  end
  pcall(function()
    surface.spill_item_stack { position = position, stack = stack, allow_belts = false }
  end)
end

function Lava.reject_pump(state, surface, entity, player, robot)
  if not state or not Lava.is_pump_banned(surface, entity, state) then return false end
  refund_pump(surface, entity, player, robot)
  -- 非 Diggy 表面（平台等）没有表面状态：仍拒绝退款，只是不计统计。
  local ss = state.surfaces and state.surfaces[surface.name]
  if ss and ss.stats then ss.stats.pump_rejections = ss.stats.pump_rejections + 1 end
  return true
end

function Lava.forbid_pumps(state, surface)
  local removed = 0
  for _, pump in ipairs(surface.find_entities_filtered { name = "offshore-pump" }) do
    if Lava.is_pump_banned(surface, pump, state) then
      if Lava.reject_pump(state, surface, pump) then removed = removed + 1 end
    end
  end
  return removed
end

function Lava.process(state, force)
  state = state or State.active(false)
  if not state then return end
  local due = {}
  for _, job in ipairs(state.jobs.lava) do
    if job.run_id ~= state.run_id or job.due <= game.tick then due[#due + 1] = job end
  end
  table.sort(due, function(a, b)
    if a.due ~= b.due then return a.due < b.due end
    if a.surface_name ~= b.surface_name then return a.surface_name < b.surface_name end
    if a.y ~= b.y then return a.y < b.y end
    return a.x < b.x
  end)
  for _, job in ipairs(due) do
    remove_lava_job(state, job)
    local pool = state.lava.pools[job.pool_id]
    local surface = game.surfaces[job.surface_name]
    if job.run_id == state.run_id and pool and pool.active and pool.expanding and surface and surface.valid then
      clear_warnings(pool)
      expand_pool(state, surface, pool)
    end
  end
  for id = 1, state.lava.next_id do
    local pool = state.lava.pools[id]
    if pool and pool.active and not pool.expanding and pool.cooldown_due and pool.cooldown_due <= game.tick then
      local surface = game.surfaces[pool.surface_name]
      if surface and surface.valid then Lava.restore_pool(state, surface, pool) end
    end
  end
  if force or game.tick - (state.lava.last_pump_scan or 0) >= C.PUMP_SCAN_INTERVAL then
    state.lava.last_pump_scan = game.tick
    for _, name in ipairs(Rules.PLANET_ORDER) do
      local surface = game.surfaces[name]
      if surface and surface.valid then Lava.forbid_pumps(state, surface) end
    end
  end
end

function Lava.on_first_open(state, surface, x, y)
  local plan = Lava.pool_plan(state, surface.name, x, y)
  if plan then Lava.start_pool(state, surface, x, y) end
end

local function entity_built(event, robot)
  local state = State.active(false)
  if not state then return end
  local entity = event.entity or event.destination
  if not entity or not entity.valid or entity.name ~= "offshore-pump" then return end
  local surface = entity.surface
  local player = event.player_index and game.get_player(event.player_index)
  Lava.reject_pump(state, surface, entity, player, robot)
end
Event.add(defines.events.on_built_entity, function(event) entity_built(event) end)
Event.add(defines.events.on_robot_built_entity, function(event) entity_built(event, event.robot) end)
Event.add(defines.events.script_raised_built, function(event) entity_built(event) end)

function Lava.leave(state)
  if not state then return end
  for _, pool in pairs(state.lava and state.lava.pools or {}) do clear_warnings(pool) end
  if state.jobs then state.jobs.lava, state.jobs.lava_index = {}, {} end
end

return Lava
