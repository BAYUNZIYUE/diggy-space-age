-- 主图敌人分工：
--   四种地形均允许原版虫巢与沙虫（由 shape 生成）及引擎扩张；
--   祝融地形：带领地的撼地虫（原版领地 + 分段单位）；
--   句芒地形：不带虫巢的五足虫群落。
local Event = require("utils.event")
local Rules = require("maps.danger_ore.rules")

local Enemies = {}

local floor, sqrt, sin, cos, pi = math.floor, math.sqrt, math.sin, math.cos, math.pi
local HASH_MOD = 2147483647
local CELL_CHUNKS = 4
local SPAWN_SAFE_RADIUS = 128 + 32
local STOMPER_MIN_DISTANCE = SPAWN_SAFE_RADIUS * 2 -- 重踏虫出生最小距离：160→320

local function active_state()
  local run = storage.run
  if not run or not run.active or run.preset_id ~= Rules.ID then
    return nil
  end
  return run.danger_ore
end

local function hash01(seed, a, b, k)
  local h = floor(tonumber(seed) or 1) % HASH_MOD
  local mix = (a * 73856093 + b * 19349663 + k * 83492791) % HASH_MOD
  if mix < 0 then
    mix = mix + HASH_MOD
  end
  h = (h * 1103515245 + mix + 12345) % HASH_MOD
  h = (h * 1103515245 + 12345) % HASH_MOD
  return h / HASH_MOD
end

local function cell_of_chunk(cx, cy)
  return floor(cx / CELL_CHUNKS), floor(cy / CELL_CHUNKS)
end

-- 每个 4×4 区块格固定由本格 (2,2) 锚点区块触发领地/虫群生成，位置只依赖格坐标与种子，
-- 不随区块生成顺序或谁先触发而改变，避免多人联机时各端生成结果不同步。
local ANCHOR_OFFSET = 2

local function anchor_chunk_of_cell(cellx, celly)
  return cellx * CELL_CHUNKS + ANCHOR_OFFSET, celly * CELL_CHUNKS + ANCHOR_OFFSET
end

local function cell_anchor_position(cellx, celly)
  local ax, ay = anchor_chunk_of_cell(cellx, celly)
  return { x = ax * 32 + 16, y = ay * 32 + 16 }
end

local function cell_eligible(shape_obj, cellx, celly, theme)
  local center = cell_anchor_position(cellx, celly)
  local d = sqrt(center.x * center.x + center.y * center.y)
  if d <= SPAWN_SAFE_RADIUS then
    return false, d
  end
  return shape_obj.theme_at(center.x, center.y) == theme, d
end

