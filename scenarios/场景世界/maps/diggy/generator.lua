-- Diggy：表面参数、统一区块虚空化、出生洞地板与安全落点。
local Event = require("utils.event")
local Safety = require("nuclear_safety")
local Rules = require("maps.diggy.rules")
local Hash = require("maps.diggy.hash")
local State = require("maps.diggy.state")

local Generator = {}

local function chunk_left(value)
  return math.floor(value / Rules.CHUNK_SIZE) * Rules.CHUNK_SIZE
end

local function chunk_key_left(x, y)
  return State.chunk_key(math.floor(x / Rules.CHUNK_SIZE), math.floor(y / Rules.CHUNK_SIZE))
end

function Generator.configure_surface(state, name, surface)
  local saved = {
    map_gen_settings = surface.map_gen_settings,
    daytime = surface.daytime,
    freeze_daytime = surface.freeze_daytime,
    always_day = surface.always_day,
    peaceful_mode = surface.peaceful_mode,
  }
  state.saved_settings.surfaces[name] = saved

  local mgs = surface.map_gen_settings
  mgs.seed = state.seed
  mgs.autoplace_controls = {}
  mgs.default_enable_all_autoplace_controls = false
  mgs.autoplace_settings = {
    tile = { treat_missing_as_default = false, settings = {} },
    entity = { treat_missing_as_default = false, settings = {} },
    decorative = { treat_missing_as_default = false, settings = {} },
  }
  mgs.property_expression_names = {}
  mgs.cliff_settings = nil
  mgs.territory_settings = nil
  mgs.starting_area = 0
  mgs.peaceful_mode = false
  mgs.no_enemies_mode = false
  surface.map_gen_settings = mgs
  surface.peaceful_mode = false
  surface.always_day = false
  surface.daytime = 0.5
  surface.freeze_daytime = true
end

function Generator.restore_surface(state, name)
  local saved = state and state.saved_settings and state.saved_settings.surfaces[name]
  local surface = game.surfaces[name]
  if not saved or not surface or not surface.valid then return end
  surface.map_gen_settings = saved.map_gen_settings
  surface.always_day = saved.always_day
  surface.daytime = saved.daytime
  surface.freeze_daytime = saved.freeze_daytime
  surface.peaceful_mode = saved.peaceful_mode
end

function Generator.floor_tile(state, surface_name, x, y)
  local floors = Rules.THEMES[surface_name].floors
  local count = #floors
  -- 句芒：出生洞东西保底土斑优先，再用两条独立低频值噪声成片生成天然土；
  -- 同时过阈值取较大者（不重叠），未过阈值回退 4 种 midland/lowland 地皮。其它星球不变。
  if surface_name == "gleba" then
    local soil = Rules.GLEBA_SOIL
    for _, starter in ipairs(soil.STARTERS or {}) do
      local dx, dy = x - starter.x, y - starter.y
      if dx * dx + dy * dy <= starter.radius * starter.radius then return starter.name end
    end
    local yumako = Hash.noise2(state.seed, surface_name, x, y, soil.noise_scale, "soil-yumako")
    local jellynut = Hash.noise2(state.seed, surface_name, x, y, soil.noise_scale, "soil-jellynut")
    if yumako >= soil.yumako_threshold or jellynut >= soil.jellynut_threshold then
      if yumako >= jellynut then return "natural-yumako-soil" end
      return "natural-jellynut-soil"
    end
  end
  if count <= 1 then return floors[1] end
  -- 低频值噪声成片选地板变体（同一片区域同一色调），避免逐格随机导致棋盘格。
  local value = Hash.noise2(state.seed, surface_name, x, y, Rules.FLOOR_PATCH_SCALE, "floor")
  local index = math.floor(value * count) + 1
  if index > count then index = count end
  return floors[index]
end

local function clear_native_entities(surface, left_x, left_y)
  local area = { { left_x, left_y }, { left_x + Rules.CHUNK_SIZE, left_y + Rules.CHUNK_SIZE } }
  for _, entity in ipairs(surface.find_entities_filtered { area = area }) do
    local x, y = math.floor(entity.position.x), math.floor(entity.position.y)
    local centered_here = x >= left_x and x < left_x + Rules.CHUNK_SIZE and y >= left_y and y < left_y + Rules.CHUNK_SIZE
    if centered_here and entity.valid and entity.type ~= "character" and entity.force ~= game.forces.player then
      Safety.cool(entity)
      entity.destroy()
    end
  end
end

