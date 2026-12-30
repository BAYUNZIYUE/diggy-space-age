-- 污染开地：初始 512×512；只有与已开发区块相邻的圈外黑暗区块才会被标记、累计污染并解锁。
-- 圈外区块先成为 out-of-map；达到阈值后重新生成地形与矿脉，并把新的相邻黑暗区块加入待解锁队列。
local Event = require("utils.event")
local Rules = require("maps.danger_ore.rules")
local Generator = require("maps.danger_ore.generator")

local floor, min, max = math.floor, math.min, math.max
local fast_remove = require("utils.table").fast_remove

local Terraforming = {}

local NEIGHBORS = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }

local function active_state()
  local run = storage.run
  if not run or not run.active or run.preset_id ~= Rules.ID then
    return nil
  end
  local state = run.danger_ore
  if not state or not state.terra then
    return nil
  end
  return state, run
end

local function chunk_key(cx, cy)
  return cx .. "," .. cy
end

local function chunk_in_initial(cx, cy)
  local half = Rules.START_SIZE / 2
  local x, y = cx * 32, cy * 32
  return x + 0.5 > -half and x + 0.5 <= half and y + 0.5 > -half and y + 0.5 <= half
end

local function in_bounds(x, y)
  return chunk_in_initial(floor(x / 32), floor(y / 32))
end

local function is_developed(state, cx, cy)
  return chunk_in_initial(cx, cy) or state.terra.developed[chunk_key(cx, cy)] == true
end

local function is_adjacent_to_developed(state, cx, cy)
  for _, d in ipairs(NEIGHBORS) do
    if is_developed(state, cx + d[1], cy + d[2]) then
      return true
    end
  end
  return false
end

function Terraforming.init(state)
  state.terra = {
    min_pollution = Rules.MIN_POLLUTION,
    max_pollution = Rules.MAX_POLLUTION,
    increment = Rules.POLLUTION_INCREMENT,
    unlocked = 0,
    queue = {},
    index = 1,
    frontier_keys = {},
    extra_raids = {},
    developed = {},
    native = {},
  }
end

local function keep_native(shape_obj, entity)
  local name = entity.name
  if name ~= "stone" and name ~= "crude-oil" then
    return false
  end
  local p = entity.position
  local px, py = floor(p.x) + 0.5, floor(p.y) + 0.5
  if shape_obj.in_spawn(px, py) then
    return false
  end
  if shape_obj.water_at(px, py) then
    return false
  end
  return shape_obj.theme_at(px, py) == "earth"
end

