-- 隔离回归：用实验室实际消耗科技包完成研究，只加速研究进度，不伪造完成事件。
local Event = require("utils.event")
local Market = require("market")
local Shop = require("ui.shop")
local Functions = require("maps.expanse.functions")
local Expanse = require("maps.expanse.main")
local lab, initial_coins, held, first_strike
local finished, bought, markers = 0, 0, 0
local check_invasion = Functions.check_invasion
Functions.check_invasion = function(state)
  local candidate = state.invasion_candidates[#state.invasion_candidates]
  assert(candidate.render.valid and candidate.render.sprite == "utility/danger_icon")
  markers = markers + 1
  check_invasion(state)
  local info = Expanse.get_invasion_info()
  if info.current == 0 and not first_strike then
    assert(info.seconds == 120 and info.waves >= 5)
    first_strike = game.tick
    log("[land] threshold="..info.possible.." waves="..info.waves)
  end
end

local function start(force)
  local tech = force.technologies[finished%2 == 0 and "mining-productivity-3" or "steel-plate-productivity"]
  local function unlock(t)
    for _,v in pairs(t.prerequisites) do
      if not v.researched then unlock(v) v.researched = true end
    end
  end
  unlock(tech)
  lab.clear_items_inside()
  for _,pack in pairs(tech.research_unit_ingredients) do
    assert(lab.insert{name=pack.name,count=4} > 0)
  end
  assert(force.add_research(tech))
end

Event.add(defines.events.on_research_finished,function(e)
  if not e.by_script and e.research.prototype.max_level == 4294967295 then
    finished = finished + 1
  end
end)

local function step()
  local p = game.players[1]
  local s = game.surfaces.nauvis
  local state = storage.tokens.maps_expanse_main
  if game.tick == 30 then
    initial_coins = p.get_item_count("coin")
    lab = assert(s.create_entity{name="lab",position={4.5,11.5},force=p.force})
    start(p.force)
    -- 首次完成时暂时隐藏边界箱，恢复后验证只补发一次。
    held, state.containers = state.containers, {}
  elseif game.tick > 30 and game.tick < 1500 then
    if held and finished == 1 then
      assert(state.size == 1 and state.pending_research_land == 1)
      state.containers, held = held, nil
    end
    if finished < 24 then
      if state.pending_research_land == 0 and not p.force.current_research then start(p.force) end
      lab.energy = 100000
      if p.force.current_research then p.force.research_progress = 0.9999999999 end
    elseif bought < 24 then
      if bought == 0 then
        assert(state.size == 25 and state.pending_research_land == 0 and p.get_item_count("coin")==initial_coins)
        assert(not storage.run.market_confirm or not storage.run.market_confirm[p.index])
        log("[audit] lab levels="..finished.." grants="..(state.size-1).." markers="..markers)
      end
      local market = storage.markets.nauvis.entity
      Market.sync_actions()
      local cost = storage.markets.nauvis.rate * 30
      local function buy()
        assert(p.remove_item{name="coin",count=cost} == cost)
        Shop.purchased{market=market,player_index=p.index,offer_index=2,count=1}
      end
      assert(p.insert{name="coin",count=cost}==cost)
      buy()
      assert(state.size == 25+bought and p.get_item_count("coin")==initial_coins+cost)
      buy()
      bought = bought+1
      assert(state.size == 25+bought and p.get_item_count("coin")==initial_coins)
      if bought==24 then log("[audit] market="..bought.." total markers="..markers) end
    end
  elseif game.tick == 1500 then
    assert(finished==24 and bought==24 and state.size==49 and first_strike)
    storage.markets.nauvis.entity.destructible=false
    p.character.destructible=false
  elseif first_strike and game.tick == first_strike+123*60 then
    local count=s.count_entities_filtered{type="unit",force="enemy"}
    assert(count>0)
    log("[audit] invasion units="..count.." ticks="..(game.tick-first_strike))
    script.finish_test(true)
  end
end
Event.add(defines.events.on_tick,function()
  local ok,err=xpcall(step,debug.traceback)
  if not ok then log("[land] 失败 "..err) script.finish_test(false) end
end)