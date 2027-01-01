-- Diggy：§2.6 纯几何整数应力、预警与塌方。缓存/队列不是应力真值。
local Event = require("utils.event")
local Safety = require("nuclear_safety")
local Rules = require("maps.diggy.rules")
local Hash = require("maps.diggy.hash")
local State = require("maps.diggy.state")
local Frontier = require("maps.diggy.frontier")

local Stress = {}
local C = Rules.STRESS
local masks, kernels = {}, {}
local room_stability = nil

local function weight_at(mask, x, y)
  local row = mask.weights[x]
  return row and row[y] or 0
end

local function build_mask(radius)
  local mask = { radius = radius, weights = {}, points = 0, sum = 0 }
  -- 与 Lean Kernel.lean 完全相同的整数比较：25*r^2=(5R+1)^2，避免浮点边界歧义。
  local scaled = 5 * radius + 1
  local scaled_squared = scaled * scaled
  for x = -radius, radius do
    mask.weights[x] = {}
    for y = -radius, radius do
      local d2 = x * x + y * y
      local weight = 0
      if 225 * d2 <= scaled_squared then
        weight = 4
      elseif 225 * d2 <= 4 * scaled_squared then
        weight = 3
      elseif 25 * d2 <= scaled_squared then
        weight = 2
      end
      if weight > 0 then
        mask.weights[x][y] = weight
        mask.points = mask.points + 1
        mask.sum = mask.sum + weight
      end
    end
  end
  return mask
end

local function build_kernel(mask)
  local kernel = {}
  local radius = mask.radius
  for ox = -radius, radius + 1 do
    local row = {}
    for oy = -radius, radius + 1 do
      local sum = 0
      for a = 0, 1 do
        for b = 0, 1 do
          sum = sum + weight_at(mask, ox - a, oy - b)
        end
      end
      -- 与 Lean kernelMicro 一致：floor((1e6*cellWeight + 2*W) / (4*W))。
      local numerator = C.MICRO * sum + 2 * mask.sum
      local denominator = 4 * mask.sum
      local micro = (numerator - numerator % denominator) / denominator
      if micro > 0 then row[oy] = micro end
    end
    if next(row) then kernel[ox] = row end
  end
  return kernel
end

for _, radius in ipairs(C.RADII) do
  masks[radius] = build_mask(radius)
  kernels[radius] = build_kernel(masks[radius])
end

Stress.masks = masks
Stress.kernels = kernels

function Stress.kernel_micro(radius, ox, oy)
  local kernel = kernels[radius]
  local row = kernel and kernel[ox]
  return row and row[oy] or 0
end

function Stress.mask_weight(radius, ox, oy)
  local mask = masks[radius]
  return mask and weight_at(mask, ox, oy) or 0
end

-- Factorio 品质等级实际为 0/1/2/3/5（普通/精良/稀有/史诗/传说），
-- 规则表按 0..4 编号，这里统一映射到 0..4（4 与 5 均视为传说）。
function Stress.quality_rank(level)
  level = tonumber(level) or 0
  if level >= 4 then return 4 end
  if level <= 0 then return 0 end
  return math.floor(level)
end

local function support_spec(name, level)
  local spec = C.SUPPORT[name]
  if not spec then return nil end
  local index = 1
  if #spec.radii > 1 then index = Stress.quality_rank(level) + 1 end
  if index > #spec.radii then index = #spec.radii end
  return spec.strengths[index], spec.radii[index]
end

function Stress.quality_radius(level, name)
  local _, radius = support_spec(name or "stone-wall", level)
  return radius or C.NATURAL_RADIUS
end

function Stress.quality_strength(level, name)
  local strength = support_spec(name or "stone-wall", level)
  return strength or 0
end

function Stress.score(open_micro, support_micro, floor_centi)
  -- 应力下限为 0：支撑与地板叠加超出开放度负荷的部分不再记为负值。
  local raw = C.LOAD_CENTI * open_micro - support_micro - (floor_centi or 0) * C.MICRO
  return raw > 0 and raw or 0
