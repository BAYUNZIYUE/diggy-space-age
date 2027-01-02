-- Diggy：坐标矿脉、特殊发现、出生保底与每星无限矿点。
local Rules = require("maps.diggy.rules")
local Hash = require("maps.diggy.hash")
local State = require("maps.diggy.state")
local Generator = require("maps.diggy.generator")

local Resources = {}

local function depth(x, y)
  return math.sqrt(x * x + y * y)
end

local function resource_scale(name)
  if name == "nauvis" then return 1, 1, 1 end
  local scale = Rules.ALIEN_RESOURCE_SCALE
  return scale.frequency, scale.size, scale.richness
end

local function eligible(entries, at_depth)
  local result = {}
  for _, entry in ipairs(entries) do
    if at_depth >= (entry.min_depth or 0) then result[#result + 1] = entry end
  end
  return result
end

--- 纯函数：同一 (run.seed, surface, x, y) 永远得到同一矿种与储量。
function Resources.ordinary_plan(state, surface_name, x, y, _selected)
  local theme = Rules.ORDINARY[surface_name]
  if not state or not theme then return nil end
  local frequency_scale, size_scale, richness_scale = resource_scale(surface_name)
  local cell_size = Rules.ORE.cell_size
  local cx0, cy0 = math.floor(x / cell_size), math.floor(y / cell_size)
  local best, best_score
  for cy = cy0 - 1, cy0 + 1 do
    for cx = cx0 - 1, cx0 + 1 do
      local active = Hash.unit(state.seed, surface_name, cx, cy, "ore-cell-frequency")
      if active < Rules.ORE.cell_probability * frequency_scale then
        local center_x = cx * cell_size + math.floor(Hash.unit(state.seed, surface_name, cx, cy, "ore-center-x") * cell_size)
        local center_y = cy * cell_size + math.floor(Hash.unit(state.seed, surface_name, cx, cy, "ore-center-y") * cell_size)
        local entries = eligible(theme, depth(center_x, center_y))
        if #entries > 0 then
          local radius_roll = Hash.unit(state.seed, surface_name, cx, cy, "ore-radius")
          local radius = (Rules.ORE.min_radius + (Rules.ORE.max_radius - Rules.ORE.min_radius) * radius_roll) * size_scale
          local noise = Hash.noise2(state.seed, surface_name, x, y, Rules.ORE.noise_scale * size_scale, "ore-edge")
          local effective_radius = math.max(0.65, radius * (0.78 + noise * 0.44))
          local dx, dy = x - center_x, y - center_y
          local score = math.sqrt(dx * dx + dy * dy) / effective_radius
          if score <= 1 and (not best_score or score < best_score) then
            local entry = Hash.weighted(entries, Hash.unit(state.seed, surface_name, cx, cy, "ore-kind"))
            local d = depth(x, y)
            local base = Rules.ORE.base_amount + Rules.ORE.depth_amount * d
            if entry.fluid then base = base * 1000 end
            local amount = math.max(1, math.floor(base * richness_scale + 0.5))
            best = { name = entry.name, amount = amount, cell_x = cx, cell_y = cy, radius = radius }
            best_score = score
          end
        end
      end
    end
  end
  return best
end

-- 特殊发现条目按是否带 extra_chance 拆成两条流：base（无 extra_chance）沿用旧算法，结果逐格不变；
-- extra 走独立 Hash 流，只在 base 未命中时按条目顺序再抽，因此不稀释 base 密度。
local special_base, special_extra = {}, {}
for surface_name, entries in pairs(Rules.SPECIALS) do
  special_base[surface_name], special_extra[surface_name] = {}, {}
  for _, entry in ipairs(entries) do
    local target = entry.extra_chance and special_extra[surface_name] or special_base[surface_name]
    target[#target + 1] = entry
  end
end

function Resources.special_plan(state, surface_name, x, y)
  local entries = Rules.SPECIALS[surface_name]
  if not state or not entries or depth(x, y) < 20 then return nil end
  local available = eligible(special_base[surface_name], depth(x, y))
  if #available > 0 and Hash.unit(state.seed, surface_name, x, y, "special-chance") < Rules.SPECIAL_CHANCE then
    local entry = available[Hash.index(state.seed, surface_name, x, y, "special-kind", #available)]
    return { name = entry.name, amount = entry.amount }
  end
  for _, entry in ipairs(special_extra[surface_name]) do
    if depth(x, y) >= (entry.min_depth or 0)
      and Hash.unit(state.seed, surface_name, x, y, "special-extra-" .. entry.name) < entry.extra_chance then
      return { name = entry.name, amount = entry.amount }
    end
  end
  return nil
end

function Resources.richness_example(surface_name, at_depth)
  local _, _, richness = resource_scale(surface_name)
  return math.floor((Rules.ORE.base_amount + Rules.ORE.depth_amount * at_depth) * richness + 0.5)
end

function Resources.init(state)
  for _, name in ipairs(Rules.PLANET_ORDER) do
    local definition = Rules.INFINITE[name]
    local d = Rules.INFINITE_MIN_DISTANCE + math.floor(Hash.unit(state.seed, name, 0, 0, "infinite-distance")
      * (Rules.INFINITE_MAX_DISTANCE - Rules.INFINITE_MIN_DISTANCE + 1))
    local angle = Hash.unit(state.seed, name, 0, 0, "infinite-angle") * math.pi * 2
    state.surfaces[name].infinite_sites[1] = {
      name = definition.name,
      radius = definition.radius,
      x = math.floor(math.cos(angle) * d),
      y = math.floor(math.sin(angle) * d),
    }
  end
end

local function resource_in_tile(surface, x, y)
  local found = surface.find_entities_filtered {
    type = "resource",
    area = { { x + 0.02, y + 0.02 }, { x + 0.98, y + 0.98 } },
  }
  for _, entity in ipairs(found) do
    if math.floor(entity.position.x) == x and math.floor(entity.position.y) == y then return entity end
  end
  return nil
end

local function create_resource(surface, x, y, name, amount)
  if resource_in_tile(surface, x, y) then return nil end
  return surface.create_entity {
    name = name,
    position = { x = x + 0.5, y = y + 0.5 },
    amount = amount,
    force = "neutral",
    raise_built = false,
    create_build_effect_smoke = false,
  }
end

local function site_contains(site, x, y)
  return math.abs(x - site.x) <= site.radius and math.abs(y - site.y) <= site.radius
end

--- 首开时实体化。无限矿优先于普通脉；保底与无限矿豁免 17%，M1 没有主星倍率。
function Resources.reveal(state, surface, x, y)
  local ss = state.surfaces[surface.name]
  local site = ss.infinite_sites[1]
  if site and site_contains(site, x, y) then
    local entity = create_resource(surface, x, y, site.name, Rules.INFINITE_AMOUNT)
    if entity then ss.stats.infinite_created = ss.stats.infinite_created + 1 end
    return entity
  end

  local plan = Resources.ordinary_plan(state, surface.name, x, y)
  local entity
  if plan then
    entity = create_resource(surface, x, y, plan.name, plan.amount)
    if entity then ss.stats.resources_created = ss.stats.resources_created + 1 end
  end
  if not entity and not resource_in_tile(surface, x, y) then
    local special = Resources.special_plan(state, surface.name, x, y)
    if special then
      local spec = {
        name = special.name,
        position = { x = x + 0.5, y = y + 0.5 },
        amount = special.amount,
        force = "neutral",
        raise_built = false,
        create_build_effect_smoke = false,
        -- 特殊发现不需要原生装饰；也避免 fluorine-vent/crude-oil 等流体资源创建时刷出多余贴图实体。
        spawn_decorations = false,
      }
      local discovered = surface.create_entity(spec)
      if discovered then ss.stats.special_created = ss.stats.special_created + 1 end
    end
  end
  return entity
end

--- 纯函数：与 reveal 同一优先级（无限矿点 → 普通脉 → 特殊发现），返回该格首开时会实体化的资源名与来源；
--- 无则返回 nil。只读 state，不访问表面；供静态液体池等预检使用，并与 reveal 对照测试。
function Resources.resource_planned(state, surface_name, x, y)
  local ss = state and state.surfaces and state.surfaces[surface_name]
  local site = ss and ss.infinite_sites and ss.infinite_sites[1]
  if site and site_contains(site, x, y) then return site.name, "infinite" end
  local plan = Resources.ordinary_plan(state, surface_name, x, y)
  if plan then return plan.name, "ordinary" end
  local special = Resources.special_plan(state, surface_name, x, y)
  if special then return special.name, "special" end
  return nil
end

function Resources.populate_spawn(surface, name)
  local state = State.active(true)
  if not state then return end
  for _, patch in ipairs(Rules.SPAWN_PATCHES[name]) do
    for y = patch.y - patch.radius, patch.y + patch.radius do
      for x = patch.x - patch.radius, patch.x + patch.radius do
        if (x - patch.x) ^ 2 + (y - patch.y) ^ 2 <= patch.radius ^ 2 then
          create_resource(surface, x, y, patch.name, Rules.SPAWN_PATCH_AMOUNT)
        end
      end
    end
  end

  local function prepare_pillar_tile(x, y)
    local ss = state.surfaces[name]
    Generator.ensure_generated_at(surface, x, y)
    local key = State.tile_key(x, y)
    local covers = ss.covers[key]
    if covers then
      for _, cover in ipairs(covers) do
        if cover.unit then ss.cover_units[tostring(cover.unit)] = nil end
        if cover.entity and cover.entity.valid then cover.entity.destroy() end
      end
      ss.covers[key] = nil
      State.set_cover_count(ss, x, y, 0)
    end
    -- 只清覆盖并铺柱下地板，不登记 opened：不扩大出生洞，
    -- 也不影响 opened/首开统计、dig 事件、任务队列或开放度。
    if not State.is_opened(ss, x, y) then
      surface.set_tiles({ { name = Generator.floor_tile(state, name, x, y), position = { x = x, y = y } } }, true, false)
    end
  end
  for _, p in ipairs(Rules.SPAWN_PILLARS) do
    -- 五颗星球都生成同一套 3×3 普通石墙矩阵；Gleba 免应力，外观一致，
    -- 四角同样只清覆盖、不登记 opened。
    prepare_pillar_tile(p[1], p[2])
    local spec = {
      name = "stone-wall", position = { x = p[1] + 0.5, y = p[2] + 0.5 },
      force = "player", raise_built = false, create_build_effect_smoke = false,
    }
    if p.quality then spec.quality = p.quality end
    assert(surface.create_entity(spec), "出生支柱创建失败：" .. name .. " " .. p[1] .. "," .. p[2])
  end

  if name ~= "nauvis" then return end
  local water = Rules.SPAWN_WATER
  surface.create_entity { name = "fish", position = { x = water.x - 0.5, y = water.y + 0.5 }, force = "neutral" }
  surface.create_entity { name = "fish", position = { x = water.x + 1.5, y = water.y - 0.5 }, force = "neutral" }
  local chest_pos = Rules.SPAWN_CHEST
  local chest = surface.create_entity {
    name = "wooden-chest", position = { x = chest_pos.x + 0.5, y = chest_pos.y + 0.5 },
    force = "neutral", raise_built = false, create_build_effect_smoke = false,
  }
  if chest then
    chest.insert { name = "stone-wall", count = 20 }
    chest.insert { name = "stone-brick", count = 50 }
    chest.insert { name = "firearm-magazine", count = 50 }
    chest.insert { name = "iron-gear-wheel", count = 50 }
  end
end

function Resources.on_resource_depleted(event)
  local state = State.active(false)
  local entity = event.entity
  if not state or not entity or not entity.valid then return end
  local name = entity.surface.name
  local ss = state.surfaces[name]
  local site = ss and ss.infinite_sites[1]
  if not site or site.name ~= entity.name or site.radius == nil then return end
  -- 原油与硫酸泉使用原生 infinite；这里只模拟 Gleba/Fulgora/Aquilo。
  if name == "nauvis" or name == "vulcanus" then return end
  local x, y = math.floor(entity.position.x), math.floor(entity.position.y)
  if not site_contains(site, x, y) then return end
  -- 2.1.25 实测事件中实体仍有效。回填同一实体，在位采矿机不会丢失 mining_target。
  entity.amount = Rules.INFINITE_AMOUNT
  ss.stats.infinite_refills = ss.stats.infinite_refills + 1
end

return Resources
