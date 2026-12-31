--[[
无头自检：以物换地 + 通关检测 + 市场 + 时间金币。

覆盖：
  - maps/ 注册表（expanse）
  - 基础 UI（场景 / 投票 / 在线 / 地图重置 / 排行榜）
  - 通关检测按钮
  - 地图专属按钮和面板
  - 地图重置
  - 出生点市场 / 科技门槛 / 品质占比 / 定价锚点
  - 时间金币公式与发放
  - storage 可序列化检查
  - 多人重生落点互不重复

运行：
  factorio --test-scenario 场景世界 --test-arg selfcheck --test-ticks 7200
]]--

local Event = require("utils.event")
local Config = require("config")
local Maps = require("maps.init")
local MarketData = require("market_data")
local Market = require("market")
local Expanse = require("maps.expanse.main")
local ExpanseFunctions = require("maps.expanse.functions")
local T = require("ui.tokens")
local Util = require("ui.util")
local Topbar = require("ui.topbar")
local Panels = require("ui.panels")
local Scene = require("ui.screens.scene")
local Stats = require("stats")
local Contribution = require("contribution")
local LB = require("leaderboard")
local Milestones = require("milestones")
local Reset = require("reset")
local Poll = require("poll_data")
local Popup = require("ui.poll_popup")
local Banner = require("ui.banner")
local Panel = require("ui.components.panel")
local Layout = require("ui.layout")
local Research = require("research_income")
local Economy = require("economy")

local Selfcheck = {}
local RESET_TIMEOUT_TICKS = 3600

local state = 0
local run_before = 0

local function logf(fmt, ...)
  log("[selfcheck] " .. string.format(fmt, ...))
end

local function check(condition, message)
  if not condition then
    error(message, 0)
  end
end

