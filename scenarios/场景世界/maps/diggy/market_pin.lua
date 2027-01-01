-- Diggy：出生点市场常驻石墙。包装 Market.configure / Market.sync_actions，在原货架写入后补加。
local Market = require("market")
local MarketData = require("market_data")
local Rules = require("maps.diggy.rules")

local MarketPin = {}
local currency = MarketData.currency or "coin"

local function is_diggy_active()
  local run = storage and storage.run
  return run ~= nil and run.active == true and run.preset_id == Rules.ID
end

local function price_stacks(amount)
  local stack_size = 100000
  local proto = prototypes.item[currency]
  if proto and proto.stack_size then
    stack_size = math.max(1, proto.stack_size)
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

local function exact_ceil(value)
  return math.max(1, math.ceil(value - 1e-9))
end

local function build_spec()
  local spec = Rules.SPAWN_MARKET_WALL
  if not spec or spec.enabled ~= true then return nil end
  local item = spec.item or "stone-wall"
  local info = Market.get_item_info(item)
  if not info or not info.sellable then return nil end
  local quality = spec.quality or "normal"
  local unit = info.prices and info.prices[quality]
  if not unit then return nil end
  local count = math.max(1, math.floor(tonumber(spec.count) or info.count or 1))
  local price = tonumber(spec.price)
  if not price then
    price = exact_ceil(unit * count)
  end
  price = math.max(1, math.floor(price + 0.5))
  return {
    item = item,
    quality = quality,
    count = count,
    price = price,
    info = info,
  }
end

local function make_pinned_offer(spec)
  local raw_unit = spec.price / spec.count
  local stack_size = spec.info.stack_size or 1
  local stack_price = exact_ceil(raw_unit * stack_size)
  return {
    name = spec.item,
    quality = spec.quality,
    raw_unit_price = raw_unit,
    discount = 10,
    unit_price = exact_ceil(raw_unit),
    lot_count = spec.count,
    lot_price = spec.price,
    stack_size = stack_size,
    stack_price = stack_price,
    count = stack_size,
    price = stack_price,
    pinned = true,
    pin_rank = 1000,
    fixed = true,
    diggy_spawn_wall = true,
  }
end

local function add_offer_to_board(market, offer)
  local give = {
    type = "give-item",
    item = offer.name,
    count = offer.lot_count,
  }
  if offer.quality and offer.quality ~= "normal" then
    give.quality = offer.quality
  end
  market.add_market_item {
    price = price_stacks(offer.lot_price),
    offer = give,
  }
end

local function find_pinned_index(offers)
  for i, offer in ipairs(offers or {}) do
    if offer.diggy_spawn_wall and offer.name == (Rules.SPAWN_MARKET_WALL.item or "stone-wall") then
      return i, offer
    end
  end
  return nil
end

local function ensure_pinned(market, surface, state)
  if not market or not market.valid or not surface or not surface.valid then return end
  if not state or state.entity ~= market or state.unit_number ~= market.unit_number then return end
  local spec = build_spec()
  if not spec then return end

  local _, existing = find_pinned_index(state.offers)
  if existing then
    local board = market.get_market_items() or {}
    local expected = (state.action_count or 0) + #(state.offers or {})
    if #board < expected then
      add_offer_to_board(market, existing)
    end
    return
  end

  local offer = make_pinned_offer(spec)
  state.offers = state.offers or {}
  state.offers[#state.offers + 1] = offer
  state.count = #state.offers
  add_offer_to_board(market, offer)
end

local function ensure_spawn_market(market, surface)
  if not is_diggy_active() then return end
  if not market or not market.valid or not surface or not surface.valid then return end
  local spawn = storage.spawn_markets and storage.spawn_markets[surface.name]
  if not spawn or spawn.unit_number ~= market.unit_number then return end
  local state = storage.markets and storage.markets[surface.name]
  if not state then return end
  ensure_pinned(market, surface, state)
end

local function ensure_all_spawn_markets()
  if not is_diggy_active() then return end
  local spawn_markets = storage.spawn_markets or {}
  for surface_name, spawn in pairs(spawn_markets) do
    local surface = game.surfaces[surface_name]
    local state = storage.markets and storage.markets[surface_name]
    local market = state and state.entity
    if surface and surface.valid and market and market.valid and market.unit_number == spawn.unit_number then
      ensure_pinned(market, surface, state)
    end
  end
end

local original_configure = Market.configure
local original_sync_actions = Market.sync_actions

function Market.configure(market, surface, map, manual_count)
  local result = original_configure(market, surface, map, manual_count)
  ensure_spawn_market(market, surface)
  return result
end

function Market.sync_actions()
  local result = original_sync_actions()
  ensure_all_spawn_markets()
  return result
end

MarketPin.ensure = ensure_pinned
MarketPin.ensure_spawn = ensure_spawn_market

return MarketPin
