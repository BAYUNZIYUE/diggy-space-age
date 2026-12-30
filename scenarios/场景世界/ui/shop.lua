-- 原生市场先扣款，再发送购买事件。这里只处理服务、退款和消费记账。
local Economy = require("economy")
local Market = require("market")
local Shop = {}

function Shop.cancel(index)
  local pending = storage.run and storage.run.market_confirm
  if pending then pending[index] = nil end
end

local function refund(player, amount, message)
  local returned = player.insert{name="coin",count=amount}
  if returned < amount then
    player.surface.spill_item_stack{
      position=player.position,stack={name="coin",count=amount-returned},enable_looted=true
    }
  end
  player.print(message)
end

local function refresh(state, count)
  local entity = state.entity
  if not Market.configure(entity,entity.surface,nil,count+1) then return false end
  local run = storage.run
  run.refreshes = run.refreshes or {}
  run.refreshes[entity.surface.name] = {serial=state.refresh,count=count+1,until_tick=game.tick+3600}
  return true
end

function Shop.purchased(event)
  local entity = event.market
  if not entity or not entity.valid then return end
  local name = entity.surface.name
  local state = storage.markets and storage.markets[name]
  if not state or state.entity ~= entity then return end
  local index, n = event.offer_index, event.count
  local player = game.get_player(event.player_index)
  if not player or n < 1 then return end
  local run = storage.run
  local pending = run.market_confirm and run.market_confirm[player.index]
  Shop.cancel(player.index)
  if index > state.action_count then
    local offer = state.offers[index-state.action_count]
    if offer then Economy.spend(player.index,"market",offer.lot_price*n) end
    return
  end

  local rate, extra = Market.action_terms()
  -- 旧档尚未同步的第二项仍可能先被原生市场扣款。
  if index == 2 and not Market.extra_for(entity, extra) then
    local paid = 0
    for _, price in ipairs(entity.get_market_items()[index].price) do paid = paid + price.count end
    Market.sync_actions()
    return refund(player,paid*n,"此市场不提供该操作，金币已退回。")
  end
  local action = index == 2 and extra or nil
  local cost = state.rate * (action and action.minutes or 1)
  if n ~= 1 or not player.character or storage.reset.state ~= "idle" or rate ~= state.rate
      or state.refresh ~= Market.get_refresh_serial() then
    refund(player,cost*n,"操作未执行，金币已退回。请按最新价格单次点击。")
    Market.sync_actions()
    return
  end
  local row = (run.refreshes or {})[name] or {}
  if not action and (row.until_tick or 0)>game.tick then
    return refund(player,cost,"市场刷新冷却中，还需 "..math.ceil((row.until_tick-game.tick)/60).." 秒，金币已退回。")
  end
  local title = action and action.title or "刷新市场"
  if not pending or pending.unit ~= entity.unit_number or pending.index ~= index
      or pending.cost ~= cost or pending.signature ~= state.signature or pending.finish < game.tick then
    run.market_confirm = run.market_confirm or {}
    run.market_confirm[player.index] = {unit=entity.unit_number,index=index,cost=cost,
      signature=state.signature,finish=game.tick+300}
    return refund(player,cost,"首次扣款已退回。5 秒内再次点击确认"..title.."，花费 "..cost.." 金。")
  end

  if action then
    if not action.execute(player) then return refund(player,cost,action.failure.."金币已退回。") end
    Market.sync_actions()
  else
    local count = row.serial == state.refresh and row.count or 0
    if not refresh(state,count) then return refund(player,cost,"货架没有变化，金币已退回。") end
  end
  Economy.spend(player.index,action and action.kind or "refresh",cost)
  player.print(title.."成功，花费 "..cost.." 金。")
end

return Shop
