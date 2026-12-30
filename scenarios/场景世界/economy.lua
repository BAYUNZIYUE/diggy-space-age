-- 场景世界收益从 5 金/分钟起，每满一小时增加 5 金，39 小时封顶 200。
local MarketData = require("market_data")

local Research = require("research_income")
local Economy = {}

local TICKS_PER_MINUTE = 60 * 60
local TICKS_PER_HOUR = 60 * TICKS_PER_MINUTE

local function active_map()
  local Maps = package.loaded["maps.init"] or package.loaded["__level__/maps/init.lua"]
  if Maps and Maps.active then
    return Maps.active()
  end
  return nil
end

local function options()
  local map = active_map()
  return map and map.economy or {}
end

local function config()
  local base = (MarketData.economy and MarketData.economy.income) or {}
  local override = options()
  return {
    base = tonumber(override.base) or tonumber(base.base) or 5,
    per_hour = tonumber(override.per_hour) or tonumber(base.per_hour) or 5,
    cap = tonumber(override.cap) or tonumber(base.cap) or 200,
  }
end

function Economy.hours_played()
  return math.max(0, game.tick - (storage.run and storage.run.start_tick or 0)) / TICKS_PER_HOUR
end

--- 纯函数，方便自检和 UI 预览。
local function time_rate(hours)
  local cfg = config()
  local income = cfg.base + math.floor(math.max(0, hours or 0)) * cfg.per_hour
  return math.min(cfg.cap, income)
end

function Economy.income_for_hours(hours)
  if options().time_income == false then return 0 end
  return math.min(200, time_rate(hours) * math.max(0,options().time_multiplier or 1))
end

function Economy.research_rate(force)
  local cfg = options()
  if not cfg.research_income then return 0 end
  local data = Research.get(force or game.forces.player)
  return math.min(Research.cap, data.cents * math.max(0,cfg.research_multiplier or 1) / 100)
end

function Economy.income_per_minute(force)
  return Economy.income_for_hours(Economy.hours_played()) + Economy.research_rate(force)
end

function Economy.next_hour_income()
  local hours = math.floor(Economy.hours_played()) + 1
  return Economy.income_for_hours(hours)
end

function Economy.hours_to_next_income_step()
  local hours = Economy.hours_played()
  return math.max(0, math.floor(hours) + 1 - hours)
end

-- 背包放不下的金币留在本局账户，下次结算自动补发。
function Economy.pending(player)
  return storage.run.unpaid and storage.run.unpaid[player.index] or 0
end

-- 按实际发放记录，消费、存箱与玩家间转移不改变累计收益。
function Economy.received(player)
  local totals = storage.run and storage.run.received
  return totals and player and totals[player.index] or 0
end

function Economy.activity(player)
  if not player or not player.connected or not player.character or player.controller_type==defines.controllers.spectator then return 0 end
  local cfg = options()
  if cfg.activity then return cfg.activity(player) end
  if cfg.afk_penalty == false then return 1 end
  if player.afk_time >= 15*TICKS_PER_MINUTE then return 0 end
  return player.afk_time >= 10*TICKS_PER_MINUTE and 0.5 or 1
end

function Economy.rate(standard, count)
  local base = math.min(standard,12)
  return math.floor(base + (standard-base)/math.sqrt(math.max(1,count)) + 1e-9)
end

function Economy.share(standard, force)
  local n = 0
  local cfg = options()
  for _,p in pairs(force and force.connected_players or game.connected_players) do
    local factor = Economy.activity(p)
    if factor > 0 then n = n+1 end
  end
  local count = cfg.multiplayer == false and 1 or n
  local rate = cfg.rate or Economy.rate
  return rate(standard, count),n
end

function Economy.payout(force)
  force = force or game.forces.player
  local cfg = options()
  if cfg.payout then return cfg.payout(force) end
  local extra = cfg.extra_income and cfg.extra_income() or 0
  return (Economy.share(Economy.income_per_minute(force)+extra, force))
end

function Economy.market_rate()
  -- 原生市场最少扣 1 金，确认、退款与实际扣款必须一致。
  return math.max(1,Economy.payout(game.forces.player))
end

function Economy.state(player)
  local cfg = options()
  local force = player.force
  local time = Economy.income_for_hours(Economy.hours_played())
  local research = Economy.research_rate(force)
  local extra = cfg.extra_income and cfg.extra_income() or 0
  local standard = time + research + extra
  local rate,n = Economy.share(standard,force)
  if cfg.payout then rate = cfg.payout(force) end
  local total = 0
  for _,p in pairs(force.connected_players) do
    total = total + math.floor(rate * Economy.activity(p))
  end
  return {
    time=time, research=research, standard=standard, map_income_per_minute=extra,
    framework_income_per_minute=time+research, full_rate=rate, total_rate=total,
    income_per_minute=math.floor(rate*Economy.activity(player)), recipients=n,
    received=Economy.received(player), pending=Economy.pending(player),
    coin_count=player.character and player.character.get_item_count("coin") or 0,
  }
end

function Economy.spend(index, kind, amount)
  local run = storage.run
  run.spent = run.spent or {}
  local row = run.spent[index or 0] or {market=0,refresh=0,total=0}
  run.spent[index or 0] = row
  row[kind] = (row[kind] or 0) + amount
  row.total = row.total + amount
  run.sink = (run.sink or 0) + amount
end

function Economy.credit(player, amount)
  local run = storage.run
  run.unpaid = run.unpaid or {}
  run.received = run.received or {}
  local index = player.index
  local pending = run.unpaid[index] or 0
  local due = pending + amount
  if due <= 0 then return 0 end
  local inserted = player.character.insert {name = "coin", count = math.min(due, 10000000)}
  run.received[index] = (run.received[index] or 0) + inserted
  run.issued = (run.issued or 0) + inserted
  run.unpaid[index] = due - inserted
  if pending == 0 and inserted < due then
    player.print("[经济] 背包已满，未收金币将在本局下次结算时补发。")
  end
  return inserted
end

function Economy.grant_income(amount)
  if storage.reset.state == "running" then return 0 end
  local rates = {}
  local total = 0
  for _, player in pairs(game.connected_players) do
    local factor = Economy.activity(player)
    local id = player.force.index
    rates[id] = rates[id] or amount or Economy.payout(player.force)
    local due = rates[id]
    if factor>0 and (due > 0 or Economy.pending(player) > 0) then
      total = total + Economy.credit(player, math.max(0, math.floor(due*factor)))
    end
  end
  return total
end

return Economy
