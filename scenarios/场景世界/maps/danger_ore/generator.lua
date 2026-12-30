-- 危险矿场脚本区块生成：同步生成（重置/正常探索）与逐 tick 排队生成（污染开地解锁）。
local Event = require("utils.event")
local Shape = require("maps.danger_ore.shape")
local Rules = require("maps.danger_ore.rules")
local Enemies = require("maps.danger_ore.enemies")

local Generator = {}

local current = nil -- { shape = ShapeObject, run_id = number }

local function active_state()
  local run = storage.run
  if not run or not run.active or run.preset_id ~= Rules.ID then
    return nil
  end
  local state = run.danger_ore
  if not state then
    return nil
  end
  return state, run
end

local function bound_shape(state)
  if current and state and current.run_id == state.run_id then
    return current.shape
  end
  if state and state.seed and state.theme_order then
    current = { shape = Shape.build(state.seed, state.theme_order), run_id = state.run_id }
    return current.shape
  end
  return nil
end

local function collect_tile(data, x, y, shape)
  local pos = { x = x, y = y }
  data.x = x
  data.y = y
  local tile = shape(x + 0.5, y + 0.5, data)
  local function add_tile(name)
    data.tiles[#data.tiles + 1] = { name = name, position = pos }
  end
  if type(tile) == "table" then
    if type(tile.tile) == "string" then
      add_tile(tile.tile)
    end
    if tile.hidden_tile then
      data.hidden_tiles[#data.hidden_tiles + 1] = { position = pos, tile = tile.hidden_tile }
    end
    if tile.entities then
      for _, entity in ipairs(tile.entities) do
        if not entity.position then
          entity.position = pos
        end
        data.entities[#data.entities + 1] = entity
      end
    end
    if tile.decoratives then
      for _, decorative in ipairs(tile.decoratives) do
        if not decorative.position then
          decorative.position = pos
        end
        data.decoratives[#data.decoratives + 1] = decorative
      end
    end
  elseif type(tile) == "string" then
    add_tile(tile)
  elseif not tile then
    add_tile("out-of-map")
  end
end

local function new_data(surface, left_top, seed)
  -- 每块有自己的随机序列。重载、邻块先后顺序、其他脚本的抽签均不影响本块。
  local cx, cy = left_top.x / 32, left_top.y / 32
  local chunk_seed = (seed + cx * 73856093 + cy * 19349663) % 4294967296
  return {
    random = game.create_random_generator(chunk_seed),
    surface = surface,
    top_x = left_top.x,
    top_y = left_top.y,
    x = left_top.x,
    y = left_top.y,
    tiles = {},
    hidden_tiles = {},
    entities = {},
    decoratives = {},
  }
end

local function place_data(data, native_resources)
  local surface = data.surface
  surface.set_tiles(data.tiles, true)
  for _, t in ipairs(data.hidden_tiles) do
    pcall(function() surface.set_hidden_tile(t.position, t.tile) end)
  end
  if native_resources then
    for _, r in ipairs(native_resources) do
      if r and r.valid ~= false and r.name and r.position then
        local spec = { name = r.name, position = r.position, amount = r.amount }
        if surface.can_place_entity(spec) then
          surface.create_entity(spec)
        end
      end
    end
  end
  for _, e in ipairs(data.entities) do
    if e.always_place or surface.can_place_entity(e) then
      surface.create_entity(e)
    end
  end
  if #data.decoratives > 0 then
    surface.create_decoratives { check_collision = true, decoratives = data.decoratives }
  end
end

--- 同步生成一个 32×32 区块（覆盖原版地形/实体；调用前应已清理不需要的原版实体并保留 native_resources）。
function Generator.do_chunk(surface, left_top, shape_override, native_resources)
  local state = active_state()
  local shape_obj = shape_override or (state and bound_shape(state))
  if not shape_obj then
    return false
  end
  local data = new_data(surface, left_top, shape_obj.seed)
  local top_x, top_y = left_top.x, left_top.y
  for y = top_y, top_y + 31 do
    data.y = y
    for x = top_x, top_x + 31 do
      data.x = x
      collect_tile(data, x, y, shape_obj.map)
    end
  end
  place_data(data, native_resources)
  Enemies.on_chunk_ready(surface, left_top, shape_obj, state)
  return true
end

--- 将解锁区块加入逐 tick 生成队列。
function Generator.schedule_chunk(surface, left_top, native_resources)
  local state = active_state()
  if not state or not bound_shape(state) then
    return
  end
  state.gen_queue = state.gen_queue or {}
  local queue = state.gen_queue
  for _, job in ipairs(queue) do
    if job.left_x == left_top.x and job.left_y == left_top.y then
      if native_resources and #native_resources > 0 then
        job.native = job.native or {}
        for _, r in ipairs(native_resources) do
          job.native[#job.native + 1] = r
        end
      end
      return
    end
  end
  queue[#queue + 1] = {
    surface_name = surface.name,
    left_x = left_top.x,
    left_y = left_top.y,
    cur_x = left_top.x,
    cur_y = left_top.y,
    count = 0,
    native = native_resources or {},
  }
end

function Generator.has_pending_jobs()
  local state = active_state()
  return state and state.gen_queue and #state.gen_queue > 0
end

local function finish_job(job, shape_obj)
  local surface = game.surfaces[job.surface_name]
  if not surface or not surface.valid then
    return
  end
  local left = { x = job.left_x, y = job.left_y }
  Generator.do_chunk(surface, left, shape_obj, job.native)
end

local function process_job(job, shape_obj)
  -- 逐 tick 只处理 32 个格子：分 32 个节点推进，最后一个节点统一落盘，
  -- 为了简化状态序列化，每 32 格记录一次进度，但格子结果在最后一次性按当前形状重算。
  -- 这里保留 job 进度字段用于控制节奏，实际 tile 写入在最后一个节点一次完成。
  if job.count == 0 then
    job.count = 1
    return false
  end
  job.count = job.count + Rules.TILES_PER_TICK
  if job.count < 1024 then
    return false
  end
  finish_job(job, shape_obj)
  return true
end

function Generator.on_tick()
  local run = storage.run
  if not run or not run.active or run.preset_id ~= Rules.ID then
    return
  end
  local state = run.danger_ore
  if not state then return end
  if state.waves.vulcanus.deadline or state.waves.gleba.deadline then
    Enemies.tick(state, game.tick, bound_shape(state))
  end
  if storage.reset.state ~= "idle" or not state.gen_queue or #state.gen_queue == 0 then
    return
  end
  local shape_obj = bound_shape(state)
  if not shape_obj then
    return
  end
  local job = state.gen_queue[1]
  if process_job(job, shape_obj) then
    table.remove(state.gen_queue, 1)
  end
end

function Generator.bind(state)
  current = { shape = Shape.build(state.seed, state.theme_order), run_id = state.run_id }
  return current.shape
end

function Generator.unbind()
  current = nil
end

function Generator.current_shape()
  local state = active_state()
  return state and bound_shape(state) or nil
end

function Generator.rebind_if_needed()
  local state = active_state()
  if state and state.seed and state.theme_order then
    bound_shape(state)
  end
end

Event.on_nth_tick(1, function()
  Generator.on_tick()
end)

Event.on_load(function()
  Generator.rebind_if_needed()
end)

return Generator