--- 所有新生成、提前生成和 charted/halo 区块都从这里登记；重复调用不重建。
function Generator.ensure_chunk(surface, left_x, left_y)
  local state = State.active(true)
  if not state or not surface or not surface.valid or not state.surfaces[surface.name] then return false end
  left_x, left_y = chunk_left(left_x), chunk_left(left_y)
  local ss = state.surfaces[surface.name]
  local key = chunk_key_left(left_x, left_y)
  if ss.built_chunks[key] then return false end
  ss.built_chunks[key] = true -- 先登记，避免生成/图表回调重入。

  clear_native_entities(surface, left_x, left_y)
  local tiles = {}
  for y = left_y, left_y + Rules.CHUNK_SIZE - 1 do
    for x = left_x, left_x + Rules.CHUNK_SIZE - 1 do
      tiles[#tiles + 1] = { name = "out-of-map", position = { x, y } }
    end
  end
  surface.set_tiles(tiles, true, false)
  return true
end

function Generator.ensure_generated_at(surface, x, y)
  local cx, cy = math.floor(x / Rules.CHUNK_SIZE), math.floor(y / Rules.CHUNK_SIZE)
  if not surface.is_chunk_generated({ cx, cy }) then
    surface.request_to_generate_chunks({ x = cx * 32 + 16, y = cy * 32 + 16 }, 0)
    surface.force_generate_chunk_requests()
  end
  Generator.ensure_chunk(surface, cx * 32, cy * 32)
end

function Generator.prepare_early_chunks(surface)
  local state = State.active(true)
  if not state then return 0 end
  local chunks = {}
  for chunk in surface.get_chunks() do
    if surface.is_chunk_generated(chunk) then
      chunks[#chunks + 1] = { x = chunk.x * 32, y = chunk.y * 32 }
    end
  end
  table.sort(chunks, function(a, b)
    if a.y ~= b.y then return a.y < b.y end
    return a.x < b.x
  end)
  for _, chunk in ipairs(chunks) do Generator.ensure_chunk(surface, chunk.x, chunk.y) end
  return #chunks
end

function Generator.generate_spawn_chunks(surface)
  Generator.prepare_early_chunks(surface)
  surface.request_to_generate_chunks({ 0, 0 }, 1)
  surface.force_generate_chunk_requests()
  -- force_generate 后已生成但未收到事件的区块也走同一路径。
  Generator.prepare_early_chunks(surface)
end

function Generator.build_spawn_terrain(surface, name)
  local state = State.active(true)
  local ss = state and state.surfaces[name]
  if not ss or ss.spawn_ready then return false end
  local radius = Rules.SPAWN_RADIUS[name]
  local tiles = {}
  for y = -radius, radius do
    for x = -radius, radius do
      if x * x + y * y < radius * radius then
        tiles[#tiles + 1] = { name = Generator.floor_tile(state, name, x, y), position = { x, y } }
        State.mark_opened(ss, x, y)
      end
    end
  end
  surface.set_tiles(tiles, true, false)

  if name == "nauvis" then
    local water = Rules.SPAWN_WATER
    local half = math.floor(water.size / 2)
    local pool = {}
    for y = water.y - half, water.y + half do
      for x = water.x - half, water.x + half do
        pool[#pool + 1] = { name = "water", position = { x, y } }
      end
    end
    surface.set_tiles(pool, true)
  end
  ss.spawn_ready = true
  return true
end

function Generator.spawn_allowed(x, y)
  local state = State.active(true)
  local surface = game.surfaces.nauvis
  if not state or not surface or not surface.valid then return false end
  if x * x + y * y >= Rules.SPAWN_RADIUS.nauvis ^ 2 then return false end
  if surface.get_tile(math.floor(x), math.floor(y)).name == "water" then return false end
  if (x - 0.5) ^ 2 + (y - 4.5) ^ 2 < 9 then return false end -- 市场与操作空间
  for _, patch in ipairs(Rules.SPAWN_PATCHES.nauvis) do
    if (x - patch.x) ^ 2 + (y - patch.y) ^ 2 <= (patch.radius + 1) ^ 2 then return false end
  end
  for _, p in ipairs(Rules.SPAWN_PILLARS) do
    if math.abs(x - (p[1] + 0.5)) < 1 and math.abs(y - (p[2] + 0.5)) < 1 then return false end
  end
  local chest = Rules.SPAWN_CHEST
  if math.abs(x - (chest.x + 0.5)) < 1 and math.abs(y - (chest.y + 0.5)) < 1 then return false end
  return true
end

--- 选择不与中央支柱/矿脉/市场/水池冲突的出生与重生位置。
--- 先尝试原点；若中央支柱占用 (0,0)，优先挪到相邻空格（本实现为 (0.5,1.5)）。
function Generator.find_safe_spawn(surface, name)
  local candidates = { { 0.5, 0.5 } }
  for radius = 1, 4 do
    candidates[#candidates + 1] = { 0.5, 0.5 + radius }
    candidates[#candidates + 1] = { 0.5 + radius, 0.5 }
    candidates[#candidates + 1] = { 0.5, 0.5 - radius }
    candidates[#candidates + 1] = { 0.5 - radius, 0.5 }
  end
  for _, point in ipairs(candidates) do
    local x, y = point[1], point[2]
    local allowed = name ~= "nauvis" or Generator.spawn_allowed(x, y)
    if allowed and surface.can_place_entity {
      name = "character", position = { x = x, y = y }, force = game.forces.player,
    } then
      return { x = x, y = y }
    end
  end
  return { x = 0.5, y = 0.5 }
end

local function on_chunk_generated(event)
  local surface = event.surface
  if not surface or not surface.valid then return end
  local state = State.active(true)
  if not state or not state.surfaces[surface.name] then return end
  Generator.ensure_chunk(surface, event.area.left_top.x, event.area.left_top.y)
end
Event.add(defines.events.on_chunk_generated, on_chunk_generated)

if defines.events.on_chunk_charted then
  Event.add(defines.events.on_chunk_charted, function(event)
    local surface = game.surfaces[event.surface_index]
    local state = State.active(true)
    if not surface or not surface.valid or not state or not state.surfaces[surface.name] or not event.area then return end
    local left, right = event.area.left_top, event.area.right_bottom
    local min_cx = math.floor(left.x / Rules.CHUNK_SIZE)
    local min_cy = math.floor(left.y / Rules.CHUNK_SIZE)
    local max_cx = math.floor((right.x - 1) / Rules.CHUNK_SIZE)
    local max_cy = math.floor((right.y - 1) / Rules.CHUNK_SIZE)
    for cy = min_cy, max_cy do
      for cx = min_cx, max_cx do
        Generator.ensure_chunk(surface, cx * Rules.CHUNK_SIZE, cy * Rules.CHUNK_SIZE)
      end
    end
  end)
end

return Generator
