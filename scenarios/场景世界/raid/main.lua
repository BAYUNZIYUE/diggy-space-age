local Maps=require("maps.init")
local Rules=require("raid.rules")
local Sites=require("raid.sites")
local Combat=require("raid.combat")
local Raid={path_finished=Sites.finish,death=Combat.death}
local red={r=1,g=0.15,b=0.08}

local function target()
  local name=Maps.active_surface_name()
  local spawn=storage.spawn_markets and storage.spawn_markets[name]
  local entry=storage.markets and storage.markets[name]
  local m=entry and entry.entity
  if spawn and m and m.valid and m.unit_number==spawn.unit_number then return m end
end

local function unmark(r)
  for _,mark in ipairs(r.marks) do
    for _,obj in pairs(mark) do if obj.valid then obj.destroy() end end
  end
  r.marks={}
end

function Raid.clear()
  local r=storage.run and storage.run.raid
  if r then
    unmark(r)
    Combat.clear(r)
    storage.run.raid=nil
  end
end

function Raid.gps(p,surface)
  return string.format("[gps=%.2f,%.2f,%s]",p.x,p.y,surface)
end

function Raid.special(plan)
  local labels={}
  for _,u in ipairs(plan.extra) do labels[#labels+1]=u.label.." ×1" end
  return #labels>0 and table.concat(labels,"、") or "无"
end

local function update_marks(r,surface)
  local text="虫群突袭 "..r.left.." 秒"
  for i,p in ipairs(r.lock.points) do
    local m=r.marks[i]
    if not m then
      surface=surface or game.surfaces[r.lock.surface]
      local args={surface=surface,target=p,color=red,radius=r.lock.radius,width=5,filled=false}
      m={circle=rendering.draw_circle(args),timer=rendering.draw_text{surface=surface,target=p,
        text=text,color=red,scale=2,alignment="center"}}
      r.marks[i]=m
      game.forces.player.chart(surface,{{p.x-0.1,p.y-0.1},{p.x+0.1,p.y+0.1}})
    end
    if m.timer.valid then m.timer.text=text end
    if not m.tag or not m.tag.valid then
      m.tag=game.forces.player.add_chart_tag(surface,{position=p,text=text,icon={type="item",name="firearm-magazine"}})
    else m.tag.text=text end
  end
end

local function next_round(r,cfg,reason)
  unmark(r)
  r.search,r.lock,r.preview=nil,nil,nil
  -- 事件波与定时波共享出场计数，但不重置原来的定时截止时间。
  if r.regular_due then
    r.left=math.max((cfg.warning or 60)+1,r.regular_due-r.clock)
    r.regular_due=nil
  else
    r.left=cfg.interval or 600
  end
  if reason then game.print("[虫群突袭] 本次取消，"..reason.."。") end
end

local function context(r,m)
  return {market=m,surface=m.surface,number=r.number+1,elapsed=r.clock,
    points=r.search and r.search.points,extra=r.regular_due~=nil}
end

local function preview(r,cfg,m)
  local plan=Rules.preview(Rules.scan(game.forces.player),game.forces.enemy.get_evolution_factor(m.surface),
    r.counters,r.worm~=nil,r.quality_history)
  if cfg.allow_unit then
    local ctx=context(r,m)
    for i=#plan.extra,1,-1 do
      if not cfg.allow_unit(ctx,plan.extra[i].name) then table.remove(plan.extra,i) end
    end
  end
  return plan
end

local function lock(r,cfg,m)
  local plan=preview(r,cfg,m)
  plan.points,plan.radius,plan.surface=r.search.points,r.search.radius,m.surface.name
  Rules.lock(plan,#plan.points)
  if cfg.allow_unit then
    local ctx=context(r,m)
    for _,u in ipairs(plan.units) do
      if not u.special and not cfg.allow_unit(ctx,u.name) then
        u.name="small-biter"
        if not cfg.allow_unit(ctx,u.name) then return next_round(r,cfg,"无允许的替代虫种") end
      end
    end
  end
  r.search,r.lock=nil,plan
  update_marks(r,m.surface)
  local gps={}
  for _,p in ipairs(plan.points) do gps[#gps+1]=Raid.gps(p,plan.surface) end
  game.print(string.format("[虫群突袭] %s第%d波将在%d秒后出现，共%d只，特殊敌人：%s。%s 半径%d格内的玩家建筑将被摧毁！",
    r.regular_due and "额外突袭 " or "",r.number+1,r.left,#plan.units,Raid.special(plan),table.concat(gps," "),plan.radius),{color=red})
end

local function search(r,cfg,m)
  if not m then return next_round(r,cfg,"出生市场不可用") end
  local result=Sites.step(r.search,m)
  if result==true then lock(r,cfg,m)
  elseif result==false then next_round(r,cfg,"没有可用的进攻位置") end
end

local function second(r,cfg)
  local m=target()
  r.clock=r.clock+1
  Combat.update(r,m)
  if r.research_dirty then
    Rules.weights(Rules.scan(game.forces.player),r.quality_history)
    r.research_dirty=nil
  end
  if r.protection>0 then
    r.protection=r.protection-1
    if r.protection>0 then return end
  else
    r.left=r.left-1
  end
  if r.lock then
    if r.left<=0 then
      unmark(r)
      local ok=m and Combat.launch(r,cfg,m,r.lock)
      if ok then next_round(r,cfg) else next_round(r,cfg,"锁定区域无法出虫") end
    else
      update_marks(r,game.surfaces[r.lock.surface])
      if r.left==30 or r.left==10 then game.print("[虫群突袭] 距突袭还有"..r.left.."秒！",{color=red}) end
    end
  elseif r.left<=(cfg.warning or 60) then
    if not m then return next_round(r,cfg,"出生市场不可用") end
    local ctx=context(r,m)
    local action=cfg.before_warning and cfg.before_warning(ctx)
    if action=="skip" then return next_round(r,cfg,"地图跳过本波") end
    if action=="defer" then r.left=r.left+1 return end
    r.search=Sites.start(cfg,ctx)
    search(r,cfg,m)
  elseif m then
    -- 只在能容纳两段完整预警的空档取出一个额外波。排队与选址由地图负责。
    local warning=cfg.warning or 60
    if cfg.take_extra and r.left>2*warning then
      local points=cfg.take_extra(context(r,m))
      if points then
        r.regular_due=r.clock+r.left
        r.left=warning
        r.search=Sites.start(cfg,context(r,m),points)
        return search(r,cfg,m)
      end
    end
    r.preview=preview(r,cfg,m)
  end
end

function Raid.tick()
  local run=storage.run
  if not run or not run.active or storage.reset.state~="idle" then return end
  local cfg=Maps.active().raid
  if not cfg or not cfg.enabled or #game.connected_players==0 then return end
  local r=run.raid
  if not r then
    local interval=cfg.interval or 600
    local first=cfg.first or interval
    local warning=cfg.warning or 60
    assert(warning>=1 and warning<math.min(first,interval),"突袭预警秒数须小于首波和循环间隔")
    assert(not cfg.take_extra or interval>2*warning+1,"额外突袭需要容纳两段预警的定时间隔")
    assert((cfg.radius or 8)>0 and (cfg.points or 1)>=1,"突袭半径和生成点数量必须为正")
    r={clock=0,ticks=0,protection=cfg.protection or 3600,left=first,number=0,
      counters={},units={},marks={},quality_history={},research_dirty=true}
    run.raid=r
  end
  if r.search then search(r,cfg,target()) end
  r.ticks=r.ticks+1
  if r.ticks==60 then
    r.ticks=0
    if r.search then
      -- 寻路繁忙时保留完整预警时长，存活单位照常计时。
      r.clock=r.clock+1
      Combat.update(r,target())
    else second(r,cfg) end
  end
end

return Raid
