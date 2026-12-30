-- 仅隔离自检。用独立表面验证跨星球、入侵和突袭两条清场路径。
local Event = require("utils.event")
local Reset = require("reset")
local Maps = require("maps.init")
local Sites = require("raid.sites")
local Expanse = require("maps.expanse.functions")
local inv = defines.inventory
local step, surface, spider, turret, shot, previous = 0
local bomb = {name="atomic-bomb",quality="rare",count=3}
local function spawn(name,x)
  return assert(surface.create_entity{name=name,force="player",position={x+0.5,0.5}})
end

local function exercise(p)
  assert(Maps.active().features.nuclear_safety)
  local f=game.forces.player
  local a=f.technologies["atomic-bomb"]
  assert(a.enabled and not a.researched and not f.recipes["atomic-bomb"].enabled)
  a.researched=true
  assert(f.recipes["atomic-bomb"].enabled)
  surface=game.create_surface("nuclear-test-"..storage.run.id,{width=512,height=128})
  surface.request_to_generate_chunks({0,0},5)
  surface.force_generate_chunk_requests()
  local e=spawn("nuclear-reactor",40)
  e.temperature=850
  e.damage(50,"enemy")
  assert(e.temperature==850)
  e.temperature=1000
  e.damage(50,"enemy")
  assert(e.temperature==900)
  e.temperature=1000
  e.damage(5000,"enemy")
  assert(not e.valid)
  e=spawn("nuclear-reactor",80)
  e.temperature=1000
  if step==0 then Expanse.invasion_detonate{surface=surface,position=e.position}
  else Sites.buildings(surface,e.position,8,true) end
  assert(not e.valid and surface.count_entities_filtered{name="atomic-rocket"}==0)
  spider=spawn("spidertron",-50)
  turret=spawn("rocket-turret",-70)
  assert(spider.get_inventory(inv.spider_ammo).insert(bomb)==3)
  assert(turret.get_inventory(inv.turret_ammo).insert(bomb)==3)
  local char=p.character
  char.get_inventory(inv.character_ammo).clear()
  char.get_inventory(inv.character_guns).clear()
  assert(char.get_inventory(inv.character_guns)[1].set_stack{name="rocket-launcher"})
  assert(char.get_inventory(inv.character_ammo)[1].set_stack(bomb))
  shot=assert(surface.create_entity{name="atomic-rocket",position={10,0},target={35,0},speed=0.05,force=f})
  previous=storage.run.nuclear_safety
end

local function verify(p)
  assert(game.forces.player.recipes["atomic-bomb"].enabled)
  assert(not shot.valid,"飞行核弹未拦截")
  assert(spider.get_inventory(inv.spider_ammo).is_empty())
  assert(spider.get_inventory(inv.spider_trunk).get_item_count(bomb)==3)
  assert(turret.get_inventory(inv.turret_ammo).is_empty())
  local n=0
  for _,drop in pairs(surface.find_entities_filtered{type="item-entity"}) do
    if drop.stack.name==bomb.name and drop.stack.quality.name=="rare" then n=n+drop.stack.count end
  end
  assert(n==3,"炮塔退弹数量或品质错误")
  assert(p.character.get_inventory(inv.character_main).get_item_count(bomb)==3,
    serpent.line{ammo=p.character.get_inventory(inv.character_ammo).get_contents(),pack=p.character.get_inventory(inv.character_main).get_contents()})
  assert(turret.get_inventory(inv.turret_ammo).insert{name="rocket",count=1}==1)
  assert(spider.get_inventory(inv.spider_ammo).insert{name="explosive-rocket",count=1}==1)
  local pack=p.character.get_inventory(inv.character_main)
  pack.clear()
  for i=1,#pack do pack[i].set_stack{name="iron-plate",count=100} end
  assert(p.character.get_inventory(inv.character_ammo)[1].set_stack(bomb))
end

local function finish(p)
  assert(turret.get_inventory(inv.turret_ammo).get_item_count("rocket")==1)
  assert(spider.get_inventory(inv.spider_ammo).get_item_count("explosive-rocket")==1)
  assert(not p.character.get_inventory(inv.character_ammo)[1].valid_for_read)
  local n=0
  for _,drop in pairs(p.character.surface.find_entities_filtered{position=p.character.position,radius=12,type="item-entity"}) do
    if drop.stack.name==bomb.name and drop.stack.quality.name=="rare" then n=n+drop.stack.count end
  end
  assert(n==3,"满包退弹错误")
  game.delete_surface(surface)
  assert(Reset.begin(step==2 and "danger_ore" or "expanse"))
end

local function run()
  if game.tick<30 or Reset.get_state()~="idle" or not storage.run.nuclear_safety then return end
  local p=game.players[1]
  if step==6 then
    assert(Maps.active_id()=="expanse" and previous~=storage.run.nuclear_safety)
    assert(storage.run.nuclear_safety.count==0 and not game.forces.player.recipes["atomic-bomb"].enabled)
    log("[nuclear_check] 全部通过")
    return script.finish_test(true)
  elseif step%3==0 then
    assert(previous~=storage.run.nuclear_safety)
    exercise(p)
  elseif step%3==1 then verify(p)
  else finish(p) end
  step=step+1
end

Event.on_nth_tick(1,function()
  local ok,err=xpcall(run,debug.traceback)
  if not ok then
    log("[nuclear_check] step="..step.." "..err)
    script.finish_test(false)
  end
end)
