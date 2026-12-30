local Sites=require("raid.sites")
local Rewards=require("kill_rewards")
local Combat={}
local function attack(unit,market,worm)
  if worm then
    unit.set_ai_state{type=defines.segmented_unit_ai_state.enraged_at_target,
      target=market,last_damage_time=game.tick,attacked_me=false}
  elseif unit.commandable then
    unit.commandable.set_command{type=defines.command.attack,target=market,distraction=defines.distraction.by_enemy}
  end
end

local function spawn(surface,p,radius,u,worm)
  local pos=surface.find_non_colliding_position(u.name,p,radius,0.5)
  if not pos or (pos.x-p.x)^2+(pos.y-p.y)^2>radius^2 then return end
  local args={name=u.name,position=pos,force="enemy",quality=u.quality}
  if worm then return surface.create_segmented_unit(args) end
  return surface.create_entity(args)
end

function Combat.launch(r,cfg,market,plan)
  local surface=market.surface
  -- 开地可能改变地图边界。先复核所有预警点，失效时整波取消，不能先清建筑。
  if cfg.valid_site then
    for _,p in ipairs(plan.points) do
      if not cfg.valid_site(surface,p) then return false end
    end
  end
  for _,p in ipairs(plan.points) do Sites.buildings(surface,p,plan.radius,true) end
  local wave={number=r.number+1,start=r.clock,left=0,kills=0,coins=0}
  -- 优先给占地大的特殊单位安排落点，禁止挪到预警范围外。
  for i=#plan.units,1,-1 do
    local u=plan.units[i]
    local worm=u.name:find("demolisher",1,true)~=nil
    local entity=spawn(surface,plan.points[u.site],plan.radius,u,worm)
    if entity and entity.valid then
      local ttl=worm and (cfg.worm_lifetime or 3600) or (cfg.lifetime or 1800)
      local entry={entity=entity,wave=wave,worm=worm,expires=ttl>0 and r.clock+ttl or nil}
      if worm then r.worm=entry else entry.id=entity.unit_number r.units[entry.id]=entry end
      wave.left=wave.left+1
      attack(entity,market,worm)
    end
  end
  if wave.left==0 then return false end
  r.number=wave.number
  r.counters=plan.counters
  game.print("[虫群突袭] 第"..wave.number.."波开始，共"..wave.left.."只！")
  return true
end

local function finish(r,entry,killed,coins)
  if entry.worm then r.worm=nil else r.units[entry.id]=nil end
  local w=entry.wave
  w.left=w.left-1
  if killed then
    w.kills=w.kills+1
    w.coins=w.coins+coins
  elseif not w.retreat then
    w.retreat=true
    game.print("[虫群突袭] 第"..w.number.."波有敌人撤退，本波不计防守成功。")
  end
  if w.left==0 and not w.retreat then
    local seconds=r.clock-w.start
    game.print(string.format("[虫群突袭] 第%d波防守成功！耗时%d分%02d秒，消灭%d只，获得%d金币。",
      w.number,math.floor(seconds/60),seconds%60,w.kills,w.coins))
  end
end

-- 分节单位和普通实体的编号分开处理，死亡事件先拦截，再交给自然敌人奖励。
function Combat.death(event)
  local r=storage.run and storage.run.raid
  local victim=event.segmented_unit or event.entity
  if not r or not victim or not victim.valid then return false end
  local entry
  if event.segmented_unit then entry=r.worm else entry=r.units[victim.unit_number] end
  if not entry or entry.entity~=victim then return false end
  if storage.run.active and storage.reset.state=="idle" then
    finish(r,entry,true,entry.worm and 0 or Rewards.raid(event))
  end
  return true
end

local function check(r,entry,market)
  local u=entry.entity
  if not u.valid or (entry.expires and r.clock>=entry.expires) then
    if u.valid then u.destroy() end
    finish(r,entry,false,0)
  elseif market then
    if entry.worm then
      if u.get_ai_state().target~=market then attack(u,market,true) end
    elseif (r.clock+entry.id)%10==0 then
      local p,last=u.position,entry.last
      local goal=market.position
      local distance=(p.x-goal.x)^2+(p.y-goal.y)^2
      if not last or (p.x-last.x)^2+(p.y-last.y)^2<4 or distance>entry.distance or not u.commandable.has_command then
        attack(u,market,false)
      end
      entry.last,entry.distance=p,distance
    end
  end
end

function Combat.update(r,market)
  if r.worm then check(r,r.worm,market) end
  for _,entry in pairs(r.units) do check(r,entry,market) end
end

function Combat.clear(r)
  if r.worm and r.worm.entity.valid then r.worm.entity.destroy() end
  for _,entry in pairs(r.units) do
    if entry.entity.valid then entry.entity.destroy() end
  end
end

return Combat
