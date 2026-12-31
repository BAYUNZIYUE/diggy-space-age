local Shop = require("ui.shop")

-- 模拟引擎已经按原生报价扣款后派发购买事件。
local function service(p,market,index,n)
  local row=market.get_market_items()[index]
  assert(row.offer.type=="nothing")
  local cost=0
  for _,price in ipairs(row.price) do cost=cost+price.count*(n or 1) end
  assert(p.remove_item{name="coin",count=cost}==cost)
  Shop.purchased{market=market,player_index=p.index,offer_index=index,count=n or 1}
end
local Stats = require("stats")
-- 仅由 --test-arg expanse_check 加载。测试副本模拟交货，不修改正常局。
local Event = require("utils.event")
local Expanse = require("maps.expanse.main")
local Market = require("market")
local Milestones = require("milestones")
local Reset = require("reset")
local Economy = require("economy")
local Maps = require("maps.init")
local Panels = require("ui.panels")
local Panel = require("ui.components.panel")
local Util = require("ui.util")

local function deliver(event)
  event.name = defines.events.on_gui_closed
  event.tick = game.tick
  script.get_event_handler(event.name)(event)
end

local Rewards = require("kill_rewards")
local function check_kills(p)
  local s=p.character.surface
  local balance=p.get_item_count("coin")
  local received=Economy.received(p)
  local gun=s.create_entity{name="gun-turret",position={4,6},force=p.force}
  local function kill(name,cause)
    local victim=s.create_entity{name=name,position={10,7},force="enemy"}
    assert(victim and victim.die(p.force,cause),name)
  end
  kill("small-worm-turret",p.character)
  assert(p.get_item_count("coin")==balance+20)
  kill("medium-worm-turret",gun)
  kill("big-worm-turret",gun)
  kill("behemoth-worm-turret",gun)
  kill("biter-spawner",p.character)
  kill("spitter-spawner",gun)
  kill("small-stomper-pentapod",gun)
  kill("medium-stomper-pentapod",p.character)
  kill("big-stomper-pentapod",gun)
  -- 可移动的撕咬虫/喷吐虫、以及未列入赏金表的五足虫不发金币。
  kill("small-biter",gun)
  kill("small-spitter",gun)
  kill("small-wriggler-pentapod",gun)
  kill("small-strafer-pentapod",gun)
  gun.destroy()
  local battle=storage.run.battle
  local kills=storage.run.kill_income
  -- 以物换地基础倍率 10：五足虫 500/2500/5000 ×10；沙虫 2/5/10/10 ×10；虫巢 10 ×10。
  assert(kills.total==80470 and kills.direct[p.index]==25120 and kills.shared[p.index]==55350)
  assert(battle.total==80470 and battle.shares[p.name]==80470,serpent.line(battle))
  assert(Economy.received(p)==received+80470 and p.get_item_count("coin")==balance+80470)
  for i=1,3 do
    assert(Rewards.split(20,3,0,i)+Rewards.split(20,3,2,i)+Rewards.split(20,3,1,i)==20)
  end
  Rewards.flush()
  assert(storage.run.battle==battle)
  log("[deep] 实体击杀、武器建筑、赏金与余数轮分通过")
end

-- 在清图后、地图重建前模拟引擎提前生成区块。首局还没有 active_surface_index。
local Functions = require("maps.expanse.functions")
local probes = 0
Event.add(defines.events.on_tick,function()
  local r=storage.reset
  if not r or r.state~="running" or r.phase~="rebuild" or r.preset_id~="expanse" then return end
  local s=game.surfaces.nauvis
  probes=probes+1
  local radius=probes==2 and 0 or 1
  s.request_to_generate_chunks({0,0},radius)
  s.force_generate_chunk_requests()
  assert(s.is_chunk_generated({0,0}) and s.get_tile(16,0).name=="out-of-map","提前生成的区块未置空")
  if probes==4 then
    -- 模拟未收到生成事件的遗留陆地，检查重建兜底。
    s.set_tiles({{name="grass-1",position={16,7}},{name="grass-1",position={-1,7}}},true)
    assert(s.get_tile(16,7).name=="grass-1")
  end
end)

