-- 在隔离场景里运行 --test-arg world_check，验证出生点、挖掘门槛与四向连续扩张。
local Event = require("utils.event")
local Reset = require("reset")
local Expanse = require("maps.expanse.main")
local raffle=require('maps.expanse.price_raffle')
local terrain=require('maps.expanse.terrain')

local samples = {
  {"vulcanus","calcite-processing","calcite"},
  {"vulcanus","tungsten-carbide","big-volcanic-rock"},
  {"fulgora","recycling","fulgoran-ruin-vault"},
  {"gleba","agriculture","iron-stromatolite"},
  {"gleba","heating-tower","copper-stromatolite"},
  {"gleba","yumako","yumako-tree"},
  {"gleba","jellynut","jellystem"},
}

local function check_spawn(p, s)
  assert(Reset.get_state()=="idle" and s==game.surfaces.nauvis and p.character.surface==s)
  local market = storage.markets.nauvis.entity
  assert(market.position.x==7.5 and market.position.y==7.5)
  local oil = s.find_entity("crude-oil",{3.5,3.5})
  assert(oil and oil.amount==3000000)
  assert(s.can_place_entity{name="pumpjack",position=oil.position,force=p.force})
  assert(s.count_tiles_filtered{name="water",area={{10,10},{13,13}}}==9)
  for _, ore in ipairs(s.find_entities_filtered{type="resource"}) do
    assert(ore==oil or ore.amount==3000, ore.name.." "..ore.amount)
  end
  local positions = Reset.find_player_spawn_positions(s,p.force.get_spawn_position(s),128)
  assert(#positions==128)
  local group = {}
  for _, pos in ipairs(positions) do
    assert(s.can_place_entity{name="character",position=pos,force=p.force})
    group[#group+1] = assert(s.create_entity{name="character",position=pos,force=p.force})
  end
  assert(s.can_place_entity{name="pumpjack",position=oil.position,force=p.force})
  for _, c in ipairs(group) do c.destroy() end
  log("[world] 市场居中，水池、原油、矿量、128 个角色落点通过")
end

local pumps={}
local function check_samples(p)
  for _,name in ipairs({"vulcanus","fulgora","gleba"}) do
    local surface = game.surfaces[name]
    local settings = surface.map_gen_settings
    assert(settings.width==80 and settings.height==80)
    for _,pos in ipairs({{-41,0},{40,0},{0,40},{0,-41}}) do
      assert(surface.get_tile(pos).name=="out-of-map")
    end
    for _,pos in ipairs({{-40,0},{39,0},{0,39},{0,-40}}) do
      assert(surface.get_tile(pos).name~="out-of-map",name..' inner edge '..serpent.line(pos))
    end
    assert(storage.markets[name].entity.valid)
  end
  local function patch(surface,name,x,y,amount)
    for i=x-2,x+2 do for j=y-2,y+2 do
      local e=assert(surface.find_entity(name,{i+0.5,j+0.5}),name)
      assert(e.amount==amount,name..e.amount)
    end end
  end
  local v,f,g=game.surfaces.vulcanus,game.surfaces.fulgora,game.surfaces.gleba
  patch(v,'tungsten-ore',7,-15,4000000)
  patch(v,'calcite',-7,-15,4000000)
  patch(v,'coal',0,16,4000000)
  patch(g,'stone',0,16,4000000)
  assert(g.can_place_entity{name='electric-mining-drill',position={0.5,16.5},force=p.force})
  local market = storage.markets.vulcanus.entity.position
  assert(16.5-market.y >= 10 and math.abs(market.x-0.5)<=1)
  assert(v.count_entities_filtered{name='coal',area={{-2,-13},{3,-8}}}==0)
  assert(v.can_place_entity{name='electric-mining-drill',position={0.5,16.5},force=p.force})
  log('[probe] Vulcanus market '..serpent.line(market)..' coal (0.5,16.5) 100M')
  patch(f,'scrap',-9,-6,2000000)
  patch(f,'scrap',9,-6,2000000)
  assert(v.find_entity("sulfuric-acid-geyser",{0.5,-15.5}).amount==30000000)
  local sea=f.count_tiles_filtered{name={'oil-ocean-shallow','oil-ocean-deep','oil-ocean-shallow-2','oil-ocean-deep-2'}}
  assert(sea==30,'oil tiles '..sea)
  assert(g.count_tiles_filtered{name='water',area={{15,-10},{20,-4}}}==30)
  for _,surface in ipairs({f,g}) do
    local spec={name='offshore-pump',position={17.5,-3.5},direction=defines.direction.north,force=p.force}
    local pump=surface.can_place_entity(spec) and surface.create_entity(spec)
    assert(pump,surface.name..' pump')
    pumps[surface.name]={pump}
    for _,d in ipairs({{0,1},{0,-1},{1,0},{-1,0}}) do
      local spec={name="pipe",position={pump.position.x+d[1],pump.position.y+d[2]},force=p.force}
      if surface.can_place_entity(spec) then table.insert(pumps[surface.name],surface.create_entity(spec)) end
    end
  end
  log('[probe] 100M fixed patches, acid, oil and water shores OK')
  for _,test in ipairs(samples) do
    local s, tech = game.surfaces[test[1]], p.force.technologies[test[2]]
    -- 只设置前置科技，目标科技必须实际挖掘后才会点亮。
    for _, req in pairs(tech.prerequisites) do req.researched=true end
    assert(not tech.researched, test[2])
    local e = assert(s.find_entities_filtered{name=test[3],area={{-12,-20},{13,-3}}}[1],test[3])
    assert(p.teleport(s.find_non_colliding_position("character",e.position,14,0.5),s))
    local group=assert(storage.run.tech_samples[test[2]],test[2])
    for _,sample in ipairs(group) do
      assert(sample.entity.valid and not sample.entity.destructible and sample.entity.minable_flag, test[2])
    end
    if test[2]=="recycling" then
      local hp=e.health
      e.damage(99999,p.force,"explosion",p.character)
      assert(e.valid and e.health==hp and not tech.researched,"遗迹保险库被误炸或提前点亮")
    end
    p.mine_entity(e,true) -- 矿格采集一份后实体仍存在，以研究状态判定结果。
    assert(tech.researched, test[2])
  end
  local gleba = game.surfaces.gleba
  local nest = assert(gleba.find_entity("gleba-spawner",{0,-14.5}))
  assert(nest.disabled_by_script)
  nest.die("player",p.character)
  local eggs = 0
  for _,e in ipairs(gleba.find_entities_filtered{type="item-entity"}) do
    if e.stack.name=="pentapod-egg" then eggs=eggs+e.stack.count end
  end
  assert(eggs>0)
  log("[world] 三星 80×80，7 项科技实挖通过，虫卵 "..eggs)
end

local function check_regions()
  local seen,total={},0
  for attempt=1,1024 do
    local trial={}
    terrain.reset_regions(trial)
    local d=trial.directions
    local key=d[5]..d[6]..d[7]..d[8]
    if not seen[key] then
      seen[key]=true
      total=total+1
      local counts={[5]=0,[6]=0,[7]=0,[8]=0}
      for deg=0,359 do
        local angle=math.rad(deg+0.5)
        local x,y=math.cos(angle),math.sin(angle)
        local id=terrain.region(trial,{x=x*225,y=y*225})
        for _,r in ipairs({300,1500,15000}) do
          assert(terrain.region(trial,{x=x*r,y=y*r})==id,key)
        end
        counts[id]=counts[id]+1
      end
      assert(counts[5]==144 and counts[6]==72 and counts[7]==72 and counts[8]==72,key)
      if total==24 then break end
    end
  end
  assert(total==24)
  log("[world] 四向 24 种排列、144/72/72/72 度、跨 300 格连续性通过")
end

local function open_cell(s, closed, direction, i)
  local target=direction[1]~=0 and direction[1] or direction[2]
  local a=target>0 and (16*i-1) or -16*(i-1)
  local chest
  for _,c in ipairs(Expanse.get_chests()) do
    local x,y=math.floor(c.position.x), math.floor(c.position.y)
    if direction[1]==0 then x,y=y,x end
    if x==a and y>=0 and y<16 then chest=c end
  end
  assert(chest, "missing chest "..serpent.line(direction).." at "..a)
  local entity=s.find_entity('requester-chest',chest.position)
  -- 品质替代倍率提高后，普通替代报价可能需要分批交货很多次；循环到交货完成（上限防止死循环）。
  for pass=1,50000 do
    for _,it in ipairs(chest.price) do entity.insert{name=it.name,quality=it.quality,count=it.count} end
    closed{name=defines.events.on_gui_closed,entity=entity,player_index=1,tick=game.tick}
    if not entity.valid then break end
  end
  assert(not entity.valid, "cannot unlock "..a)
end

local Deposits = require('maps.expanse.deposits')

-- 固定种子，逐格核对三种开地顺序。只比较天然固体矿，排除按进度发放的保底。
-- 独立矿心跨九块拼回完整面积，覆盖全部基础直径与不同噪声种子。
local function check_area()
  local original=Deposits.roll
  local total,base=0,0
  for d=4,13 do
    for seed=1,12 do
      local ox,oy=4+seed%7,4+(seed*3)%7
      Deposits.roll=function(_,x,y)
        if x~=32 or y~=32 then return end
        local draws={d,ox,oy}
        return 'iron-ore',function() return table.remove(draws,1) end
      end
      local offset=d%2==0 and 0.5 or 0
      local a,h=32+ox+offset,32+oy+offset
      local old,count=0,0
      for i=24,52 do
        for j=24,52 do
          if ((i-a)^2+(j-h)^2)/((d*0.6)^2)<=0.78+0.22*((i*73+j*47+i*j)%101)/100 then old=old+1 end
        end
      end
      local cells={}
      for x=16,48,16 do
        for y=16,48,16 do
          for k in pairs(Deposits.solid_patch({},x,y,1,seed,true)) do
            cells[(x+k%16)*64+y+math.floor(k/16)]=true
            count=count+1
          end
        end
      end
      assert(count==2*old,'矿区总面积不符合预算')
      local queue={math.floor(a)*64+math.floor(h)}
      while #queue>0 do
        local k=table.remove(queue)
        if cells[k] then
          cells[k]=nil
          for _,step in ipairs{1,-1,64,-64} do queue[#queue+1]=k+step end
        end
      end
      assert(not next(cells),'天然矿断裂')
      total,base=total+count,base+old
    end
  end
  Deposits.roll=original
  log('[audit] 120 connected patches '..base..' -> '..total)
end

local function check_veins()
  local seed=3246891
  for _,b in ipairs{1,6,7} do
    local baseline,edges={},0
    for pass=1,3 do
      local state={}
      Deposits.reset(state)
      for t=0,399 do
        local idx=pass==1 and t or pass==2 and 399-t or (137*t+43)%400
        local x,y=16*(1+idx%20),16*(1+math.floor(idx/20))
        local patch=Deposits.solid_patch(state,x,y,b,seed,true)
        if pass==1 then
          baseline[idx]=patch
          if idx%20>0 then
            for j=0,15 do
              if patch[16*j] and patch[16*j]==baseline[idx-1][16*j+15] then
                edges=edges+1
                break
              end
            end
          end
        else
          for k=0,255 do assert(patch[k]==baseline[idx][k],'开地顺序影响矿脉') end
        end
      end
    end
    assert(edges>0,'未找到跨地块矿脉')
    log('[veins] biome='..b..' horizontal seams='..edges..' three orders OK')
  end
end

-- 隔离测试中构造两个直径相同、在边界相交的矿心。等距离的 x=60 归左矿。
local function check_crossing(s)
  local original=Deposits.roll
  local right='copper-ore'
  Deposits.roll=function(_,x,y)
    if y~=45 or (x~=45 and x~=60) then return end
    local draws={12,x==45 and 10 or 4,7}
    return x==45 and 'iron-ore' or right,function() return table.remove(draws,1) end
  end
  local function test()
    local state={square_size=15} -- 旧局边界仍须连通
    Deposits.reset(state)
    local function cell(x)
      return Deposits.solid_patch(state,x,45,1,1,true)
    end
    local east,west=cell(60),cell(45)
    assert(west[119]=='iron-ore' and east[105]=='iron-ore' and east[106]=='copper-ore')
    right='iron-ore'
    local merged=cell(60)
    assert(merged[105]=='iron-ore' and merged[106]=='iron-ore')
    -- 在测试地表先开右侧，再开左侧。保留已有建筑，重叠格只落一份矿。
    Deposits.roll=function(seed,x,y,b,calcite)
      local name,rng=original(seed,x,y,b,calcite)
      if y==45 and (x==45 or x==60) then
        local draws={12,x==45 and 10 or 4,7}
        return 'iron-ore',function(lo,hi)
          if lo==6 and hi==12 or lo==4 and hi==10 then return table.remove(draws,1) end
          return rng(lo,hi)
        end
      end
      return name,rng
    end
    local box=assert(s.create_entity{name='steel-chest',position={55.5,52.5},force='player'})
    for _,x in ipairs{60,45} do Deposits.generate(state,s,{x=x,y=45},1,1) end
    assert(box.valid)
    for _,ore in ipairs(s.find_entities_filtered{type='resource',position=box.position}) do
      assert(ore.amount==Deposits.amount(ore.name,55,52,true),'天然矿覆盖了已有建筑')
    end
    for x=58,62 do
      local ores=s.find_entities_filtered{type='resource',position={x+0.5,52.5}}
      assert(#ores==1 and ores[1].name=='iron-ore' and ores[1].amount==Deposits.amount('iron-ore',x,52,false))
    end
  end
  local ok,err=pcall(test)
  Deposits.roll=original
  assert(ok,err)
  log('[veins] overlap, ties, protected building and reverse seam OK')
end

local function check_uranium(s)
  local tech=game.forces.player.technologies
  local mining,processing=tech['uranium-mining'],tech['uranium-processing']
  local old_m,old_p=mining.researched,processing.researched
  processing.researched=false
  mining.researched=false
  local state={}
  Deposits.reset(state)
  local function open(x,b)
    local seed=1
    while Deposits.roll(seed,x,90,b,true) or next(Deposits.solid_patch(state,x,90,b,seed,true)) do seed=seed+1 end
    Deposits.generate(state,s,{x=x,y=90},b,seed)
  end
  open(16,1)
  mining.researched=true
  open(32,7)
  assert(state.ore_guarantees.uranium_left==3)
  open(48,1)
  open(64,1)
  assert(state.ore_guarantees.uranium_left==1 and s.count_entities_filtered{name='uranium-ore'}==0)
  open(80,1)
  local ores=s.find_entities_filtered{name='uranium-ore'}
  assert(#ores==9 and state.ore_guarantees.uranium_left==0,'铀矿未完整补足')
  for _,e in ipairs(ores) do assert(e.amount==2500) end
  local second={}
  Deposits.reset(second)
  local first=state
  state=second
  open(112,1)
  assert(second.ore_guarantees.uranium_left==0,'已有铀矿仍在计数')
  for _,e in ipairs(ores) do e.destroy() end
  state=first
  open(128,1)
  assert(s.count_entities_filtered{name='uranium-ore'}==0)
  mining.researched=old_m
  processing.researched=old_p
  log('[probe] uranium 3x3, 22500, existing ore and one-shot OK')
end

local function check_deposits()
  local s=game.create_surface('check_deposits',game.planets.nauvis.prototype.map_gen_settings)
  s.generate_with_lab_tiles=true
  local origin={x=96,y=90}
  s.request_to_generate_chunks(origin, 3)
  s.force_generate_chunk_requests()
  check_area()
  check_veins()
  check_crossing(s)
  check_uranium(s)
  local water={}
  for x=96,111 do
    for y=90,105 do water[#water+1]={name='water',position={x,y}} end
  end
  s.set_tiles(water,true)
  local state={}
  Deposits.reset(state)
  Deposits.generate(state,s,origin,7,12345)
  local area={{96,90},{112,106}}
  local under=s.find_entities_filtered{type='resource',area=area}
  local rich_scrap=0
  for _,ore in ipairs(under) do
    if ore.name=='scrap' and ore.amount>=7500 then rich_scrap=rich_scrap+1 end
  end
  assert(rich_scrap>=36 and state.ore_guarantees.scrap==0)
  assert(Deposits.amount('scrap',300,0,false)==20400)
  assert(Deposits.amount('scrap',300,0,true)==2100)
  log('[audit] Nauvis scrap at 300: natural 20400, mixed 2100, 36 guaranteed cells OK')
  for _,t in ipairs(water) do t.name='landfill' end
  s.set_tiles(water,true)
  assert(#under==s.count_entities_filtered{type='resource',area=area})
  assert(s.can_place_entity{name='electric-mining-drill',position={97.5,97.5},force='player'})
  assert(Deposits.amount('iron-ore',300,400,false)==20000)
  assert(Deposits.amount('tungsten-ore',300,400,true)==1250)
  for b,w in pairs({[1]={352,352,352,270,125,93},[6]={1196,484,1000},[7]={2790},[8]={}}) do
    local counts={}
    for r=1,10000 do
      local n=Deposits.pick(b,r,true)
      if n then counts[n]=(counts[n] or 0)+1 end
    end
    local names=b==6 and {'tungsten-ore','calcite','sulfuric-acid-geyser'} or b==7 and {'scrap'} or {'iron-ore','copper-ore','stone','coal','crude-oil','uranium-ore'}
    for i,v in ipairs(w) do assert(counts[names[i]]==v) end
    if b==8 then assert(not next(counts)) end
  end
  local totals={}
  for i=1,100000 do
    local k=i%12
    local b=k==0 and 6 or k==1 and 7 or k==2 and 8 or 1
    local n=Deposits.roll(3246891,16*(i%401),16*math.floor(i/401),b,true)
    if n then totals[n]=(totals[n] or 0)+1 end
  end
  log('[probe] 100k centers '..serpent.line(totals))
  for _,b in ipairs({1,6,7,8}) do
    local counts={}
    for r=1,(b==6 or b==7) and 90 or 60 do
      local n=Deposits.mixed(b,r,true)
      assert(Deposits.mixed(b,r,false)~='uranium-ore')
      counts[n]=(counts[n] or 0)+1
    end
    assert(counts['iron-ore']==(b==1 and 13 or 17) and counts['copper-ore']==counts['iron-ore'] and counts.stone==counts['iron-ore'])
    assert(counts.coal==9 and not counts['uranium-ore'] and (counts['crude-oil'] or 0)==(b==1 and 12 or 0))
    if b==6 then assert(counts['tungsten-ore']==25 and counts.calcite==5) end
    if b==7 then assert(counts.scrap==30) end
  end
  log('[probe] weights, water, landfill and richness OK')
end

local function stress()
 if game.tick == 30 then Reset.begin("expanse") end
 if game.tick == 60 then
  local p=game.players[1]
  local s=p.surface
  check_spawn(p,s)
  local closed=script.get_event_handler(defines.events.on_gui_closed)
  local state = storage.tokens.maps_expanse_main
  assert(not next(state.silos) and not state.gleba_soils)
  local directions={}
  for _,d in ipairs({{1,0},{-1,0},{0,1},{0,-1}}) do
    local id=terrain.region(state,{x=d[1]*225,y=d[2]*225})
    assert(not directions[id])
    directions[id]=d
    for i=1,128 do
      local pos={x=d[1]*16*i,y=d[2]*16*i}
      assert(terrain.region(state,pos)==(i<=12 and 5 or id))
      assert(terrain.accessible(state,pos)==(i<=12 or id==5))
    end
  end
  -- 逆序开井，核对实际蓝箱报价和井所在的地形。
  local function open(id,i)
    local d=directions[id]
    local c
    for _,v in pairs(state.containers) do
      if not v.is_pair_copy and v.left_top.x==d[1]*16*i and v.left_top.y==d[2]*16*i then c=v break end
    end
    assert(c,'missing '..id..'/'..i)
    local expected=i<2 and 1 or i<4 and 2 or i<6 and 3 or i<10 and 4 or i<14 and 5 or i>=25 and state.silos[10] and 10 or i>=19 and state.silos[9] and 9 or id
    assert(c.tier==expected,'报价 '..id..'/'..i..' got '..c.tier..' expected '..expected)
    local pack=({[5]='space',[6]='metallurgic',[7]='electromagnetic',[8]='agricultural',[10]='promethium'})[expected]
    if pack then
      local ok=false
      for _,v in pairs(c.price) do
        if v.name==pack..'-science-pack' and v.quality=='normal' and v.count>=10 then ok=true end
      end
      assert(ok,'缺少固定科技包 '..pack)
    end
    open_cell(s,closed,d,i)
  end
  for _,id in ipairs{8,6,5,7} do
    assert(not state.silos[id])
    for i=1,14 do open(id,i) end
    local pos=assert(state.silos[id])
    local d=directions[id]
    local r=pos.x*d[1]+pos.y*d[2]
    assert(r>=150 and r<=192 and terrain.region(state,pos)==id)
    if id==8 then
      -- 单方向深入到 400 格之外，不允许跳过另三座井直接开启混合池。
      for i=15,64 do open(id,i) end
    end
    assert(not state.silos[9] and not state.silos[10])
  end
  for _,id in ipairs{5,6,7} do
    for i=15,64 do open(id,i) end
  end
  assert(Expanse.get_ui_state(p).size==257 and state.gleba_soils)
  for id=5,10 do
    local pos=assert(state.silos[id])
    local r=math.sqrt(pos.x^2+pos.y^2)
    if id==9 then assert(r>=300 and r<=350) elseif id==10 then assert(r>=400) end
    local well=assert(s.find_entities_filtered{name='rocket-silo',position={pos.x+7.5,pos.y+7.5},radius=1}[1],'missing silo '..id..' count '..s.count_entities_filtered{name='rocket-silo'})
    assert(not well.destructible and not well.minable_flag and well.quality.name=='legendary')
  end
  for id,item in ipairs({'space','metallurgic','electromagnetic','agricultural','cryogenic','promethium'}) do
    local wanted=item..'-science-pack'
    local blocked=setmetatable({},{__index=function(_,k) return k~=wanted end})
    for t=5,10 do
      local stack=raffle.roll_item_stack(100000,t,blocked)
      local allowed=t==id+4 or (t>=9 and id+4<=t)
      assert((not not stack)==allowed,wanted..' tier '..t)
    end
  end
  log('[audit] 257 lands, 8/6/5/7, 224 boundary and 9/10 OK')
  local tags = {}
  for _,tag in pairs(p.force.find_chart_tags(s)) do
    if tag.icon then tags[tag.text]=tag.icon.name end
  end
  assert(tags['6号井 · 祝融']=='metallurgic-science-pack' and tags['7号井 · 雷神']=='electromagnetic-science-pack'
    and tags['8号井 · 句芒']=='agricultural-science-pack', '发射井标记不完整 '..serpent.line(tags))
  for _,name in ipairs({"natural-yumako-soil","natural-jellynut-soil"}) do
    assert(s.count_tiles_filtered{name=name}>0, name)
  end
  assert(s.count_tiles_filtered{name={"lava","lava-hot","oil-ocean-shallow","oil-ocean-deep","ammoniacal-ocean"}}==0)
  local ores={}
  for _,o in ipairs(s.find_entities_filtered{type='resource'}) do
    ores[o.name]=(ores[o.name] or 0)+1
    assert(o.amount>0)
  end
  log("[stress] resources "..serpent.line(ores))
  assert(ores.scrap and ores['tungsten-ore'] and ores['sulfuric-acid-geyser'])
  local counts={0,0,0}
  for name in pairs(prototypes.tile) do
    local i = name:find('^volcanic') and 1 or name:find('^fulgoran') and 2 or (name:find('^lowland') or name:find('^midland') or name:find('^wetland') or name:find('^natural%-')) and 3
    if i then counts[i]=counts[i]+s.count_tiles_filtered{name=name} end
  end
  log("[stress] terrain "..serpent.line(counts))
  assert(math.min(table.unpack(counts))>0)
  for _,sample in ipairs(samples) do
    local name=sample[2]
    local triggers=prototypes.technology[name].research_trigger.entities
    assert(s.count_entities_filtered{name=triggers}==0, "unexpected "..name)
  end
  log("[stress] no tech entities")
  assert(Expanse.get_chests()[1].reroll_cost==3*Expanse.get_income_per_minute())
  log("[stress] pending="..Expanse.get_invasion_info().waves)
  check_samples(p)
  local landing=p.position
  assert(p.teleport({7.5,4.5},s))
  for i=65,105 do
    open_cell(s,closed,directions[6],i)
    if s.count_entities_filtered{name="calcite"}>0 then break end
  end
  assert(s.count_entities_filtered{name="calcite"}>0, "解锁后未生成方解石")
  log("[unlock] 三星发射井、双土壤、禁用液面、方解石前后置通过")
  check_deposits()
  -- 跨帧停留在句芒，让引擎实际派发换星事件。
  assert(p.teleport(landing,game.surfaces.gleba))
  assert(p.character.surface==game.surfaces.gleba)
 end
 if game.tick==90 then
  assert(game.players[1].teleport({7.5,4.5},game.surfaces.nauvis))
  for technology,group in pairs(storage.run.tech_samples) do
    for _,sample in ipairs(group) do
      if sample.entity.valid then
        assert(sample.entity.destructible==sample.destructible,"研究后样本未恢复 "..technology)
      end
    end
  end
  log("[world] 七组样本保护、爆炸防护、采集和解除保护通过")
  assert(storage.run.visited_gleba, "实际抵达句芒未登记")
  local hatchery
  for _,offer in ipairs(storage.markets.nauvis.offers) do
    if offer.name=="captive-biter-spawner" then hatchery=offer end
  end
  assert(hatchery and hatchery.pinned and hatchery.quality=="normal","实际抵达句芒后出生市场缺少常驻孵化器")
  for name,entities in pairs(pumps) do
    local count=0
    for _,entity in ipairs(entities) do
      count=count+(entity.get_fluid_contents()[name=="gleba" and "water" or "heavy-oil"] or 0)
    end
    assert(count>0,name.." pump "..entities[1].status.." "..entities[1].direction.." "..serpent.line(entities[1].position))
  end
  log("[probe] water and heavy oil pumped")
  assert(Reset.begin("expanse"))
 end
 if game.tick==150 then
  assert(not storage.run.visited_gleba, "重置后仍沿用上一局的句芒到访记录")
  for _,offer in ipairs(storage.markets.nauvis.offers) do
    assert(offer.name~="captive-biter-spawner","重置后孵化器提前上架")
  end
  assert(#game.forces.player.find_chart_tags(game.surfaces.nauvis)==0,"重置后旧井标记残留")
  assert(Expanse.get_invasion_info().waves==0 and #Expanse.get_chests()==4)
  local state = storage.tokens.maps_expanse_main
  assert(not next(state.silos) and not state.gleba_soils and state.ore_guarantees.calcite==18 and state.ore_guarantees.uranium_left==3)
  assert(not next(state.ore_centers) and state.oil_credit==0)
  check_spawn(game.players[1], game.players[1].surface)
  check_samples(game.players[1])
  check_regions()
  script.finish_test(true)
 end
end
Event.on_nth_tick(30,function()
  local ok,err=xpcall(stress, debug.traceback)
  if not ok then log("[world] 失败 "..err) script.finish_test(false) end
end)
