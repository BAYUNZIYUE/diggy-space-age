-- 保留旧矿层估价参数，开地后按地形独立生成资源。
local Public = {}
local Terrain = require 'maps.expanse.terrain'
local noise = require 'utils.math.get_noise'
local natural = {
    ['iron-ore']={6,0.7,1}, ['copper-ore']={6,0.7,0.95}, coal={6,0.7,0.5},
    stone={6,0.4,0.5}, ['uranium-ore']={10,0.7,1}, ['crude-oil']={20,1.5,1.5}
}

-- 同一种子分开生成地形和矿层，水域不裁切矿脉，跨界油井只归中心所在的格。
function Public.configure(terrain, settings)
    local entities = {}
    for name, v in pairs(natural) do
        terrain.autoplace_settings.entity.settings[name] = nil
        settings.autoplace_controls[name] = {frequency=v[1],size=v[2],richness=v[3]}
        entities[name] = {}
    end
    settings.autoplace_settings = {
        tile={treat_missing_as_default=false,settings={['grass-1']={}}},
        entity={treat_missing_as_default=false,settings=entities},
        decorative={treat_missing_as_default=false,settings={}}
    }
    settings.autoplace_controls.water = {frequency=1,size=0,richness=1}
    settings.no_enemies_mode = true
    local layer = game.surfaces.expanse_minerals
    if layer then
        layer.map_gen_settings = settings
    else
        layer = game.create_surface('expanse_minerals',settings)
    end
    game.forces.player.set_surface_hidden(layer,true)
end

function Public.natural_amount(e)
    if e.name=='crude-oil' then return e.amount end
    local p = e.position
    return math.floor(500 + math.sqrt(p.x*p.x + p.y*p.y)*3)
end

-- 原版隐藏矿层仅用于蓝箱估价，不再复制到玩家地表。
function Public.prepare(area)
    local layer = game.surfaces.expanse_minerals
    layer.request_to_generate_chunks(area[1],1)
    layer.force_generate_chunk_requests()
end

local iron,copper,uranium,oil='iron-ore','copper-ore','uranium-ore','crude-oil'
local tungsten,acid='tungsten-ore','sulfuric-acid-geyser'
-- 直径下限、上限、天然倍率、混矿倍率
local solid={
    [iron]={6,12,4,1.5}, [copper]={6,12,4,1.5}, stone={6,12,4,1.5},
    coal={6,10,3.5,1.5}, [uranium]={5,9,2.5,1}, [tungsten]={6,11,2,1.25},
    calcite={4,8,2,1}, scrap={7,13,4,2}
}

function Public.amount(name,x,y,mixed)
    local d=math.sqrt(x*x+y*y)
    if name==oil or name==acid then
        return math.floor(math.min(8000000,1000000+800*d)*(mixed and 0.25 or 2))
    end
    return math.floor((500+(mixed and 3 or 4)*d)*(mixed and 0.5 or 2)*solid[name][mixed and 4 or 3])
end

-- 每万块的天然矿心抽签区间，空档不生成天然矿。
function Public.pick(b,roll,calcite)
    if b==6 then
        if roll<=1196 then return tungsten end
        if roll<=1680 then return calcite and 'calcite' or tungsten end
        if roll>2280 and roll<=3280 then return acid end
    elseif b==7 then
        if roll<=2790 then return 'scrap' end
    elseif b==1 or b==5 then
        if roll<=352 then return iron end
        if roll>500 and roll<=852 then return copper end
        if roll>1000 and roll<=1352 then return 'stone' end
        if roll>1500 and roll<=1770 then return 'coal' end
        if roll>1875 and roll<=2000 then return oil end
        if roll>2125 and roll<=2218 then return uranium end
    end
end

