-- 科技阶段只调节选品。科技准入、星球隔离、定价和品质仍由 market.lua 控制。
local R = {}
local stages = {
    {'logistic-science-pack'}, {'chemical-science-pack'},
    {'production-science-pack','utility-science-pack'}, {'space-science-pack'},
    {'metallurgic-science-pack','electromagnetic-science-pack','agricultural-science-pack'},
    {'cryogenic-science-pack'}, {'promethium-science-pack'}
}
function R.stage(has)
    for i=7,1,-1 do
        for _,tech in ipairs(stages[i]) do if has(tech) then return i end end
    end
    return 0
end

local stop,lower,boost,level,modules={},{},{},{},{}
local function set(t,names,v)
    for n in names:gmatch('%S+') do t[n]=v end
end
set(stop,'stone-furnace burner-mining-drill burner-inserter wooden-chest','logistic-science-pack')
set(stop,'iron-chest','steel-processing')
set(stop,'small-electric-pole','electric-energy-distribution-1')
set(stop,'assembling-machine-1','automation-2')
set(stop,'steel-furnace','advanced-material-processing-2')
set(stop,'boiler steam-engine','nuclear-power')
set(stop,'inserter','bulk-inserter')
set(stop,'light-armor','heavy-armor')
set(stop,'heavy-armor','modular-armor')
set(stop,'modular-armor','power-armor')
set(stop,'power-armor','mech-armor')
set(stop,'shotgun','military-4')
set(stop,'defender-capsule','destroyer')
set(stop,'battery-equipment','battery-mk3-equipment')
set(stop,'energy-shield-equipment','energy-shield-mk2-equipment')
set(stop,'personal-roboport-equipment','personal-roboport-mk2-equipment')

local function reduce(names,gate,weight) set(lower,names,{gate,weight}) end
for _,part in ipairs({'transport-belt','underground-belt','splitter'}) do
    stop[part]='logistics-3'
    stop['fast-'..part]='turbo-transport-belt'
    reduce(part,'logistics-2',0.35)
    reduce('fast-'..part,'logistics-3',0.4)
    reduce('express-'..part,'turbo-transport-belt',0.6)
end
reduce('assembling-machine-2','automation-3',0.25)
reduce('electric-mining-drill','big-mining-drill',0.4)
reduce('electric-furnace','foundry',0.6)
reduce('lab','biolab',0.3)
reduce('chemical-plant','cryogenic-plant',0.7)
reduce('solar-panel','nuclear-power',0.6)
reduce('nuclear-reactor heat-exchanger steam-turbine','fusion-reactor',0.5)
reduce('heat-pipe','fusion-reactor',0.6)
reduce('fast-inserter','bulk-inserter',0.5)
reduce('bulk-inserter','stack-inserter',0.8)
reduce('medium-electric-pole','electric-energy-distribution-2',0.7)
reduce('steel-chest','logistic-system',0.4)
reduce('locomotive cargo-wagon fluid-wagon',6,0.7)
reduce('submachine-gun',4,0.15)
reduce('combat-shotgun',5,0.25)
reduce('flamethrower',5,0.3)
reduce('rocket-launcher','railgun',0.4)
reduce('gun-turret','laser-turret',0.6)
reduce('laser-turret','tesla-weapons',0.7)
reduce('distractor-capsule','destroyer',0.35)
reduce('car','tank',0.25)
reduce('tank','spidertron',0.6)
reduce('land-mine',5,0.4)
reduce('power-armor','power-armor-mk2',0.25)
reduce('power-armor-mk2','mech-armor',0.6)
reduce('solar-panel-equipment','fission-reactor-equipment',0.2)
reduce('fission-reactor-equipment','fusion-reactor-equipment',0.4)
reduce('battery-equipment','battery-mk2-equipment',0.3)
reduce('battery-mk2-equipment','battery-mk3-equipment',0.5)
reduce('night-vision-equipment',5,0.3)
reduce('discharge-defense-equipment',6,0.4)
set(boost,'assembling-machine-3 biochamber personal-roboport-mk2-equipment battery-mk3-equipment',1.3)
set(boost,'big-mining-drill foundry electromagnetic-plant biolab recycler fusion-reactor fusion-generator stack-inserter spidertron mech-armor fusion-reactor-equipment',1.5)
set(boost,'cryogenic-plant',1.6)
set(boost,'railgun railgun-turret tesla-turret',1.4)

