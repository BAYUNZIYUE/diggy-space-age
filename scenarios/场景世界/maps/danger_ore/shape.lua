-- 危险矿场主图形状生成（纯函数，可在重建或读档时用同一种子重建）。
local b = require("maps.danger_ore.lib.builders")
local Perlin = require("maps.danger_ore.lib.perlin_noise")
local mathx = require("maps.danger_ore.lib.math")
local Rules = require("maps.danger_ore.rules")

local floor, sqrt, max, min, abs = math.floor, math.sqrt, math.max, math.min, math.abs
local pi = math.pi
local inv_pi = 1 / pi
local atan2 = mathx.atan2
local binary_search = table.binary_search
local bnot = bit32.bnot

local Shape = {}

local THEME_BY_NAME = {}
for _, theme in ipairs(Rules.THEMES) do
  THEME_BY_NAME[theme.name] = theme
end

local HASH_MOD = 2147483647

local function bitmix(seed, rx, ry, i, k)
  local h = math.floor(tonumber(seed) or 1) % HASH_MOD
  local mix = (rx * 73856093 + ry * 19349663 + i * 83492791 + k * 2654435761) % HASH_MOD
  if mix < 0 then
    mix = mix + HASH_MOD
  end
  h = (h * 1103515245 + mix + 12345) % HASH_MOD
  h = (h * 1103515245 + 12345) % HASH_MOD
  return h / HASH_MOD
end

local function make_solid_patch(ratios, seed)
  local weighted = b.prepare_weighted_array(ratios)
  local total = weighted.total
  return function(x, y, world)
    local noise = Perlin.noise(x / 24, y / 24, seed)
    if noise <= 0.50 then
      return nil
    end
    local i = world.random() * total
    local index = binary_search(weighted, i)
    if index < 0 then
      index = bnot(index)
    end
    local resource = ratios[index].resource
    local entity = resource(x, y, world)
    if entity then
      entity.enable_tree_removal = false
    end
    return entity
  end
end

local function make_resource_patch(scale, threshold, resource_fn, seed)
  return function(x, y, world)
    if Perlin.noise(x * scale, y * scale, seed) > threshold then
      return resource_fn(x, y, world)
    end
    return nil
  end
end

local SULFUR_REGION_SIZE = 900
local SULFUR_CANDIDATES = 9
local SULFUR_MIN_SPACING = 128
local SULFUR_SIZE_FACTOR = 1 / 3