local function cell_chunks_for_theme(shape_obj, cellx, celly, theme)
  local chunks = {}
  for dx = 0, CELL_CHUNKS - 1 do
    for dy = 0, CELL_CHUNKS - 1 do
      local cx = cellx * CELL_CHUNKS + dx
      local cy = celly * CELL_CHUNKS + dy
      local px, py = cx * 32 + 16, cy * 32 + 16
      if px * px + py * py >= SPAWN_SAFE_RADIUS * SPAWN_SAFE_RADIUS
        and shape_obj.theme_at(px, py) == theme then
        chunks[#chunks + 1] = { x = cx, y = cy }
      end
    end
  end
  return chunks
end

local function find_land_position(surface, name, center, radius)
  local pos = surface.find_non_colliding_position(name, center, radius, 0.5)
  if pos then
    return pos
  end
  pos = surface.find_non_colliding_position("character", center, radius, 0.5)
  if pos then
    return pos
  end
  local tile = surface.get_tile(floor(center.x), floor(center.y))
  if tile and tile.valid and tile.name ~= "out-of-map" and tile.name ~= "water" and tile.name ~= "deepwater" then
    return center
  end
  return nil
end

local function demolisher_name(distance)
  if distance < 400 then
    return "small-demolisher"
  elseif distance < 650 then
    return "medium-demolisher"
  end
  return "big-demolisher"
end

------------------------------------------------------------------------
-- 祝融地形：领地与撼地虫
------------------------------------------------------------------------
local function ensure_vulcanus_territory(surface, state, shape_obj, cellx, celly)
  local ok, distance = cell_eligible(shape_obj, cellx, celly, "vulcanus")
  if not ok then
    return
  end

  -- 只按固定锚点区块判断是否已建领地，与哪个区块先生成无关。
  local anchor = cell_anchor_position(cellx, celly)
  local existing = surface.get_territory_for_chunk({ x = floor(anchor.x / 32), y = floor(anchor.y / 32) })
  if existing and existing.valid then
    return
  end

  local chunks = cell_chunks_for_theme(shape_obj, cellx, celly, "vulcanus")
  if #chunks == 0 then
    return
  end

  local territory = surface.create_territory { chunks = chunks }
  if not territory or not territory.valid then
    return
  end
  pcall(function()
    territory.visibility_condition = "always"
  end)
  local path = territory.get_patrol_path()
  if not path or #path == 0 then
    pcall(function()
      territory.regenerate_patrol_path()
    end)
  end

  local unit_name = demolisher_name(distance)
  -- 在锚点区块内按格哈希取固定落点，碰撞查询只涉及已完整生成的同一区块，各端一致。
  local seed = state.seed or 1
  local center = {
    x = anchor.x + (hash01(seed, cellx, celly, 501) - 0.5) * 12,
    y = anchor.y + (hash01(seed, cellx, celly, 502) - 0.5) * 12,
  }
  local pos = find_land_position(surface, unit_name, center, 6) or anchor
  local unit = surface.create_segmented_unit {
    name = unit_name,
    position = pos,
    force = "enemy",
    territory = territory,
  }
  if unit then
    state.demolisher_units = (state.demolisher_units or 0) + 1
  end
end

------------------------------------------------------------------------
-- 句芒地形：五足虫群落（无虫巢）
------------------------------------------------------------------------
local function pick_pentapod_size(distance, roll)
  if distance < 400 then
    return roll < 0.65 and "small" or "medium"
  elseif distance < 650 then
    if roll < 0.3 then
      return "small"
    elseif roll < 0.75 then
      return "medium"
    end
    return "big"
  end
  return roll < 0.4 and "medium" or "big"
end

local function spawn_pentapod_colony(surface, state, shape_obj, distance, cellx, celly)
  local seed = state.seed or 1
  local center = cell_anchor_position(cellx, celly)
  local kinds = { "wriggler", "strafer", "stomper" }
  local count = 4 + floor(hash01(seed, cellx, celly, 23) * 3)
  local spawned = 0
  for i = 1, count do
    local kind = kinds[((i - 1) % #kinds) + 1]
    local size_roll = hash01(seed, cellx, celly, 100 + i * 7)
    local size = pick_pentapod_size(distance, size_roll)
    local name = size .. "-" .. kind .. "-pentapod"
    local angle = hash01(seed, cellx, celly, 200 + i * 3) * 2 * pi
    local radius = 4 + hash01(seed, cellx, celly, 300 + i * 5) * 8
    local target = {
      x = center.x + cos(angle) * radius,
      y = center.y + sin(angle) * radius,
    }
    local function valid_position(candidate)
      if not candidate or shape_obj.theme_at(candidate.x, candidate.y) ~= "gleba" then
        return false
      end
      if candidate.x * candidate.x + candidate.y * candidate.y < SPAWN_SAFE_RADIUS * SPAWN_SAFE_RADIUS then
        return false
      end
      if kind == "stomper" then
        return candidate.x * candidate.x + candidate.y * candidate.y
          >= STOMPER_MIN_DISTANCE * STOMPER_MIN_DISTANCE
      end
      return true
    end
    local pos = surface.find_non_colliding_position(name, target, 4, 0.5)
    if not valid_position(pos) then
      pos = surface.find_non_colliding_position(name, center, 8, 0.5)
    end
    if valid_position(pos) then
      local unit = surface.create_entity { name = name, position = pos, force = "enemy" }
      if unit then
        spawned = spawned + 1
      end
    end
  end
  return spawned
end

local waves = {
  { theme = "vulcanus", terrain = "祝融", enemy = "撼地虫" },
  { theme = "gleba", terrain = "句芒", enemy = "五足虫" },
}
local MINUTE = 60 * 60
local DELAY = 10 * MINUTE

function Enemies.init(state)
  state.waves = {}
  for _, def in ipairs(waves) do
    state.waves[def.theme] = { cells = {} }
  end
end

local function spawn_cell(surface, state, shape, theme, cell)
  if theme == "vulcanus" then
    ensure_vulcanus_territory(surface, state, shape, cell.x, cell.y)
  else
    local _, distance = cell_eligible(shape, cell.x, cell.y, theme)
    spawn_pentapod_colony(surface, state, shape, distance, cell.x, cell.y)
  end
end

-- 只登记已铺好地形的锚点。虚空、远程探图和排队中的污染区块不参与补刷。
function Enemies.on_chunk_ready(surface, left, shape, state)
  if not state or surface.name ~= Rules.SURFACE then return end
  local cx, cy = floor(left.x / 32), floor(left.y / 32)
  local x, y = cell_of_chunk(cx, cy)
  local ax, ay = anchor_chunk_of_cell(x, y)
  if cx ~= ax or cy ~= ay then return end
  local center = cell_anchor_position(x, y)
  local theme = shape.theme_at(center.x, center.y)
  local wave = state.waves[theme]
  if not wave or not cell_eligible(shape, x, y, theme) then return end
  local key = x .. "," .. y
  if wave.cells[key] then return end
  local cell = { x = x, y = y }
  wave.cells[key] = cell
  if wave.active then spawn_cell(surface, state, shape, theme, cell) end
end

local function ordered_cells(wave)
  local cells = {}
  for _, cell in pairs(wave.cells) do cells[#cells + 1] = cell end
  table.sort(cells, function(a, b)
    if a.x ~= b.x then return a.x < b.x end
    return a.y < b.y
  end)
  return cells
end

local function warn(def, seconds)
  game.print(string.format("[危险矿场] %d 秒后，%s将在地球的%s地形出现！建议尽快搬移该地形上的建筑，以免被毁。",
    seconds, def.enemy, def.terrain))
end

local function research_changed(event)
  local state = active_state()
  local tech = event.research
  if not state or tech.force ~= game.forces.player then return end
  for _, def in ipairs(waves) do
    if tech.name == "planet-discovery-" .. def.theme then
      local wave = state.waves[def.theme]
      if not tech.researched then
        wave.deadline = nil
      elseif not wave.active and not wave.deadline then
        wave.deadline = game.tick + DELAY
        warn(def, DELAY / 60)
      end
    end
  end
end

-- 用完成研究的实际 tick 计时。重连/读档不重排倒计时，两项研究各自独立。
function Enemies.tick(state, tick, shape)
  for _, def in ipairs(waves) do
    local wave = state.waves[def.theme]
    if wave.deadline then
      local remaining = wave.deadline - tick
      if remaining <= 0 then
        local surface = game.surfaces[Rules.SURFACE]
        local cells = ordered_cells(wave)
        wave.active, wave.deadline = true, nil
        for _, cell in ipairs(cells) do
          spawn_cell(surface, state, shape, def.theme, cell)
        end
        game.print(string.format("[危险矿场] 倒计时结束，地球的%s地形已开放%s生成！", def.terrain, def.enemy))
      elseif remaining < DELAY and remaining % MINUTE == 0 then
        warn(def, remaining / 60)
      end
    end
  end
end

Event.add(defines.events.on_research_finished, research_changed)
Event.add(defines.events.on_research_reversed, research_changed)

Enemies.STOMPER_MIN_DISTANCE = STOMPER_MIN_DISTANCE
Enemies.SPAWN_SAFE_RADIUS = SPAWN_SAFE_RADIUS

function Enemies.stomper_allowed_at(px, py)
  return px * px + py * py >= STOMPER_MIN_DISTANCE * STOMPER_MIN_DISTANCE
end

-- 按单位编号和领地锚点清理，避免依赖引擎枚举顺序。先移除守卫再清领地。
function Enemies.cleanup(state)
  local surface = game.surfaces[Rules.SURFACE]
  if not surface or not surface.valid then return end
  local units = surface.get_segmented_units()
  table.sort(units, function(a, b) return a.unit_number < b.unit_number end)
  for _, unit in ipairs(units) do
    if unit.valid then unit.destroy() end
  end
  for _, cell in ipairs(ordered_cells(state.waves.vulcanus)) do
    local x, y = anchor_chunk_of_cell(cell.x, cell.y)
    local territory = surface.get_territory_for_chunk({ x = x, y = y })
    if territory and territory.valid then territory.destroy() end
  end
end

return Enemies