--- 处理引擎原生生成的区块里的实体：只在地球地形保留纯石矿/原油井，其余全部清理。
local function filter_native(surface, left, shape_obj, collect)
  local x0, y0 = left.x, left.y
  local area = { { x0, y0 }, { x0 + 32, y0 + 32 } }
  local kept = collect and {} or nil
  for _, entity in ipairs(surface.find_entities_filtered { area = area }) do
    if entity.valid then
      local p = entity.position
      if p.x >= x0 and p.x < x0 + 32 and p.y >= y0 and p.y < y0 + 32 then
        if keep_native(shape_obj, entity) then
          if collect then
            kept[#kept + 1] = { name = entity.name, position = { x = p.x, y = p.y }, amount = entity.amount }
            entity.destroy()
          end
        else
          entity.destroy()
        end
      end
    end
  end
  return kept
end

local function make_out_of_map(surface, left)
  local tiles = {}
  for x = left.x, left.x + 31 do
    for y = left.y, left.y + 31 do
      tiles[#tiles + 1] = { name = "out-of-map", position = { x = x, y = y } }
    end
  end
  surface.set_tiles(tiles, true)
end

local function chart_chunk(surface, cx, cy)
  local force = game.forces.player
  if force.is_chunk_charted(surface, { x = cx, y = cy }) then
    return
  end
  local ok, err = pcall(function()
    force.chart(surface, {
      { cx * 32, cy * 32 },
      { cx * 32 + 31, cy * 32 + 31 },
    })
  end)
  if not ok then
    log("[danger_ore][chart] " .. tostring(err))
  end
end

local function update_render(surface, entry, pollution, threshold)
  local text = string.format("%d / %d", floor(pollution), threshold)
  local complete = threshold > 0 and pollution / threshold or 1
  if complete > 1 then
    complete = 1
  end
  local color = { r = 1 - complete, g = complete, b = 0 }
  if entry.obj and entry.obj.valid then
    entry.obj.text = text
    entry.obj.color = color
  else
    entry.obj = rendering.draw_text {
      text = text,
      surface = surface,
      target = { x = entry.x + 16, y = entry.y + 16 },
      color = color,
      scale = 5,
      alignment = "center",
      vertical_alignment = "middle",
    }
  end
end

local function add_frontier_entry(state, surface, left, native)
  local terra = state.terra
  local cx, cy = floor(left.x / 32), floor(left.y / 32)
  local key = chunk_key(cx, cy)
  if terra.frontier_keys[key] or is_developed(state, cx, cy) then
    return nil
  end
  local resources = native
  if resources == nil then
    resources = terra.native[key] or {}
  end
  terra.native[key] = nil
  terra.frontier_keys[key] = true
  local pollution = surface.get_pollution(left) or 0
  local entry = {
    x = left.x,
    y = left.y,
    pollution = pollution,
    native = resources,
  }
  terra.queue[#terra.queue + 1] = entry
  update_render(surface, entry, pollution, terra.min_pollution)
  chart_chunk(surface, cx, cy)
  return entry
end

--- 确保一个与已开发区块相邻的圈外区块已生成、被标为虚空、进入待解锁队列并在地图上可见。
local function ensure_frontier_chunk(state, surface, cx, cy)
  local terra = state.terra
  local key = chunk_key(cx, cy)
  if terra.frontier_keys[key] or is_developed(state, cx, cy) then
    return
  end
  if not surface.is_chunk_generated({ x = cx, y = cy }) then
    surface.request_to_generate_chunks({ x = cx * 32 + 16, y = cy * 32 + 16 }, 0)
    surface.force_generate_chunk_requests()
  end
  if not terra.frontier_keys[key] and not is_developed(state, cx, cy) then
    -- 区块此前已被远程探索/雷达生成过，当时不相邻所以没有入队；现在补登记。
    add_frontier_entry(state, surface, { x = cx * 32, y = cy * 32 }, nil)
  end
  if terra.frontier_keys[key] then
    chart_chunk(surface, cx, cy)
  end
end

local function by_position(a, b)
  if a.x ~= b.x then return a.x < b.x end
  return a.y < b.y
end

function Terraforming.seed_frontier(state, surface)
  local terra = state.terra
  local ring = {}
  local half = Rules.START_SIZE / 2
  local min_chunk = floor(-half / 32)
  local max_chunk = floor((half - 1) / 32)
  for cx = min_chunk - 1, max_chunk + 1 do
    for cy = min_chunk - 1, max_chunk + 1 do
      if not chunk_in_initial(cx, cy) and is_adjacent_to_developed(state, cx, cy) then
        ring[#ring + 1] = { x = cx, y = cy }
      end
    end
  end
  for _, c in ipairs(ring) do
    if not surface.is_chunk_generated(c) then
      surface.request_to_generate_chunks({ x = c.x * 32 + 16, y = c.y * 32 + 16 }, 0)
    end
  end
  surface.force_generate_chunk_requests()
  for _, c in ipairs(ring) do
    local key = chunk_key(c.x, c.y)
    if not terra.frontier_keys[key] and not is_developed(state, c.x, c.y) then
      add_frontier_entry(state, surface, { x = c.x * 32, y = c.y * 32 }, nil)
    end
    chart_chunk(surface, c.x, c.y)
  end
  -- 污染每刻检查一块，初始检查顺序不能取决于引擎的区块回调先后。
  table.sort(terra.queue, by_position)
end

local function prepare_chunk(state, surface, shape_obj, left)
  -- set_tiles 会清掉原生矿，先记录地球地形的石矿和油井。
  local native = filter_native(surface, left, shape_obj, true)
  if in_bounds(left.x, left.y) then
    Generator.do_chunk(surface, left, shape_obj, native)
  else
    local cx, cy = floor(left.x / 32), floor(left.y / 32)
    local key = chunk_key(cx, cy)
    if #native > 0 then
      state.terra.native[key] = native
    end
    make_out_of_map(surface, left)
    -- 只有紧贴已开发区块的黑暗区块才标记、排队；远处被雷达/命令生成的区块保持无标记。
    if is_adjacent_to_developed(state, cx, cy) and not is_developed(state, cx, cy) then
      add_frontier_entry(state, surface, left, native)
    end
  end
end

-- 仅在框架清图后、本图第一次请求区块前调用。已生成的区块不会再收到生成事件。
function Terraforming.prepare_early_chunks(state, surface, shape)
  local early = {}
  for chunk in surface.get_chunks() do
    if surface.is_chunk_generated(chunk) then
      early[#early + 1] = { x = chunk.x * 32, y = chunk.y * 32 }
    end
  end
  table.sort(early, by_position)
  for _, left in ipairs(early) do
    prepare_chunk(state, surface, shape, left)
  end
  return #early
end

local function on_chunk_generated(event)
  -- 旧局在清图前已 inactive。倒计时可取消，送回玩家也可能生成新块，都必须铺图。
  local state = active_state()
  if not state or event.surface.name ~= Rules.SURFACE then return end
  prepare_chunk(state, event.surface, Generator.current_shape(), event.area.left_top)
end

local function unlock_and_expand(state, surface, entry)
  local terra = state.terra
  local cx, cy = floor(entry.x / 32), floor(entry.y / 32)
  local key = chunk_key(cx, cy)
  terra.developed[key] = true
  local native = entry.native or {}
  local cached = terra.native[key]
  if cached then
    for _, r in ipairs(cached) do
      native[#native + 1] = r
    end
    terra.native[key] = nil
  end
  Generator.schedule_chunk(surface, { x = entry.x, y = entry.y }, native)

  -- 解锁后，新的外圈相邻黑暗区块成为可标记/可解锁的前沿。
  for _, d in ipairs(NEIGHBORS) do
    local ncx, ncy = cx + d[1], cy + d[2]
    if not is_developed(state, ncx, ncy) then
      ensure_frontier_chunk(state, surface, ncx, ncy)
    end
  end
end

-- 在真正污染开地时抽一次；保护期内的开地不积攒突袭。
function Terraforming.roll_raid(run, entry, roll)
  local raid = run.raid
  if not raid or raid.protection > 0 or #game.connected_players == 0 then return end
  if (roll or math.random(100)) <= 5 then
    local queue = run.danger_ore.terra.extra_raids
    queue[#queue + 1] = {x=entry.x, y=entry.y}
  end
end

local function on_tick()
  local run = storage.run
  if not run or not run.active or run.preset_id ~= Rules.ID or storage.reset.state ~= "idle" then
    return
  end
  local state = run.danger_ore
  if not state or not state.terra then
    return
  end
  local terra = state.terra
  local queue = terra.queue
  local index = terra.index
  if index > #queue then
    terra.index = 1
    return
  end
  local entry = queue[index]
  if not entry then
    terra.index = 1
    return
  end
  local surface = game.surfaces[Rules.SURFACE]
  if not surface or not surface.valid then
    return
  end
  local left = { x = entry.x, y = entry.y }
  local pollution = surface.get_pollution(left) or 0
  entry.pollution = pollution
  local threshold = terra.min_pollution
  if pollution > threshold then
    fast_remove(queue, index)
    local cx, cy = floor(entry.x / 32), floor(entry.y / 32)
    terra.frontier_keys[chunk_key(cx, cy)] = nil
    if entry.obj and entry.obj.valid then
      entry.obj.destroy()
    end
    terra.unlocked = terra.unlocked + 1
    terra.min_pollution = min(terra.max_pollution, threshold + terra.increment)
    unlock_and_expand(state, surface, entry)
    Terraforming.roll_raid(run, entry)
    -- 当前索引位置现在指向下一个条目。
  else
    update_render(surface, entry, pollution, threshold)
    terra.index = index + 1
  end
end

function Terraforming.cleanup(state)
  if not state or not state.terra then
    return
  end
  for _, entry in ipairs(state.terra.queue or {}) do
    if entry.obj and entry.obj.valid then
      entry.obj.destroy()
    end
    entry.obj = nil
  end
  state.terra.queue = {}
  state.terra.frontier_keys = {}
  state.terra.native = {}
end

--- 只读面板数据：当前阈值、下一阈值、已解锁数、污染最高的前 8 个相邻黑暗区块。
function Terraforming.get_info()
  local state = active_state()
  if not state or not state.terra then
    return nil
  end
  local terra = state.terra
  local surface = game.surfaces[Rules.SURFACE]
  local rows = {}
  local queue = terra.queue
  local all = {}
  if surface and surface.valid then
    for i = 1, #queue do
      local entry = queue[i]
      local pollution = surface.get_pollution({ x = entry.x, y = entry.y }) or 0
      all[#all + 1] = {
        x = entry.x,
        y = entry.y,
        cx = entry.x + 16,
        cy = entry.y + 16,
        pollution = floor(pollution),
      }
    end
    table.sort(all, function(a, b)
      if a.pollution ~= b.pollution then
        return a.pollution > b.pollution
      end
      if a.x ~= b.x then
        return a.x < b.x
      end
      return a.y < b.y
    end)
  end
  local shown = math.min(8, #all)
  for i = 1, shown do
    rows[i] = all[i]
  end
  local threshold = terra.min_pollution
  local next_threshold = threshold >= terra.max_pollution and terra.max_pollution
    or min(terra.max_pollution, threshold + terra.increment)
  return {
    threshold = threshold,
    next_threshold = next_threshold,
    cap = terra.max_pollution,
    unlocked = terra.unlocked,
    queued = #queue,
    rows = rows,
    remaining = math.max(0, #queue - shown),
  }
end

function Terraforming.focus_chunk(player, cx, cy)
  if not player or not player.valid then
    return
  end
  local surface = game.surfaces[Rules.SURFACE]
  if not surface or not surface.valid then
    return
  end
  local pos = { x = cx, y = cy }
  pcall(function()
    player.force.chart(surface, { { cx - 16, cy - 16 }, { cx + 16, cy + 16 } })
  end)
  player.print(string.format("[gps=%d,%d]", cx, cy))
  pcall(function()
    player.set_controller {
      type = defines.controllers.remote,
      position = pos,
      surface = surface,
      zoom = 2,
    }
  end)
end

function Terraforming.chunk_in_initial(cx, cy)
  return chunk_in_initial(cx, cy)
end

function Terraforming.is_developed(state, cx, cy)
  return state and state.terra and is_developed(state, cx, cy) or false
end

function Terraforming.is_frontier(state, cx, cy)
  return state and state.terra and state.terra.frontier_keys[chunk_key(cx, cy)] == true or false
end

Event.add(defines.events.on_chunk_generated, on_chunk_generated)
Event.on_nth_tick(1, on_tick)

return Terraforming