--- Factorio 存档不能序列化 Lua 函数；遍历 storage 提前发现这类问题。
local function check_storage_serializable()
  local seen = {}
  local stack = { { value = storage, path = "storage" } }
  while #stack > 0 do
    local item = table.remove(stack)
    local value = item.value
    if type(value) == "table" and not seen[value] then
      seen[value] = true
      for key, child in pairs(value) do
        local child_path = item.path .. "." .. tostring(key)
        if type(child) == "function" then
          check(false, "storage 里存在函数，无法保存：" .. child_path)
        elseif type(child) == "table" then
          stack[#stack + 1] = { value = child, path = child_path }
        end
      end
    end
  end
end

local function send(player, kind, element)
  check(element and element.valid, "缺少真实事件元素：" .. kind)
  script.get_event_handler(defines.events[kind]) {
    name = defines.events[kind],
    player_index = player.index,
    element = element,
  }
end

local function node(player, name)
  return Util.find_by_name(Panel.get(player), name)
end

local function top_group(player)
  return player.gui.top.sf_hud.sf_top_bar.sf_top_main.sf_top_group
end

local function top_button(player, id)
  return Topbar.button(top_group(player), id)
end

local function top_click(player, id)
  send(player, "on_gui_click", top_button(player, id))
end

local function click(player, name)
  send(player, "on_gui_click", node(player, name))
end

local expected_ids = { "expanse", "danger_ore", "diggy" }

local function check_registry()
  check(#Config.presets == #expected_ids, "地图数量错误")
  for i, id in ipairs(expected_ids) do
    local map = Config.presets[i]
    check(map.id == id and map.order == i and Maps.by_id[id] == map, "地图注册顺序错误：" .. id)
    check(prototypes.map_gen_preset[map.map_gen_preset], "地图生成预设不存在：" .. id)
  end
  check(not Maps.by_id.default, "已删除的默认地图仍在注册表")
  check(Maps.active_id() == "expanse" and storage.run.id == 1, "首局未直接进入以物换地")
  check(game.surfaces.expanse_source.map_gen_settings.seed == game.default_map_gen_settings.seed, "首局地形种子错误")
  local map = Maps.active()
  check(map.market.reset_delay_ticks == 300 and map.market.repairable, "出生市场规则未接入")
  check(map.reset_command == "expanse-reset" and map.spawn.radius == 14, "地图重置配置错误")
  check(Economy.payout() == 8 and Economy.market_rate() == 8, "收益规则未接入")
  local actor = {connected=true,character=true,afk_time=36000}
  check(Economy.activity(actor)==0.5,"挂机十分钟应减半")
  actor.afk_time=54000
  check(Economy.activity(actor)==0 and Economy.rate(900,4)==456 and Economy.rate(12,4)==12,"挂机或分配错误")
  check(game.forces.player.technologies["atomic-bomb"].enabled, "以物换地应允许研发原子弹")
  -- 独立阵营核对完整原版科技树。
  local data = Research.scan(game.create_force("income_audit"))
  local cents=0
  for i,n in ipairs({15,46,14,50,13,20,6,17,6,8,16,1,1,9,0}) do
    check((data.totals[i] or 0)==n,"科技数量异常 "..Research.tiers[i][1].." "..tostring(data.totals[i]))
    cents=cents+n*Research.tiers[i][2]
  end
  check(cents==67950 and data.cents==0 and Research.cap==700,"初始或满科技收益异常")
  check(Maps.by_id.expanse.map_gen_preset == "default", "以物换地生成预设错误")
  check(Maps.victory_enabled(), "以物换地没有启用通关检测")
  check(Maps.by_id.expanse.features == nil or Maps.by_id.expanse.features.victory_check ~= false,
    "以物换地没有使用框架默认的通关检测")
  local conditions = Config.victory_defaults.conditions
  check(#conditions == 2 and conditions[1].level == 222 and conditions[2].level == 44,
    "框架通关条件应为采矿产能 222 级或科研产能 44 级")
  check(not Maps.by_id.expanse.victory, "以物换地应使用框架等级")
  local victory = Milestones.get_victory_info()
  check(victory.conditions[1].current == 0, "开局采矿产能已研发等级不是 0")
  check(victory.conditions[2].current == 0, "开局科研产能已研发等级不是 0")
  check(Maps.by_id.expanse.surface_name == "nauvis", "以物换地表面名不是 nauvis")
  logf("maps 注册表 / 以物换地 / 通关条件 / 开局 0 级 OK")
end

local function market_on(planet_name)
  local planet = game.planets[planet_name]
  local surface = planet and planet.surface
  if not surface or not surface.valid then
    return nil
  end
  local spawn = game.forces.player.get_spawn_position(surface)
  local markets = surface.find_entities_filtered {
    name = "market",
    position = spawn,
    radius = 12,
  }
  return markets[1], surface
end

local function check_gleba_eggs()
  local market = market_on("gleba")
  check(market, "句芒市场不存在")
  local found = 0
  for _, row in ipairs(market.get_market_items() or {}) do
    if row.offer.item == "pentapod-egg" then
      found = found + 1
      check(row.offer.count == 20 and (row.offer.quality or "normal") == "normal", "五足虫卵应为普通品质整组出售")
      check(#row.price == 1 and row.price[1].name == "coin" and row.price[1].count == 500,
        "句芒五足虫卵应固定为每组 500 金币")
    end
  end
  check(found == 1, "句芒市场五足虫卵缺失或重复")
  local info = Market.get_item_info("pentapod-egg")
  check(info.stack_size == 20 and info.prices.normal == 25 and info.stack_prices.normal == 500
    and info.pinned and not info.quality_capable, "五足虫卵价格表异常")
end

local function product_rows(entity,actions)
  local rows=entity.get_market_items()
  for i=1,actions do
    check(rows[1] and rows[1].offer.type=="nothing","市场缺少操作 "..i)
    table.remove(rows,1)
  end
  return rows
end

local Rotation = require("market_rotation")

local function check_rotation_rules()
  local known={}
  local function has(n) return known[n] end
  known.military=true
  assert(Rotation.stage(has)==0)
  for i,t in ipairs({"logistic","chemical","utility","space","electromagnetic","cryogenic","promethium"}) do
    local name=t.."-science-pack"
    assert(game.forces.player.technologies[name],name)
    known[name]=true
    assert(Rotation.stage(has)==i)
  end
  for _,name in ipairs({"agricultural","metallurgic","electromagnetic"}) do
    known={[name.."-science-pack"]=true}
    assert(Rotation.stage(has)==5)
  end
  known={["production-science-pack"]=true,["speed-module-3"]=true,["logistics-3"]=true}
  assert(Rotation.stage(has)==3 and Rotation.rule("transport-belt",3,has)==0)
  assert(Rotation.rule("speed-module",3,has)==0.2 and Rotation.rule("quality-module",3,has)==1)
  assert(Rotation.rule("speed-module-2",3,has)==0.6 and Rotation.rule("speed-module-3",3,has)==1.5)
  assert(Rotation.rule("beacon",5,has)==1.8 and Rotation.rule("pipe",7,has)==1)
  for stage,expected in pairs({[2]={6,10,4},[3]={7,10,3},[4]={8,9,3},[5]={9,9,2},[6]={10,8,2},[7]={10,9,1}}) do
    local pools={{1},{2},{3},{},{},{}}
    local used={0,0,0,0}
    for i=1,20 do
      local g=Rotation.choose(pools,stage,used,i)[1]
      used[g]=used[g]+1
    end
    for i=1,3 do assert(used[i]==expected[i]) end
  end
end

local function check_rotation_board()
  local force=game.forces.player
  local green=force.technologies["logistic-science-pack"]
  green.researched=true
  force.technologies["promethium-science-pack"].researched=true
  local chests=storage.tokens.maps_expanse_main.containers
  local main,copy
  for _,c in pairs(chests) do
    if c.entity.valid then
      if c.is_pair_copy then copy=c else main=c end
    end
  end
  assert(main)
  local saved=main.price
  local other=copy and copy.price
  local need={}
  for _,n in ipairs({"wooden-chest","stone-furnace","burner-inserter","burner-mining-drill","light-armor","iron-chest","assembling-machine-1","transport-belt","shotgun","iron-plate"}) do
    need[#need+1]={name=n,count=1,quality="normal"}
  end
  main.price=need
  if copy then copy.price={{name="small-electric-pole",count=2,quality="normal"}} end
  local has=function(n) return force.technologies[n] and force.technologies[n].researched end
  -- 重新解锁科技，同一轮重算不应提前结束两轮优先期。
  local tech=force.technologies["automation-3"]
  tech.researched=false
  Market.invalidate()
  Market.ensure_all(false)
  tech.researched=true
  local function fresh() return storage.markets.nauvis.rotation.fresh["assembling-machine-3"] end
  for _=1,2 do
    Market.invalidate()
    Market.ensure_all(false)
    assert(fresh()==2)
  end
  local count=0
  for round=1,8 do
    Market.refresh_all()
    local state=storage.markets.nauvis
    assert(fresh()==(round==1 and 1 or nil))
    assert(state.rotation.stage==7 and state.count==40)
    local ordinary,temporary=0,0
    for _,o in ipairs(state.offers) do
      if not o.pinned and o.quality=="normal" then ordinary=ordinary+1 end
      assert(o.name~="iron-plate")
      if o.temporary then
        temporary=temporary+1
        assert(o.quality=="normal" and Rotation.rule(o.name,7,has)==0)
      elseif not o.pinned then
        assert(Rotation.rule(o.name,7,has)>0)
      end
      if not o.pinned then assert(not state.rotation.blocked[o.name],o.name) end
    end
    assert(temporary<=math.floor(ordinary/10))
    count=count+temporary
  end
  assert(count>0)
  main.price=saved
  if copy then copy.price=other end
  local before=storage.market_seen.nauvis
  Market.sync_actions()
  local live=Expanse.market_demand()
  for _,o in ipairs(storage.markets.nauvis.offers) do assert(not o.temporary or live[o.name]) end
  assert(storage.market_seen.nauvis==before)
  log("[rotation] T0-T7, quotas, 8 boards, temporary slots="..count)
end

local function check_planets_and_markets()
  check_rotation_rules()
  check_gleba_eggs()
  for _, planet in pairs(game.planets) do
    local surface = planet.surface
    check(surface and surface.valid, "行星表面未创建：" .. tostring(planet.name))
    local spawn = game.forces.player.get_spawn_position(surface)
    local markets = surface.find_entities_filtered {
      name = "market",
      position = spawn,
      radius = 12,
    }
    check(#markets >= 1, "行星出生点没有市场：" .. tostring(planet.name))

    local offers = product_rows(markets[1],planet.name=="nauvis" and 2 or 1)
    check(markets[1].get_market_items()[1].price[1].count==8,"以物换地刷新价格不对")
    check(#offers <= 40, "市场商品数量超过上限：" .. tostring(planet.name))
    if planet.name == "nauvis" then
      check(#offers > 0, "Nauvis 市场没有商品")
    end
    local state_offers = storage.markets and storage.markets[surface.name] and storage.markets[surface.name].offers or {}
    if planet.name == "nauvis" then
      check(state_offers[1] and state_offers[1].name == "wood" and state_offers[1].pinned == true,
        "永久木材没有放在 Nauvis 市场第一格")
    end
    local seen_non_pinned = false
    for index, offer in ipairs(offers) do
      local item = offer.offer and offer.offer.item
      local entry = item and MarketData.items[item]
      check(entry and entry.planet == planet.name,
        "市场出现其他星球物品：" .. tostring(planet.name) .. " / " .. tostring(item))
      check(Market.get_item_info(item).sellable,"禁售品上架："..item)
      check(offer.price and #offer.price > 0, "市场商品缺少价格：" .. tostring(item))
      check(offer.offer.count == state_offers[index].lot_count, "单笔数量错误：" .. item)
      local state_offer = state_offers[index]
      check(state_offer and state_offer.name == item, "市场商品与状态报价错位：" .. tostring(item))
      local paid = 0
      for _, price in ipairs(offer.price) do paid = paid + (price.count or 0) end
      local unit = state_offer.unit_price
      check(unit and state_offer.lot_price == paid and unit >= 1, "市场单价不是整数金币：" .. tostring(item))
      local stack_size = prototypes.item[item].stack_size
      check(state_offer.stack_size == stack_size and state_offer.count == stack_size,
        "整组数量不是物品堆叠数：" .. tostring(item))
      check(state_offer.price == state_offer.stack_price, "整组总价记录与一组价格不一致：" .. tostring(item))
      local raw = state_offer.raw_unit_price
      check(raw and raw > 0 and unit == math.max(1, math.ceil(raw - 1e-9)),
        "单个价与浮动后单价不一致：" .. tostring(item))
      check(state_offer.stack_price == math.max(1, math.ceil(raw * stack_size - 1e-9)),
        "一组价格与堆叠数折算不符：" .. tostring(item))
      check(state_offer.quality ~= "legendary", "市场不应出售传说品质：" .. tostring(item))
      local info = Market.get_item_info(item)
      if not info.quality_capable then
        check((state_offer.quality or "normal") == "normal", "无品质物品出现品质货架：" .. tostring(item))
      end
      if state_offer.fixed then
        check(math.abs(raw * state_offer.count - state_offer.stack_price) <= 1e-6
          or state_offer.stack_price == state_offer.price,
          "固定锚点价格不应浮动：" .. tostring(item))
      end
      if state_offer.pinned then
        check(not seen_non_pinned, "永久固定售卖商品没有排在最前：" .. tostring(item))
      else
        seen_non_pinned = true
      end
      if planet.name == "aquilo" then
        check(item ~= "fusion-reactor", "开局不应出现聚变反应堆")
      end
    end
  end

  local function check_starters(expected)
    local items={}
    for _,row in ipairs(storage.markets.nauvis.offers) do
      if not row.temporary then items[row.name]=(items[row.name] or 0)+1 end
    end
    for _,name in ipairs{"stone-furnace","burner-mining-drill"} do
      check((items[name] or 0)==expected,"开荒商品数量错误 "..name)
      check(Market.item_unlocked(game.surfaces.nauvis,name)==(expected==1 or Expanse.market_demand()[name]==true),"绿瓶门槛错误 "..name)
    end
  end
  check_starters(1)
  for _,name in ipairs{"wooden-chest","stone-brick","transport-belt","burner-inserter","iron-chest","light-armor"} do
    check(Market.item_unlocked(game.surfaces.nauvis,name),"初始配方未入池 "..name)
  end
  check(not Market.item_unlocked(game.surfaces.nauvis,"assembling-machine-1"),"组装机提前上架")
  local player=game.players[1]
  local purchase=script.get_event_handler(defines.events.on_market_item_purchased)
  local function confirm_refresh(surface)
    local entity=storage.markets[surface].entity
    for i=1,2 do
      check(player.remove_item{name="coin",count=8}==8,"模拟刷新扣款失败")
      purchase{market=entity,player_index=player.index,offer_index=1,count=1,
        name=defines.events.on_market_item_purchased,tick=game.tick}
    end
  end
  local balance=player.get_item_count("coin")
  check(player.insert{name="coin",count=8}==8,"以物换地刷新测试缺少空间")
  -- 模拟旧档外星货架仍保留买地操作，原生扣款后必须全退并同步。
  do
    local old=storage.markets.vulcanus
    local rows=storage.markets.nauvis.entity.get_market_items()
    old.entity.clear_market_items()
    old.entity.add_market_item(rows[1])
    old.entity.add_market_item(rows[2])
    old.action_count=2
    local before=player.get_item_count("coin")
    purchase{market=old.entity,player_index=player.index,offer_index=2,count=1,
      name=defines.events.on_market_item_purchased,tick=game.tick}
    check(player.remove_item{name="coin",count=240}==240 and player.get_item_count("coin")==before,
      "旧档外星买地未全额退款")
    check(old.action_count==1 and #old.entity.get_market_items()==#old.offers+1,"旧档外星操作未清除")
  end
  confirm_refresh("vulcanus")
  check(player.get_item_count("coin")==balance+8 and not storage.run.refreshes,"固定货架未退款")
  confirm_refresh("nauvis")
  check(player.get_item_count("coin")==balance and storage.run.spent[player.index].refresh==8,
    "以物换地刷新扣款错误")
  check_starters(1)
  local green=game.forces.player.technologies["logistic-science-pack"]
  green.researched=true
  Market.invalidate()
  Market.ensure_all(false)
  check_starters(0)
  green.researched=false
  Market.invalidate()
  Market.ensure_all(false)
  check_starters(1)
  -- 核对木材原生整组报价。
  local nauvis_market = market_on("nauvis")
  check(nauvis_market, "Nauvis 市场不存在")
  local function earth_wood()
    for _, offer in ipairs(nauvis_market.get_market_items() or {}) do
      if offer.offer and offer.offer.item == "wood" then
        return offer
      end
    end
    return nil
  end
  local function earth_wood_state()
    for _, offer in ipairs(storage.markets.nauvis.offers or {}) do
      if offer.name == "wood" and (offer.quality or "normal") == "normal" then
        return offer
      end
    end
    return nil
  end
  local wood = earth_wood()
  check(wood, "地球市场没有永久木材")
  check(wood.offer.count == 100 and wood.price[1].count == 25, "木材应为 25 金/100 个")
  check(earth_wood_state().lot_price == 25, "木材面板价格与原生价格不符")

  -- 出生市场：100 倍有效血量，可打爆；非出生市场无敌、不可拆除。
  local spawn_state = Market.get_spawn_state("nauvis")
  check(spawn_state, "Nauvis 出生市场没有注册")
  check(spawn_state.max_hp == nauvis_market.max_health * 100, "出生市场有效血量不是 100 倍")
  check(spawn_state.hp == spawn_state.max_hp, "出生市场初始血量不是满的")
  check(nauvis_market.destructible == true, "出生市场不可打爆")
  check(nauvis_market.minable_flag == false, "出生市场可拆除")
  check(nauvis_market.operable == true, "出生市场不能打开")
  check(nauvis_market.rotatable == false, "出生市场可旋转")
  local vulcanus_market = market_on("vulcanus")
  check(vulcanus_market, "Vulcanus 市场不存在")
  check(vulcanus_market.destructible == false, "非出生市场可被打爆")
  check(vulcanus_market.minable_flag == false, "非出生市场可拆除")
  check(vulcanus_market.operable == true, "非出生市场不能打开")
  check(vulcanus_market.rotatable == false, "非出生市场可旋转")

  local total, sale, fixed, quality = 0, 0, 0, 0
  for name, entry in pairs(MarketData.items) do
    total = total + 1
    local info = Market.get_item_info(name)
    check(info and Market.get_base_price(name) > 0, "缺少原型或基础价：" .. name)
    check(Market.get_unit_price(name,"legendary") == nil, "出现传说价格：" .. name)
    if info.sellable then
      sale = sale + 1
      if info.fixed then fixed = fixed + 1 end
      if info.quality_capable then quality = quality + 1 end
      check(info.fixed or (prototypes.recipe[name] and prototypes.recipe[name].enabled)
        or (info.tech and game.forces.player.technologies[info.tech]), "缺少上架科技：" .. name)
      check(info.prices.normal > 0 and (info.prices.epic ~= nil) == info.quality_capable, name)
    else
      check(entry.class == "X" and not Market.get_unit_price(name), "禁售规则异常：" .. name)
    end
  end
  check(total == 283 and sale == 191 and fixed == 19 and quality == 41,
    string.format("总数/上架/常驻/品质数量错误 %d/%d/%d/%d",total,sale,fixed,quality))
  check(Market.get_base_price("iron-plate") > 0 and not Market.get_unit_price("iron-plate"), "铁板应保留估值且禁售")
  check(Market.get_base_price("assembling-machine-1")==50,"基础锚点错误")
  local expected_rates = {A={1,2,3,6},L={1,3,4,6},O={1,2,3,4}}
  for name, entry in pairs(MarketData.items) do
    local rates = expected_rates[entry.class]
    if not rates then check(not Market.get_unit_price(name,"uncommon"),"非品质类上架品质 "..name) end
    if rates then
      for i,q in ipairs{"normal","uncommon","rare","epic"} do
        check(Market.get_unit_price(name,q) == entry.base_price * rates[i], "品质倍率错误：" .. name)
        check(Market.get_quality_multiplier(q,entry.class) == rates[i], "默认品质倍率错误：" .. q)
      end
    end
  end
  check(Market.get_unit_price("mech-armor","epic") == 127537.137 * 4, "史诗机械装甲价格错误")
  check(not Market.get_unit_price("heavy-armor","rare"), "重甲不应有品质")
  check(Market.get_category("speed-module-3") == "A", "3级插件类别错误")
  check(Market.get_category("mech-armor") == "O", "装甲类别错误")
  check(Market.get_category("assembling-machine-3") == "C", "生产建筑类别错误")
  check(Market.get_category("gun-turret") == "H", "武器建筑类别错误")
  check(Market.get_item_info("thruster").planet == "nauvis", "太空建筑没有放到地球市场")
  check(MarketData.items["space-platform-hub"] == nil, "太空平台枢纽仍在售卖数据中")
  local force = game.forces.player
  for _,spec in ipairs(MarketData.permanent) do
    local entry = MarketData.items[spec.item]
    local surface = game.planets[entry.planet].surface
    local t = spec.tech and force.technologies[spec.tech]
    if t then
      local before = t.researched
      t.researched = false
      check(not Market.item_unlocked(surface,spec.item),"装卸机提前解锁："..spec.item)
      t.researched = true
      check(Market.item_unlocked(surface,spec.item),"装卸机未解锁："..spec.item)
      t.researched = before
    else
      check(Market.item_unlocked(surface,spec.item),"常驻商品未上架："..spec.item)
    end
  end

  -- 科技门槛：配方锁回时不可售，解锁后可售，再锁回不可售。
  local aquilo_market, aquilo_surface = market_on("aquilo")
  check(aquilo_market and aquilo_surface, "Aquilo 市场不存在")
  local fusion = game.forces.player.recipes["fusion-reactor"]
  fusion.enabled = false
  check(not Market.item_unlocked(aquilo_surface, "fusion-reactor"), "锁回科技后物品仍判定可售")
  force.technologies["fusion-reactor"].researched = true
  fusion.enabled = true
  check(Market.item_unlocked(aquilo_surface, "fusion-reactor"), "解锁科技后物品没有判定可售")
  fusion.enabled = false
  check(not Market.item_unlocked(aquilo_surface, "fusion-reactor"), "再次锁回后物品仍判定可售")

  force.technologies["fusion-reactor"].researched = false
  -- 仅解锁商品对应科技，避免改变通关检测使用的无限科技等级。
  for name, entry in pairs(MarketData.items) do
    local info = Market.get_item_info(name)
    if info.sellable and info.tech then force.technologies[info.tech].researched = true end
  end
  check_rotation_board()
  -- 品质：研究品质插件后，刷新市场，品质仅作可选附加报价。
  local nauvis_market = market_on("nauvis")
  check(nauvis_market, "Nauvis 市场不存在")
  game.forces.player.technologies["quality-module"].researched = true
  Market.refresh_all()
  local total_offers = 0
  local quality_offers = 0
  local function check_quality_board()
    total_offers = 0
    quality_offers = 0
    for _, offer in ipairs(nauvis_market.get_market_items() or {}) do
      total_offers = total_offers + 1
      local item = offer.offer and offer.offer.item
      local quality = offer.offer and offer.offer.quality or "normal"
      check(quality ~= "legendary", "刷新后市场出现传说品质：" .. tostring(item))
      if quality ~= "normal" then
        quality_offers = quality_offers + 1
        local info = item and Market.get_item_info(item)
        check(info and info.quality_capable, "无品质物品出现品质货架：" .. tostring(item))
      end
    end
  end
  check_quality_board()
  check(total_offers > 0, "品质刷新后 Nauvis 市场没有商品")
  -- 即使研究传说品质科技，市场仍永不上架传说。
  local legendary_tech = game.forces.player.technologies["legendary-quality"]
  if legendary_tech then
    legendary_tech.researched = true
    Market.refresh_all()
    check_quality_board()
    check(total_offers > 0, "研究传说科技后 Nauvis 市场没有商品")
  end
  check(storage.market_seen and storage.market_seen.nauvis, "市场轮换记忆没有写入")
  check_gleba_eggs()
  local wood_after = earth_wood()
  check(wood_after, "刷新后地球木材消失")
  check(wood_after.offer.count == 100 and wood_after.price[1].count == 25, "刷新后木材报价变化")
  for name, entry in pairs(MarketData.items) do
    if entry.class ~= "X" then
      local has=function(n) return force.technologies[n] and force.technologies[n].researched end
      local eligible=Rotation.rule(name,Rotation.stage(has),has)>0 or Expanse.market_demand()[name]==true
      check(Market.item_unlocked(game.planets[entry.planet].surface,name)==eligible, "全科技选品异常："..name)
    end
  end
  -- 连续换货，分别比对五个星球的原生交易和内部报价。
  local extra = 0
  local advertised = false
  local ordinary_target = {vulcanus=4, fulgora=6, gleba=8, aquilo=4}
  for _ = 1, 16 do
    local previous = storage.markets.vulcanus.offers
    local old_history = storage.market_seen.vulcanus
    local upcoming = Market.discount(Market.get_refresh_serial()+1)
    Market.refresh_all()
    check(upcoming == Market.discount() and upcoming>=4 and upcoming<=10,"预告与折扣不一致")
    advertised = advertised or upcoming < 10
    local history = storage.market_seen.vulcanus
    local expected_history = {}
    for name, age in pairs(old_history) do expected_history[name]=math.min(4,age+1) end
    for _,o in ipairs(previous) do
      if not o.pinned and o.quality=="normal" then expected_history[o.name]=0 end
    end
    check(not history.calcite and not history["tungsten-ore"],"常驻品进入历史")
    for name, age in pairs(expected_history) do check(history[name]==age,"轮换间隔错误 "..name) end
    for _,planet in ipairs{"nauvis","vulcanus","fulgora","gleba","aquilo"} do
      local state = storage.markets[planet]
      local actions = planet=="nauvis" and 2 or 1
      check(state.action_count==actions,"市场操作数错误 "..planet)
      local board = product_rows(state.entity,actions)
      local seen, ordinary = {}, 0
      check(#board == #state.offers and #board <= 40, "货架数量异常："..planet)
      for i,row in ipairs(state.offers) do
        local name = row.name
        if not row.pinned and row.quality=="normal" then ordinary=ordinary+1 end
        local expected = Market.get_unit_price(name,row.quality)
        if row.quality ~= "normal" then
          extra = extra + 1
          check(seen[name] and seen[name].quality=="normal","缺少普通报价 "..name)
        end
        local key = name .. "/" .. row.quality
        check(not seen[key] and expected and Market.item_unlocked(state.entity.surface,name),
          "重复、跨星球或越权商品："..name)
        seen[key] = row
        if row.quality=="normal" then seen[name] = row end
        local paid = 0
        for _,coin in ipairs(board[i].price) do paid = paid + coin.count end
        check(board[i].offer.item == name and board[i].offer.count == row.lot_count
          and (board[i].offer.quality or "normal") == row.quality and paid == row.lot_price,
          "原生交易和内部报价不一致："..name)
        local rate = (row.fixed or MarketData.items[name].class=="A") and 10 or upcoming
        check(row.discount==rate,"折扣类别错误："..name)
        expected = expected * rate / 10
        check(row.raw_unit_price >= expected * 0.9 and row.raw_unit_price <= expected * 1.1,
          "浮动超出范围："..name)
      end
      if planet=="nauvis" then
        check(#board==40,"新地全科技货架未填满")
      else
        check(ordinary==ordinary_target[planet],"55% 普通轮换数量错误 "..planet)
      end
      for _,spec in ipairs(MarketData.permanent) do
        if MarketData.items[spec.item].planet == planet then
          check(seen[spec.item] and seen[spec.item].lot_price == spec.price
            and seen[spec.item].lot_count == spec.count and seen[spec.item].quality == "normal"
            and Market.get_unit_price(spec.item) == spec.price/spec.count,
            "常驻商品或价格错误："..spec.item)
        end
      end
    end
  end
  check(extra>0 and advertised,"未覆盖品质附加报价或折扣")
  check(not Market.item_unlocked(game.surfaces.nauvis,"captive-biter-spawner"),"孵化器提前上架")
  storage.run.visited_gleba = true
  Market.refresh_all()
  local found
  for _,o in ipairs(storage.markets.nauvis.offers) do
    if o.name=="captive-biter-spawner" then found=o.pinned and o.quality=="normal" end
  end
  check(found,"到达句芒后出生市场未常驻孵化器")
  logf("所有行星出生点市场 / 商品 / 星球隔离 / 科技门槛 / 品质 / 刷新 OK")
end

local function check_topbar(player)
  local bar = player.gui.top.sf_hud.sf_top_bar
  check(bar and bar.valid, "顶栏不存在")
  local online = top_button(player, "online")
  online.caption = "在线  22"
  Topbar.update_displays(player)
  check(online.caption:match("在线  (%d+)$") == tostring(#game.connected_players), "顶栏在线人数未更新")
  for id, sprite in pairs({online="players", map_reset="map", leaderboard="achievements"}) do
    local button = top_button(player, id)
    local icon = button.parent.sf_button_icon
    check(button.type == "button" and not button.caption:find("[img=", 1, true), "侧栏图标重复：" .. id)
    check(icon and icon.sprite == "utility/side_menu_" .. sprite .. "_icon" and icon.ignored_by_interaction
      and icon.style.minimal_width == 32 and icon.style.minimal_height == 32
      and icon.style.top_margin == -32 and icon.style.stretch_image_to_widget_size,
      "顶栏图标尺寸或点击穿透错误：" .. id)
  end
  check(prototypes.entity["medium-biter"] and top_button(player,"raid").caption:find("[img=entity/medium-biter]",1,true),
    "突袭图标没有使用红虫")
  local rocket = bar.sf_top_main.sf_top_brand.sf_top_rocket
  check(rocket.type == "sprite" and rocket.sprite == "utility/space_age_icon", "左上角图标错误")
  check(not Panels.has_screen("map_default"), "仍注册了旧地图专属面板")
end

local function check_online(player)
  Stats.ensure_player(player.name)
  local absent = '__offline_check__'
  local left = Stats.ensure_player(absent)
  left.online_ticks, left.active_ticks, left.built = 216000, 108000, 123
  for _, row in ipairs(Stats.all_snapshots(true)) do
    check(row.name ~= absent, "只查在线时不应包含离线玩家")
  end
  local top = Stats.top_players()
  Panels.refresh(player)
  local body = node(player, "sf_table_body")
  check(#body.children == 1 and body.row_1.sf_table_cells.c1.caption:find(player.name,1,true),
    "在线面板只应显示当前连接的玩家")
  check(top[1].name == absent and top[1].offline, "离线玩家没有进入里程碑前六")
  Stats.on_player_joined(absent)
  check(Stats.ensure_player(absent)==left and left.active_ticks==108000 and left.built==123,
    "重连丢失本局贡献")
  storage.stats.by_name[absent] = nil
  Stats.tick(true)
  Panels.refresh(player)
  local header = node(player, "sf_table_header")
  local expected = { "玩家ID", "在线", "建筑", "行走", "挖掘", "击杀", "死亡", "金币" }
  for index, caption in ipairs(expected) do
    local cell = header["c" .. index]
    check(cell and cell.caption == caption, "在线表头错误：" .. caption)
    if index > 1 then
      check(cell.style.horizontal_align == "right", "在线表头未和数值对齐：" .. caption)
    end
  end
  local entry=Stats.ensure_player(player.name)
  local old=entry.walk_m
  entry.walk_m=1520
  Panels.refresh(player)
  check(node(player,"row_1").sf_table_cells.c4.caption=="1.5km","行走单位换算错误")
  check(node(player,"row_1").sf_table_cells.c2.caption:match("^[%d%.]+h$"),"在线时长未统一为h单位")
  entry.walk_m=old
  check(header.c9 == nil, "在线表多出了列")
  local row = node(player, "row_1")
  check(row and row.sf_table_cells, "在线表没有玩家行")
  check(row.sf_table_cells.c1.caption:find("[img=item/", 1, true), "玩家ID 图标缺失")
  check(row.sf_table_cells.c1.tooltip:find("活跃率",1,true), "在线面板缺少贡献详情")
  check(not node(player, "sf_online_status"), "在线顶部状态行未删除")
  check(not node(player, "sf_online_note"), "在线底部综合分未删除")
  check(node(player, "sf_panel_action").visible == false, "在线底部操作区未隐藏")
end

local function check_contribution()
  local actor = {connected=true, character=true, controller_type=defines.controllers.character}
  local entry = {online_baseline=100, online_ticks=17970, active_ticks=17970}
  local function sample(t, afk)
    actor.online_time, actor.afk_time = 100+t, afk
    Contribution.sample(entry, actor, 60)
  end
  sample(18030,18030)
  sample(18090,18090)
  sample(18150,20)
  sample(18150,20)
  check(entry.active_ticks==18020 and entry.afk_ticks==130, "挂机边界、恢复或重复采样错误")
  actor.controller_type=defines.controllers.spectator
  sample(18210,0)
  actor.controller_type=defines.controllers.character
  actor.character=nil
  sample(18270,0)
  actor.character=true
  actor.connected=false
  sample(18270,0)
  actor.connected=true
  sample(18330,0)
  check(entry.active_ticks==18080 and entry.afk_ticks==130,"旁观、无角色或重连累计错误")

  local saved = storage.stats
  local h=60*60*60
  local t={
    A={built=6000,active_ticks=10*h,online_ticks=16*h,kill_score=5000,mined=500,walk_m=50000},
    B={built=3000,active_ticks=25*h,online_ticks=25*h,kill_score=3000,mined=300,walk_m=30000},
    C={built=1000,active_ticks=15*h,online_ticks=15*h,kill_score=2000,mined=200,walk_m=20000},
  }
  Contribution.calculate(t)
  check(t.A.score==430000 and t.B.score==370000 and t.C.score==200000, "五项权重或全员占比错误")
  storage.stats={by_name=t, next_score_tick=game.tick+3600}
  t.A.built=0
  Stats.tick()
  check(t.A.score==430000, "未到一分钟就重复计分")
  local frozen=Stats.top_players()
  check(#frozen==3 and frozen[1].name=="B" and frozen[1].score~=370000, "里程碑未即时结算离线贡献")
  local before=frozen[1].score
  t.B.built=0
  storage.stats.next_score_tick=game.tick
  Stats.tick()
  check(t.B.score~=before and frozen[1].score==before and frozen[1].shares.built>0, "旧快照随重算改变")

  t={A={},B={},C={}}
  Contribution.calculate(t)
  check(t.A.score==0 and t.B.score==0 and t.C.score==0, "零贡献不应发分")
  for _,e in pairs(t) do e.built=1 end
  Contribution.calculate(t)
  check(t.A.score==333334 and t.B.score==333333 and t.C.score==333333,"空项权重或整分补差错误")
  local gate=Config.score.active_threshold_ticks
  t.A.online_ticks, t.A.active_ticks=4*h,gate-1
  storage.stats={by_name=t}
  check(#Stats.top_players()==0, "无人活跃达标时不应放宽门槛")
  t.B.online_ticks,t.B.active_ticks=gate,gate
  local top=Stats.top_players()
  check(#top==1 and top[1].name=="B" and top[1].score<1000000,"活跃门槛或全员分母错误")
  storage.stats=saved
  logf("活跃采样 / 五项占比 / 百万分 / 30 分钟门槛 / 里程碑快照 OK")
end

local function check_leaderboard(player)
  check_contribution()
  local category = Config.categories[1].id
  local body = node(player, "sf_table_body")
  local header = node(player, "sf_table_header").c3
  local run = storage.run
  local tick = run.start_tick + Config.leaderboard.min_ticks[category]
  local stats, milestones = storage.stats, storage.milestones
  check(not node(player, "sf_lb_live"), "排行榜不应显示实时贡献预览")
  storage.stats, storage.milestones = { by_name = {} }, {}
  for i = 1, 7 do
    storage.stats.by_name["Player" .. i] = { built = 8 - i, online_ticks = 108000, active_ticks = 108000 }
  end
  local entries = storage.stats.by_name
  check(Milestones.achieve(category, tick) and #body.children == 2, "新纪录未立即显示")
  local record = LB.get_records(run.preset_id, category)[1]
  check(#record.players == 6 and header.caption == "得分前 6 的玩家", "里程碑未截取前六名")
  local cell = body.row_1.sf_table_cells.c3
  check(not cell.caption:find("本局",1,true) and not node(player, "sf_lb_live"), "里程碑只显示达成时的名单")
  check(record.players[1].offline and cell.tooltip:find("达成时已离线：Player1",1,true), "达成前离线的玩家未计入")
  local old = body.row_2.sf_table_cells
  local original = LB.get_records(run.preset_id,category)[2]
  check(old.c2.caption=="16:25:00" and old.c3.tooltip:find("第 5～6 名及统计取自较早备份",1,true)
    and old.c3.tooltip:find("分数 52930 /",1,true) and not old.c3.caption:find("原档",1,true)
    and #original.players==6 and original.players[5].name=="hijackerfr" and original.players[5].score==26126
    and original.players[6].name=="aoifijspfjasfsffa" and original.players[6].score==5700,
    "第二行原始前四名或备份补录错误")
  local first_four = serpent.line(original.players[4])
  original.players[5], original.players[6] = nil, nil
  original.players[1] = {name="其他玩家"}
  LB.seed()
  check(#original.players==4, "不匹配的旧名单被补录")
  original.players[1].name = "RUI51"
  LB.seed()
  LB.seed()
  check(#original.players==6 and original.players[1].score==100713 and original.players[5].score==26126
    and original.players[6].name=="aoifijspfjasfsffa" and serpent.line(original.players[4])==first_four
    and #body.children==2, "已导入旧记录补录不正确或重复")
  check(cell.tooltip:find("贡献 ",1,true) and cell.tooltip:find("活跃 00:30:00",1,true)
    and cell.tooltip:find("挂机 00:00:00",1,true), "新榜单缺少占比和时长")
  local colors = {}
  for i, snapshot in ipairs(record.players) do
    local color = T.color.leaderboard_ids[i]
    check(snapshot.name == "Player" .. i and not colors[color], "前六名顺序或配色错误")
    colors[color] = true
    local name = "[color=" .. color .. "]" .. snapshot.name .. "[/color]"
    check(cell.caption:find(name, 1, true) and cell.tooltip:find(name, 1, true), "玩家 ID 缺少名次颜色")
  end
  check(not cell.caption:find("Player7") and not cell.style.single_line and cell.style.font == T.font.bold,
    "榜单人数、换行或加粗错误")

  local first = serpent.line(record)
  entries.Player7.built = 200
  local edge = "reach_edge"
  check(Milestones.achieve(edge, run.start_tick + Config.leaderboard.min_ticks[edge]), "第二里程碑未结算")
  local second = LB.get_records(run.preset_id, edge)[1]
  check(second.players[1].name=="Player7" and second.players[2].name=="Player1"
    and second.players[2].built==7 and serpent.line(record)==first, "后续里程碑丢失累计贡献或改写首榜")
  check(LB.delete_record(run.preset_id, edge, 1), "测试成绩未清理")
  storage.stats, storage.milestones = stats, milestones

  -- 模拟升级前已打开的旧榜，含未排序快照和同分玩家。
  record.players = { {name="D",score=1}, {name="B",score=2}, {name="C",score=1}, {name="A",score=3} }
  header.caption, cell.style.single_line = "得分前 4 的玩家", true
  Panels.refresh(player, true)
  local names = {}
  for i, name in ipairs { "A", "B", "C", "D" } do
    names[i] = "[color=" .. T.color.leaderboard_ids[i] .. "]" .. name .. "[/color]"
  end
  check(header.caption == "得分前 6 的玩家" and not cell.style.single_line
    and cell.caption == table.concat(names, " / ") and record.players[1].name == "D" and #record.players == 4,
    "旧榜刷新不正确或改写了历史快照")
  check(not cell.tooltip:find("活跃率",1,true), "历史榜单不应补算活跃数据")
  check(LB.delete_record(run.preset_id, category, 1) and #body.children == 1, "删除新成绩后原档成绩应保留")
  check(LB.delete_record(run.preset_id, category, 1), "原档记录无法删除")
  LB.seed()
  check(#body.children == 0 and #LB.get_records(run.preset_id,category)==0,"删除后自动重复导入")
end

local function check_panels(player)
  local widths = {}
  local expected_width = Layout.panel(player, { id = "leaderboard", content_height = 246 })
  local expected_y = Layout.top_offset(player)
  local mock = { display_resolution = { width = 1920, height = 1080 }, display_scale = 1,
    controller_type = defines.controllers.character }
  local normal_y = Layout.top_offset(mock)
  mock.controller_type = defines.controllers.remote
  check(Layout.top_offset(mock) > normal_y, "远程视图下弹出框没有为顶部UI让出位置")
  check(Layout.top_offset(mock, defines.controllers.character) == normal_y, "按旧控制器计算面板位置错误")
  for _, id in ipairs { "scene", "poll", "online", "map_reset", "leaderboard" } do
    top_click(player, id)
    local frame = Panel.get(player)
    check(frame and frame.valid and frame.tags.panel_id == id, "面板未打开：" .. id)
    local header = node(player, "sf_panel_header")
    check(header and node(player, "sf_panel_scroll").type == "scroll-pane", "面板外壳错误：" .. id)
    widths[id] = frame.style.maximal_width
    check(frame.parent == player.gui.screen, "面板没有浮在左上角：" .. id)
    check(frame.auto_center == false and frame.location.x == 0 and frame.location.y == expected_y,
      "面板初始位置不是左上角：" .. id)
    check(header.drag_target == frame, "标题栏不能拖动面板：" .. id)
    if id == "leaderboard" then
      check(player.opened == nil, "排行榜不应抢占原生打开对象")
    else
      check(player.opened == frame, "既有面板模态关闭路径丢失：" .. id)
      check(node(player, "sf_panel_close") == nil, "弹出框不应再有右上角关闭按钮：" .. id)
    end
    if id == "online" then
      check_online(player)
    elseif id == "poll" then
      check(node(player, "sf_panel_action").visible == false, "无底部内容的投票面板留了空白底边")
    elseif id == "scene" then
      check(not node(player,"sf_scene_stage") and not node(player,"sf_scene_milestones") and not node(player,"sf_scene_detection"), "场景页仍有当前状态")
      local tabs = node(player, "sf_scene_tabs")
      local controls = node(player, "sf_panel_controls")
      local scroll = node(player, "sf_panel_scroll")
      check(tabs, "场景标签栏缺失")
      check(controls and controls.sf_scene_tabs == tabs, "场景标签栏不在固定区域")
      check(Util.find_by_name(scroll, "sf_scene_tabs") == nil, "场景标签栏仍会随内容滚动")
      check(#tabs.children == 2, "场景面板应只有两个标签")
      check(tabs.children[1].caption == "当前地图" and tabs.children[2].caption == "场景世界", "场景标签名错误")
      check(tabs.style.horizontally_stretchable == true
        and tabs.children[1].style.horizontally_stretchable == true
        and tabs.children[2].style.horizontally_stretchable == true,
        "场景标签没有拉伸占满一半宽度")
      check(tabs.children[1].toggled == true and tabs.children[2].toggled == false, "默认标签不是当前地图")
      local text_width = math.floor(frame.style.maximal_width * 3 / 4)
      local full_width = frame.style.maximal_width - 100
      check(node(player, "sf_panel_content").style.horizontal_align ~= "center", "场景内容不应整体居中偏移")
      check(node(player,"sf_map_intro_title").caption=="以物换地", "当前地图标题错误")
      check(node(player,"sf_map_intro_title").style.bottom_margin == 0, "主标题与第一个副标题间距未收紧")
      check(node(player,"sf_map_intro_title").style.maximal_width == full_width, "主标题宽度应保持原样")
      local delivery = node(player, "sf_map_delivery")
      check(delivery and delivery.style.maximal_width == full_width, "交货开地区块宽度错误")
      check(delivery.children[2].style.maximal_width == text_width, "交货开地正文宽度错误")
      check(node(player, "sf_scene_credit") == nil, "加入内容不应出现在当前地图页")
      send(player, "on_gui_click", tabs.children[2])
      local world_tabs = node(player, "sf_scene_tabs")
      check(world_tabs.children[2].toggled == true and world_tabs.children[1].toggled == false,
        "切换场景世界标签失败")
      check(node(player,"sf_world_intro_title").caption=="场景世界", "场景世界标题错误")
      local maps_header = node(player, "sf_world_maps")
      check(maps_header and maps_header.children[1].caption:find("地图重置与切换", 1, true),
        "第一副标题不是地图重置与切换")
      check(not maps_header.children[1].caption:find("当前", 1, true)
        and not maps_header.children[1].caption:find("多副地图", 1, true),
        "地图重置与切换标题仍带旧的当前张数")
      check(maps_header.parent.style.maximal_width == full_width, "地图副标题区块宽度应保持原样")
      for _, map in ipairs(Maps.all) do
        local found = false
        for _, child in ipairs(maps_header.parent.children) do
          if child.type == "label" and child.caption:find(map.name, 1, true) then
            found = true
            check(child.style.maximal_width == text_width, "地图简介宽度不是对话框的 3/4")
          end
        end
        check(found, "地图重置与切换说明缺少地图：" .. map.name)
      end
      for _, child in ipairs(maps_header.parent.children) do
        if child.type == "label" then
          local hits = 0
          for _, map in ipairs(Maps.all) do
            if child.caption:find(map.name, 1, true) then hits = hits + 1 end
          end
          check(hits <= 1, "每张地图的简介应各自独占一行")
        end
      end
      local milestones = node(player, "sf_world_milestones")
      check(milestones and milestones.children[1].children[1].caption:find("里程碑、通关与排行榜", 1, true),
        "第二副标题不是里程碑、通关与排行榜")
      check(milestones.style.maximal_width == full_width, "里程碑副标题区块宽度应保持原样")
      check(milestones.children[2].caption:find("排行榜", 1, true), "第二副标题说明缺少排行榜")
      check(milestones.children[2].caption:find("222 级即可通关", 1, true)
        and not milestones.children[2].caption:find("222\n级", 1, true)
        and milestones.children[2].caption:find("\n科研产能达", 1, true),
        "222 级被错误断行")
      check(milestones.children[2].style.maximal_width == text_width, "第二副标题下正文宽度不是对话框的 3/4")
      local join_header = node(player, "sf_join_header")
      local welcome = node(player, "sf_join_welcome")
      local credit = node(player, "sf_scene_credit")
      check(join_header and welcome and credit, "场景世界页缺少加入我们区块")
      check(join_header.parent == welcome.parent and welcome.parent == credit.parent, "加入我们内容不在同一区块")
      check(welcome.caption:find("QQ 群", 1, true) and credit.caption:find("747687387", 1, true),
        "加入我们欢迎语或署名错误")
      check(welcome.style.horizontal_align == "left" and credit.style.horizontal_align == "left",
        "加入我们下面的内容没有左对齐")
      check(welcome.style.maximal_width == text_width and credit.style.maximal_width == text_width,
        "加入我们正文宽度不是对话框的 3/4")
      check(math.abs(welcome.style.font_color.r - T.color.join_text.r) < 0.01
        and math.abs(join_header.children[1].style.font_color.r - T.color.join_title.r) < 0.01,
        "加入我们颜色没有加深")
      local world_body = join_header.parent.parent
      local headings, has_online_block = {}, false
      for _, child in ipairs(world_body.children) do
        if child.name == "sf_world_maps_group" or child.name == "sf_world_milestones" or child.name == "sf_join_group" then
          headings[#headings + 1] = child
        end
        if child.type == "flow" and child.children[1] and child.children[1].type == "label"
          and child.children[1].caption:find("联机与排行", 1, true) then
          has_online_block = true
        end
      end
      check(not has_online_block, "联机与排行区块未删除")
      check(#headings == 3, "场景世界应有三个副标题区块")
      check(headings[3] == join_header.parent, "加入我们没有上移成为第三个副标题")
      local version = node(player, "sf_world_version")
      check(version and version.caption == "—CJS群制作   版本 " .. Config.version
        and version.style.horizontal_align == "right",
        "版本号文字或右下角位置错误")
      check(world_body.children[#world_body.children] == version, "版本号没有放在最底下")
      check(math.abs(version.style.font_color.r - T.color.text_primary.r) < 0.01, "版本号颜色不应压暗")
      Panels.resize(player)
      check(node(player, "sf_scene_tabs").children[2].toggled == true, "缩放后场景标签未保持")
      check(not node(player,"sf_panel_action").visible,"场景面板底边应隐藏")
    elseif id == "map_reset" then
      check(not node(player, "sf_map_preset_default"), "重置页仍显示旧地图")
      for _, preset in ipairs(expected_ids) do
        check(node(player, "sf_map_preset_" .. preset), "重置页缺少地图：" .. preset)
      end
    elseif id == "leaderboard" then
      local menu = node(player, "sf_lb_preset")
      check(Config.presets[menu.selected_index].id == storage.ui.selected_preset, "排行榜未跟随所选地图")
      check(#menu.items == #expected_ids, "排行榜地图数量错误")
      for i, preset in ipairs(expected_ids) do
        check(menu.items[i] == Maps.by_id[preset].name, "排行榜地图顺序错误：" .. preset)
      end
      check(not node(player,"sf_lb_history"),"仍显示独立历史名单")
      LB.seed()
      for _,cat in ipairs(Config.categories) do
        Panels.on_click(player,{element=node(player,"sf_lb_tab_"..cat.id)})
        local item=Maps.by_id.expanse.initial_records[cat.id]
        local records=LB.get_records("expanse",cat.id)
        local row=node(player,"sf_table_body").row_1.sf_table_cells
        check(#records==1 and records[1].ticks==item.ticks and row.c2.caption==Util.format_ticks(item.ticks),"原档用时错误")
        local offset=1
        for i,source in ipairs(item.players or item.ids) do
          local id = item.players and source.name or source
          if item.players then
            check(records[1].achieved_tick==item.achieved_tick and source~=records[1].players[i]
              and row.c3.tooltip:find("分数 "..source.score.." /",1,true), "以物换地原始成绩明细错误")
          end
          local _,last=row.c3.caption:find(id,offset,true)
          check(last,"原档玩家顺序错误")
          offset=last+1
        end
      end
      Panels.on_click(player,{element=node(player,"sf_lb_tab_"..Config.categories[1].id)})
      check_leaderboard(player)
      local previous=storage.ui.selected_preset
      if Config.presets[2] then
        storage.ui.selected_preset=Config.presets[2].id
        Panels.close(player)
        Panels.open(player,"leaderboard")
        check(node(player,"sf_lb_preset").selected_index==2,"切换地图后榜单默认项错误")
        check(not node(player,"sf_lb_live"),"浏览其他地图时不应显示本局预览")
        for _,cat in ipairs(Config.categories) do
          Panels.on_click(player,{element=node(player,"sf_lb_tab_"..cat.id)})
          local body=node(player,"sf_table_body")
          local records=LB.get_records("danger_ore",cat.id)
          local item=Maps.by_id.danger_ore.initial_records[cat.id]
          if item then
            local record=records[1]
            check(#records==1 and #body.children==1 and record.run_id==0 and record.ticks==item.ticks
              and record.achieved_tick==item.achieved_tick, "危险矿场原档记录重复或用时错误")
            local row=body.row_1.sf_table_cells
            check(row.c2.caption==Util.format_ticks(item.ticks) and #record.players==6,"危险矿场原档榜单显示异常")
            local offset=1
            for i,p in ipairs(item.players) do
              local _,last=row.c3.caption:find(p.name,offset,true)
              check(last and record.players[i]~=p and record.players[i].name==p.name
                and row.c3.tooltip:find("分数 "..p.score.." /",1,true),"危险矿场原档贡献或顺序错误")
              offset=last+1
            end
          else
            check(cat.id=="victory" and #body.children==0 and #records==0,"其他地图成绩串入危险矿场通关榜")
          end
        end
        storage.ui.selected_preset=previous
      end
    end
    if id == "scene" then
      -- 远程视图进入/离开时默认位置跟随顶栏移动。
      frame.location = { x = 0, y = Layout.top_offset(player, defines.controllers.remote) }
      Panels.on_controller_changed(player, defines.controllers.remote)
      check(frame.location.y == expected_y, "离开远程视图后面板没有回到顶栏下方")
    end
    -- 关闭方式统一为再次点击顶部对应按钮（或 ESC）。
    top_click(player, id)
    check(not Panel.get(player) and player.opened == nil, "再次点击顶部按钮未关闭弹出框：" .. id)
  end
  for id, width in pairs(widths) do
    check(width == expected_width, "面板宽度和排行榜不一致：" .. id .. "=" .. tostring(width)
      .. "，应为 " .. tostring(expected_width))
  end
  logf("基础面板左上 / 可拖动标题栏 / 统一宽度 / 在线八列 / 以物换地列表 OK")
end

local function set_text(player, name, text)
  local field = node(player, name)
  check(field and field.valid, "缺少输入框：" .. name)
  field.text = text
end

local function check_poll(player)
  storage.polls = { next_id = 1, list = {} }
  top_click(player, "poll")
  check(node(player, "sf_poll_form") and node(player, "sf_poll_question"), "投票面板没有发起表单")

  set_text(player, "sf_poll_question", "以物换地下一项功能？")
  set_text(player, "sf_poll_answer_1", "投票")
  set_text(player, "sf_poll_answer_2", "排行榜")
  click(player, "sf_poll_create")
  check(#Poll.list() == 1, "场景世界投票没有创建")
  local poll = Poll.list()[1]
  local popup = player.gui.screen.sf_poll_popup
  check(popup and popup.question.caption == poll.question and popup.sf_poll_pick_2.caption == "排行榜",
    "发起投票没有弹出问题与选项")
  check(player.opened == Panel.get(player), "投票弹窗抢占了原面板")
  check(node(player, "sf_poll_question").text == "", "发起成功后未清空问题")
  set_text(player, "sf_poll_question", "保留草稿")
  set_text(player, "sf_poll_answer_1", "备选")
  Panels.refresh(player)
  check(node(player, "sf_poll_time_" .. poll.id).caption == Poll.remaining_text(poll), "投票倒计时异常")
  send(player, "on_gui_click", popup.sf_poll_pick_2)
  check(not popup.valid and node(player,"sf_poll_vote_" .. poll.id .. "_2").toggled, "弹窗投票未关闭或未同步面板")
  check(poll.options[2].votes == 1 and poll.voters[player.name] == 2, "场景世界投票没有记录")
  click(player, "sf_poll_vote_" .. poll.id .. "_1")
  check(poll.options[1].votes == 1 and poll.options[2].votes == 0, "场景世界改票失败")
  poll.end_tick = game.tick
  Panels.refresh(player)
  check(not node(player, "sf_poll_vote_" .. poll.id .. "_1"), "结束后仍可投票")
  check(node(player, "sf_poll_question").text == "保留草稿" and node(player, "sf_poll_answer_1").text == "备选",
    "改票或结束后丢失草稿")
  click(player, "sf_poll_delete_" .. poll.id)
  check(#Poll.list() == 0, "场景世界投票删除失败")
  top_click(player, "poll")
  check(not Panel.get(player), "投票面板未关闭")
  local ok, first = Poll.create("可以关闭吗？", {"可以","稍后"}, player)
  check(ok, "无面板投票创建失败")
  local _, second = Poll.create("下一条", {"甲","乙","丙","丁"}, {name="test-voter"})
  popup = player.gui.screen.sf_poll_popup
  check(popup.tags.current == first.id, "投票弹窗被新问题覆盖")
  send(player, "on_gui_click", popup.header.sf_poll_popup_close)
  check(Poll.total_votes(first) == 0 and popup.tags.current == second.id and popup.sf_poll_pick_4,
    "关闭误投票或没有显示下一条")
  Poll.delete(second.id, {name="test-voter"})
  Popup.update(player)
  check(not player.gui.screen.sf_poll_popup, "删除后仍有过期弹窗或重复提醒")
  top_click(player, "poll")
  click(player, "sf_poll_vote_" .. first.id .. "_1")
  check(first.voters[player.name] == 1, "关闭后无法从顶栏投票")
  top_click(player, "poll")
  local _, last = Poll.create("超时测试", {"甲","乙"}, {name="test-voter"})
  last.end_tick = game.tick
  Popup.update(player)
  check(not player.gui.screen.sf_poll_popup, "投票结束未关闭弹窗")
  storage.polls = { next_id = 1, list = {} }
  logf("投票发起 / 改票 / 删除 / 基础 UI 接入 OK")
end

local function check_reset_recovery(player)
  local surface = game.surfaces.nauvis
  local lobby = game.surfaces[Config.reset.lobby_surface]
  local joined = defines.events.on_player_joined_game
  local function rejoin()
    script.get_event_handler(joined){name=joined, player_index=player.index, tick=game.tick}
  end
  -- 事故旧档：远程画面还在地球，身体却在中转区，且没有新版待送回记录。
  check(player.character.teleport({0.5,0.5}, lobby), "无法构造中转区玩家")
  player.set_controller{type=defines.controllers.remote, surface=surface, position={0,0}}
  check(player.surface == surface and player.physical_surface == lobby, "远程视角准备异常")
  rejoin()
  check(player.physical_surface == surface and player.controller_type == defines.controllers.character,
    "重连后仍在中转区或远程视角")
  local before = player.physical_position
  -- 真正在其它星球的普通玩家不应因重连被强制搬回；只有本局漏传送才补送。
  local other = game.surfaces.fulgora
  local free = other.find_non_colliding_position("character", {0,0}, 64, 1)
  check(free and player.character.teleport(free, other), "无法构造外星玩家")
  rejoin()
  check(player.physical_surface == other, "普通重连被误传送")
  storage.run.pending_returns[player.index] = true
  rejoin()
  check(player.physical_surface == surface and not storage.run.pending_returns[player.index],
    "漏传送未补偿")
  check(player.character.teleport(before, surface), "未能恢复测试位置")
  logf("隔离区重连 / 远程视角 / 跨星球保护 / 漏传送补偿 OK")
end

local function check_spawn(player)
  check(Maps.active_id() == "expanse" and Reset.get_state() == "idle", "未进入以物换地")
  check(#Expanse.get_chests() == 4 and Expanse.get_ui_state(player).size == 1, "初始地块或蓝箱异常")
  check(game.surfaces.nauvis.get_tile(-1, 0).name == "out-of-map", "出生区边界未封闭")
  check(player.character and player.character.valid, "切换后玩家没有角色")
  for _, item in ipairs(Config.starting_items) do
    check(player.character.get_item_count(item.name) >= item.count, "切换后缺少初始物品：" .. item.name)
  end
  local surface = game.surfaces[Config.reset.default_surface]
  local spawn = game.forces.player.get_spawn_position(surface)
  local positions = Reset.find_player_spawn_positions(surface, spawn, 4)
  local seen = {}
  for _, position in ipairs(positions) do
    local key = string.format("%.1f:%.1f", position.x, position.y)
    check(not seen[key], "多人重生落点重复：" .. key)
    seen[key] = true
  end

  local markets = surface.find_entities_filtered {
    name = "market",
    position = spawn,
    radius = 12,
  }
  check(#markets >= 1, "出生点附近没有市场")
  check_storage_serializable()
  logf("地图专属按钮 / 面板 / 初始物品 / 重生落点 / 市场 OK")
end

-- 掉落启用了自动拾取。到下一次检查时，部分矿物可能已经进入测试玩家背包。
local function carried_ore(player)
  local count = 0
  for _, name in ipairs{"iron-ore", "copper-ore", "coal", "stone", "scrap", "tungsten-ore", "calcite"} do
    count = count + player.get_item_count(name)
  end
  return count
end

local ore_before
local function check_welcome(player)
  check(not player.gui.screen.sf_entry_notice, "进图消息应仅显示在聊天栏")
  check(Maps.entry_message(Maps.active()) == "你已进入地图 1「以物换地」。喂饱蓝色宝箱即可解锁新地块。保护 4 小时后，每 10 分钟突袭出生市场。",
    "首图介绍格式错误")
  local seen = storage.ui.welcomed and storage.ui.welcomed.expanse
  check(seen and seen[player.index], "首图未向在线玩家发送欢迎语")
  local lines, colors = {}, {}
  local guest = { index = 0, print = function(text, options)
    lines[#lines + 1] = text
    colors[#lines] = options and options.color
  end }
  Scene.welcome(guest)
  Scene.welcome(guest)
  if storage.run.id == 1 then
    check(#lines == 2 and lines[1] == "欢迎来到[场景世界]！这里是地图 1「以物换地」。"
      and colors[1] == T.color.accent and colors[2] == T.color.header_walk
      and lines[2] == "想找人一起建工厂、聊蓝图、玩场景？来加入QQ 群: [font=default-large-bold][color=#ffd75e]747687387[/color][/font]！",
      "新玩家欢迎语内容、样式或次数错误")
  else
    check(#lines == 0, "同图重开后重复邀请玩家")
  end
end

local function check_expanse_map(player)
  check_welcome(player)
  check(storage.run and storage.run.preset_id == "expanse", "没有切到以物换地")
  check(Maps.active().id == "expanse", "Maps.active 不是 expanse")
  check(Maps.active_surface_name() == "nauvis", "active_surface_name 不是 nauvis")
  local surface = game.planets.nauvis.surface
  check(surface and surface.valid, "Nauvis 行星表面不存在")
  check(player.character and player.character.valid and player.character.surface == surface,
    "玩家未落在以物换地的 Nauvis 表面")
  local expanse_state = storage.tokens.maps_expanse_main
  check(expanse_state.tiered_specials[4].unlocks == 1, "第 4 档应只保留传奇发射井")
  -- 蓝箱副箱品质物品普通替代倍率：普通 1、精良 6、稀有 36、史诗 216、传说 1296。
  for quality, multiplier in pairs { normal = 1, uncommon = 6, rare = 36, epic = 216, legendary = 1296 } do
    local normalized = ExpanseFunctions.normalize_price {
      { name = "iron-plate", count = 10, quality = quality },
    }
    check(normalized[1] and normalized[1].count == 10 * multiplier,
      "蓝箱品质物品替代倍率错误：" .. quality)
  end

  local mixed = ExpanseFunctions.normalize_price {
    {name="electronic-circuit", count=10, quality="normal"},
    {name="electronic-circuit", count=5, quality="uncommon"},
    {name="electronic-circuit", count=2, quality="rare"},
  }
  check(#mixed==1 and mixed[1].quality=="normal" and mixed[1].count==112, "蓝箱混合品质折算错误")

  check_gleba_eggs()
  for _ = 1, 3 do
    Market.refresh_all()
    check_gleba_eggs()
  end
  logf("以物换地句芒常驻五足虫卵 / 每组 500 金 / 换货与重置 OK")
  check(Maps.victory_enabled() == true, "以物换地没有启用框架通关检测")
  local group = top_group(player)
  local expected = { "scene", "poll", "online", "map_reset", "detect_victory",
    "expanse_chests", "income", "raid", "leaderboard" }
  check(#group.children == #expected, "以物换地顶栏按钮数量错误")
  for index, id in ipairs(expected) do
    check(group.children[index].name == "sf_top_" .. id, "以物换地按钮顺序错误：" .. id)
  end
  check(top_button(player, "detect_victory"), "以物换地缺少框架通关按钮")
  check(not top_button(player, "map_default"), "以物换地不应出现默认地图按钮")
  check(not top_button(player, "expanse_missions"), "以物换地不应再出现太空任务按钮")
  check(Panels.has_screen("expanse_chests") == true, "以物换地蓝箱面板未注册")
  check(Panels.has_screen("raid") and top_button(player, "raid").caption == "[img=entity/medium-biter]  250:00",
    "以物换地突袭倒计时应包含 4 小时保护和 10 分钟首波间隔")
  check(Panels.has_screen("income") == true, "以物换地金币收益面板未注册")
  check(Panels.has_screen("expanse_missions") == false, "以物换地不应再注册太空任务面板")

  local chest_button = top_button(player, "expanse_chests")
  check(chest_button and chest_button.caption:find("/", 1, true), "顶部蓝箱按钮没有直接显示预警")
  local income_button = top_button(player, "income")
  check(income_button and income_button.caption:match("^%[img=item/coin%]%d+/m$"), "顶部收益应显示金币图标、金额和单位")

  top_click(player, "expanse_chests")
  local frame = Panel.get(player)
  check(frame and frame.tags.panel_id == "expanse_chests", "蓝箱面板未打开")
  check(frame.style.maximal_width == Layout.panel(player, { id = "leaderboard", content_height = 246 }),
    "地图专属面板宽度和排行榜不一致")
  check(node(player, "sf_panel_header").drag_target == frame
    and frame.location.x == 0 and frame.location.y == Layout.top_offset(player),
    "地图专属面板不在左上角或不能拖动")
  check(node(player, "sf_expanse_chests"), "蓝箱面板缺少宝箱数量")
  check(node(player, "sf_expanse_hp") and node(player, "sf_expanse_warning"), "缺少市场耐久或入侵状态")
  local invasion = node(player, "sf_expanse_invasion")
  check(invasion and invasion.caption:find("可能的位置", 1, true), "蓝箱面板缺少入侵预警")
  check(not node(player, "sf_expanse_size"), "土地数量不应再放在蓝箱面板")
  check(not node(player, "sf_expanse_income"), "金币收益不应再放在蓝箱面板")
  check(node(player, "sf_panel_action").visible == false, "蓝箱面板没有内容却留了空白底边")
  local state = Expanse.get_ui_state(player)
  check(state.size >= 1, "以物换地领地数量异常")
  check(state.map_income_per_minute == (Expanse.coin_income_per_cell or 10) * state.size,
    "土地收益计算错误")
  check(state.framework_income_per_minute == Economy.income_per_minute(),
    "框架时间收益计算错误")
  check(state.income_per_minute == state.map_income_per_minute + state.framework_income_per_minute,
    "土地收益和场景世界收益没有叠加")
  check(Economy.income_for_hours(3 + 1 / 60) == 20, "3 小时 1 分收益不是 20 金币/分钟")
  check(Economy.research_rate(player.force) == 0, "以物换地科技收益应关闭")

  local coin_before = player.get_item_count("coin")
  Economy.grant_income(Economy.income_per_minute())
  local framework_gain = player.get_item_count("coin") - coin_before
  check(framework_gain == Economy.income_per_minute(), "框架时间金币没有按分钟发放")

  local map_before = player.get_item_count("coin")
  Expanse.grant_map_income()
  local map_gain = player.get_item_count("coin") - map_before
  check(map_gain == state.map_income_per_minute, "土地收益没有按分钟发放")
  check(state.chest_count == 4, "以物换地初始蓝箱数量错误")
  check(state.chests[1].reroll_cost == state.income_per_minute * 3, "开局重掷价格错误")
  top_click(player, "expanse_chests")
  check(not Panel.get(player), "蓝箱面板未关闭")

  top_click(player, "income")
  local income_frame = Panel.get(player)
  check(income_frame and income_frame.tags.panel_id == "income", "金币收益面板未打开")
  check(node(player, "sf_income_market") and node(player, "sf_income_pay")
    and node(player, "sf_income_pending"), "市场换货或金币结算信息缺失")
  local income_size = node(player, "sf_income_size")
  local income_map = node(player, "sf_income_map")
  local income_framework = node(player, "sf_income_framework")
  local income_rate = node(player, "sf_income_per_minute")
  check(income_size and income_map and income_framework and income_rate,
    "金币收益面板缺少土地/土地收益/框架/合计")
  check(income_map.caption:find("金币/分钟/人", 1, true), "土地收益没有显示")
  check(income_framework.caption:find("金币/分钟/人", 1, true), "场景世界收益没有显示")
  check(income_rate.caption:find("金币/分钟/人", 1, true), "合计收益没有显示")
  check(income_rate.caption == string.format("+%d 金币/分钟/人", state.income_per_minute),
    "合计收益不是土地收益 + 场景世界收益")
  check(node(player, "sf_panel_action").visible == false, "金币收益面板没有内容却留了空白底边")
  top_click(player, "income")
  check(not Panel.get(player), "金币收益面板未关闭")

  top_click(player, "scene")
  local scene_frame = Panel.get(player)
  check(scene_frame and scene_frame.tags.panel_id == "scene", "以物换地场景面板未打开")
  check(not node(player,"sf_scene_detection") and node(player,"sf_map_intro_title").caption=="以物换地" and node(player,"sf_map_intro_title").style.horizontal_align=="center","地图介绍标题或对齐错误")
  local expanse_intro = node(player, "sf_map_expanse_credit")
  check(expanse_intro and expanse_intro.caption == "地图：以物换地改自comfy的expanse，在此感谢！",
    "以物换地缺少来源致谢介绍")
  check(expanse_intro.parent.children[3] == expanse_intro, "以物换地致谢介绍没有放在第一行")
  local delivery = node(player, "sf_map_delivery")
  check(delivery and delivery.children[2].caption:find("16×16 地块。", 1, true)
    and delivery.children[2].caption:find("3 分钟收益，", 1, true)
    and not delivery.children[2].caption:find("16×16\n", 1, true)
    and not delivery.children[2].caption:find("3\n", 1, true), "交货开地文案断行错误")
  local planets = node(player, "sf_map_planets")
  check(planets and planets.children[2].caption:find("6、7、8 号井", 1, true)
    and planets.children[2].caption:find("80×80，", 1, true), "探索三星文案断行错误")
  local land = node(player, "sf_map_land")
  check(land and land.children[2].caption:find("3 金/分钟，", 1, true)
    and land.children[2].caption:find("300 块。", 1, true)
    and not land.children[2].caption:find("2\n", 1, true)
    and not land.children[2].caption:find("300\n", 1, true), "土地与收益文案断行错误")
  local protect = node(player, "sf_map_protect")
  check(protect and protect.children[2].caption:find("5 秒后重置。", 1, true)
    and not protect.children[2].caption:find("5\n", 1, true), "保护出生市场文案断行错误")
  top_click(player, "scene")
  check(not Panel.get(player), "以物换地场景面板未关闭")

  local spawn = game.forces.player.get_spawn_position(surface)
  local markets = surface.find_entities_filtered {
    name = "market",
    position = spawn,
    radius = 12,
  }
  check(spawn.x == 7.5 and spawn.y == 4.5, "以物换地出生点应在市场北侧")
  check(surface.count_entities_filtered{name="crude-oil", position={3,3}, radius=2} == 1,
    "以物换地出生区缺少原油")
  check(#markets == 1, "以物换地出生点市场数量错误")
  local expanse_spawn = Market.get_spawn_state("nauvis")
  check(expanse_spawn, "以物换地出生市场没有注册")
  check(expanse_spawn.max_hp == markets[1].max_health * 100, "以物换地出生市场有效血量不是 100 倍")
  check(markets[1].destructible == true, "以物换地出生市场不可打爆")
  check(markets[1].minable_flag == false, "以物换地出生市场可拆除")
  check(markets[1].operable == true, "以物换地出生市场不能打开")
  check(markets[1].rotatable == false, "以物换地出生市场可旋转")
  check(markets[1].position.x == 7.5 and markets[1].position.y == 7.5, "以物换地市场未居中")
  -- 出生地永久巨石：只掉算法矿物，不掉原版巨石的 20 石头。
  local rock = surface.find_entity("big-rock", {11, 3})
  check(rock, "以物换地出生区缺少永久巨石")
  local stone_before = player.get_item_count("stone")
  ore_before = carried_ore(player)
  check(player.mine_entity(rock, true), "出生地永久巨石采集失败")
  check(player.get_item_count("stone") == stone_before, "挖出生地永久巨石仍给原版石头")
  local oils = surface.find_entities_filtered {
    name = "crude-oil",
    position = markets[1].position,
    radius = 3,
  }
  check(#oils == 0, "以物换地市场盖住了石油")
  local offers = product_rows(markets[1],2)
  check(#offers > 0, "以物换地市场没有商品")
  local has_tree = false
  for _, offer in ipairs(offers) do
    check(offer.offer.item~="tree-seed","出生市场不应出售树种")
    local paid = 0
    for _, price in ipairs(offer.price or {}) do paid = paid + (price.count or 0) end
    if offer.offer.item=="wood" and offer.offer.count==100 and paid==25 then has_tree=true end
  end
  check(has_tree, "出生市场没有按组 25 金的永久木材")
  for _, offer in ipairs(offers) do
    local item = offer.offer and offer.offer.item
    local entry = item and MarketData.items[item]
    if item ~= "tree-seed" then
      check(entry and entry.planet == "nauvis", "以物换地市场出现非 Nauvis 物品：" .. tostring(item))
    end
  end

  check_storage_serializable()
  logf("以物换地 / 蓝箱 UI / 金币收益 / 出生点市场 OK")
end

local function check_rock_result(player)
  local surface = game.surfaces.nauvis
  check(surface.count_entities_filtered{name="big-rock"} == 1, "出生地永久巨石没有重生")
  local spilled = carried_ore(player) - ore_before
  for _, item in ipairs(surface.find_entities_filtered{type="item-entity", area={{7,0},{15,8}}}) do
    spilled = spilled + item.stack.count
  end
  check(spilled >= 53 and spilled <= 107, "出生地永久巨石算法矿物数量异常：" .. spilled)
end

function Selfcheck.schedule()
  Event.on_nth_tick(30, function()
    local player = game.players[1]
    if not player or not player.valid then
      return
    end

    if state == 0 then
      if Reset.get_state() ~= "idle" then return end
      state = 1
      local ok, err = pcall(function()
        check(player.admin, "自检需要管理员玩家")
        check_registry()
        check_spawn(player)
        check_expanse_map(player)
        check_planets_and_markets()
        check_topbar(player)
        check_panels(player)
        check_poll(player)

        Banner.show(player, "测试公告", "测试关闭按钮")
        local frame = player.gui.screen["sf_stage_banner"]
        check(frame and frame.valid, "里程碑公告没有弹出")
        local close = frame.sf_stage_banner_actions and frame.sf_stage_banner_actions.sf_stage_banner_close
        check(close and close.valid, "里程碑公告缺少关闭按钮")
        send(player, "on_gui_click", close)
        check(not player.gui.screen["sf_stage_banner"], "里程碑公告关闭按钮无效")

        local lines = {}
        Milestones.on_detect_click{valid=true,print=function(text) lines[#lines+1]=text end}
        local result = table.concat(lines, "\n")
        check(#lines == 2 and result:find("采矿产能 0/222",1,true) and result:find("科研产能 0/44",1,true)
          and lines[2]:find("^%[color=#7fc8f8%]%[当前进度%]：0/3 里程碑",1),
          "两行通关进度异常 "..result)
        top_click(player, "detect_victory")
        check(storage.milestones.victory == false, "未达标时不应直接通关")
      end)
      if not ok then
        log("[selfcheck] 失败：" .. tostring(err))
        script.finish_test(false)
      end
      return
    end

    if state == 1 and game.tick >= 60 then
      local ok, err = pcall(check_rock_result, player)
      if not ok then
        log("[selfcheck] 失败：" .. tostring(err))
        script.finish_test(false)
        return
      end
      state = 2
      Panels.close(player)
      run_before = storage.run and storage.run.id or 0
      Reset.begin("expanse")
      if Reset.get_state() ~= "running" then
        log("[selfcheck] 失败：以物换地重置未启动")
        script.finish_test(false)
      end
      return
    end

    if state == 2 then
      if Reset.get_state() == "idle" and storage.run and storage.run.id > run_before then
        state = 3
        local ok, err = pcall(check_expanse_map, player)
        if not ok then
          log("[selfcheck] 失败：" .. tostring(err))
          script.finish_test(false)
          return
        end
        Panels.close(player)
        run_before = storage.run.id
        player.set_controller{type=defines.controllers.remote, surface=game.surfaces.nauvis, position={0,0}}
        Reset.begin("expanse")
      elseif game.tick - (storage.reset.started_tick or game.tick) > RESET_TIMEOUT_TICKS then
        log("[selfcheck] 失败：以物换地重置超时")
        script.finish_test(false)
      end
      return
    end

    if state == 3 then
      if Reset.get_state() == "idle" and storage.run and storage.run.id > run_before then
        state = 4
        local ok, err = pcall(function()
          check(player.controller_type == defines.controllers.character, "清图后远程视角未退出")
          check_spawn(player)
          check_reset_recovery(player)
        end)
        if ok then
          logf("全部通过")
          script.finish_test(true)
        else
          log("[selfcheck] 失败：" .. tostring(err))
          script.finish_test(false)
        end
      elseif game.tick - (storage.reset.started_tick or game.tick) > RESET_TIMEOUT_TICKS then
        log("[selfcheck] 失败：再次重开以物换地超时")
        script.finish_test(false)
      end
    end
  end)
end

return Selfcheck