function Public.mixed(b,r,calcite)
    if r>60 then
        if b==7 then return 'scrap' end
        return r>85 and calcite and 'calcite' or tungsten
    end
    if r<=12 then return iron end
    if r<=24 then return copper end
    if r<=36 then return 'stone' end
    if r<=45 then return 'coal' end
    if r<=57 then
        if b==1 then return oil end
        return ({iron,copper,'stone'})[(r-46)%3+1]
    end
    -- 原来铀矿的三份分别给铁、铜、石，其余抽签区间不变。
    if r==58 then return iron end
    if r==59 then return copper end
    return 'stone'
end

local function key(x,y) return x..'_'..y end
local function generator(seed,x,y)
    return game.create_random_generator((seed+x*73856093+y*19349663)%4294967295)
end

function Public.roll(seed,x,y,b,calcite)
    local rng=generator(seed,x,y)
    return Public.pick(b,rng(1,10000),calcite),rng
end

function Public.reset(state)
    state.ore_centers={}
    state.oil_credit=0
    state.ore_guarantees={uranium_left=3,volcanic=0,[tungsten]=36,calcite=18,scrap=36,[acid]=2}
end

-- 仅在解锁后的首次检查和实际补矿前查询当前游戏地表，不检查隐藏估价矿层。
local function has_uranium(s)
    for _,ore in pairs(s.find_entities_filtered{name=uranium}) do
        local p=ore.position
        if not s.get_tile(p).collides_with('water_tile') then
            for dx=-2,2 do
                for dy=-2,2 do
                    local center={p.x+dx,p.y+dy}
                    if s.can_place_entity{name='electric-mining-drill',position=center,force='player'} then
                        return true
                    end
                end
            end
        end
    end
    return false
end

