-- 预览不抽签，只有成功生成后才提交计数器。
local R = {}
local packs = {}
for i,name in ipairs({"automation","logistic","military","chemical","production","utility","space",
    "metallurgic","electromagnetic","agricultural","cryogenic","promethium"}) do
  packs[name.."-science-pack"]=i
end

function R.scan(force)
  local done,total={},{}
  for i=1,14 do done[i],total[i]=0,0 end
  -- 13 为三星科技去重，14 为全部有瓶普通科技。
  for _,t in pairs(force.technologies) do
    local proto=t.prototype
    if t.enabled and not proto.hidden and proto.max_level~=4294967295 then
      local flags,top={},0
      for _,ingredient in pairs(t.research_unit_ingredients) do
        local i=packs[ingredient.name]
        if i then flags[i]=true top=math.max(top,i) end
      end
      local function add(i)
        total[i]=total[i]+proto.max_level-proto.level+1
        done[i]=done[i]+math.max(0,t.level-proto.level+(t.researched and 1 or 0))
      end
      if top>0 then add(14) end
      if top>=8 and top<=10 then
        add(13)
        for i=8,10 do if flags[i] then add(i) end end
      elseif (top==2 and flags[1]) or (top>=3 and top~=5) then
        add(top)
      end
    end
  end
  local function ratio(a,b)
    local n=total[a]+(total[b] or 0)
    return n>0 and math.min(1,(done[a]+(done[b] or 0))/n) or 0
  end
  local function has(name)
    local t=force.technologies[name]
    return t and t.enabled and not t.prototype.hidden and (t.researched or t.level>t.prototype.level) or false
  end
  local stage=done[7]>0 and 3 or done[4]>0 and 2 or 1
  return {stage=stage,progress=({ratio(2,3),ratio(4,6),ratio(6,7)})[stage],
    blue=ratio(4,6),white=ratio(6,7),orange=ratio(8),pink=done[9]>0,grass=ratio(10),
    indigo=ratio(11),orange_ice=ratio(8,11),grass_ice=ratio(10,11),outer=ratio(13),
    complete=ratio(14),black=has("research-productivity"),quality=has("quality-module"),
    epic=has("epic-quality"),legend=has("legendary-quality")}
end

local curve={
  {100,0,0,0},{95,5,0,0},{85,15,0,0},{75,25,0,0},{65,35,0,0},{55,35,10,0},
  {35,40,25,0},{20,40,40,0},{15,35,40,10},{10,25,35,30},{5,15,30,50},{0,10,30,60}
}
local qualities={"uncommon","rare","epic","legendary"}

-- 首次到达里程碑时记住当时的科技进度，例如研究第一项白瓶时黄瓶可能已研究很多。
-- 非线性研究顺序取已经到达的最高节点，品质本身仍须解锁。
function R.weights(t,history)
  if not t.quality then return end
  local p=history and history.high or 1
  local function reach(index,value,limit)
    if history then
      history[index]=history[index] or value
      local base=history[index]
      if limit>base then index=index+math.min(1,(value-base)/(limit-base)) end
    end
    p=math.max(p,index)
  end
  if t.stage>=2 then
    reach(2,t.blue,0.5)
    if t.blue>=0.5 then reach(3,t.blue,1) end
  end
  if t.stage==3 then reach(4,t.white,1) end
  if t.outer>0 then reach(5,t.outer,0.5) end
  if t.epic then reach(6,t.outer,0.5) end
  if t.outer>=0.5 then reach(7,t.outer,1) end
  if t.indigo>0 then reach(8,t.indigo,0.6) end
  if t.legend then reach(9,t.indigo,0.6) end
  if t.indigo>=0.6 then reach(10,t.indigo,t.indigo) end
  if t.black then reach(11,t.complete,1) end
  if t.complete==1 then p=12 end
  if history then history.high=p end
  local i=math.min(11,math.floor(p))
  local w={0,0,0,0}
  local cap=t.legend and 4 or t.epic and 3 or 2
  for j=1,4 do
    local k=math.min(cap,j)
    w[k]=w[k]+curve[i][j]+(curve[i+1][j]-curve[i][j])*(p-i)
  end
  return w
end