end

function Stress.level(score)
  if score > C.COLLAPSE_CENTI * C.MICRO then return 2 end
  if score > C.NEAR_CENTI * C.MICRO then return 1 end
  return 0
end

function Stress.is_exempt(surface_name)
  return C.EXEMPT_SURFACES[surface_name] == true
end

--- 避雷针式硬圆命中：单元中心 (cx+1, cy+1) 到实体中心 p 的距离 <= R。
--- 位置先量化为半格整数：px2 = floor(p.x*2+0.5)，避免浮点边界歧义。
function Stress.support_hits_cell(support, cell_x, cell_y)
  local px = support.px or (support.x + 0.5)
  local py = support.py or (support.y + 0.5)
  local px2 = math.floor(px * 2 + 0.5)
  local py2 = math.floor(py * 2 + 0.5)
  local dx2 = px2 - 2 * (cell_x + 1)
  local dy2 = py2 - 2 * (cell_y + 1)
  local radius = support.radius or C.BASE_RADIUS
  local limit = 2 * radius
  return dx2 * dx2 + dy2 * dy2 <= limit * limit
end

--- 纯布局入口，供对称性、边界向量与后续 Lean 差分使用。
--- open/support 为数组；support={x,y,strength_centi,radius}（可选 px,py 为实体中心坐标）；
--- 缺省按 1×1 实体中心 (x+0.5,y+0.5) 计算。floors["x,y"]=centi。
function Stress.compute_geometry(layout, cell_x, cell_y)
  local open_micro, support_centi = 0, 0
  for _, p in ipairs(layout.open or {}) do
    open_micro = open_micro + Stress.kernel_micro(C.BASE_RADIUS, p.x - cell_x, p.y - cell_y)
  end
  for _, p in ipairs(layout.supports or {}) do
    if Stress.support_hits_cell(p, cell_x, cell_y) then
      support_centi = support_centi + (p.strength_centi or 0)
    end
  end
  local floor_centi = layout.floor_centi or 0
  for _, p in ipairs(layout.floor_tiles or {}) do
    if p.x >= cell_x and p.x < cell_x + 2 and p.y >= cell_y and p.y < cell_y + 2 then
      floor_centi = floor_centi + (layout.floors and layout.floors[State.tile_key(p.x, p.y)] or p.centi or 0)
    end
  end
  local support_micro = support_centi * C.MICRO
  return Stress.score(open_micro, support_micro, floor_centi), {
    open_micro = open_micro,
    support_micro = support_micro,
    support_centi = support_centi,
    floor_centi = floor_centi,
  }
end

local tree_names = { ["yumako-tree"] = true, jellystem = true, ["tree-plant"] = true }
for _, name in ipairs(Rules.THEMES.gleba.trees) do tree_names[name] = true end

