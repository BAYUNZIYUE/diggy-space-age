-- 仅由隔离副本中的临时地图注册，正式地图不引用。
local Event=require("utils.event")
local Reset=require("reset")
local Panels=require("ui.panels")
local Topbar=require("ui.topbar")
local Panel=require("ui.components.panel")
local Maps=require("maps.init")
local Rules=require("raid.rules")
local Sites=require("raid.sites")
local Raid=require("raid.main")
local Combat=require("raid.combat")
local stage=0
local wall,mine,turret,mark,worm,start
local function test_rules()
  local steps=Sites.start({},{}).steps
  assert(#steps==9 and steps[1][3]==512 and steps[5][3]==2048)
  for i,min in ipairs({128,96,64,32,16}) do
    assert(steps[i+4][1]==min and steps[i+4][2]==80-i*16)
  end
  local function tech(researched,...)
    local packs={}
    for i,name in ipairs({...}) do packs[i]={name=name.."-science-pack"} end
    return {enabled=true,level=1,prototype={level=1,max_level=1},researched=researched,research_unit_ingredients=packs}
  end
  local mock={technologies={tech(true,"automation"),tech(false,"logistic"),tech(true,"automation","logistic"),
    tech(false,"military","automation","logistic"),tech(true,"chemical","production"),
    tech(true,"metallurgic","agricultural"),tech(false,"cryogenic","metallurgic","agricultural")}}
  local stats=Rules.scan(mock)
  assert(stats.stage==1 and stats.progress==0.5 and stats.orange==1 and stats.grass==1 and stats.orange_ice==0.5)
  table.insert(mock.technologies,tech(true,"chemical"))
  table.insert(mock.technologies,tech(false,"utility","production"))
  stats=Rules.scan(mock)
  assert(stats.stage==2 and stats.progress==0.5)
  table.insert(mock.technologies,tech(true,"space","chemical"))
  stats=Rules.scan(mock)
  assert(stats.stage==3 and stats.progress==0.5)
  local t=Rules.scan(game.forces.player)
  for stage=1,3 do
    for i=0,100 do
      t.stage,t.progress=stage,i/100
      for _,e in ipairs({0,0.2,0.25,0.4,0.5,0.9,1}) do
        local plan=Rules.preview(t,e,{},false)
        local list=Rules.roster(plan)
        assert(#list==plan.count and plan.count<=64)
        for _,u in ipairs(list) do
          if e<0.2 then assert(u.name=="small-biter") end
          if e<0.9 then assert(not u.name:find("behemoth")) end
        end
      end
    end
  end
  t.quality,t.epic,t.legend,t.black=true,true,true,true
  t.complete,t.orange,t.pink,t.indigo,t.grass,t.orange_ice,t.grass_ice=1,1,true,1,1,1,1
  local a=Rules.preview(t,1,{},false)
  assert(a.weights[4]==60 and #a.extra==1 and a.extra[1].name=="big-strafer-pentapod")
  local b=Rules.preview(t,1,a.counters,false)
  assert(#b.extra==2 and b.extra[1].name=="big-demolisher" and b.extra[2].name=="big-stomper-pentapod")
  assert(#Rules.preview(t,1,a.counters,true).extra==1)
  t.black=false
  assert(#Rules.preview(t,1,a.counters,false).extra==1)
  assert(Rules.preview(t,0,{worm=2},false).extra[1].name=="medium-demolisher")
end

local function prepare(m)
  local s=m.surface
  s.request_to_generate_chunks(m.position,4)
  s.force_generate_chunk_requests()
  local tiles={}
  for x=-110,110 do for y=-18,18 do tiles[#tiles+1]={name="grass-1",position={x,y}} end end
  s.set_tiles(tiles,true,true,true)
  for _,e in pairs(s.find_entities_filtered{area={{-110,-18},{110,18}},type={"tree","cliff","simple-entity","unit-spawner"}}) do
    if e.valid then e.destroy() end
  end
  m.destructible=false
end

local function raid_button(player)
  Topbar.update_displays(player)
  return player.gui.top.sf_hud.sf_top_bar.sf_top_main.sf_top_group.sf_top_raid
end

local function check_expanse_rim()
  local cfg=Maps.active().raid
  local m=storage.markets.nauvis.entity
  local s=m.surface
  local ctx={surface=s,market=m}
  assert(#cfg.positions(ctx)==0,"只有出生地时不应出虫")
  local state=storage.tokens.maps_expanse_main
  local function open(x,y)
    state.grid[x.."_"..y]=true
    local tiles={}
    for a=x,x+15 do for b=y,y+15 do
      tiles[#tiles+1]={name="grass-1",position={a,b}}
    end end
    s.set_tiles(tiles,true)
  end
  s.request_to_generate_chunks({0,0},3)
  s.force_generate_chunk_requests()
  -- 中间保留一处封闭虚空，右下角再留一个缺口。
  for x=-48,48,16 do for y=-48,48,16 do
    if not (x==0 and y==0 or x==-16 and y==0 or x==48 and y==48) then open(x,y) end
  end end
  assert(not cfg.valid_site(s,{x=-24,y=8}),"内洞旁误判为外围")
  assert(not cfg.valid_site(s,{x=40,y=40}),"仅对角接触虚空不算外围")
  assert(cfg.valid_site(s,{x=-40,y=8}) and cfg.valid_site(s,{x=56,y=40}))
  for _=1,32 do
    local p=assert(cfg.positions(ctx)[1])
    assert(cfg.valid_site(s,p) and (p.x< -32 or p.x>48 or p.y< -32 or p.y>48))
  end
  local p={x=-40,y=8}
  local wall=assert(s.create_entity{name="stone-wall",position={-39.5,8.5},force="player"})
  open(-64,0)
  assert(not cfg.valid_site(s,p))
  assert(not Combat.launch(storage.run.raid,cfg,m,{points={p},radius=cfg.radius,units={}}))
  assert(wall.valid,"预警后变成内圈仍然清除了建筑")
  log("[raid_check] 以物换地外边界、内洞、对角与预警期间开地通过")
end

local function run()
  if game.tick<30 or Reset.get_state()~="idle" then return end
  local player=game.players[1]
  local r=storage.run.raid
  if stage==0 then
    assert(Maps.active_id()=="expanse" and r.protection==14400 and r.left==600)
    assert(raid_button(player).caption=="[img=entity/medium-biter]  250:00")
    r.protection,r.ticks=1,59
    Raid.tick()
    assert(r.protection==0 and r.left==600 and not r.lock and r.number==0)
    assert(raid_button(player).caption=="[img=entity/medium-biter]  10:00")
    check_expanse_rim()
    test_rules()
    assert(Reset.begin("raid_fixture"))
    stage=1
    return
  elseif stage==8 then
    assert(not mark.valid and Maps.active_id()=="expanse" and r.number==0 and not r.lock)
    assert(raid_button(player).caption=="[img=entity/medium-biter]  250:00")
    assert(Reset.begin("raid_disabled"))
    stage=12
    return
  elseif stage==12 then
    assert(not r and not Maps.active().raid)
    assert(not raid_button(player) and not Panels.has_screen("raid") and not Panel.get(player))
    log("[raid_check] 全部通过")
    script.finish_test(true)
    return
  end
  if not r then return end
  local m=storage.markets.nauvis.entity
  local cfg=Maps.active().raid
  local s=m.surface
  if stage==1 then
    assert(not Maps.active().features)
    assert(r.protection==2 and raid_button(player).caption=="[img=entity/medium-biter]  00:18")
    assert(Panels.has_screen("raid") and not Maps.active().ui)
    prepare(m)
    local reactor=s.create_entity{name="nuclear-reactor",position={60.5,0.5},force="player"}
    reactor.temperature=1000
    reactor.damage(100,"enemy")
    assert(reactor.temperature==900)
    Maps.active().features={nuclear_safety=false}
    reactor.temperature=1000
    reactor.damage(100,"enemy")
    assert(reactor.temperature==1000)
    Maps.active().features=nil
    reactor.destroy()
    -- 用实际默认配置推进在线时钟到 1:09:00，验证保护期和首次预警边界。
    Raid.clear()
    cfg.protection,cfg.interval,cfg.warning=nil,nil,nil
    for _=1,60 do Raid.tick() end
    assert(raid_button(player).caption=="[img=entity/medium-biter]  69:59")
    for _=1,3599*60 do Raid.tick() end
    assert(raid_button(player).caption=="[img=entity/medium-biter]  10:00")
    local clock=storage.run.raid
    assert(clock.protection==0 and clock.left==600 and not clock.lock and clock.number==0)
    for _=1,540*60-1 do Raid.tick() end
    assert(clock.left==61 and not clock.search)
    Raid.tick()
    assert(clock.left==60 and clock.search and raid_button(player).caption=="[img=entity/medium-biter]  01:00")
    Raid.clear()
    cfg.protection,cfg.interval,cfg.warning=2,16,4
    Raid.tick()
    cfg.positions=function() return {{80,0},{-80,0}} end
    Topbar.on_click(player,{element=raid_button(player)})
    assert(Panels.get_open_panel(player)=="raid")
    assert(Panel.parts(Panel.get(player)).content.sf_raid.timer.caption:find("开局保护"))
    stage=2
  elseif stage==2 and r.lock then
    assert(raid_button(player).caption=="[img=entity/medium-biter]  00:04")
    local locked=r.lock
    assert(r.clock==14 and #locked.points==2 and #locked.units==16)
    assert(locked.units[1].site~=locked.units[2].site)
    mark=r.marks[1].circle
    Panels.refresh(player)
    assert(#Panel.parts(Panel.get(player)).content.sf_raid.links.children==2)
    assert(r.marks[1].tag and r.marks[1].tag.valid or r.marks[1].timer.valid)
    wall=s.create_entity{name="stone-wall",force="player",position={80.5,0.5}}
    mine=s.create_entity{name="land-mine",force="player",position={82,0}}
    turret=s.create_entity{name="gun-turret",force="player",position={95,0}}
    assert(wall and mine and turret and Sites.buildings(s,{x=80,y=0},8))
    cfg.positions=function() return {{1,1}} end
    for _,tech in pairs(game.forces.player.technologies) do
      if tech.enabled and not tech.prototype.hidden and tech.prototype.max_level~=4294967295 then tech.researched=true end
    end
    game.forces.player.technologies["research-productivity"].level=2
    game.forces.enemy.set_evolution_factor(1,s)
    local t=Rules.scan(player.force)
    log("[raid_check] "..serpent.line(t))
    assert(t.black and t.stage==3 and t.progress==1)
    stage=3
  elseif stage==3 and r.number==1 then
    assert(r.clock==18 and not mark.valid and not wall.valid and not mine.valid and turret.valid)
    assert(table_size(r.units)==16)
    local wave
    for _,entry in pairs(r.units) do
      wave=entry.wave
      assert(entry.entity.name=="small-biter" and entry.entity.commandable.has_command)
      entry.entity.die("player",turret)
    end
    assert(wave.coins==32 and wave.kills==16 and wave.left==0 and storage.run.kill_income.total==32)
    stage=4
  elseif stage==4 and r.clock>=30 and not r.search then
    assert(r.number==1 and not r.lock and r.left==16)
    cfg.positions=function() return {{80,0}} end
    r.counters={worm=1,stomp=true}
    stage=5
  elseif stage==5 and r.number==2 then
    assert(storage.run.nuclear_safety, "新图默认核安全未启用")
    worm=r.worm and r.worm.entity
    assert(worm and worm.valid and worm.get_ai_state().target==m,"撼地虫未锁定出生市场")
    start=worm.get_body_nodes()[1].x
    local n,q,coins=0,0,0
    local wave=r.worm.wave
    for _,entry in pairs(r.units) do
      local u=entry.entity
      if u.name:find("pentapod") then assert(u.name=="big-stomper-pentapod")
      else
        n=n+1
        if u.quality.name~="normal" then q=q+1 end
        local k=({normal=1,uncommon=2,rare=3,epic=4,legendary=6})[u.quality.name]
        coins=coins+k*({medium=2,big=3,behemoth=4})[u.name:match("^%a+")]*(u.name:find("spitter") and 3 or 2)
      end
      u.die("player",turret)
    end
    log("[raid_check] n="..n.." q="..q.." coins="..wave.coins)
    assert(n==64 and (q==6 or q==7) and coins==wave.coins and wave.kills==65)
    stage=6
  elseif stage==6 and r.clock>=51 then
    local x=worm.get_body_nodes()[1].x
    log("[raid_check] 撼地虫 X "..start.." -> "..x)
    assert(x<start and worm.get_ai_state().target==m)
    r.worm.expires=r.clock+1
    cfg.positions=nil
    cfg.ranges={128}
    cfg.building_distance=4096
    stage=7
  elseif stage==7 and r.lock then
    assert(not worm.valid and r.number==2 and #r.lock.points==1)
    local p=r.lock.points[1]
    assert((p.x-m.position.x)^2+(p.y-m.position.y)^2>=16^2)
    mark=r.marks[1].circle
    assert(Reset.begin("raid_fixture"))
    stage=9
  elseif stage==9 then
    assert(not mark.valid and r.number==0 and r.protection==2)
    assert(raid_button(player).caption=="[img=entity/medium-biter]  00:18" and not Panel.get(player))
    cfg.positions=function() return {{80,0}} end
    prepare(m)
    -- 水环完全隔断，必须取消，不能挪到后备点。
    local water={}
    for x=-14,14 do for y=-14,14 do
      if math.max(math.abs(x),math.abs(y))>=12 then water[#water+1]={name="water",position={80+x,y}} end
    end end
    s.set_tiles(water,true,true,true)
    stage=11
  elseif stage==11 and r.clock>=14 and not r.search then
    assert(not r.lock and r.number==0 and r.left==16,"水环隔离未取消")
    prepare(m)
    cfg.take_extra=function() return {{-80,0}} end
    stage=10
  elseif stage==10 and r.lock then
    assert(r.regular_due and r.lock.points[1].x==-80 and r.left==4,"额外波未按指定位置预警")
    mark=r.marks[1].circle
    assert(Reset.begin("expanse"))
    stage=8
  end
end
Event.on_nth_tick(1,function()
  local ok,err=xpcall(run,debug.traceback)
  if not ok then
    log("[raid_check] stage="..stage.." "..err)
    script.finish_test(false)
  end
end)