local function check_void(expected)
  assert(probes==expected,"区块提前生成测试未触发")
  local s=game.surfaces.nauvis
  local area={{-32,-32},{32,32}}
  assert(s.count_tiles_filtered{area=area,name="out-of-map"}==64*64-256,"出生区外围虚空缺失")
  assert(s.count_tiles_filtered{area={{0,0},{16,16}},name="out-of-map"}==0,"首块地内出现虚空")
  local targets={}
  for _,c in ipairs(Expanse.get_chests()) do
    local box=storage.tokens.maps_expanse_main.containers[c.unit_number]
    assert(box.entity.valid and #box.price>0)
    targets[box.left_top.x.."_"..box.left_top.y]=true
  end
  assert(#Expanse.get_chests()==4 and targets["0_-16"] and targets["0_16"] and targets["-16_0"] and targets["16_0"])
  log("[void] round="..expected.." outside=3840/3840 chests=4")
end

local function check_step()
  local p = game.players[1]
  if game.tick == 30 then check_void(1) assert(Reset.begin("expanse")) end
  if game.tick == 60 then
    check_void(2)
    assert(Expanse.is_active() and Reset.get_state() == "idle")
    local s = game.planets.nauvis.surface
    for _,n in ipairs({'cryogenic-plant','fusion-reactor','fusion-generator'}) do
      for _,event in ipairs({defines.events.on_built_entity,defines.events.on_robot_built_entity}) do
        local pos=assert(s.find_non_colliding_position(n,{4,10},12,0.5),n)
        local e=assert(s.create_entity{name=n,position=pos,force=p.force})
        script.get_event_handler(event){name=event,tick=game.tick,entity=e,
          player_index=event==defines.events.on_built_entity and p.index or nil}
        assert(e.valid,n)
        e.destroy()
      end
    end
    log('[deep] placement: player and robot OK')
    local spawn = p.force.get_spawn_position(s)
    assert(p.character.surface == s and spawn.x == 7.5 and spawn.y == 4.5)
    assert(s.get_tile(-1, 0).name == "out-of-map")
    assert(s.count_entities_filtered{name="big-rock"} == 1)
    local market = storage.markets.nauvis.entity
    assert(market.valid and market.force == p.force)
    do
      local cost=Expanse.get_income_per_minute()
      Market.sync_actions()
      local before=p.get_item_count("coin")
      local history=storage.market_seen.nauvis
      assert(p.insert{name="coin",count=cost*2}==cost*2)
      p.opened=market
      assert(not p.gui.left.sf_shop)
      local has={}
      for _,row in ipairs(storage.markets.nauvis.offers) do has[row.name]=row end
      assert(has["stone-furnace"].pinned and has["burner-mining-drill"].pinned)
      service(p,market,1,2)
      assert(p.get_item_count("coin")==before+cost*2 and history==storage.market_seen.nauvis)
      assert(not (storage.run.refreshes and storage.run.refreshes.nauvis))
      assert(p.remove_item{name="coin",count=cost*2}==cost*2)
      p.opened=nil
    end
    market.damage(100, "enemy")
    local defense=Market.get_spawn_state("nauvis")
    assert(defense.max_hp==15000 and defense.alert_tick==game.tick,"出生市场耐久或首击警报错误")
    defense.alert_tick=game.tick-60
    assert(market.health == market.max_health - 1 and Market.get_spawn_state("nauvis").hp==market.health*100)
    Market.ensure_for_player(p)
    assert(market.health == market.max_health - 1)
    -- 让角色在游戏帧内实际使用维修包，包括一次超过原型血上限的重击。
    market.damage(11900, "enemy")
    assert(defense.alert_tick==game.tick-60,"出生市场连续报警")
    assert(market.health == 30 and Market.get_spawn_state("nauvis").hp == 3000)
    p.cursor_stack.set_stack{name="repair-pack",count=1}
    p.update_selected_entity(market.position)
    p.repair_state = {repairing=true, position=market.position}
    local signature = storage.markets.nauvis.signature
    for _ = 1, 3 do Market.ensure_for_player(p) end
    assert(storage.markets.nauvis.signature == signature)
    -- 以物换地 走纯框架定价：史诗机械装甲按 O 类，锅炉只售普通。
    assert(math.abs(Market.get_unit_price("mech-armor","epic") - 127537.137*4) < 0.01)
    assert(not Market.get_unit_price("boiler","uncommon"))
    assert(Market.get_unit_price("power-armor-mk2")<Market.get_unit_price("mech-armor"))
    local es=storage.tokens.maps_expanse_main
    es.size=1200
    assert(Expanse.get_map_income_per_minute()==900)
    es.size=1
    Panels.open(p,"scene")
    local tabs=Util.find_by_name(Panel.get(p),"sf_scene_tabs")
    assert(#tabs.children==2 and tabs.children[1].caption=="当前地图" and tabs.children[2].caption=="场景世界")
    assert(tabs.children[1].toggled and not tabs.children[2].toggled)
    assert(Util.find_by_name(Panel.get(p),"sf_panel_controls").sf_scene_tabs==tabs)
    assert(Util.find_by_name(Panel.get(p),"sf_map_intro_title").caption=="以物换地")
    script.get_event_handler(defines.events.on_gui_click){
      name=defines.events.on_gui_click,player_index=p.index,element=tabs.children[2]
    }
    assert(Util.find_by_name(Panel.get(p),"sf_world_maps"),"场景世界页缺少多副地图")
    Panels.resize(p)
    local resized=Util.find_by_name(Panel.get(p),"sf_scene_tabs")
    assert(#resized.children==2 and resized.children[2].toggled and not resized.children[1].toggled,"缩放后场景标签丢失")
    Panels.close(p)
    assert(s.count_entities_filtered{name="market"} == 1)
    assert(not Market.get_unit_price("uranium-235") and Market.get_base_price("uranium-235")==246.2555)
    assert(not Market.get_unit_price("holmium-plate") and Market.get_base_price("holmium-plate")==173.8269)
    assert(game.surfaces.vulcanus.map_gen_settings.width == 80)
    local inv = p.get_main_inventory()
    local empty = inv.count_empty_stacks()
    local count = empty * prototypes.item.stone.stack_size
    assert(inv.insert{name="stone",count=count} == count)
    Economy.grant_income(20)
    assert(Economy.pending(p)==20 and Economy.received(p)==0)
    inv.remove{name="stone",count=count}
    Economy.grant_income(20)
    assert(Economy.pending(p)==0 and p.remove_item{name="coin",count=40}==40)
    assert(Economy.received(p)==40 and Stats.snapshot(p.name).coins==40)
    local alternative_tested, rerolled_main, rerolled_copy = false,false,false
    local all=storage.tokens.maps_expanse_main.containers
    local function quote(c)
      local rows={}
      for _,item in ipairs(c.price) do
        rows[#rows+1]=item.name..item.quality..item.count
      end
      return table.concat(rows,"|")
    end
    local function current_chest(unit_number)
      for _,c in ipairs(Expanse.get_chests()) do
        if c.unit_number==unit_number then return c end
      end
    end
    local function check_reroll(chest, payer)
      local untouched={}
      for id,c in pairs(all) do
        if id~=chest.unit_number and c~=chest.alternative then
          untouched[id]={price=c.price,remaining=quote(c)}
        end
      end
      local spent=storage.run.sink or 0
      assert(payer.insert{name="coin",count=chest.reroll_cost}==chest.reroll_cost)
      deliver{entity=payer,player_index=p.index}
      assert(storage.run.sink==spent+chest.reroll_cost)
      assert(not chest.alternative.entity.valid, "重掷后旧副箱未移除")
      local after=current_chest(chest.unit_number)
      assert(after and after.price~=chest.price, "重掷后主箱丢失或报价未变")
      assert(after.rerolled, "重掷后未标记每箱限一次")
      if after.alternative then assert(after.alternative.pair_original_unit==after.unit_number) end
      for id,old in pairs(untouched) do
        assert(all[id].entity.valid and old.price==all[id].price and old.remaining==quote(all[id]),"其他地块报价变化")
      end
      return after
    end
    local axis=storage.tokens.maps_expanse_main.region_axis
    for i=1,36 do
      local chest
      for _, c in ipairs(Expanse.get_chests()) do
        local x,y=c.position.x,c.position.y
        if axis[1]==0 then x,y=y,x end
        local edge=axis[1]+axis[2]>0 and 16*i-1 or -16*(i-1)
        if math.floor(x)==edge and y>0 and y<16 then chest=c end
      end
      assert(chest, "找不到新地方向蓝箱 " .. i)
      assert(chest.reroll_cost == (5+3*i)*3, "重掷价未随总收益增长")
      assert(not chest.rerolled, "未重掷的蓝箱不应带已重掷标记")
      local entity = s.find_entity("requester-chest", chest.position)
      local event = {entity = entity, player_index = p.index}
      if i == 1 then
        local start = storage.run.start_tick
        storage.run.start_tick = game.tick - 216000
        assert(Expanse.get_chests()[1].reroll_cost == 39, "跨整点后旧箱未更新价格")
        assert(entity.insert{name="coin",count=24} == 24)
        deliver(event)
        assert(entity.get_item_count("coin")==24, "金额不足却发生扣款")
        assert(not current_chest(chest.unit_number).rerolled, "金额不足却标记了重掷")
        storage.run.start_tick = start
        -- 多放 10 金币：只收一次重掷费，多出的退回玩家；同一蓝箱不能再被重掷。
        assert(entity.insert{name="coin",count=10} == 10)
        local coins_before = p.get_item_count("coin")
        local coins_origin = coins_before
        local spent_before = storage.run.sink or 0
        local old_price = chest.price
        deliver(event)
        assert(entity.get_item_count("coin") == 0, "重掷后箱子内仍残留金币")
        assert(p.get_item_count("coin") == coins_before + 10, "多放的金币没有退回玩家")
        assert((storage.run.sink or 0) == spent_before + 24, "重掷扣费不是一次费用")
        local rerolled = current_chest(chest.unit_number)
        assert(rerolled and rerolled.rerolled and rerolled.price ~= old_price, "首次重掷未生效或未标记")
        local signature = quote(rerolled)
        local spent_after = storage.run.sink or 0
        if rerolled.alternative then
          local copy = rerolled.alternative
          local coins_now = p.get_item_count("coin")
          assert(copy.entity.insert{name="coin",count=rerolled.reroll_cost}==rerolled.reroll_cost)
          deliver{entity=copy.entity, player_index=p.index}
          assert(quote(current_chest(chest.unit_number)) == signature, "同一蓝箱被重复重掷（副箱）")
          assert(p.get_item_count("coin") == coins_now + rerolled.reroll_cost, "副箱再次投币未退回")
          assert((storage.run.sink or 0) == spent_after, "副箱再次投币仍扣费")
        end
        local coins_now = p.get_item_count("coin")
        assert(entity.insert{name="coin",count=rerolled.reroll_cost}==rerolled.reroll_cost)
        deliver(event)
        assert(entity.get_item_count("coin") == 0, "主箱再次投币未退回")
        assert(p.get_item_count("coin") == coins_now + rerolled.reroll_cost, "主箱再次投币未退回给玩家")
        assert(quote(current_chest(chest.unit_number)) == signature, "同一蓝箱被重复重掷（主箱）")
        assert((storage.run.sink or 0) == spent_after, "主箱再次投币仍扣费")
        -- 测试投币是凭空生成的，退回的金币取走，避免影响后面的第一分钟收益断言。
        local refunded = p.get_item_count("coin") - coins_origin
        if refunded > 0 then assert(p.remove_item{name="coin", count=refunded} == refunded) end
        chest = current_chest(chest.unit_number)
        entity = s.find_entity("requester-chest", chest.position)
        event.entity = entity
        rerolled_main = true
      end
      if i >= 2 and not rerolled_copy and chest.alternative then
        chest = check_reroll(chest, chest.alternative.entity)
        entity = s.find_entity("requester-chest", chest.position)
        event.entity = entity
        rerolled_copy = true
      end
      if not alternative_tested and chest.alternative then
        chest = chest.alternative
        entity = chest.entity
        event.entity = entity
        alternative_tested = true
      end
      for pass=1,1000 do
        for _, item in ipairs(chest.price) do
          entity.insert{name=item.name,count=item.count,quality=item.quality}
        end
        deliver(event)
        if not entity.valid then break end
        assert(i > 1, "一次完整交货未结算")
      end
      -- 同一帧已有另一位玩家完成交货，迟到的关箱事件应被忽略。
      deliver(event)
      assert(not entity.valid and Expanse.get_ui_state(p).size == i+1, "开箱结算错误 "..i)
    end
    assert(alternative_tested and rerolled_main and rerolled_copy)
    log("[deep] 主副箱分别投币，每个蓝箱限重掷一次并退回多放金币，其他地块剩余需求不变")
    -- 核对所有分页及越界回退，尤其是末页不足 8 组时的顺序和副箱关联。
    local all = Expanse.get_chests()
    local total_pages = math.ceil(#all / 8)
    for requested = 0, total_pages + 1 do
      local rows, count, page, pages = Expanse.get_chests(requested, 8)
      assert(count == #all and pages == total_pages and page == math.max(1, math.min(requested, pages)))
      local offset = (page - 1) * 8
      assert(#rows == math.min(8, count - offset))
      for j, row in ipairs(rows) do
        local c = all[offset + j]
        assert(row.unit_number == c.unit_number and row.price == c.price and row.alternative == c.alternative)
        assert(row.rerolled == c.rerolled and row.reroll_cost == c.reroll_cost)
        assert(row.position.x == c.position.x and row.position.y == c.position.y)
        if offset + j > 1 then assert(all[offset + j - 1].unit_number > c.unit_number) end
      end
    end
    Panels.open(p, "expanse_chests")
    local panel = Panel.parts(Panel.get(p))
    local next_page = Util.find_by_name(panel.action, "sf_chests_next")
    assert(next_page and next_page.enabled)
    Panels.on_click(p, {element=next_page,player_index=p.index})
    assert(panel.content.tags.page==2)
    Panels.close(p)
    local invasion = Expanse.get_invasion_info()
    log("[deep] 已开 36 块，待执行 "..invasion.waves.." 波")
    assert(invasion.waves > 0)
    p.character.destructible = false
    local platform = p.force.create_space_platform{name="Test",planet="nauvis",starter_pack="space-platform-starter-pack"}
    assert(platform and platform.valid)
    platform.apply_starter_pack()
    assert(platform.hub and platform.hub.valid)
    local mining = p.force.technologies["mining-productivity-3"]
    mining.level = 222
    assert(Milestones.get_victory_info().conditions[1].current == 221)
    mining.level = 223
    assert(Milestones.get_victory_info().conditions[1].met)
    mining.level = 3
    local tech = p.force.technologies["research-productivity"]
    tech.level = 44
    assert(not Milestones.get_victory_info().ready)
    tech.level = 45
    assert(Milestones.on_detect_click(p) and not Milestones.on_detect_click(p))
    log("[deep] 平台与通关 OK")
  elseif game.tick == 90 then
    local market = storage.markets.nauvis.entity
    assert(market.health > 30 and Market.get_spawn_state("nauvis").hp > 3000)
  elseif game.tick == 180 then
    local market = storage.markets.nauvis.entity
    assert(market.health == market.max_health and Market.get_spawn_state("nauvis").hp == market.max_health*100)
    p.repair_state = {repairing=false, position=market.position}
    p.cursor_stack.clear()
    local defense=Market.get_spawn_state("nauvis")
    defense.alert_tick=game.tick-300
    market.damage(12000,"enemy")
    assert(defense.critical_alert and defense.alert_tick==game.tick,"出生市场未触发危险警报")
    market.health=market.max_health
    Market.sync_repairs()
    log("[deep] 出生市场残血、维修包修满、有效耐久同步 OK")
  elseif game.tick == 3900 then
    -- 让入侵完整跑完，再单独测试出生市场被摧毁的路径。
    storage.markets.nauvis.entity.destructible = false
    assert(Economy.received(p)==156)
    assert(p.get_item_count("coin") == 116, "第一分钟实际收益错误 "..p.get_item_count("coin"))
  elseif game.tick == 3960 then
    local m=storage.markets.nauvis.entity
    local run=storage.run
    assert(Economy.income_for_hours(100)==200 and Economy.income_for_hours(39)==200
      and Economy.income_for_hours(38)==195 and Economy.rate(2120,4)==1066)
    local expanse_cfg = Maps.active().economy
    assert(expanse_cfg.rate, "以物换地缺少专属分配公式")
    local cap_cases = {{1,1100},{2,1040},{3,980},{4,920},{5,860},{6,800},{7,800},{8,800}}
    for _,case in ipairs(cap_cases) do
      assert(expanse_cfg.rate(1100, case[1]) == case[2], "以物换地人数封顶错误 " .. case[1])
    end
    assert(expanse_cfg.rate(8, 6) == 8, "以物换地开局收益错误")
    assert(expanse_cfg.rate(534, 6) == 390, "以物换地 534 基础收益 6 人计算错误")
    assert(expanse_cfg.rate(2000, 6) == 800, "以物换地 6 人收益未封顶 800")
    assert(expanse_cfg.rate(2000, 1) == 1100, "以物换地单人收益未封顶 1100")
    assert(string.find(expanse_cfg.share_rule, "6 人及以上 800", 1, true), "以物换地分配说明缺失")
    assert(Economy.activity{connected=false}==0)
    for _,case in ipairs({{35999,1},{36000,0.5},{54000,0}}) do
      assert(Economy.activity{connected=true,character=true,afk_time=case[1]}==case[2])
    end
    local force=p.force
    force.technologies["automation"].researched=true
    force.technologies["electronics"].researched=true
    force.technologies["quality-module"].researched=true
    force.technologies["epic-quality"].researched=true
    Market.invalidate()
    Market.ensure_for_player(p)
    local function assert_unified_board()
      local seen_unpinned, has = false, {}
      for _,o in ipairs(storage.markets.nauvis.offers) do
        assert(o.name~="tree-seed")
        assert(o.quality~="legendary", "市场不应卖传说")
        assert(not o.featured, "不应再有特殊精选货架")
        if o.pinned then
          assert(not seen_unpinned, "置顶固定锚点没有排在最前")
        else
          seen_unpinned=true
        end
        has[o.name]=o
      end
      for _,name in ipairs{"wood","iron-ore","copper-ore","stone","coal"} do
        assert(has[name] and has[name].pinned==true and has[name].fixed==true, "缺少置顶固定锚点 "..name)
      end
      assert(has["iron-ore"].lot_count==100 and has["iron-ore"].lot_price==5)
      assert(has.wood.lot_count==100 and has.wood.lot_price==25)
      assert(not has["iron-plate"])
    end
    assert_unified_board()
    local cost=Expanse.get_income_per_minute()
    p.insert{name="coin",count=cost}
    local balance=p.get_item_count("coin")
    p.opened=m
    Market.sync_actions()
    assert(not p.gui.left.sf_shop)
    local previous, remote=storage.markets.nauvis.offers, storage.market_seen.vulcanus
    local discount=Market.discount()
    service(p,m,1)
    assert(p.get_item_count("coin")==balance)
    service(p,m,1)
    assert(p.get_item_count("coin")==balance-cost)
    assert(run.spent[p.index].refresh==cost)
    assert(remote==storage.market_seen.vulcanus and Market.discount()==discount)
    local seen=storage.market_seen.nauvis
    assert(next(seen) and not seen.wood)
    for _,o in ipairs(previous) do
      if not o.pinned then assert(seen[o.name]==0, "手动换货未记忆 "..o.name) end
    end
    local manual_signature=storage.markets.nauvis.signature
    Market.invalidate()
    Market.ensure_all(false)
    assert(seen==storage.market_seen.nauvis and manual_signature==storage.markets.nauvis.signature,
      "同轮重算改变了本星历史或手动货架")
    assert_unified_board()
    assert(p.insert{name="coin",count=cost}==cost)
    service(p,m,1)
    assert(p.get_item_count("coin")==balance and run.spent[p.index].refresh==cost)
    local history=run.refreshes.nauvis
    history.until_tick=game.tick
    Market.refresh_all()
    assert(m.get_market_items()[1].price[1].count==cost)
    local offers=storage.markets.nauvis.offers
    local first=offers[1]
    Shop.purchased{market=m,player_index=p.index,offer_index=3,count=3}
    assert(run.spent[p.index].market==3*first.lot_price and run.spent[p.index].total==run.sink)
    -- 永久固定售卖商品置顶：出生地市场的木材必须排在市场和面板第一格。
    assert(offers[1].name=="wood" and offers[1].pinned==true, "永久固定售卖木材没有放在市场第一格")
    -- 两个操作在商品前，原生购买索引必须偏移两格。
    local native=m.get_market_items()
    table.remove(native,1)
    table.remove(native,1)
    assert(#native==#offers, "原生市场商品数量与状态不一致")
    assert(native[1].offer.item=="wood", "原生市场第一格不是永久木材")
    for i,o in ipairs(offers) do
      assert(native[i].offer.item==o.name and native[i].offer.count==o.lot_count, "原生市场数量错误")
      local paid=0
      for _,price in ipairs(native[i].price) do paid=paid+price.count end
      assert(paid==o.lot_price and o.unit_price>=1, "原生市场按个单价错误")
      assert(o.quality~="legendary", "市场不应卖传说")
      assert(o.count==o.stack_size and o.stack_size==prototypes.item[o.name].stack_size, "右键一组不是物品堆叠数")
      assert(o.price==o.stack_price, "整组总价记录错误")
      assert(o.unit_price==math.max(1,math.ceil(o.raw_unit_price-1e-9)), "单个价与浮动后单价不一致")
      assert(o.stack_price==math.max(1,math.ceil(o.raw_unit_price*o.stack_size-1e-9)), "一组价格折算错误")
    end
    local old_size=Expanse.get_ui_state(p).size
    local land_cost=Expanse.get_income_per_minute()*30
    assert(p.insert{name="coin",count=land_cost}==land_cost)
    service(p,m,2)
    assert(p.get_item_count("coin")==land_cost+balance and Expanse.get_ui_state(p).size==old_size)
    service(p,m,2)
    assert(p.get_item_count("coin")==balance)
    assert(run.spent[p.index].land==land_cost and Expanse.get_ui_state(p).size==old_size+1)
    assert(storage.markets.nauvis.rate==Expanse.get_income_per_minute())
    p.opened=nil
    check_kills(p)
    log("[deep] 挂机分档、多人、双击刷新、冷却、统一规则货架和消费账目通过")
  elseif game.tick == 4200 then
    -- 科技或市场重算会把出生市场恢复为可破坏；等重算结束后再保护，入侵跑完前不再被摧毁。
    storage.markets.nauvis.entity.destructible=false
  elseif game.tick == 4620 then
    assert(not storage.run.battle, "击杀奖励未汇总播报")
  elseif game.tick == 11400 then
    assert(Expanse.get_invasion_info().waves == 0)
    local s=game.planets.nauvis.surface
    local n=s.count_entities_filtered{type="unit",force="enemy"}
    log("[deep] 入侵结算，单位数 "..n)
    assert(n>0)
    local m=storage.markets.nauvis.entity
    m.destructible=true
    m.damage(100,"enemy")
    assert(Market.get_spawn_state("nauvis").hp < m.max_health*100)
    for _ = 1, 101 do
      if not m.valid then break end
      m.damage(m.max_health, "enemy")
    end
    assert(not m.valid and Reset.get_state()=="countdown" and Reset.countdown_remaining()==5)
    assert(p.gui.screen.sf_market_reset_notice)
    assert(not Market.ensure_surface(s,true))
  elseif game.tick>11400 and game.tick<11700 then
    assert(Reset.countdown_remaining()==math.ceil((11700-game.tick)/60))
    assert(p.gui.screen.sf_market_reset_notice and game.surfaces.nauvis.count_entities_filtered{name="market"}==0)
  elseif game.tick==11760 then
    check_void(3)
    assert(not p.gui.screen.sf_market_reset_notice)
    assert(Reset.get_state()=="idle" and storage.run.id==3 and Expanse.is_active())
    assert(#Expanse.get_chests()==4 and Expanse.get_ui_state(p).size == 1)
    assert(Economy.received(p)==0)
    assert(not storage.milestones.victory and p.get_item_count("coin")==0)
    assert(game.surfaces.nauvis.count_entities_filtered{name="market"}==1)
    for _, surface in pairs(game.surfaces) do assert(not surface.platform, "重置后平台仍存在") end
    assert(Market.get_refresh_serial() == 0 and Economy.income_per_minute() == 5)
    local armor=p.get_inventory(defines.inventory.character_armor)
    armor[1].set_stack{name="power-armor"}
    assert(armor[1].grid.put{name="battery-equipment"})
    p.insert{name="uranium-235",count=22}
    assert(Reset.begin("expanse"))
  elseif game.tick==11820 then
    check_void(4)
    local state=storage.tokens.maps_expanse_main
    local list=Expanse.get_chests()
    local id=list[1].unit_number
    state.containers[id].entity.destroy()
    state.containers[id]=nil
    Functions.ensure_spawn_edges(state,game.surfaces.nauvis)
    check_void(4)
    for i=2,4 do assert(state.containers[list[i].unit_number].price==list[i].price) end
    assert(storage.run.id==4 and storage.run.preset_id=="expanse" and Reset.get_state()=="idle")
    assert(game.surfaces.nauvis.ignore_surface_conditions)
    assert(game.surfaces.vulcanus.map_gen_settings.width == 80)
    assert(math.abs(Market.get_unit_price("mech-armor","epic") - 127537.137*4) < 0.01)
    assert(game.surfaces.nauvis.get_tile(-1,0).name=="out-of-map")
    assert(game.ticks_played<60 and p.get_item_count("uranium-235")==0)
    assert(p.get_inventory(defines.inventory.character_armor).is_empty())
    local finish=script.get_event_handler(defines.events.on_research_finished)
    local tech=p.force.technologies["mining-productivity-3"]
    finish{research=tech,by_script=true,name=defines.events.on_research_finished,tick=game.tick}
    assert(state.size==1)
    finish{research=tech,by_script=false,name=defines.events.on_research_finished,tick=game.tick}
    assert(state.size==2 and state.pending_research_land==0)
    log("[deep] 出生市场摧毁重开及手动重开 OK")
    script.finish_test(true)
  end
end
Event.on_nth_tick(30,function()
  local ok,err=xpcall(check_step,debug.traceback)
  if not ok then log("[deep] 失败 "..err) script.finish_test(false) end
end)
