-- 异步寻路。仅在预警前运行；显式选址失败不能回退到随机点。
local Safety=require("nuclear_safety")
local Sites={}
local function dist2(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end

function Sites.buildings(surface,p,r,clear)
  for _,e in pairs(surface.find_entities_filtered{position=p,radius=r,force="player"}) do
    if e.valid and e.type~="market" and (e.prototype.is_building or e.type=="land-mine") then
      if not clear then return true end
      if e.destructible then
        Safety.cool(e)
        e.die("enemy")
      end
    end
  end
  return false
end

local function eligible(job,p,market)
  local surface=market.surface
  local d=dist2(market.position,p)
  if d<job.min^2 or (job.max and d>job.max^2) then return false end
  for _,prev in ipairs(job.points) do
    if dist2(prev,p)<(job.radius*2)^2 then return false end
  end
  if not surface.is_chunk_generated({math.floor(p.x/32),math.floor(p.y/32)}) then return false end
  local tile=surface.get_tile(p)
  if tile.name=="out-of-map" or tile.collides_with("water_tile") then return false end
  if job.gap>0 and Sites.buildings(surface,p,job.gap) then return false end
  -- 强制档/地图指定点上的建筑会在预警结束时清除，不能因为它们占满落点而提前否决。
  local start=surface.find_non_colliding_position("small-biter",p,job.radius,0.5)
  if start then return start end
  if job.gap==0 and Sites.buildings(surface,p,job.radius) then return p end
end

-- 按环带打散已生成区块，小地图也能抽到近处的地块。每次抽样开销有上限。
local function candidates(market,job)
  local center=market.position
  if not job.chunks then
    job.chunks={}
    local limit=job.steps[#job.steps][3]+23
    for c in market.surface.get_chunks() do
      local x,y=c.x*32,c.y*32
      local d=math.sqrt(dist2(center,{x=x+16,y=y+16}))
      if d<=limit then job.chunks[#job.chunks+1]={x=x,y=y,d=d} end
    end
  end
  local chunks={}
  for _,c in ipairs(job.chunks) do
    if c.d<=job.max+23 and c.d>=math.max(job.min,job.inner)-23 then chunks[#chunks+1]=c end
  end
  local list={}
  for i=1,math.min(192,#chunks) do
    local j=math.random(i,#chunks)
    chunks[i],chunks[j]=chunks[j],chunks[i]
    for k=1,(#chunks<20 and 12 or 2) do
      local p={x=chunks[i].x+math.random(0,31)+0.5,y=chunks[i].y+math.random(0,31)+0.5}
      if dist2(p,center)>=job.inner^2 then list[#list+1]=p end
    end
  end
  return list
end

function Sites.start(cfg,ctx,extra_points)
  local job={points={},radius=cfg.radius or 8,min=16,gap=0,tries=0}
  if extra_points or cfg.positions then
    job.custom=true
    job.list={}
    for _,p in ipairs(extra_points or cfg.positions(ctx) or {}) do
      job.list[#job.list+1]={x=p.x or p[1],y=p.y or p[2]}
    end
    job.count=#job.list
  else
    job.count=cfg.points or 1
    job.steps={}
    local inner=0
    local gap=cfg.building_distance or 64
    local min=math.max(16,cfg.market_distance or 128)
    for _,r in ipairs(cfg.ranges or {512,768,1024,1536,2048}) do
      job.steps[#job.steps+1]={min,gap,r,inner}
      inner=r
    end
    for i=3,0,-1 do
      job.steps[#job.steps+1]={math.max(16,min*i/4),gap*i/4,inner,0}
    end
  end
  return job
end

-- true 已选齐，false 无效，nil 正在等待引擎或下一批候选。
function Sites.step(job,market)
  if job.failed or job.count<1 or job.radius<=0 then return false end
  if job.request then return end
  if #job.points==job.count then return true end
  if not job.list or #job.list==0 or job.tries>=12 then
    if job.custom then return false end
    local step=table.remove(job.steps,1)
    if not step then return false end
    job.min,job.gap,job.max,job.inner=table.unpack(step)
    job.list=candidates(market,job)
    job.tries=0
  end
  for _=1,32 do
    local p=table.remove(job.list,job.custom and 1 or #job.list)
    if not p then return end
    local start=eligible(job,p,market)
    if start then
      local proto=prototypes.entity["small-biter"]
      job.pending=p
      job.request=market.surface.request_path{
        start=start,goal=market.position,radius=3,force="enemy",
        bounding_box=proto.collision_box,collision_mask=proto.collision_mask,
        pathfind_flags={cache=false,no_break=false},entity_to_ignore=market,
      }
      job.tries=job.tries+1
      return
    elseif job.custom then return false end
  end
end

function Sites.finish(event)
  local r=storage.run and storage.run.raid
  local job=r and r.search
  if not job or job.request~=event.id then return end
  if event.path then
    job.points[#job.points+1]=job.pending
    job.tries=0
  elseif event.try_again_later and job.tries<12 then
    if job.custom then table.insert(job.list,1,job.pending) else job.list[#job.list+1]=job.pending end
  elseif job.custom then job.failed=true end
  job.pending,job.request=nil,nil
end

return Sites