-- 未指定代际的常用设施留在通用池。高级池以本星当前能售卖的最高代际为准。
set(level,'wooden-chest iron-chest small-electric-pole steam-engine boiler burner-inserter inserter transport-belt underground-belt splitter assembling-machine-1 light-armor shotgun lab',0)
set(level,'steel-furnace electric-mining-drill fast-transport-belt fast-underground-belt fast-splitter fast-inserter assembling-machine-2 heavy-armor submachine-gun car defender-capsule solar-panel',1)
set(level,'modular-armor solar-panel-equipment battery-equipment personal-roboport-equipment energy-shield-equipment tank bulk-inserter',2)
set(level,'express-transport-belt express-underground-belt express-splitter power-armor power-armor-mk2 assembling-machine-3 electric-furnace nuclear-reactor battery-mk2-equipment fission-reactor-equipment beacon',3)
set(level,'cargo-landing-pad space-platform-foundation thruster crusher cargo-bay asteroid-collector landing-pad-unloading-bay',4)
for _,root in ipairs({'speed-module','quality-module','efficiency-module','productivity-module'}) do
    for i,suffix in ipairs({'','-2','-3'}) do
        modules[root..suffix]={root,i}
        level[root..suffix]=({2,3,5})[i]
    end
end
local module_weights={{1},{0.5,1.3},{0.2,0.6,1.5}}
function R.rule(n,stage,has)
    local gate=stop[n]
    if gate and has(gate) and (stage>=4 or n~='steel-furnace' and n~='steam-engine' and n~='boiler') then return 0 end
    local rule=lower[n]
    if rule then
        local g=rule[1]
        if type(g)=='number' and stage>=g or type(g)=='string' and has(g) then return rule[2] end
    end
    if n=='beacon' then return stage>=5 and 1.8 or stage>=4 and 1.5 or 1.3 end
    local m=modules[n]
    if m then
        local highest=has(m[1]..'-3') and 3 or has(m[1]..'-2') and 2 or 1
        return module_weights[math.max(highest,m[2])][m[2]]
    end
    return boost[n] or 1
end

local quotas={[2]={30,50,20},[3]={35,50,15},[4]={40,45,15},[5]={45,45,10},[6]={50,40,10},[7]={50,45,5}}
local planets={vulcanus=5,fulgora=5,gleba=5,aquilo=6,space=4}
function R.buckets(list,stage)
    local top=-1
    for _,c in ipairs(list) do
        c.tier=level[c.name] or planets[c.entry.planet]
        if c.tier and c.rate>=1 then top=math.max(top,c.tier) end
    end
    local pools={{},{},{},{},{},{}}
    for _,c in ipairs(list) do
        local group=2
        if c.temporary then group=4
        elseif stage>=2 then
            if c.rate<1 then group=3
            elseif c.rate>1 or c.tier==top then group=1
            elseif c.tier and c.tier<top then group=3 end
        end
        c.group=group
        local bucket=pools[c.blocked and (group==4 and 6 or 5) or group]
        bucket[#bucket+1]=c
    end
    return pools
end

-- 逐个普通位按累计配额缺口分配。每满十个普通位最多允许一个回流位。
function R.choose(pools,stage,used,index,old_share)
    local shares=quotas[stage] or {0,100,0}
    if old_share and shares[3]>0 then
        local old=shares[3]*old_share
        shares={shares[1],shares[2]+shares[3]-old,old}
    end
    local allowed=used[4]<math.floor(index/10)
    if allowed and #pools[4]>0 then return pools[4] end
    local best,deficit
    -- 高级或通用缺货时，优先把空位转给另一类。
    local available=#pools[1]>0 or #pools[2]>0
    for i=1,3 do
        local gap=(index-used[4])*shares[i]-used[i]*100
        if #pools[i]>0 and (i~=3 or not available or gap>=50) and (not best or gap>deficit) then best,deficit=i,gap end
    end
    if best then return pools[best] end
    if #pools[5]>0 then return pools[5] end
    if allowed and #pools[6]>0 then return pools[6] end
end
return R