local function natural_strength(name)
  local strength = C.NATURAL[name]
  if strength then return strength end
  for prefix, value in pairs(C.NATURAL_PREFIXES or {}) do
    if name:sub(1, #prefix) == prefix then return value end
  end
  return nil
end

local function support_for(entity)
  if not entity or not entity.valid then return nil end
  local name = entity.name
  if tree_names[name] then
    return { strength_centi = C.TREE_STRENGTH, radius = C.TREE_RADIUS, tree = true }
  end
  local natural = natural_strength(name)
  if natural then return { strength_centi = natural, radius = C.NATURAL_RADIUS } end
  local level = entity.quality and entity.quality.level or 0
  local strength, radius = support_spec(name, level)
  if not strength then return nil end
  return { strength_centi = strength, radius = radius }
end
Stress.support_for = support_for

local function is_open_tile(ss, surface, x, y)
  if not State.is_opened(ss, x, y) or State.cover_count(ss, x, y) > 0 then return false end
  local tile = surface.get_tile(x, y)
  return tile.valid and tile.name ~= "out-of-map" and tile.name ~= "lava" and tile.name ~= "lava-hot"
end

local function cell_exists(ss, surface, cell_x, cell_y)
  for dy = 0, 1 do
    for dx = 0, 1 do
      local x, y = cell_x + dx, cell_y + dy
      if State.is_opened(ss, x, y) then
        local tile = surface.get_tile(x, y)
        if tile.valid and tile.name ~= "out-of-map" then return true end
      end
    end
  end
  return false
end

function Stress.set_room_stability(checker)
  room_stability = checker
end

function Stress.compute_cell(surface, cell_x, cell_y)
  local state = State.active(true)
  local ss = state and state.surfaces[surface.name]
  local zero = { open_micro = 0, support_micro = 0, support_centi = 0, floor_centi = 0 }
  if not ss then return 0, zero end
  if Stress.is_exempt(surface.name) then
    return 0, { open_micro = 0, support_micro = 0, support_centi = 0, floor_centi = 0, exempt = true }
  end
  if not cell_exists(ss, surface, cell_x, cell_y) then return 0, zero end

  local open = {}
  for y = cell_y - C.BASE_RADIUS, cell_y + C.BASE_RADIUS + 1 do
    for x = cell_x - C.BASE_RADIUS, cell_x + C.BASE_RADIUS + 1 do
      if is_open_tile(ss, surface, x, y) then open[#open + 1] = { x = x, y = y } end
    end
  end

  local scan = C.MAX_SUPPORT_RADIUS
  local entities = surface.find_entities_filtered {
    area = {
      { cell_x - scan - 1, cell_y - scan - 1 },
      { cell_x + scan + 2, cell_y + scan + 2 },
    },
  }
  local supports, trees = {}, {}
  for _, entity in ipairs(entities) do
    local spec = support_for(entity)
    if spec then
      if spec.tree then
        local x, y = math.floor(entity.position.x), math.floor(entity.position.y)
        local key = State.tile_key(x, y)
        local group = trees[key]
        if not group then
          group = { x = x, y = y, count = 0 }
          trees[key] = group
        end
        group.count = group.count + 1
      else
        supports[#supports + 1] = {
          x = math.floor(entity.position.x), y = math.floor(entity.position.y),
          px = entity.position.x, py = entity.position.y,
          strength_centi = spec.strength_centi, radius = spec.radius,
        }
      end
    end
  end
  for _, group in pairs(trees) do
    supports[#supports + 1] = {
      x = group.x, y = group.y, px = group.x + 0.5, py = group.y + 0.5,
      radius = C.TREE_RADIUS,
      strength_centi = math.min(C.TREE_CAP_PER_TILE, group.count * C.TREE_STRENGTH),
    }
  end
  local floors, floor_tiles = {}, {}
  for dy = 0, 1 do
    for dx = 0, 1 do
      local x, y = cell_x + dx, cell_y + dy
      local tile = surface.get_tile(x, y)
      local centi = tile.valid and C.FLOORS[tile.name]
      if centi then
        floors[State.tile_key(x, y)] = centi
        floor_tiles[#floor_tiles + 1] = { x = x, y = y }
      end
    end
  end
  local score, terms = Stress.compute_geometry({
    open = open, supports = supports, floors = floors, floor_tiles = floor_tiles,
  }, cell_x, cell_y)
  if room_stability and room_stability(surface.name, cell_x, cell_y) then
    return 0, {
      open_micro = terms.open_micro, support_micro = terms.support_micro,
      support_centi = terms.support_centi, floor_centi = terms.floor_centi, stable = true,
    }
  end
  return score, terms
end

local function cell_job_key(surface_name, x, y)
  return surface_name .. ":" .. State.tile_key(x, y)
end

local function clear_warning(ss, key)
  local warning = ss.stress.warnings[key]
  if warning and warning.valid then warning.destroy() end
  ss.stress.warnings[key] = nil
end

local function set_warning(ss, surface, cell_x, cell_y, text, color)
  local key = State.tile_key(cell_x, cell_y)
  local warning = ss.stress.warnings[key]
  if warning and warning.valid then
    warning.text = text
    warning.color = color
  else
    ss.stress.warnings[key] = rendering.draw_text {
      text = text, surface = surface, target = { x = cell_x + 1, y = cell_y + 1 },
      color = color, scale = 1.5, alignment = "center", vertical_alignment = "middle",
    }
  end
end

local function float_text(surface, cell_x, cell_y, text, color)
  rendering.draw_text {
    text = text, surface = surface, target = { x = cell_x + 1, y = cell_y + 1 },
    color = color, scale = 1.8, alignment = "center", vertical_alignment = "middle", time_to_live = 120,
  }
end

function Stress.get_collapse_job(state, surface_name, cell_x, cell_y)
  return state.jobs.collapses_index[cell_job_key(surface_name, cell_x, cell_y)]
end

local function remove_collapse_job(state, job)
  local key = cell_job_key(job.surface_name, job.x, job.y)
  if state.jobs.collapses_index[key] == job then state.jobs.collapses_index[key] = nil end
  for index, queued in ipairs(state.jobs.collapses) do
    if queued == job then table.remove(state.jobs.collapses, index) break end
  end
end

local function schedule_collapse(state, surface, cell_x, cell_y)
  local key = cell_job_key(surface.name, cell_x, cell_y)
  if state.jobs.collapses_index[key] then return end
  local job = {
    run_id = state.run_id, surface_name = surface.name, x = cell_x, y = cell_y,
    due = game.tick + C.DELAY_TICKS,
  }
  state.jobs.collapses[#state.jobs.collapses + 1] = job
  state.jobs.collapses_index[key] = job
end

function Stress.recompute(surface, cell_x, cell_y)
  local state = State.active(true)
  local ss = state and state.surfaces[surface.name]
  if not ss then return 0 end
  cell_x, cell_y = 2 * math.floor(cell_x / 2), 2 * math.floor(cell_y / 2)
  if Stress.is_exempt(surface.name) then
    local pending = Stress.get_collapse_job(state, surface.name, cell_x, cell_y)
    if pending then remove_collapse_job(state, pending) end
    clear_warning(ss, State.tile_key(cell_x, cell_y))
    return 0
  end
  local score = Stress.compute_cell(surface, cell_x, cell_y)
  local key = State.tile_key(cell_x, cell_y)
  local pending = Stress.get_collapse_job(state, surface.name, cell_x, cell_y)
  if pending then
    set_warning(ss, surface, cell_x, cell_y, "塌方预警", { r = 1, g = 0.15, b = 0.05 })
  elseif Stress.level(score) == 2 then
    schedule_collapse(state, surface, cell_x, cell_y)
    set_warning(ss, surface, cell_x, cell_y, "塌方预警", { r = 1, g = 0.15, b = 0.05 })
  elseif Stress.level(score) == 1 then
    set_warning(ss, surface, cell_x, cell_y, string.format("应力 %.2f", score / 100000000), { r = 1, g = 0.65, b = 0.1 })
  else
    clear_warning(ss, key)
  end
  return score
end

function Stress.invalidate(surface, x, y, radius)
  local state = State.active(true)
  if not state or not surface or not surface.valid or not state.surfaces[surface.name] then return end
  if Stress.is_exempt(surface.name) then return end
  radius = radius or C.BASE_RADIUS
  local min_x = 2 * math.floor((x - radius - 1) / 2)
  local max_x = 2 * math.floor((x + radius + 1) / 2)
  local min_y = 2 * math.floor((y - radius - 1) / 2)
  local max_y = 2 * math.floor((y + radius + 1) / 2)
  for cy = min_y, max_y, 2 do
    for cx = min_x, max_x, 2 do
      local key = cell_job_key(surface.name, cx, cy)
      if not state.jobs.stress_cells_index[key] then
        local job = { run_id = state.run_id, surface_name = surface.name, x = cx, y = cy }
        state.jobs.stress_cells[#state.jobs.stress_cells + 1] = job
        state.jobs.stress_cells_index[key] = job
      end
    end
  end
end

local function dirty_less(a, b)
  if a.surface_name ~= b.surface_name then return a.surface_name < b.surface_name end
  if a.y ~= b.y then return a.y < b.y end
  return a.x < b.x
end

local function remove_dirty(state, job)
  local key = cell_job_key(job.surface_name, job.x, job.y)
  if state.jobs.stress_cells_index[key] == job then state.jobs.stress_cells_index[key] = nil end
  for index, queued in ipairs(state.jobs.stress_cells) do
    if queued == job then table.remove(state.jobs.stress_cells, index) break end
  end
end

function Stress.process_dirty(budget)
  local state = State.active(false)
  if not state or #state.jobs.stress_cells == 0 then return 0 end
  local sorted = {}
  for i, job in ipairs(state.jobs.stress_cells) do sorted[i] = job end
  table.sort(sorted, dirty_less)
  local count = math.min(budget or C.DIRTY_BUDGET, #sorted)
  for i = 1, count do
    local job = sorted[i]
    remove_dirty(state, job)
    if job.run_id == state.run_id then
      local surface = game.surfaces[job.surface_name]
      if surface and surface.valid then Stress.recompute(surface, job.x, job.y) end
    end
  end
  return count
end

local BIG_THREATS = { ["segmented-unit"] = true, segment = true, ["spider-unit"] = true, ["spider-leg"] = true }
local ROBOT_TYPES = {
  ["construction-robot"] = true, ["logistic-robot"] = true,
  ["combat-robot"] = true, ["capture-robot"] = true,
}

local function is_robot(entity)
  local entity_type = entity.type
  if ROBOT_TYPES[entity_type] then return true end
  return type(entity_type) == "string" and entity_type:sub(-6) == "-robot"
end
local pool_tiles = {
  water = true, deepwater = true, ["deepwater-green"] = true,
  lava = true, ["lava-hot"] = true, ["oil-ocean-shallow"] = true, ["oil-ocean-deep"] = true,
  ["ammoniacal-ocean"] = true, ["ammoniacal-ocean-2"] = true, ["wetland-green-slime"] = true,
}

local function centered_in_tile(entity, x, y)
  return math.floor(entity.position.x) == x and math.floor(entity.position.y) == y
end

local function fill_tile(state, surface, x, y)
  local ss = state.surfaces[surface.name]
  if not State.is_opened(ss, x, y) or State.cover_count(ss, x, y) > 0 then return false end
  local tile = surface.get_tile(x, y)
  if not tile.valid or tile.name == "out-of-map" or pool_tiles[tile.name] then return false end
  local entities = surface.find_entities_filtered { area = { { x + 0.02, y + 0.02 }, { x + 0.98, y + 0.98 } } }
  local supported = false
  for _, entity in ipairs(entities) do
    if entity.valid and centered_in_tile(entity, x, y) then
      if entity.type == "reactor" then Safety.cool(entity) end
      if support_for(entity) or BIG_THREATS[entity.type] then supported = true end
    end
  end
  if supported then return false end

  for _, entity in ipairs(entities) do
    if entity.valid and centered_in_tile(entity, x, y) then
      local preserved = entity.type == "resource" or entity.name == "character-corpse"
        or entity.type == "item-entity" or BIG_THREATS[entity.type] or is_robot(entity)
      if not preserved and (entity.type == "character" or entity.health) then
        Safety.cool(entity)
        entity.die()
      end
    end
  end
  return Frontier.make_wall(surface, x, y, true)
end

function Stress.spread_offsets(radius)
  local base = radius or C.BASE_RADIUS
  local offsets = {}
  for dv = -base, base do
    for du = -base, base do
      local weight = Stress.mask_weight(base, du * 2, dv * 2)
      if weight > 0 then
        offsets[#offsets + 1] = { du = du, dv = dv, weight = weight, dx = du * 2, dy = dv * 2 }
      end
    end
  end
  table.sort(offsets, function(a, b)
    if a.dv ~= b.dv then return a.dv < b.dv end
    return a.du < b.du
  end)
  return offsets
end

function Stress.spread_condition(weight, neighbor_score)
  local base = C.BASE_RADIUS
  return (C.COLLAPSE_CENTI * C.MICRO - neighbor_score) * masks[base].sum
    <= weight * C.SPREAD_FACTOR * 100 * C.MICRO
end

-- 2×2 单元按中心核采样：相邻单元中心偏移为 (2du,2dv)，天然满足旋转/镜像对称。
local function spread_cells(state, surface, job)
  local cells = {}
  if Stress.is_exempt(surface.name) then return cells end
  for _, offset in ipairs(Stress.spread_offsets(C.BASE_RADIUS)) do
    local cx, cy = job.x + offset.dx, job.y + offset.dy
    local score = Stress.compute_cell(surface, cx, cy)
    if Stress.spread_condition(offset.weight, score) then
      cells[#cells + 1] = { x = cx, y = cy }
    end
  end
  table.sort(cells, function(a, b)
    if a.y ~= b.y then return a.y < b.y end
    return a.x < b.x
  end)
  return cells
end
Stress.spread_cells = spread_cells

function Stress.execute_job(state, job)
  remove_collapse_job(state, job)
  if job.run_id ~= state.run_id then return "stale" end
  local surface = game.surfaces[job.surface_name]
  local ss = state.surfaces[job.surface_name]
  if not surface or not surface.valid or not ss then return "stale" end
  local warning_key = State.tile_key(job.x, job.y)
  if Stress.is_exempt(job.surface_name) then
    clear_warning(ss, warning_key)
    return "exempt"
  end

  -- 到期以当前几何重判；倒计时内新增支撑可以取消震中。
  local score = Stress.compute_cell(surface, job.x, job.y)
  if score <= C.COLLAPSE_CENTI * C.MICRO then
    clear_warning(ss, warning_key)
    ss.stats.collapses_held = ss.stats.collapses_held + 1
    float_text(surface, job.x, job.y, "支撑住了", { r = 0.3, g = 0.9, b = 0.3 })
    return "held"
  end

  local cells = spread_cells(state, surface, job)
  local affected = {}
  local rocks = 0
  for _, cell in ipairs(cells) do
    affected[State.tile_key(cell.x, cell.y)] = true
    for dy = 0, 1 do
      for dx = 0, 1 do
        if fill_tile(state, surface, cell.x + dx, cell.y + dy) then rocks = rocks + 1 end
      end
    end
    clear_warning(ss, State.tile_key(cell.x, cell.y))
  end

  -- 同一批覆盖到的兄弟倒计时被本次塌方吸收，不重复结算。
  local siblings = {}
  for _, pending in ipairs(state.jobs.collapses) do siblings[#siblings + 1] = pending end
  for _, pending in ipairs(siblings) do
    if pending.surface_name == job.surface_name and affected[State.tile_key(pending.x, pending.y)] then
      remove_collapse_job(state, pending)
      clear_warning(ss, State.tile_key(pending.x, pending.y))
    end
  end

  if rocks > 0 then
    ss.stats.collapses = ss.stats.collapses + 1
    ss.stats.collapse_tiles = ss.stats.collapse_tiles + rocks
    float_text(surface, job.x, job.y, "塌方", { r = 1, g = 0.15, b = 0.05 })
    Stress.invalidate(surface, job.x, job.y, C.BASE_RADIUS * 2)
    return "collapsed", rocks
  end
  clear_warning(ss, warning_key)
  return "empty"
end

function Stress.process_collapses()
  local state = State.active(false)
  if not state or #state.jobs.collapses == 0 then return 0 end
  local due = {}
  for _, job in ipairs(state.jobs.collapses) do
    if job.run_id ~= state.run_id or job.due <= game.tick then due[#due + 1] = job end
  end
  table.sort(due, function(a, b)
    if a.due ~= b.due then return a.due < b.due end
    return dirty_less(a, b)
  end)
  local count = math.min(C.COLLAPSE_BUDGET, #due)
  for i = 1, count do Stress.execute_job(state, due[i]) end
  return count
end

function Stress.sparse_collapse(surface, center_x, center_y, radius)
  local state = State.active(true)
  local ss = state and state.surfaces[surface.name]
  if not ss or Stress.is_exempt(surface.name) then return 0 end
  local rocks = 0
  local min_x = 2 * math.floor((center_x - radius) / 2)
  local max_x = 2 * math.floor((center_x + radius) / 2)
  local min_y = 2 * math.floor((center_y - radius) / 2)
  local max_y = 2 * math.floor((center_y + radius) / 2)
  for cy = min_y, max_y, 2 do
    for cx = min_x, max_x, 2 do
      local dx, dy = cx + 1 - center_x, cy + 1 - center_y
      if dx * dx + dy * dy <= radius * radius and cell_exists(ss, surface, cx, cy)
        and Stress.compute_cell(surface, cx, cy) > C.COLLAPSE_CENTI * C.MICRO then
        for oy = 0, 1 do
          for ox = 0, 1 do
            local tx, ty = cx + ox, cy + oy
            if Hash.unit(state.seed, surface.name, tx, ty, "sparse-collapse") < 0.55
              and fill_tile(state, surface, tx, ty) then
              rocks = rocks + 1
            end
          end
        end
      end
    end
  end
  if rocks > 0 then
    ss.stats.collapse_tiles = ss.stats.collapse_tiles + rocks
    Stress.invalidate(surface, center_x, center_y, radius + C.BASE_RADIUS)
  end
  return rocks
end

function Stress.process()
  Stress.process_dirty(C.DIRTY_BUDGET)
  Stress.process_collapses()
end

function Stress.leave(state)
  if not state then return end
  for _, name in ipairs(Rules.PLANET_ORDER) do
    local ss = state.surfaces[name]
    for key in pairs(ss.stress.warnings) do clear_warning(ss, key) end
  end
  state.jobs.stress_cells, state.jobs.stress_cells_index = {}, {}
  state.jobs.collapses, state.jobs.collapses_index = {}, {}
end

function Stress.invalidate_entity(entity)
  if not entity or not entity.valid then return end
  local spec = support_for(entity)
  if spec then
    Stress.invalidate(entity.surface, math.floor(entity.position.x), math.floor(entity.position.y), spec.radius)
  end
end

local function entity_changed(event)
  Stress.invalidate_entity(event.entity)
  Stress.invalidate_entity(event.destination)
  Stress.invalidate_entity(event.source)
end

for _, name in ipairs({
  "on_built_entity", "on_robot_built_entity", "script_raised_built", "script_raised_revive",
  "on_player_mined_entity", "on_robot_mined_entity", "on_entity_died", "script_raised_destroy",
  "on_entity_cloned", "on_entity_settings_pasted",
  "on_player_rotated_entity", "on_player_flipped_entity",
}) do
  if defines.events[name] then Event.add(defines.events[name], entity_changed) end
end

local function tiles_changed(event)
  local surface = game.surfaces[event.surface_index]
  if not surface or not surface.valid then return end
  for _, tile in ipairs(event.tiles or {}) do
    local p = tile.position
    if p then Stress.invalidate(surface, math.floor(p.x), math.floor(p.y), 1) end
  end
end
Event.add(defines.events.on_player_built_tile, tiles_changed)
Event.add(defines.events.on_robot_built_tile, tiles_changed)
Event.add(defines.events.on_player_mined_tile, tiles_changed)
Event.add(defines.events.on_robot_mined_tile, tiles_changed)

Frontier.set_geometry_listener(function(surface, x, y, radius)
  Stress.invalidate(surface, x, y, radius)
end)

return Stress
