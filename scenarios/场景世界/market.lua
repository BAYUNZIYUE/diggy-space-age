-- 物品经济价值、市场准入和价格倍率见 market_data.lua。
-- 普通品按本星球基础价中位数、字母分类和缺席轮数抽取，价格计算独立。

local Rotation = require("market_rotation")
local MarketData = require("market_data")

local Economy = require("economy")
local Market = {}

local MARKET_NAME = "market"
local SPAWN_OFFSET = { x = 0, y = 4 }
local SEARCH_RADIUS = 24
local CLEAR_RADIUS = 6
local CHUNK_SIZE = 32
local DEFAULT_REFRESH_TICKS = 10 * 60 * 60

Market.refresh_ticks = (MarketData.economy and MarketData.economy.refresh_ticks)
  or MarketData.refresh_ticks
  or DEFAULT_REFRESH_TICKS

local function chunk_position(position)
  return {
    x = math.floor(position.x / CHUNK_SIZE),
    y = math.floor(position.y / CHUNK_SIZE),
  }
end

local function secure(entity, spawn)
  if not entity or not entity.valid then
    return
  end
  -- 出生市场可被打爆；其他市场无敌、不可拆除、不可旋转，但仍可打开购买。
  pcall(function() entity.destructible = spawn == true end)
  pcall(function() entity.minable_flag = false end)
  pcall(function() entity.operable = true end)
  pcall(function() entity.rotatable = false end)
  pcall(function() entity.force = spawn and "player" or "neutral" end)
end

local function find_near(surface, position, radius)
  local entities = surface.find_entities_filtered {
    name = MARKET_NAME,
    area = {
      { position.x - radius, position.y - radius },
      { position.x + radius, position.y + radius },
    },
  }
  for _, entity in pairs(entities) do
    if entity and entity.valid then
      return entity
    end
  end
  return nil
end

local function clear_blockers(surface, position)
  local blockers = surface.find_entities_filtered {
    area = {
      { position.x - CLEAR_RADIUS, position.y - CLEAR_RADIUS },
      { position.x + CLEAR_RADIUS, position.y + CLEAR_RADIUS },
    },
    type = { "tree", "simple-entity", "plant", "cliff" },
  }
  for _, entity in pairs(blockers) do
    if entity and entity.valid then
      entity.destroy()
    end
  end
end

local function loaded_maps()
  return package.loaded["maps.init"] or package.loaded["__level__/maps/init.lua"]
end

--- 延迟读取当前地图；运行时不能用 require，只能读已加载的 maps.init。
local function active_map()
  local Maps = loaded_maps()
  if Maps and Maps.active then
    return Maps.active()
  end
  return nil
end

--- 当前地图实际使用的表面名；用于避免给不在场的地图表面白生成市场区块。
local function active_surface_name()
  local Maps = loaded_maps()
  if Maps and Maps.active_surface_name then
    return Maps.active_surface_name()
  end
  return nil
end

local function market_options()
  local map = active_map()
  return map and map.market or {}
end

local function surface_planet_name(surface)
  if surface.planet then return surface.planet.name end
  local extra = market_options().extra_surfaces
  return extra and extra[surface.name]
end

local function spawn_state_for(surface_name)
  return storage and storage.spawn_markets and storage.spawn_markets[surface_name] or nil
end

local function clear_spawn_market(surface_name)
  if storage and storage.spawn_markets then
    storage.spawn_markets[surface_name] = nil
  end
end

--- 出生市场：有效血量 = 原型最大血量 ×100，用框架伤害池实现。
local SPAWN_HP_SCALE = 100

local function register_spawn_market(market, surface, map)
  if not storage or not market or not market.valid or not surface or not surface.valid then
    return
  end
  storage.spawn_markets = storage.spawn_markets or {}
  local max_hp = (market.max_health or 100) * SPAWN_HP_SCALE
  local state = storage.spawn_markets[surface.name]
  if not state or state.unit_number ~= market.unit_number then
    state = {
      unit_number = market.unit_number,
      map_id = map and map.id or nil,
      max_hp = max_hp,
      hp = max_hp,
    }
    storage.spawn_markets[surface.name] = state
  else
    state.map_id = map and map.id or state.map_id
    state.max_hp = max_hp
    state.hp = math.min(state.hp or max_hp, max_hp)
  end
  state.repairable = map and map.market and map.market.repairable == true
  if state.repairable then
    -- 让实体的实际血量驱动原生血条与维修包，换货时保留维修进度。
    state.hp = market.health * SPAWN_HP_SCALE
  else
    market.health = market.max_health
  end
end

function Market.trigger_spawn_reset(map_id)
  if not map_id then
    return
  end
  if storage and storage.reset and storage.reset.state == "running" then
    return
  end
  if Market.on_spawn_destroyed then
    Market.on_spawn_destroyed(map_id)
  end
end

local function tech_researched(force, name)
  local technology = force.technologies[name]
  return technology and technology.researched == true or false
end

local function hash_string(text)
  local hash = 5381
  for index = 1, #text do
    hash = (hash * 33 + text:byte(index)) % 4294967296
  end
  return hash