local sizes={"small","medium","big","behemoth"}
local labels={"小型","中型","大型","巨兽"}
local function level(small,medium,big)
  if not small then return 0 end
  if not medium then return 1 end
  return big and 3 or 2
end

function R.preview(t,e,counters,alive,history)
  local n=({16,24,32})[t.stage]
  local plan={stage=t.stage,progress=t.progress,evolution=e,count=n+math.floor((64-n)*t.progress),
    weights=R.weights(t,history),extra={},counters={}}
  local function extra(rank,kind,title,chance,cap)
    plan.extra[#plan.extra+1]={name=sizes[rank].."-"..kind,label=labels[rank]..title,chance=chance,cap=cap}
  end
  local d=level(t.orange>0.2 and t.pink,t.orange>0.6 and t.indigo>0,t.orange_ice>0.7 and t.black)
  local turns=d>0 and (counters.worm or 0)+1 or 0
  if turns>=(d==3 and 2 or 3) then
    if not alive then extra(d,"demolisher","撼地虫",0) end
    turns=0
  end
  plan.counters.worm=turns
  local limit=e>=0.6 and 3 or e>=0.1 and 2 or 1
  local f=level(t.grass>0.1 and t.orange>0,t.grass>0.4 and t.pink,t.grass>0.8 and t.indigo>0)
  local s=level(t.grass>0.4 and t.orange>0 and t.pink,t.grass_ice>0.4 and t.indigo>0,t.grass_ice>0.7 and t.black)
  if f>0 then
    if not counters.stomp then extra(math.min(f,limit),"strafer-pentapod","飞弹五足虫",0.10,4)
    elseif s>0 then extra(math.min(s,limit),"stomper-pentapod","重踏五足虫",0.05,3) end
    plan.counters.stomp=not counters.stomp
  end
  return plan
end

-- 先确定喷吐总数，再按最大余数法分配撕咬等级，最后降级。
function R.roster(plan)
  local p,e,n=plan.progress,plan.evolution,plan.count
  local weights=({{60,30,0,0},{30-30*p,60-40*p,70*p,0},{10-10*p,40-30*p,30+10*p,30*p}})[plan.stage]
  local spit=math.floor(n*(plan.stage==3 and 0.2 or 0.1)+0.5)
  local counts,rem={},{}
  local left=n-spit
  for i,v in ipairs(weights) do
    local x=v*(n-spit)/(plan.stage==3 and 80 or 90)
    counts[i]=math.floor(x)
    rem[i]=x-counts[i]
    left=left-counts[i]
  end
  for _=1,left do
    local best=1
    for i=2,4 do if rem[i]>rem[best] then best=i end end
    counts[best]=counts[best]+1
    rem[best]=-1
  end
  local list={}
  local function add(k,rank,kind)
    for _=1,k do list[#list+1]={name=sizes[rank].."-"..kind,quality="normal"} end
  end
  local max=e>=0.9 and 4 or e>=0.5 and 3 or e>=0.2 and 2 or 1
  for i,k in ipairs(counts) do add(k,math.min(i,max),"biter") end
  if e<0.25 then add(spit,1,"biter")
  elseif e<0.5 then add(spit,e>=0.4 and 2 or 1,"spitter")
  else
    local high=math.floor(spit*0.7+0.5)
    add(high,max,"spitter")
    add(spit-high,max-1,"spitter")
  end
  return list
end

local function roll(weights,cap)
  local x=math.random()*100
  for i=1,cap-1 do
    x=x-weights[i]
    if x<0 then return qualities[i] end
  end
  return qualities[cap]
end

function R.lock(plan,points)
  local list=R.roster(plan)
  for i=#list,2,-1 do
    local j=math.random(i)
    list[i],list[j]=list[j],list[i]
  end
  local offset=math.random(points)
  for i,u in ipairs(list) do u.site=1+(i-1+offset)%points end
  if plan.weights then
    local quota=math.floor((#list+math.random(0,9))/10)
    for i=1,quota do list[i].quality=roll(plan.weights,4) end
  end
  for _,u in ipairs(plan.extra) do
    local q=plan.weights and u.chance>0 and math.random()<u.chance and roll(plan.weights,u.cap) or "normal"
    list[#list+1]={name=u.name,quality=q,site=math.random(points),special=true}
  end
  plan.units=list
end

return R