local function uranium_site(s,x,y)
    for i=x+2,x+12 do
        for j=y+2,y+12 do
            if s.can_place_entity{name='electric-mining-drill',position={i+0.5,j+0.5},force='player'}
                and s.count_entities_filtered{area={{i-1,j-1},{i+2,j+2}},type='resource',limit=1}==0 then
                local sites={}
                for a=i-1,i+1 do
                    for b=j-1,j+1 do
                        local spec={name=uranium,position={a+0.5,b+0.5},amount=2500}
                        if s.can_place_entity(spec) then sites[#sites+1]=spec end
                    end
                end
                if #sites==9 then return sites end
            end
        end
    end
end

local function ensure_uranium(need,s,x,y)
    if need.uranium_left==0 then return end
    local tech=game.forces.player.technologies
    if not tech['uranium-mining'].researched then return end
    if tech['uranium-processing'].researched then need.uranium_left=0; return end
    local sites=uranium_site(s,x,y)
    if not sites then return end
    if (need.uranium_left==3 or need.uranium_left==1) and has_uranium(s) then
        need.uranium_left=0
        return
    end
    if need.uranium_left>1 then
        need.uranium_left=need.uranium_left-1
        return
    end
    local created={}
    for _,spec in ipairs(sites) do
        local ore=s.create_entity(spec)
        if not ore then
            for _,e in ipairs(created) do e.destroy() end
            return
        end
        created[#created+1]=ore
    end
    need.uranium_left=0
    local p=sites[5].position
    game.print('[以物换地] 发现一处铀矿，可接入硫酸开采。[gps='..p[1]..','..p[2]..','..s.name..']')
end

local simplex = require('utils.math.simplex_noise').d2

-- 按原始小矿区的实际格数定预算，消除小矿取整和不规则边缘带来的面积偏差。
local function area_budget(a,h,d)
    local r=d*0.6
    local cells=0
    for i=math.ceil(a-r),math.floor(a+r) do
        for j=math.ceil(h-r),math.floor(h+r) do
            local edge=0.78+0.22*((i*73+j*47+i*j)%101)/100
            if ((i-a)^2+(j-h)^2)/(r*r)<=edge then cells=cells+1 end
        end
    end
    return cells*2
end

-- 从矿心沿四邻格生长。长轴方向和两层噪声只影响轮廓，不改变总格数。
-- 先生成完整轮廓再裁到当前地块，避免开地顺序改变跨界部分。
local function grow_patch(a,h,d,seed,visit)
    local ax,ay=math.floor(a),math.floor(h)
    local rng=generator(seed,ax,ay)
    local angle=rng()*math.pi
    local c,s=math.cos(angle),math.sin(angle)
    local stretch=1.2+0.65*rng()
    local phase=rng(1,65535)
    local frontier,seen={},{}
    local function add(i,j)
        local dx,dy=i-ax,j-ay
        -- 矿心距地块边界至少 4 格，跨度限制在九宫格内。
        if math.abs(dx)>18 or math.abs(dy)>18 then return end
        local key=dx*37+dy
        if seen[key] then return end
        seen[key]=true
        local u,v=(i-a)/d,(j-h)/d
        local along,across=u*c+v*s,v*c-u*s
        local rough=0.42*simplex(u*1.3,v*1.3,phase)+0.14*simplex(i*0.31,j*0.31,phase+71)
        local cost=(along*along/stretch+across*across*stretch)*(1+rough)
        -- 降序插入，末项是下一格，相同分数按固定入队顺序处理。
        local lo,hi=1,#frontier+1
        while lo<hi do
            local mid=math.floor((lo+hi)/2)
            if frontier[mid].cost>cost then lo=mid+1 else hi=mid end
        end
        table.insert(frontier,lo,{i=i,j=j,cost=cost})
    end
    add(ax,ay)
    for _=1,area_budget(a,h,d) do
        local p=table.remove(frontier)
        local i,j=p.i,p.j
        visit(i,j)
        add(i-1,j)
        add(i+1,j)
        add(i,j-1)
        add(i,j+1)
    end
end

-- 只推算九宫格，不生成相邻区块。矿心使用独立的坐标随机流，不受混矿和油井消耗影响。
function Public.solid_patch(state,x,y,b,seed,calcite)
    local patch,score={},{}
    local size=state.square_size or 16
    if b==8 then return patch end
    local function project(cx,cy)
        if cx==0 and cy==0 then return end
        if state.region_axis then
            local region=Terrain.region(state,{x=cx,y=cy})
            if (region==5 and 1 or region)~=b then return end
        end
        local n,rng=Public.roll(seed,cx,cy,b,true)
        if not solid[n] then return end
        -- 只记录实际跨界的方解石候选，首次露出后沿用当时矿种。
        local id
        if n=='calcite' then
            id=key(cx,cy)
            n=state.ore_centers[id] or (calcite and 'calcite' or tungsten)
        end
        local d=rng(solid[n][1],solid[n][2])
        local offset=d%2==0 and 0.5 or 0
        local a,h=cx+rng(4,10)+offset,cy+rng(4,10)+offset
        local hits,crosses=false,false
        grow_patch(a,h,d,seed,function(i,j)
            if i<cx or i>=cx+size or j<cy or j>=cy+size then crosses=true end
            if i<x or i>=x+size or j<y or j>=y+size then return end
            hits=true
            local k=i-x+size*(j-y)
            -- 异矿重叠时按相对距离判归属，平局沿用矿心坐标顺序。
            local dist=((i-a)^2+(j-h)^2)/(d*d)
            if not score[k] or dist<score[k] then
                patch[k],score[k]=n,dist
            end
        end)
        if hits and id and crosses then state.ore_centers[id]=n end
    end
    for cx=x-size,x+size,size do
        for cy=y-size,y+size,size do project(cx,cy) end
    end
    return patch
end

-- 只落矿到正在开启的地块，旧地的矿和建筑保持原状。
function Public.generate(state,s,pos,b,seed)
    local x,y=pos.x,pos.y
    local size=state.square_size or 16
    if x==0 and y==0 then return end
    if b~=6 and b~=7 and b~=8 then b=1 end
    local calcite=game.forces.player.technologies['calcite-processing'].researched
    local name,rng=Public.roll(seed,x,y,b,calcite)
    local placed={}
    local function put(n,i,j,mixed,min)
        local p={i+0.5,j+0.5}
        if s.count_entities_filtered{position=p,type='resource',limit=1}>0 then return false end
        if not s.get_tile(i,j).collides_with('water_tile') and not s.can_place_entity{name=n,position=p} then return false end
        local amount=math.max(min or 0,Public.amount(n,i,j,mixed))
        if not s.create_entity{name=n,position=p,amount=amount} then return false end
        placed[n]=(placed[n] or 0)+1
        return true
    end
    local function wells(n,count,mixed)
        local start=rng(0,120)
        for a=0,120 do
            local k=(start+a*37)%121
            local i,j=x+2+k%11,y+2+math.floor(k/11)
            local area={{i-2,j-2},{i+3,j+3}}
            if s.count_entities_filtered{area=area,type='resource',limit=1}==0
                and s.count_entities_filtered{area={{i-1,j-1},{i+2,j+2}},type={'container','logistic-container','rocket-silo'},limit=1}==0
                and put(n,i,j,mixed) then
                count=count-1
                if count==0 then break end
            end
        end
        return count
    end

    -- 混矿按噪声选位，油井累计一百份再放置，放不下则顺延。
    local candidates={}
    for i=x,x+size-1 do
        for j=y,y+size-1 do
            local v=math.abs(noise('smol_areas',{x=i,y=j},seed))
            candidates[#candidates+1]={i,j,math.min(v,math.abs(1-v))}
        end
    end
    table.sort(candidates,function(a,c)
        if a[3]~=c[3] then return a[3]<c[3] end
        if a[1]~=c[1] then return a[1]<c[1] end
        return a[2]<c[2]
    end)
    local mix={}
    local budget=rng(15,30)
    for _=1,budget do
        local n=Public.mixed(b,rng(1,(b==6 or b==7) and 90 or 60),calcite)
        if n==oil then state.oil_credit=state.oil_credit+1 else mix[#mix+1]=n end
    end

    local need=state.ore_guarantees
    if b==6 then
        need.volcanic=need.volcanic+1
        if name==acid or (need.volcanic>=3 and need[acid]>0) then
            local count=math.max(need[acid],name==acid and rng(1,3) or 0)
            need[acid]=math.max(0,need[acid]-count+wells(acid,count,false))
        end
    elseif name==oil then
        wells(oil,rng(2,4),false)
    end
    if b==1 and state.oil_credit>=100 and wells(oil,1,true)==0 then state.oil_credit=state.oil_credit-100 end

    local patch=Public.solid_patch(state,x,y,b,seed,calcite)
    for k=0,size*size-1 do
        local n=patch[k]
        if n then
            local i,j=x+k%size,y+math.floor(k/size)
            -- 原生资源层允许与建筑重叠，额外避开玩家设施和中立蓝箱。
            local p={i+0.5,j+0.5}
            if s.count_entities_filtered{position=p,force='player',limit=1}==0
                and s.count_entities_filtered{position=p,type={'container','logistic-container','rocket-silo'},limit=1}==0 then
                put(n,i,j,false,need[n] and need[n]>0 and 5000 or 0)
            end
        end
    end
    local function guarantee(n)
        local left=need[n]-(placed[n] or 0)
        for k=1,size*size do
            if left<=0 then break end
            local p=candidates[k]
            if put(n,p[1],p[2],false,5000) then left=left-1 end
        end
        need[n]=math.max(0,left)
    end
    if b==6 then
        guarantee(tungsten)
        if calcite then guarantee('calcite') end
    elseif b==7 then guarantee('scrap') end
    local a=1
    for _,p in ipairs(candidates) do
        if not mix[a] then break end
        if put(mix[a],p[1],p[2],true) then a=a+1 end
    end
    if b==1 then ensure_uranium(need,s,x,y) end
end

return Public