end

local function random01(seed)
  -- 序号相邻的字符串哈希只差 1，直接取模会把同一批候选挤在一起。
  local x = hash_string(seed)
  x = bit32.bxor(x, bit32.rshift(x, 16)) * 65599 % 4294967296
  x = bit32.bxor(x, bit32.rshift(x, 13)) * 48271 % 4294967296
  return x / 4294967296
end

local function refresh_serial()
  return storage and storage.market_refresh_serial or 0
end

-- 每个自动周期共用一个折扣，研究变化和付费换货均不重新抽取。
function Market.discount(serial)
  serial = serial or refresh_serial()
  if serial == 0 then return 10 end
  local seed = game.surfaces.nauvis.map_gen_settings.seed
  local roll = math.floor(random01(seed .. "|" .. storage.run.id .. "|discount|" .. serial) * 12)
  return roll < 6 and (4 + roll) or 10
end

function Market.announce_refresh()
  local d = Market.discount(refresh_serial() + 1)
  local message = d == 10 and "本次商品无折扣" or ("本次商品打" .. d .. "折（A类和固定价除外）")
  game.print("还剩10秒，所有市场刷新，" .. message .. "！", {color={r=1,g=0.82,b=0.35}})
end

-- 只复制被覆盖的配置层，默认权重表只读，折扣留在本轮配置中。
local function merged(defaults, overrides)
  local cfg = {}
  for key, value in pairs(defaults) do cfg[key] = value end
  for key, value in pairs(overrides or {}) do
    if type(value) == "table" and type(defaults[key]) == "table" then
      cfg[key] = merged(defaults[key], value)
    else
      cfg[key] = value
    end
  end
  return cfg
end

local function market_config(map)
  local override = map and map.market
  local cfg = merged(MarketData.economy or {}, type(override) == "table" and override)
  cfg.quality_chance = tonumber(cfg.quality_chance) or 0.35
  cfg.price_fluctuation = math.max(0, tonumber(cfg.price_fluctuation) or 0.1)
  return cfg
end

local permanent = {}
for _, spec in ipairs(MarketData.permanent) do
  permanent[spec.item] = spec
end

local function sellable(name)
  local entry = MarketData.items[name]
  return entry ~= nil and MarketData.class_rates[entry.class] ~= nil
    and (entry.class ~= "P" or permanent[name] ~= nil)
end

-- 只看指定科技与直接配方，防止回收、副产物或手动启用配方绕过科技。
local starter = {}
for _,name in ipairs(MarketData.starter_items) do starter[name] = true end

local function item_unlocked(force, name, entry, include_retired)
  if not sellable(name) then return false end
  if entry.class == "P" then
    local tech = permanent[name].tech
    return not tech or tech_researched(force, tech)
  end
  local recipe = force.recipes[name]
  if starter[name] then
    return (include_retired or not tech_researched(force, MarketData.starter_until)) and recipe and recipe.enabled
  end
  -- 原型初始可用的配方无需人为挂靠自动化，仍尊重当前阵营的配方禁用。
  if recipe and prototypes.recipe[name].enabled then return recipe.enabled end
  if not entry.tech or not tech_researched(force, entry.tech) then return false end
  if recipe then return recipe.enabled end
  -- 固体燃料有多种原料，没有同名配方。
  if name == "solid-fuel" then
    for _, oil in ipairs { "petroleum-gas", "light-oil", "heavy-oil" } do
      local r = force.recipes["solid-fuel-from-" .. oil]
      if r and r.enabled then return true end
    end
  end
  return false
end

local QUALITY_ORDER = { "normal", "uncommon", "rare", "epic" }
local QUALITY_INDEX = {}
for index, quality in ipairs(QUALITY_ORDER) do QUALITY_INDEX[quality] = index end

local function quality_multiplier(quality, class)
  local rates = MarketData.class_rates[class]
  if rates then return rates[QUALITY_INDEX[quality]] end
end

