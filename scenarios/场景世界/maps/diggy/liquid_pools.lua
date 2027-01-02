-- Diggy：§2.9 五星静态液体取液池（Nauvis 湖泊 / Gleba 湿地 / Fulgora 油海 / Aquilo 氨海 / Vulcanus 熔岩取液池）。
-- 首开钩子用独立 Hash 流抽签 → 预检（不覆盖资源/特殊发现/无限矿/建筑/角色/已有液体/动态熔岩）→
-- 开圆腔室与四向干岸码头 → 写 21 格永久液体 → 记录 state.liquids.pools。
-- 静态池不扩散、不冷却、不进任务队列；液体格不计应力开放负载、不被塌方回填，动态熔岩不流入。
local Rules = require("maps.diggy.rules")
local Hash = require("maps.diggy.hash")
local State = require("maps.diggy.state")
local Generator = require("maps.diggy.generator")
local Frontier = require("maps.diggy.frontier")
local Resources = require("maps.diggy.resources")
local Stress = require("maps.diggy.stress")

local LiquidPools = {}
local G = Rules.LIQUID_POOL
local EMPTY = {}

local function depth(x, y) return math.sqrt(x * x + y * y) end

-- 池体（21 格）与圆腔室（29 格）偏移，按 (dy,dx) 字典序固定；池体 ⊂ 腔室。
local function disc(radius2)
  local list, radius = {}, math.floor(math.sqrt(radius2))
  for dy = -radius, radius do
    for dx = -radius, radius do
      if dx * dx + dy * dy <= radius2 then list[#list + 1] = { dx = dx, dy = dy } end
    end
  end
  return list
end
LiquidPools.BODY = disc(G.BODY_RADIUS2)

local BODY_SET = {}
for _, p in ipairs(LiquidPools.BODY) do BODY_SET[p.dx .. "," .. p.dy] = true end
LiquidPools.BODY_SET = BODY_SET

--- 四个主方向干岸泵位 (0,±3)/(±3,0) 及朝向池体的 offshore-pump 方向。
--- 原版 offshore-pump 的 tile_buildability_rules 要求泵前方 3 宽×2 深为流体地皮，只有这四格满足；对角干岸不可放。
LiquidPools.PUMP_SPOTS = {
  { dx = 0, dy = -3, direction = defines.direction.south },
  { dx = 0, dy = 3, direction = defines.direction.north },
  { dx = 3, dy = 0, direction = defines.direction.west },
  { dx = -3, dy = 0, direction = defines.direction.east },
}

--- 腔室偏移：29 格圆腔室 + 四向干岸码头（每个泵位向岸外延伸 PIER_LENGTH 排、宽 2×PIER_HALF_WIDTH+1）。
--- offshore-pump 碰撞箱宽 1.2 格；泵位两侧与后方紧邻的前沿岩石/浮冰（big 类宽 2 格、huge 类宽 3 格）
--- 会挡住真实放置，码头让出这些干地后，生成完成即可直接放泵。PIER_* 为 nil 时只开 29 格圆腔室。
local function chamber_offsets()
  local list, seen = {}, {}
  for _, p in ipairs(disc(G.CHAMBER_RADIUS2)) do
    seen[p.dx .. "," .. p.dy] = true
    list[#list + 1] = p
  end
  local half, length = G.PIER_HALF_WIDTH, G.PIER_LENGTH
  if not half or not length or half < 0 or length < 1 then return list end
  local base = math.floor(math.sqrt(G.CHAMBER_RADIUS2))
  for _, axis in ipairs({ { 0, -1 }, { 0, 1 }, { 1, 0 }, { -1, 0 } }) do
    for along = base, base + length - 1 do
      for lateral = -half, half do
        local dx, dy = axis[1] * along + axis[2] * lateral, axis[2] * along + axis[1] * lateral
        local key = dx .. "," .. dy
        if not seen[key] then
          seen[key] = true
          list[#list + 1] = { dx = dx, dy = dy }
        end
      end
    end
  end
  return list
end
LiquidPools.CHAMBER = chamber_offsets()

local function pool_list(state)
  local liquids = state and state.liquids
  return liquids and liquids.pools or EMPTY
end
LiquidPools.pool_list = pool_list

--- 该格是否属于 state.liquids.pools 记录的静态池（供熔岩泵豁免；state 缺省时返回 false = 保守禁泵）。
function LiquidPools.is_static_tile(state, surface_name, x, y)
  local key = State.tile_key(x, y)
  for _, pool in pairs(pool_list(state)) do
    if pool.surface_name == surface_name and pool.tiles[key] then return true end
  end
  return false
end

--- 同表面静态池中心与 (x,y) 距离 < radius 时返回该池，否则 nil。
function LiquidPools.pool_near(state, surface_name, x, y, radius)
  for _, pool in pairs(pool_list(state)) do
    if pool.surface_name == surface_name then
      local dx, dy = pool.x - x, pool.y - y
      if dx * dx + dy * dy < radius * radius then return pool end
    end
  end
  return nil
end

--- Vulcanus 动态熔岩池（state.lava.pools 中 active）中心距离 <= radius 时返回该池。
local function active_lava_near(state, x, y, radius)
  local lava = state and state.lava
  for _, pool in pairs(lava and lava.pools or EMPTY) do
    if pool.active and pool.surface_name == "vulcanus" then
      local dx, dy = pool.x - x, pool.y - y
      if dx * dx + dy * dy <= radius * radius then return pool end
    end
  end
  return nil
end
LiquidPools.active_lava_near = active_lava_near

--- 纯函数：首开 (x,y) 是否命中静态池（只读 state；实体/地皮预检在 start_pool）。
--- 顺序：配置与深度门槛 → 独立 Hash 流抽签 → 同表面静态池间距 → 本格无待开凿蛇形洞/房间任务 →
--- Vulcanus 额外要求与动态熔岩池中心保持 LAVA_CLEARANCE。
function LiquidPools.plan(state, surface_name, x, y)
  local cfg = Rules.LIQUID_POOLS[surface_name]
  if not state or not cfg then return nil end
  if depth(x, y) < cfg.min_depth then return nil end
  if Hash.unit(state.seed, surface_name, x, y, "liquid-pool-chance") >= cfg.chance then return nil end
  if LiquidPools.pool_near(state, surface_name, x, y, cfg.spacing) then return nil end
  local jobs = state.jobs
  if jobs and jobs.carves_index and jobs.carves_index[surface_name .. ":" .. State.tile_key(x, y)] then return nil end
  if surface_name == "vulcanus" and active_lava_near(state, x, y, G.LAVA_CLEARANCE) then return nil end
  return { x = x, y = y, tile = cfg.tile }
end

--- 与矩形区域相交的实体（find_entities_filtered 的 area 按碰撞箱求交）。
local function entities_in_rect(surface, x0, y0, x1, y1)
  return surface.find_entities_filtered { area = { { x0, y0 }, { x1, y1 } } }
end

--- 池体格是否被实体占用：与 Lava.convert_tile / Stress.fill_tile / Resources.reveal 一致，按实体中心落在本格归属。
--- 邻格前沿岩石/树的碰撞箱伸进本格不算本格被占（开池不动其他未开格的覆盖物；原生覆盖物岩石允许悬在池缘）。
--- 例外：非岩石/矿/物品的跨格大型建筑（碰撞箱压进池体格）也算占用，避免把液体铺到玩家建筑底下。
--- 该 simple-entity 是否为 Frontier 登记的覆盖物（避免按 userdata 键查表漏配）。
local function is_cover_entity(ss, e)
  local px, py = e.position.x, e.position.y
  for _, record in ipairs(ss.covers[State.tile_key(math.floor(px), math.floor(py))] or EMPTY) do
    if record.name == e.name and record.px and math.abs(record.px - px) < 0.001 and math.abs(record.py - py) < 0.001 then
      return true
    end
  end
  return false
end

local function body_occupants(surface, ss, tx, ty)
  local n = 0
  for _, e in ipairs(entities_in_rect(surface, tx + 0.02, ty + 0.02, tx + 0.98, ty + 0.98)) do
    if e.valid then
      -- 非覆盖物的碎石（如前沿 fulgurite 墙 created_effect 散落的小石）在建池清理阶段一并清除，不作为阻挡。
      local clearable_debris = e.type == "simple-entity" and not is_cover_entity(ss, e)
      local centered = math.floor(e.position.x) == tx and math.floor(e.position.y) == ty
      if not clearable_debris and (centered or (e.type ~= "simple-entity" and e.type ~= "resource" and e.type ~= "item-entity" and e.type ~= "tree")) then
        n = n + 1
      end
    end
  end
  -- 地面掉落物品无碰撞箱，另按格中心半径补查一次。
  n = n + #surface.find_entities_filtered { type = "item-entity", position = { x = tx + 0.5, y = ty + 0.5 }, radius = 0.75 }
  return n
end

--- 预检：返回 true 或 nil, 原因。此阶段不得修改任何地皮、实体或状态。
function LiquidPools.precheck(state, surface, x, y)
  local ss = state and state.surfaces[surface.name]
  if not ss then return nil, "no-surface-state" end
  Generator.ensure_generated_at(surface, x - 5, y - 5)
  Generator.ensure_generated_at(surface, x + 5, y + 5)
  -- 池体：任何格不得已是液体；已开格必须是空干地板（无覆盖物、无实体）；
  -- 未开格不得有计划资源（矿/特殊发现/无限矿），避免把资源埋进池底。
  for _, p in ipairs(LiquidPools.BODY) do
    local tx, ty = x + p.dx, y + p.dy
    local tile = surface.get_tile(tx, ty)
    if tile.valid and Rules.LIQUID_TILES[tile.name] then return nil, "body-liquid" end
    if State.is_opened(ss, tx, ty) then
      if State.cover_count(ss, tx, ty) > 0 then return nil, "body-cover" end
      if body_occupants(surface, ss, tx, ty) > 0 then return nil, "body-entity" end
    elseif Resources.resource_planned(state, surface.name, tx, ty) then
      return nil, "body-resource"
    end
  end
  -- Vulcanus：腔室外扩 1 格内不得有动态熔岩格（静态池与动态池互不邻接）。
  if surface.name == "vulcanus" then
    for dy = -4, 4 do
      for dx = -4, 4 do
        local tile = surface.get_tile(x + dx, y + dy)
        if tile.valid and (tile.name == "lava" or tile.name == "lava-hot") then return nil, "lava-near" end
      end
    end
  end
  -- 四个主方向泵位至少一个可用：已开格不得有覆盖物/实体（原版允许在资源格上放 offshore-pump，资源不算阻挡）；
  -- 未开格开凿后即为空干地板，码头保证两侧净空。
  local free_spots = 0
  for _, spot in ipairs(LiquidPools.PUMP_SPOTS) do
    local tx, ty = x + spot.dx, y + spot.dy
    if State.is_opened(ss, tx, ty) then
      if State.cover_count(ss, tx, ty) == 0 and body_occupants(surface, ss, tx, ty) == 0 then
        free_spots = free_spots + 1
      end
    else
      free_spots = free_spots + 1
    end
  end
  if free_spots == 0 then return nil, "no-pump-spot" end
  return true
end

--- 开腔室（不触发首开钩子）、写池体并登记状态。预检失败返回 nil, 原因，且不改动任何东西。
function LiquidPools.start_pool(state, surface, x, y)
  if not state or not surface or not surface.valid then return nil, "no-surface" end
  local cfg = Rules.LIQUID_POOLS[surface.name]
  if not cfg then return nil, "no-config" end
  local ss = state.surfaces[surface.name]
  if not ss then return nil, "no-surface-state" end
  local ok, reason = LiquidPools.precheck(state, surface, x, y)
  if not ok then return nil, reason end

  -- 开腔室：未开格按固定顺序批量开凿（不递归触发宝箱/蛇洞/刷怪/新池）；池体格跳过资源显影。
  local coords, skip_reveal = {}, {}
  for _, p in ipairs(LiquidPools.CHAMBER) do
    local tx, ty = x + p.dx, y + p.dy
    if not State.is_opened(ss, tx, ty) then coords[#coords + 1] = { x = tx, y = ty } end
    if BODY_SET[p.dx .. "," .. p.dy] then skip_reveal[State.tile_key(tx, ty)] = true end
  end
  if #coords > 0 then Frontier.open_carved_tiles(state, surface, coords, skip_reveal) end

  -- 写池体：一次性覆盖为液体地皮；不删除任何实体（预检保证池体无实体）。
  local tiles, record = {}, {}
  for _, p in ipairs(LiquidPools.BODY) do
    local tx, ty = x + p.dx, y + p.dy
    tiles[#tiles + 1] = { name = cfg.tile, position = { x = tx, y = ty } }
    record[State.tile_key(tx, ty)] = cfg.tile
  end
  surface.set_tiles(tiles, true, false)
  for _, p in ipairs(LiquidPools.BODY) do
    Stress.invalidate(surface, x + p.dx, y + p.dy, Rules.STRESS.BASE_RADIUS)
  end

  if not state.liquids then state.liquids = { pools = {}, next_id = 0 } end
  if not state.liquids.pools then state.liquids.pools = {} end
  local id = (state.liquids.next_id or 0) + 1
  state.liquids.next_id = id
  local pool = {
    id = id, surface_name = surface.name, tile = cfg.tile, x = x, y = y,
    tiles = record, created_tick = game.tick,
  }
  state.liquids.pools[id] = pool
  ss.stats.liquid_pools_created = (ss.stats.liquid_pools_created or 0) + 1
  ss.stats.liquid_tiles_created = (ss.stats.liquid_tiles_created or 0) + #LiquidPools.BODY

  -- 修剪腔室外围（含码头与新增前沿墙周边）失效覆盖物记录，避免个别覆盖物被相邻造墙/开格误删后残留无效记录。
  for dy = -6, 6 do
    for dx = -6, 6 do
      Frontier.prune_invalid_covers_near(state, surface, x + dx, y + dy)
    end
  end

  -- 清理开凿期间新生成的非覆盖物碎石：例如前沿 fulgurite 墙的 created_effect 会在腔室/干岸散出 fulgurite-small，
  -- 这些小石（simple-entity）会让干岸 offshore-pump 放不下去。只清中立阵营、非 Frontier 登记的覆盖物实体，
  -- 不动玩家建筑/角色/矿/物品，也不改其他格的覆盖物台账。
  for _, q in ipairs(LiquidPools.CHAMBER) do
    local tx, ty = x + q.dx, y + q.dy
    for _, e in ipairs(entities_in_rect(surface, tx + 0.02, ty + 0.02, tx + 0.98, ty + 0.98)) do
      if e.valid and e.type == "simple-entity" and e.force and e.force.name == "neutral" and not is_cover_entity(ss, e) then
        e.destroy()
      end
    end
  end

  -- 生成后核对：四个主方向泵位中可放 offshore-pump 的数量（仅碰撞检查；真实放置规则由 check 测试核对）。
  local placeable = 0
  for _, spot in ipairs(LiquidPools.PUMP_SPOTS) do
    if surface.can_place_entity {
      name = "offshore-pump", position = { x = x + spot.dx + 0.5, y = y + spot.dy + 0.5 },
      direction = spot.direction, force = game.forces.player,
    } then placeable = placeable + 1 end
  end
  pool.placeable_pumps = placeable
  log(string.format("[diggy] 静态液体池 %s id=%d at %d,%d tile=%s chamber=%d pumps=%d/4",
    surface.name, id, x, y, cfg.tile, #LiquidPools.CHAMBER, placeable))
  return pool
end

--- 首开钩子：抽签命中才建池；建池出错只记日志，绝不打断首开事务。
function LiquidPools.on_first_open(state, surface, x, y)
  if not LiquidPools.plan(state, surface.name, x, y) then return end
  local ok, pool, reason = pcall(LiquidPools.start_pool, state, surface, x, y)
  if not ok then
    log("[diggy] 静态液体池创建失败 " .. surface.name .. " " .. x .. "," .. y .. "：" .. tostring(pool))
  elseif not pool then
    log("[diggy] 静态液体池预检放弃 " .. surface.name .. " " .. x .. "," .. y .. "：" .. tostring(reason))
  end
end

return LiquidPools