local function build_region_spots(seed, rx, ry)
  local region_size = SULFUR_REGION_SIZE
  local spots = {}
  for i = 1, SULFUR_CANDIDATES do
    local u = 0.08 + 0.84 * bitmix(seed, rx, ry, i, 1)
    local v = 0.08 + 0.84 * bitmix(seed, rx, ry, i, 2)
    local cx = (rx + u) * region_size
    local cy = (ry + v) * region_size
    local ok = true
    for j = 1, #spots do
      local dx = spots[j].x - cx
      local dy = spots[j].y - cy
      if dx * dx + dy * dy < SULFUR_MIN_SPACING * SULFUR_MIN_SPACING then
        ok = false
        break
      end
    end
    if ok then
      local d = sqrt(cx * cx + cy * cy)
      local radius = SULFUR_SIZE_FACTOR * min(1.2, max(1, d / 4000)) * 25
      spots[#spots + 1] = { x = cx, y = cy, radius = radius }
    end
  end
  return spots
end

-- 原版祝融 DLC 风格的硫酸泉泉群（size 参数 1/3、频率/富裕 100%、上限概率不超原版）。
local function make_sulfur_layer(seed)
  local region_size = SULFUR_REGION_SIZE
  local patch_seed = seed * 31 + 17
  local cache = {}

  local function region_spots(rx, ry)
    local key = rx .. "," .. ry
    local spots = cache[key]
    if spots then
      return spots
    end
    spots = build_region_spots(seed, rx, ry)
    cache[key] = spots
    return spots
  end

  local function best_probability(px, py)
    local rx = floor(px / region_size)
    local ry = floor(py / region_size)
    local patches = 0.8 * abs(Perlin.noise(px / 3, py / 3, patch_seed))
    local best = 0
    local function consider(cx, cy, radius)
      local dx = px - cx
      local dy = py - cy
      local d2 = dx * dx + dy * dy
      if d2 >= radius * radius then
        return
      end
      local region = 1 - sqrt(d2) / radius
      local patchy = (1 + region) * (0.5 + 0.5 * patches) - 1
      if patchy > 0 then
        -- 分布频率 200%（原版默认频率 100% 的 2 倍）；大小仍为 1/3、富裕 100%。
        local prob = 0.05 * (1 + 2 * patchy)
        if prob > best then
          best = prob
        end
      end
    end
    local function scan(grx, gry)
      local spots = region_spots(grx, gry)
      for i = 1, #spots do
        local s = spots[i]
        consider(s.x, s.y, s.radius)
      end
    end
    scan(rx, ry)
    local x_in = px - rx * region_size
    local y_in = py - ry * region_size
    local edge = 12
    if x_in < edge then scan(rx - 1, ry) end
    if x_in > region_size - edge then scan(rx + 1, ry) end
    if y_in < edge then scan(rx, ry - 1) end
    if y_in > region_size - edge then scan(rx, ry + 1) end
    if x_in < edge and y_in < edge then scan(rx - 1, ry - 1) end
    if x_in < edge and y_in > region_size - edge then scan(rx - 1, ry + 1) end
    if x_in > region_size - edge and y_in < edge then scan(rx + 1, ry - 1) end
    if x_in > region_size - edge and y_in > region_size - edge then scan(rx + 1, ry + 1) end
    return best
  end

  return function(x, y, world)
    local px = world.x + 0.5
    local py = world.y + 0.5
    local prob = best_probability(px, py)
    if prob <= 0 or world.random() >= prob then
      return nil
    end
    local d = sqrt(px * px + py * py)
    local amount = (0.5 + world.random() * 0.5) * 80000 * 40 * (6 + d / 10000) * 3
    return { name = "sulfuric-acid-geyser", amount = floor(amount) }
  end
end

local function coal_amount(x, y)
  local r = sqrt(x * x + y * y)
  if r < 256 then
    return (40 + 0.15 * (r - 128)) / 2
  elseif r < 512 then
    return (59 + 0.08 * (r - 256)) / 2
  elseif r < 1024 then
    return (80 + 0.04 * (r - 512)) / 2
  end
  return 50
end

-- 每个 80 格区域只生成一种果土。圆环面积约占 4.3%，两个环之间留出普通地形。
-- 按世界坐标选中心，跨区块加载仍是同一圈。缓存仅加速计算，不影响生成顺序。
local function gleba_land(base, seed, water)
  local cache = {}
  local function choose(rx, ry)
    local ring = {rx=rx, ry=ry}
    for i=1,4 do
      local cx = rx*80 + 20 + floor(bitmix(seed, rx, ry, i, 211) * 40)
      local cy = ry*80 + 20 + floor(bitmix(seed, rx, ry, i, 212) * 40)
      local clear = cx*cx + cy*cy > 142*142
      if clear then
        for dx=-13,13 do
          for dy=-13,13 do
            local d2 = dx*dx + dy*dy
            if d2 >= 81 and d2 <= 169 and water(cx+dx+0.5, cy+dy+0.5) then
              clear = false
              break
            end
          end
          if not clear then break end
        end
      end
      if clear then
        ring.x, ring.y = cx, cy
        ring.soil = (rx+ry+seed)%2 == 0 and "natural-yumako-soil" or "natural-jellynut-soil"
        break
      end
    end
    return ring
  end
  return function(x, y, world)
    local rx, ry = floor(x/80), floor(y/80)
    local key = rx%8 + 8*(ry%8)
    local ring = cache[key]
    if not ring or ring.rx ~= rx or ring.ry ~= ry then
      ring = choose(rx, ry)
      cache[key] = ring
    end
    if ring.x then
      local dx, dy = world.x-ring.x, world.y-ring.y
      local d2 = dx*dx + dy*dy
      if d2 >= 81 and d2 <= 169 then return ring.soil end
    end
    local tile = base(x,y)
    -- 只替换原果土的两个噪声区间，其他地表不挪位。
    if tile == "natural-yumako-soil" then return "midland-yellow-crust-4" end
    if tile == "natural-jellynut-soil" then return "lowland-red-vein" end
    return tile
  end
end

-- 重新构建形状；theme_order 是已按种子洗牌好的 4 个主题名。
function Shape.build(seed, theme_order)
  local seed_count = 0
  local function next_seed()
    seed_count = seed_count + 1
    return (tonumber(seed) or 1) * seed_count
  end

  -- 1) 外围水
  local water_seed = next_seed()
  local no_water_shape = b.circle(102)
  local function water_shape(x, y, world)
    if no_water_shape(x, y, world) then
      return false
    end
    local noise = Perlin.noise(x / 96, y / 96, water_seed)
    if noise >= 0.45 then
      return "deepwater"
    elseif noise >= 0.40 then
      return "water"
    end
    return false
  end

  -- 2) 地表贴图噪声
  local tile_seed = next_seed()
  local function tile_builder(tiles)
    local half = #tiles / 2
    return function(x, y)
      local noise = Perlin.noise(x / 64, y / 64, tile_seed)
      local index = floor((noise + 1) * half + 1)
      if index < 1 then index = 1 elseif index > #tiles then index = #tiles end
      return tiles[index]
    end
  end

  local mixed_amount = b.exponential_value(0, 1.5, 1.7)
  local iron_ratios = {
    { resource = b.resource(b.full_shape, "iron-ore", mixed_amount), weight = 80 },
    { resource = b.resource(b.full_shape, "copper-ore", mixed_amount), weight = 0 },
    { resource = b.resource(b.full_shape, "stone", mixed_amount), weight = 40 },
  }
  local copper_ratios = {
    { resource = b.resource(b.full_shape, "iron-ore", mixed_amount), weight = 0 },
    { resource = b.resource(b.full_shape, "copper-ore", mixed_amount), weight = 80 },
    { resource = b.resource(b.full_shape, "stone", mixed_amount), weight = 40 },
  }

  local common_layers = {
    make_solid_patch(iron_ratios, next_seed()),
    make_solid_patch(copper_ratios, next_seed()),
  }
  -- 独立噪声和逐格抽签，不改变旧矿层的种子序号或区块随机序列。
  local mixed_coal = make_resource_patch(1/24, 0.50, function(_, _, world)
    local wx, wy = world.x, world.y
    local name = bitmix(seed, wx, wy, 1, 310) < 2/3 and "coal" or "stone"
    return {name=name, amount=mixed_amount(wx, wy), enable_tree_removal=false}
  end, seed*3 + 119)
  local function scaled_euclidean_value(base, mult, factor)
    local fn = b.euclidean_value(base, mult)
    return function(wx, wy)
      return fn(wx, wy) * factor
    end
  end

  local tungsten_amount = b.euclidean_value(100, 25)
  local calcite_amount = b.euclidean_value(100, 5)
  local tungsten_resource = b.resource(b.full_shape, "tungsten-ore", tungsten_amount)
  local calcite_resource = b.resource(b.full_shape, "calcite", calcite_amount)
  -- 钨矿、方解石分布概率翻倍（覆盖率约 0.34%→0.67%、0.19%→0.39%）。
  local tungsten_layer = make_resource_patch(1 / 48, 0.602, tungsten_resource, next_seed())
  -- 铀矿富裕 ×5；废料总面积约为此前 2 倍（阈值 0.62→0.579，覆盖率约 0.51%→1.0%），富裕 ×8。
  local uranium_layer = make_resource_patch(1 / 48, 0.66,
    b.resource(b.full_shape, "uranium-ore", scaled_euclidean_value(100, 10, 5)), next_seed())
  local calcite_layer = make_resource_patch(1 / 48, 0.627, calcite_resource, next_seed())
  local scrap_layer = make_resource_patch(1 / 36, 0.579,
    b.resource(b.full_shape, "scrap", scaled_euclidean_value(100, 80, 8)), next_seed())

  -- 初始 512×512 的祝融地形保底一块钨矿和一块方解石（不依赖 Perlin 概率，避免开局扇区不刷）。
  local VULCANUS_DIRS = { { -1, 1 }, { 1, 1 }, { 1, -1 }, { -1, -1 } }
  local vulcanus_dir = VULCANUS_DIRS[1]
  for i, name in ipairs(theme_order) do
    if name == "vulcanus" then
      vulcanus_dir = VULCANUS_DIRS[i] or VULCANUS_DIRS[1]
      break
    end
  end
  local function is_initial_land(tx, ty)
    local px, py = tx + 0.5, ty + 0.5
    if px * px + py * py <= 160 * 160 then
      return false
    end
    if math.abs(px) > 240 or math.abs(py) > 240 then
      return false
    end
    if tx * vulcanus_dir[1] <= 0 or ty * vulcanus_dir[2] <= 0 then
      return false
    end
    return water_shape(px, py, { x = tx, y = ty }) == false
  end
  local function find_initial_anchor(target_x, target_y)
    for r = 0, 40, 4 do
      local offsets = r == 0 and { { 0, 0 } } or {
        { r, 0 }, { -r, 0 }, { 0, r }, { 0, -r },
        { r, r }, { r, -r }, { -r, r }, { -r, -r },
      }
      for _, off in ipairs(offsets) do
        local tx, ty = target_x + off[1], target_y + off[2]
        if is_initial_land(tx, ty) then
          return { x = tx, y = ty }
        end
      end
    end
    return { x = target_x, y = target_y }
  end
  local GUARANTEE_RADIUS = 5
  local tungsten_anchor = find_initial_anchor(vulcanus_dir[1] * 190, vulcanus_dir[2] * 110)
  local calcite_anchor = find_initial_anchor(vulcanus_dir[1] * 110, vulcanus_dir[2] * 190)
  local function make_guaranteed_patch(anchor, name, amount_fn)
    local r2 = GUARANTEE_RADIUS * GUARANTEE_RADIUS
    return function(x, y, world)
      local dx = world.x - anchor.x
      local dy = world.y - anchor.y
      if dx * dx + dy * dy <= r2 then
        return { name = name, amount = amount_fn(world.x, world.y) }
      end
    end
  end
  local guaranteed_tungsten_layer = make_guaranteed_patch(tungsten_anchor, "tungsten-ore", tungsten_amount)
  local guaranteed_calcite_layer = make_guaranteed_patch(calcite_anchor, "calcite", calcite_amount)
  local sulfur_layer = make_sulfur_layer(next_seed())

  -- 3) 树：去掉会触发科技点亮的树名；出生点中心附近留空，保证市场与油井可放置。
  local trees_seed = next_seed()
  local tree_names = Rules.TREE_NAMES
  local tree_count = #tree_names
  local function trees_shape(x, y, world)
    local wx, wy = world.x or x, world.y or y
    if wx * wx + wy * wy < 24 * 24 then
      return nil
    end
    local noise = Perlin.noise(x / 64, y / 64, trees_seed)
    if noise < 0.3 or world.random() < 0.875 then
      return nil
    end
    return { name = tree_names[world.random(tree_count)] }
  end

  -- 4) 出生圈：半径 128 草地，中心十字通道切开的半径 14 水池
  local spawn_circle = b.circle(128)
  local spawn_water = b.change_tile(b.circle(14), true, "water")
  spawn_water = b.any { b.rectangle(32, 4), b.rectangle(4, 32), spawn_water }
  local spawn_start = b.if_else(spawn_water, spawn_circle)
  spawn_start = b.change_tile(spawn_start, true, "grass-1")
  spawn_start = b.change_map_gen_collision_tile(spawn_start, "water_tile", "grass-1")

  -- 5) 四主题扇区
  local coal_resource = b.resource(b.full_shape, "coal", coal_amount)
  local themes = {}
  local pattern = {}
  for i = 1, #theme_order do
    local name = theme_order[i]
    local def = THEME_BY_NAME[name]
    assert(def, "未知地形主题：" .. tostring(name))
    local land = tile_builder(def.tiles)
    if name == "gleba" then land = gleba_land(land, seed, water_shape) end
    local layers = {}
    if name == "vulcanus" then
      -- 保底矿优先于混矿与背景煤矿。
      layers[#layers + 1] = guaranteed_tungsten_layer
      layers[#layers + 1] = guaranteed_calcite_layer
    end
    for _, layer in ipairs(common_layers) do layers[#layers + 1] = layer end
    if name == "earth" then
      layers[#layers + 1] = uranium_layer
    elseif name == "vulcanus" then
      layers[#layers + 1] = tungsten_layer
      layers[#layers + 1] = calcite_layer
      layers[#layers + 1] = sulfur_layer
    elseif name == "fulgora" then
      layers[#layers + 1] = scrap_layer
    end
    layers[#layers + 1] = mixed_coal
    layers[#layers + 1] = coal_resource
    local ore_shape = b.any(layers)
    local theme_shape = b.apply_entity(land, ore_shape)
    themes[i] = { name = name, shape = theme_shape }
    pattern[i] = { shape = theme_shape, weight = 1 }
  end

  local weights = b.prepare_weighted_array(pattern)
  local sector_total = weights.total * 0.5

  local function sector_index(px, py)
    local angle = atan2(-py, px)
    local i = (angle * inv_pi + 1) * sector_total
    local index = binary_search(weights, i)
    if index < 0 then
      index = bnot(index)
    end
    if index < 1 then index = 1 elseif index > #themes then index = #themes end
    return index
  end

  local function theme_at(px, py)
    return themes[sector_index(px, py)].name
  end

  -- 四种地形共用同一分布，固定候选巢和噪声区散点分别减半。
  local enemy_seed = next_seed()
  local worm_names = Rules.WORM_NAMES
  local spawner_names = Rules.SPAWNER_NAMES
  local enemy_factor = 10 / (768 * 32)
  local function enemy_shape(x, y, world)
    local d = sqrt(world.x * world.x + world.y * world.y)
    if d < 64 then
      return nil
    end
    local random = world.random
    local cellx, celly = floor(world.x / 128), floor(world.y / 128)
    local ax = cellx * 128 + 64 + floor((bitmix(seed, cellx, celly, 1, 901) - 0.5) * 40)
    local ay = celly * 128 + 64 + floor((bitmix(seed, cellx, celly, 2, 902) - 0.5) * 40)
    if floor(world.x) == ax and floor(world.y) == ay then
      local px, py = ax + 0.5, ay + 0.5
      if px * px + py * py >= 160 * 160 and random() < 0.5
        and water_shape(px, py, { x = ax, y = ay }) == false then
        local kind = bitmix(seed, cellx, celly, 3, 903) < 0.5 and "biter-spawner" or "spitter-spawner"
        return { name = kind }
      end
    end
    local threshold = max(1 - d / 768, 0.3)
    if Perlin.noise(x / 32, y / 32, enemy_seed) <= threshold then
      return nil
    end
    local chance = min(1 / 6, d * enemy_factor) * 0.5
    if random() >= chance then return nil end
    if random(8) == 1 then
      local lvl
      if d < 400 then lvl = 1
      elseif d < 650 then lvl = 2
      elseif d < 900 then lvl = 3
      else lvl = 4 end
      local worm_id = d > 1000 and max(1, math.ceil((random() ^ (1000 / d)) * lvl)) or random(lvl)
      return { name = worm_names[worm_id] }
    end
    return { name = spawner_names[random(#spawner_names)] }
  end

  local ores = b.segment_weighted_pattern(pattern)
  local map = b.any { spawn_start, water_shape, ores }
  map = b.apply_entity(map, enemy_shape)
  map = b.apply_entity(map, trees_shape)
  map = b.fish(map, Rules.FISH_RATE)

  local api = {}
  api.seed = seed
  api.map = map
  api.theme_order = theme_order
  api.theme_at = theme_at
  api.in_spawn = function(px, py)
    return px * px + py * py < 128 * 128
  end
  api.water_at = function(px, py)
    local w = { x = floor(px), y = floor(py), surface = nil }
    return water_shape(px, py, w) ~= false
  end
  api.tree_names = tree_names
  api.ore_layers = {
    ["tungsten-ore"] = tungsten_layer,
    ["uranium-ore"] = uranium_layer,
    ["calcite"] = calcite_layer,
    ["scrap"] = scrap_layer,
    ["sulfuric-acid-geyser"] = sulfur_layer,
  }
  api.guaranteed = {
    tungsten = { x = tungsten_anchor.x, y = tungsten_anchor.y, radius = GUARANTEE_RADIUS },
    calcite = { x = calcite_anchor.x, y = calcite_anchor.y, radius = GUARANTEE_RADIUS },
  }
  return api
end

-- 供专项测试直接验证硫酸泉层与候选点（独立于当局地图种子）。
Shape.make_sulfur_layer = make_sulfur_layer
Shape.region_spots = build_region_spots
Shape.SULFUR_REGION_SIZE = SULFUR_REGION_SIZE

return Shape