local function available_qualities(force)
  local list = { "normal" }
  if tech_researched(force, "quality-module") then
    list[#list + 1] = "uncommon"
    list[#list + 1] = "rare"
  end
  if tech_researched(force, "epic-quality") then
    list[#list + 1] = "epic"
  end
  -- 市场不卖传说，即使研究了 legendary-quality 也不加入。
  return list
end

local function pick_quality(available, seed, cfg)
  local weights = cfg.quality_weights or {}
  local total = 0
  for index = 2, #available do
    total = total + (weights[available[index]] or 1)
  end
  if total <= 0 then
    return "normal"
  end

  local roll = random01(seed) * total
  for index = 2, #available do
    local name = available[index]
    roll = roll - (weights[name] or 1)
    if roll <= 0 then
      return name
    end
  end
  return available[#available]
end

local function is_barrel(name)
  return name == "barrel" or name:sub(-7) == "-barrel"
end

local function is_fixed_price(name)
  return permanent[name] ~= nil
end

local function is_quality_capable(name, proto)
  local entry = MarketData.items[name]
  return proto ~= nil and entry ~= nil and quality_multiplier("uncommon", entry.class) ~= nil
end

local function is_placeable(proto)
  return proto and (proto.place_result ~= nil or proto.place_as_tile_result ~= nil)
end

--- 蜘蛛、护甲、装备等特殊物品按个售卖。
local function is_special(name, proto)
  if name == "spidertron" or name == "beacon" then
    return true
  end
  if proto and proto.place_as_equipment_result then
    return true
  end
  local item_type = proto and proto.type
  return item_type == "module"
    or item_type == "gun"
    or item_type == "ammo"
    or item_type == "capsule"
    or item_type == "armor"
    or item_type == "equipment"
end

local function group_count(name, proto)
  if permanent[name] then return permanent[name].count end
  if is_placeable(proto) or is_special(name, proto) then return 1 end
  -- 旧查询接口的组数只依赖这一项，不需要为每件物品合并整份轮换配置。
  local limit = market_options().default_group_size
  if limit == nil and MarketData.economy then limit = MarketData.economy.default_group_size end
  limit = math.max(1, tonumber(limit) or 50)
  return math.min(math.max(1, proto.stack_size or limit), limit)
end

local function item_stack_size(proto)
  return math.max(1, proto and proto.stack_size or 1)
end

local function unit_price(name, entry, quality)
  local multiplier = quality_multiplier(quality or "normal", entry.class)
  if not multiplier then return nil end
  if entry.class == "P" then
    local spec = permanent[name]
    return spec and spec.price / spec.count or nil
  end
  return entry.base_price * multiplier
end

--- 金币向上取整；减一点误差避免 0.1×100 这类浮点结果被多进 1 金。
local function exact_ceil(value)
  return math.max(1, math.ceil(value - 1e-9))
end

local function fluctuation_factor(seed, cfg)
  return 1 + (random01(seed) * 2 - 1) * (tonumber(cfg.price_fluctuation) or 0)
end

-- 原生交易用 lot_count / lot_price，stack_price 仍供整组估价查询。
local function make_offer(name, entry, proto, quality, pinned, pin_rank, seed, cfg)
  quality = quality or "normal"
  local base = unit_price(name, entry, quality)
  if not base then
    return nil
  end
  local fixed = is_fixed_price(name)
  local factor = fixed and 1 or fluctuation_factor(seed .. "|price|" .. name .. "|" .. quality, cfg)
  local discount = (fixed or entry.class == "A") and 10 or cfg.discount
  local raw_unit = base * factor * (discount / 10)
  local stack_size = item_stack_size(proto)
  local stack_price = exact_ceil(raw_unit * stack_size)
  local rounded = exact_ceil(raw_unit)
  return {
    name = name,
    quality = quality,
    raw_unit_price = raw_unit,
    discount = discount,
    unit_price = rounded,
    lot_count = fixed and permanent[name].count or 1,
    lot_price = fixed and permanent[name].price or rounded,
    stack_size = stack_size,
    stack_price = stack_price,
    count = stack_size,
    price = stack_price,
    pinned = pinned == true,
    pin_rank = pin_rank,
    fixed = fixed,
  }
end

-- 历史只记录退出货架的普通轮换品。0 表示上轮出现，4 表示缺席至少四轮。
-- 先算出新表，手动换货成功后才提交，退款和同一轮研究重算不会改变历史。
local function next_history(previous, offers)
  local history = {}
  for name, missed in pairs(previous) do history[name] = math.min(4, missed + 1) end
  for _, offer in ipairs(offers) do
    if not offer.pinned and offer.quality == "normal" then history[offer.name] = 0 end
  end
  return history
end

local function prepare_weights(candidates, history, cfg)
  local prices = {}
  for i, c in ipairs(candidates) do prices[i] = c.entry.base_price end
  if #prices == 0 then return end
  table.sort(prices)
  local mid = (#prices + 1) / 2
  local median = (prices[math.floor(mid)] + prices[math.ceil(mid)]) / 2
  local bands = cfg.price_weights
  for _, c in ipairs(candidates) do
    local price = c.entry.base_price
    local band = price < median / 5 and bands.low or (price > median * 5 and bands.high or bands.middle)
    local recency = cfg.absence_weights[history[c.name]] or cfg.absence_weights.unseen
    if c.fresh then recency=2 end
    if c.rate<1 or c.temporary then recency=math.min(1,recency) end
    c.weight = band * (cfg.class_weights[c.entry.class] or 1) * recency * c.rate
  end
  -- 各端按相同 ID 顺序累加权重，抽中后移除，普通品不重复。
  table.sort(candidates, function(a, b) return a.name < b.name end)
end

local function draw_candidate(candidates, factors, seed, index)
  local total = 0
  for _, c in ipairs(candidates) do
    total = total + c.weight * (factors[c.entry.class] or 1)
  end
  local roll = random01(seed .. "|pick|" .. index) * total
  for i, c in ipairs(candidates) do
    roll = roll - c.weight * (factors[c.entry.class] or 1)
    if roll <= 0 or i == #candidates then return table.remove(candidates, i) end
  end
end

local function build_offers(surface, map, history, manual_count, state, advance, old_history)
  local planet = surface_planet_name(surface)
  if not planet then
    return {}, MarketData.currency or "coin"
  end

  local cfg = market_config(map)
  local force = game.forces.player
  local currency = MarketData.currency or "coin"
  local serial = refresh_serial()
  cfg.discount = Market.discount(serial)
  local seed = tostring(storage.run.id) .. "|" .. serial .. "|" .. surface.name .. "|" .. planet
  local manual = storage.run.refreshes and storage.run.refreshes[surface.name]
  if not manual_count and manual and manual.serial == serial then manual_count = manual.count end
  if manual_count then seed = seed .. "|manual" .. manual_count end

  local offers, pinned = {}, {}
  local disabled = cfg.disabled or {}
  local function push_offer(name, quality, rank)
    local entry, proto = MarketData.items[name], prototypes.item[name]
    local offer = make_offer(name, entry, proto, quality, rank ~= nil, rank, seed, cfg)
    if not offer then return end
    offer.special = is_special(name, proto)
    offer.category = entry.class
    offers[#offers + 1] = offer
    if rank then pinned[name] = true end
  end

  -- 常驻商品仍计入货架上限。未解锁的装卸机也不得进入随机池。
  for rank, spec in ipairs(MarketData.permanent) do
    local name = spec.item
    local entry, proto = MarketData.items[name], prototypes.item[name]
    if entry and entry.class == "P" and entry.planet == planet and proto and not disabled[name]
      and item_unlocked(force, name, entry) then
      push_offer(name, "normal", rank)
    end
  end

  -- 首位角色抵达句芒后，出生市场额外常驻普通孵化器。原星球的科技限制仍然保留。
  local hatchery = "captive-biter-spawner"
  if storage.run.visited_gleba and surface.name == active_surface_name()
      and prototypes.item[hatchery] and not disabled[hatchery] then
    push_offer(hatchery, "normal", #MarketData.permanent + 1)
  end

  for i,name in ipairs(MarketData.starter_items) do
    local entry = MarketData.items[name]
    if planet == entry.planet and not disabled[name] and item_unlocked(force,name,entry) then
      push_offer(name, "normal", #MarketData.permanent + 1 + i)
    end
  end

  local has = function(tech) return tech_researched(force,tech) end
  local stage = Rotation.stage(has)
  local demand -- 只有遇到可临时回流的商品，才需要扫描蓝箱。
  local candidates,eligible = {},{}
  local previous = state and state.rotation
  local rotation = {eligible=eligible,fresh={},blocked={},stage=stage}
  if previous then
    if advance then
      for _,o in ipairs(state.offers) do
        if not o.pinned and o.quality=="normal" and old_history[o.name]==0 then
          rotation.blocked[o.name]=true
        end
      end
    else
      rotation.blocked=previous.blocked
    end
  end
  local ordinary=0
  for name, entry in pairs(MarketData.items) do
    if entry.planet == planet and prototypes.item[name] and name ~= currency
      and not disabled[name] and not pinned[name] and entry.class ~= "P"
      and item_unlocked(force, name, entry, true) then
      local rate=Rotation.rule(name,stage,has)
      local temporary=rate==0
      if temporary and not demand then
        demand = cfg.demand and cfg.demand() or {}
      end
      if not temporary or demand[name] then
        if not temporary then
          ordinary=ordinary+1
          eligible[name]=true
          if previous then
            local left=not previous.eligible[name] and 2 or (previous.fresh[name] or 0)-(advance and 1 or 0)
            if left>0 then rotation.fresh[name]=left end
          end
        end
        candidates[#candidates+1]={name=name,entry=entry,temporary=temporary,
          rate=temporary and 1 or rate,blocked=rotation.blocked[name],fresh=rotation.fresh[name]}
      end
    end
  end
  local settings=map and map.market or {}
  local bonus=math.min(1,cfg.quality_chance*(settings.quality_factor or 1))
  prepare_weights(candidates,history,cfg)
  if settings.weapon_weight then
    for _,c in ipairs(candidates) do
      local p=prototypes.item[c.name]
      if p.type=="gun" or p.type=="ammo" or p.subgroup.name=="capsule" or p.place_result and p.place_result.type:find("turret",1,true) then
        c.weight=c.weight*settings.weapon_weight
      elseif c.rate<1 and not c.temporary then
        c.weight=c.weight*0.5
      end
    end
  end
  local pools=Rotation.buckets(candidates,stage)
  local target=math.min(ordinary,math.max(cfg.min_rotation,math.floor(ordinary*cfg.rotation_share+0.5)))
  local available=available_qualities(force)
  local factors,used={},{0,0,0,0}
  for index=1,target do
    if #offers>=cfg.offer_limit then break end
    local pool=Rotation.choose(pools,stage,used,index,settings.old_share)
    if not pool then break end
    local c=draw_candidate(pool,factors,seed,index)
    local name,class=c.name,c.entry.class
    used[c.group]=used[c.group]+1
    push_offer(name,"normal")
    if c.temporary then offers[#offers].temporary=true end
    factors[class]=math.max(cfg.repeat_floor,(factors[class] or 1)*cfg.repeat_factor)
    local key=seed.."|bonus|"..name
    if not c.temporary and #offers<cfg.offer_limit and #available>1
        and is_quality_capable(name,prototypes.item[name]) and random01(key)<bonus then
      push_offer(name,pick_quality(available,key.."|grade",cfg))
    end
  end

  table.sort(offers, function(a, b)
    -- 置顶商品（木材/五足虫卵/原矿等固定锚点）按 pin_rank 排在最前。
    if (a.pinned == true) ~= (b.pinned == true) then
      return a.pinned == true
    end
    if a.pinned and b.pinned and a.pin_rank ~= b.pin_rank then
      return (a.pin_rank or 999) < (b.pin_rank or 999)
    end
    if a.raw_unit_price ~= b.raw_unit_price then
      return a.raw_unit_price < b.raw_unit_price
    end
    if a.name ~= b.name then
      return a.name < b.name
    end
    return (QUALITY_INDEX[a.quality or "normal"] or 9) < (QUALITY_INDEX[b.quality or "normal"] or 9)
  end)

  return offers, currency, rotation
end

local function signature_of(offers, currency)
  local parts = { "lots-v1", tostring(refresh_serial()), currency }
  for _, offer in ipairs(offers) do
    parts[#parts + 1] = string.format("%s:%s:%d:%d:%d:%d:%d:%s:%s:%s",
      offer.name, offer.quality or "normal", offer.lot_count, offer.lot_price,
      offer.unit_price or offer.price, offer.stack_size or 1, offer.stack_price or offer.price,
      offer.pinned and "1" or "0", offer.fixed and "1" or "0",
      string.format("%.6f", offer.raw_unit_price or 0))
  end
  return table.concat(parts, "|")
end

local price_stacks

-- 地图可提供个人活跃分钟收益与一个附加操作。函数只留在地图注册表里。
-- 附加操作可由地图限定在登记的出生市场，基础换货仍对所有星球开放。
function Market.extra_for(entity, extra)
  if not extra or not extra.spawn_only then return extra end
  local name = entity.surface.name
  local spawn = spawn_state_for(name)
  if name == active_surface_name() and spawn and spawn.unit_number == entity.unit_number then
    return extra
  end
end

function Market.action_terms()
  local map = active_map()
  local cfg = map and map.market
  return (cfg and cfg.minute_rate or Economy.market_rate)(), cfg and cfg.extra_action
end

local function write_board(market, offers, currency, rate, extra)
  market.clear_market_items()
  local function action(price,title,description)
    market.add_market_item{
      price=price_stacks(price,currency),
      offer={type="nothing",effect_description="[color=1,0.35,0.35]"..title.."[/color]  "..price..
        " 金\n"..description.."\n5 秒内再次点击确认，首次点击返还金币。"}
    }
  end
  action(rate,"刷新市场","刷新本星球共享货架，冷却 60 秒。当前 "..Market.discount().." 折。")
  if extra then action(rate*extra.minutes, extra.title, extra.description) end
  for _, offer in ipairs(offers) do
    local give = {
      type = "give-item",
      item = offer.name,
      count = offer.lot_count,
    }
    if offer.quality and offer.quality ~= "normal" then
      give.quality = offer.quality
    end
    market.add_market_item {
      price = price_stacks(offer.lot_price, currency),
      offer = give,
    }
  end
end

-- 已无蓝箱需求的临时商品在下一次同步时下架，不重抽其余货架。
function Market.sync_actions()
  if not storage.run or not storage.run.active or storage.reset.state ~= "idle" then return end
  local rate, extra = Market.action_terms()
  local cfg=active_map().market
  local demand
  for _,state in pairs(storage.markets or {}) do
    local changed=false
    if cfg and cfg.demand and state.entity.valid then
      for i=#state.offers,1,-1 do
        local row=state.offers[i]
        if row.temporary then
          demand=demand or cfg.demand()
          if not demand[row.name] then
            table.remove(state.offers,i)
            changed=true
          end
        end
      end
    end
    if changed then
      state.count=#state.offers
      state.signature=signature_of(state.offers,MarketData.currency or "coin")
    end
    local allowed = state.entity.valid and Market.extra_for(state.entity, extra)
    local actions = allowed and 2 or 1
    if state.entity.valid and (changed or state.rate ~= rate or state.action_count ~= actions) then
      state.action_count = actions
      write_board(state.entity, state.offers, MarketData.currency or "coin", rate, allowed)
      state.rate = rate
    end
  end
end

--- 市场内容入口：按星球 + 科技 + 当前刷新周期重建商品。
--- 相同签名不重复清空/添加，避免每次进服或刷新都把市场重置一遍。
function Market.configure(market, surface, map, manual_count)
  if not market or not market.valid or not surface or not surface.valid then
    return
  end

  map = map or active_map()
  local spawn = surface.name == active_surface_name()
  secure(market, spawn)
  if spawn then
    register_spawn_market(market, surface, map)
  else
    clear_spawn_market(surface.name)
  end

  local rate, extra = Market.action_terms()
  extra = Market.extra_for(market, extra)
  local actions = extra and 2 or 1
  local state = storage.markets and storage.markets[surface.name]
  if not manual_count and state and state.unit_number == market.unit_number and state.refresh == refresh_serial() and state.action_count == actions
    and state.revision == (storage.market_revision or 0) then return end

  local history = storage.market_seen and storage.market_seen[surface.name] or {}
  local old_history=history
  local advance=state and (manual_count or state.refresh ~= refresh_serial())
  if advance then
    history = next_history(history, state.offers)
  end
  local offers, currency, rotation = build_offers(surface, map, history, manual_count, state, advance, old_history)
  local signature = signature_of(offers, currency)

  if type(state) == "table"
    and state.unit_number == market.unit_number
    and state.signature == signature
    and state.action_count == actions and #(market.get_market_items() or {}) == #offers + actions then
    if not manual_count then state.rotation=rotation end
    state.revision = storage.market_revision or 0
    return
  end

  write_board(market, offers, currency, rate, extra)
  if storage then
    storage.markets = storage.markets or {}
    storage.markets[surface.name] = {
      unit_number = market.unit_number,
      signature = signature,
      rotation = rotation,
      offers = offers,
      count = #offers,
      rate = rate,
      action_count = actions,
      refresh = refresh_serial(),
      revision = storage.market_revision or 0,
      entity = market,
      map_id = map and map.id or nil,
    }

    storage.market_seen = storage.market_seen or {}
    storage.market_seen[surface.name] = history
  end
  return true
end

function Market.invalidate()
  storage.market_revision = (storage.market_revision or 0) + 1
end

--- 地图重置时清空轮换记忆，让新地图从“全部未出现”重新开始。
function Market.reset_rotation()
  if storage then
    storage.market_seen = {}
    storage.markets = {}
    storage.spawn_markets = {}
    storage.market_refresh_serial = 0
    storage.market_revision = 0
    storage.market_dirty = nil
  end
end

price_stacks = function(amount, currency)
  local stack_size = 100000
  local prototype = prototypes.item[currency]
  if prototype and prototype.stack_size then
    stack_size = math.max(1, prototype.stack_size)
  end

  local price = {}
  local remaining = math.max(1, math.floor(amount + 0.5))
  while remaining > 0 do
    local count = math.min(remaining, stack_size)
    price[#price + 1] = { name = currency, count = count }
    remaining = remaining - count
  end
  return price
end

--- 在指定行星表面的出生点旁补一个市场；generate=false 时只处理已经生成的区块。
local function ensure_surface_impl(surface, generate)
  if not surface or not surface.valid or surface.platform or not surface_planet_name(surface) then
    return nil
  end

  local is_spawn_market = surface.name == active_surface_name()
  if is_spawn_market and storage.reset and storage.reset.market_destroyed then return nil end

  local spawn = game.forces.player.get_spawn_position(surface)
  if not spawn then
    return nil
  end
  local options = market_options()
  local offset = is_spawn_market and options.spawn_offset or SPAWN_OFFSET
  local spawn_position = { x = spawn.x, y = spawn.y }
  local target = {
    x = spawn_position.x + offset.x,
    y = spawn_position.y + offset.y,
  }

  if generate == false then
    if not surface.is_chunk_generated(chunk_position(target)) then
      return nil
    end
  else
    -- 先把出生点附近区块生成出来，避免市场和地形碰撞。
    surface.request_to_generate_chunks(spawn_position, 1)
    surface.force_generate_chunk_requests()
  end

  local state = storage.markets and storage.markets[surface.name]
  local existing = state and state.entity
  if not (existing and existing.valid) then existing = find_near(surface, spawn_position, 8) end
  if existing then
    Market.configure(existing, surface)
    return existing
  end

  -- 地图预留的市场位置不执行通用清障。
  local fixed_center = is_spawn_market and options.fixed_center
  if not fixed_center then clear_blockers(surface, target) end

  local function has_crude_oil(position, radius)
    return #surface.find_entities_filtered {
      name = "crude-oil",
      position = position,
      radius = radius or 3.5,
    } > 0
  end

  local function find_position()
    local offsets = {
      { 0, 0 }, { 3, 0 }, { -3, 0 }, { 0, 3 }, { 0, -3 },
      { 3, 3 }, { -3, 3 }, { 3, -3 }, { -3, -3 },
      { 6, 0 }, { -6, 0 }, { 0, 6 }, { 0, -6 },
    }
    for _, offset in ipairs(offsets) do
      local candidate = surface.find_non_colliding_position(MARKET_NAME, {
        x = target.x + offset[1],
        y = target.y + offset[2],
      }, 8, 0.5)
      if candidate and not has_crude_oil(candidate) then
        return candidate
      end
    end
    local fallback = surface.find_non_colliding_position(MARKET_NAME, target, SEARCH_RADIUS, 0.5)
    if fallback and not has_crude_oil(fallback) then return fallback end
  end

  local position = fixed_center and target or find_position()
  if not position then
    -- 极端情况下把市场目标附近铺成草地，保证出生点市场不会被水/岩浆彻底挡住。
    local tiles = {}
    for x = -4, 4 do
      for y = -4, 4 do
        tiles[#tiles + 1] = {
          name = "grass-1",
          position = { x = target.x + x, y = target.y + y },
        }
      end
    end
    pcall(function() surface.set_tiles(tiles, true) end)
    position = find_position()
  end
  if not position then
    return nil
  end

  local market = surface.create_entity {
    name = MARKET_NAME,
    position = position,
    force = is_spawn_market and "player" or "neutral",
  }
  if not market then
    return nil
  end

  Market.configure(market, surface)
  return market
end

--- 统一入口：市场放置失败只记日志，不影响地图重置或其他事件。
function Market.ensure_surface(surface, generate)
  local ok, result = pcall(ensure_surface_impl, surface, generate)
  if not ok then
    log("[market] 放置失败：" .. tostring(result))
    return nil
  end
  return result
end

--- 遍历所有行星。generate=true 时会主动创建尚未生成的行星表面，
--- 这样未访问的星球出生点旁也能提前放好市场。
function Market.ensure_all(generate)
  for _, planet in pairs(game.planets) do
    if planet.valid then
      local surface = planet.surface
      if not surface and generate ~= false then
        local ok, created = pcall(function() return planet.create_surface() end)
        if ok then
          surface = created
        else
          log("[market] 创建星球表面失败：" .. tostring(planet.name) .. "：" .. tostring(created))
        end
      end
      if surface and surface.valid then
        Market.ensure_surface(surface, generate)
      end
    end
  end

  local active_surface = active_surface_name()
  for surface_name in pairs(market_options().extra_surfaces or {}) do
    local surface = game.surfaces[surface_name]
    -- 非行星表面只服务当前地图；切到别的图时不为它生成区块和空市场。
    if surface and surface.valid and (not active_surface or surface_name == active_surface) then
      Market.ensure_surface(surface, generate)
    end
  end
end

--- 定时刷新：先推进刷新序号，再按当前科技重算每个市场。
function Market.refresh_all()
  storage.market_refresh_serial = refresh_serial() + 1
  Market.ensure_all(false)
end

function Market.ensure_for_player(player)
  if not player or not player.valid then
    return nil
  end
  local character = player.character
  if not character or not character.valid then
    return nil
  end
  if storage.reset.state == "running" then return nil end
  if character.surface.name == "gleba" and not storage.run.visited_gleba then
    storage.run.visited_gleba = true
    storage.market_dirty = true
    game.print("[市场] 已抵达句芒，出生市场永久供应普通虫巢孵化器。")
  end
  return Market.ensure_surface(character.surface, true)
end

function Market.on_surface_created(event)
  local surface = game.surfaces[event.surface_index]
  if surface and surface.valid then
    -- 表面刚创建时区块通常还没生成；等玩家落地事件再强制生成。
    Market.ensure_surface(surface, false)
  end
end

function Market.on_player_changed_surface(event)
  Market.ensure_for_player(game.get_player(event.player_index))
end

-- 玩家和机器人维修都会改变实体血量。用同一比例同步有效耐久。
function Market.sync_repairs()
  local name = active_surface_name()
  local state = spawn_state_for(name)
  if not state or not state.repairable or state.hp >= state.max_hp then return end
  local entry = storage.markets and storage.markets[name]
  local market = entry and entry.entity
  if market and market.valid and market.unit_number == state.unit_number then
    state.hp = market.health * SPAWN_HP_SCALE
  end
end

--- 出生市场伤害池：有效血量 = 原型最大血量 ×100。
function Market.on_entity_damaged(event)
  local entity = event.entity
  if not entity or not entity.valid or entity.name ~= MARKET_NAME then
    return
  end
  local surface = entity.surface
  local state = surface and spawn_state_for(surface.name) or nil
  if not state or state.unit_number ~= entity.unit_number then
    return
  end

  local damage = event.final_damage_amount or event.damage_amount or 0
  if damage <= 0 then
    return
  end
  -- 原生血量最低为零。归零时只能从上次同步的耐久扣伤害，避免重击反复回血。
  if state.repairable and event.final_health > 0 then
    state.hp = math.min(state.max_hp, (event.final_health + damage) * SPAWN_HP_SCALE)
  end
  state.hp = state.hp - damage
  if state.hp > 0 then
    -- 首击即报，连续受击每 30 秒提醒一次。首次进入 25% 危险线可提前一次。
    local critical = state.hp <= state.max_hp * 0.25
    if state.hp > state.max_hp * 0.5 then state.critical_alert = nil end
    local elapsed = game.tick - (state.alert_tick or -1800)
    if elapsed >= 1800 or (critical and not state.critical_alert and elapsed >= 300) then
      state.alert_tick = game.tick
      state.critical_alert = critical
      game.print(string.format("[出生市场] %s！耐久 %d/%d [gps=%d,%d,%s]",
        critical and "耐久告急" or "正在遭受攻击",math.ceil(state.hp),state.max_hp,
        math.floor(entity.position.x),math.floor(entity.position.y),surface.name),
        {color={r=1,g=0.35,b=0.15}})
    end
    entity.health = state.repairable and state.hp / SPAWN_HP_SCALE or entity.max_health
    return
  end

  state.hp = 0
  clear_spawn_market(surface.name)
  local map_id = state.map_id
  pcall(function() entity.destroy() end)
  Market.trigger_spawn_reset(map_id)
end

function Market.on_entity_died(event)
  local entity = event.entity
  if not entity or not entity.valid or entity.name ~= MARKET_NAME then
    return
  end
  local surface = entity.surface
  local surface_name = surface and surface.name
  if not surface_name then
    return
  end
  local state = spawn_state_for(surface_name)
  if not state or state.unit_number ~= entity.unit_number then
    return
  end

  clear_spawn_market(surface_name)
  if storage and storage.reset and storage.reset.state == "running" then
    return
  end
  Market.trigger_spawn_reset(state.map_id)
end

function Market.get_spawn_state(surface_name)
  return spawn_state_for(surface_name)
end

-- 供 UI / 自检使用的小接口。
function Market.item_unlocked(surface, name)
  local planet = surface and surface.valid and surface_planet_name(surface) or nil
  local entry = MarketData.items[name]
  if not planet or not entry or not prototypes.item[name]
      or (market_config(active_map()).disabled or {})[name] then return false end
  if name == "captive-biter-spawner" and surface.name == active_surface_name() and storage.run.visited_gleba then
    return true
  end
  local force=game.forces.player
  if entry.planet~=planet or not item_unlocked(force,name,entry,true) then return false end
  local has=function(n) return tech_researched(force,n) end
  if Rotation.rule(name,Rotation.stage(has),has)>0 then return true end
  local map=active_map()
  return map and map.market and map.market.demand and map.market.demand()[name] or false
end

-- 地图内部估值不受市场禁售、科技、常驻优惠及随机浮动影响。
function Market.get_base_price(name)
  local entry = MarketData.items[name]
  return entry and entry.base_price
end

function Market.get_quality_multiplier(quality, class)
  return quality_multiplier(quality, class)
end

function Market.get_unit_price(name, quality)
  if not sellable(name) or not prototypes.item[name] then return nil end
  return unit_price(name, MarketData.items[name], quality)
end

function Market.get_category(name)
  local entry = MarketData.items[name]
  return entry and entry.class
end

--- 价格拆解：便于自检、价格表和文档导出。
function Market.get_price_breakdown(name, quality)
  local entry = MarketData.items[name]
  local proto = prototypes.item[name]
  if not entry or not proto or not sellable(name) then
    return nil
  end
  quality = quality or "normal"
  local multiplier = quality_multiplier(quality, entry.class)
  if not multiplier then return nil end
  local normal_base = unit_price(name, entry, "normal")
  local unit = normal_base and normal_base * multiplier or nil
  local stack_size = item_stack_size(proto)
  local count = group_count(name, proto)
  return {
    name = name,
    planet = entry.planet,
    value = entry.value,
    category = entry.class,
    quality = quality,
    quality_multiplier = multiplier,
    base_price = entry.base_price,
    class = entry.class,
    base_unit_price = normal_base,
    unit_price = unit,
    fixed = is_fixed_price(name),
    stack_size = stack_size,
    stack_price = unit and exact_ceil(unit * stack_size) or nil,
    count = count,
    total_price = unit and exact_ceil(unit * count) or nil,
  }
end

--- 返回一个物品的当前基础价格信息（不含 ±10% 刷新浮动）。
function Market.get_item_info(name)
  local entry = MarketData.items[name]
  local proto = prototypes.item[name]
  if not entry or not proto then
    return nil
  end
  local stack_size = item_stack_size(proto)
  local count = group_count(name, proto)
  local quality_capable = is_quality_capable(name, proto)
  local can_sell = sellable(name)
  local prices = {}
  local stack_prices = {}
  if can_sell then
    for i = 1, #MarketData.class_rates[entry.class] do
      local quality = QUALITY_ORDER[i]
      local unit = unit_price(name, entry, quality)
      prices[quality] = unit
      stack_prices[quality] = exact_ceil(unit * stack_size)
    end
  end
  local fixed = is_fixed_price(name)
  local spec = permanent[name]
  return {
    name = name,
    sellable = can_sell,
    base_price = entry.base_price,
    class = entry.class,
    tech = spec and spec.tech or entry.tech,
    until_tech = starter[name] and MarketData.starter_until or nil,
    planet = entry.planet,
    value = entry.value,
    stack_size = stack_size,
    count = count,
    fixed = fixed,
    pinned = fixed,
    special = is_special(name, proto),
    category = entry.class,
    barrel = is_barrel(name),
    quality_capable = quality_capable,
    prices = prices,
    stack_prices = stack_prices,
  }
end

function Market.get_group_count(name)
  local proto = prototypes.item[name]
  if not proto then
    return nil
  end
  return group_count(name, proto)
end

function Market.get_refresh_serial()
  return refresh_serial()
end

return Market
