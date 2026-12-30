-- 隔离测试：100 台建筑机器人共用一处拆除目标，循环标记十代巨石。
local Event = require("utils.event")
local port, old, id, started
local mined, pre, rounds, peak, sum = 0, 0, 0, 0, 0
local last_mined, tank1, tank2
local bots = {}
local function observe(e)
    if e.entity.name ~= "big-rock" then return end
    bots[e.robot.unit_number] = true
    if e.name == defines.events.on_robot_pre_mined then pre=pre+1 else mined=mined+1 last_mined=game.tick end
end
Event.add(defines.events.on_robot_pre_mined, observe)
Event.add(defines.events.on_robot_mined_entity, observe)
-- 引擎一般只分配一台机器人。用真实实体向同一事件入口注入并发回调。
local function stress(p,s,rock)
    local inv = game.create_inventory(1)
    local robots = {}
    for i=1,100 do
        robots[i]=assert(s.create_entity{name="construction-robot",position={11,3},force=p.force})
    end
    for _,name in ipairs{defines.events.on_robot_pre_mined,defines.events.on_robot_mined_entity} do
        for _,bot in ipairs(robots) do
            inv.insert{name="stone",count=20}
            script.get_event_handler(name){name=name,tick=game.tick,entity=rock,robot=bot,buffer=inv}
            if name==defines.events.on_robot_mined_entity then assert(inv.is_empty()) end
            inv.clear()
        end
    end
    assert(table_size(bots)==100 and pre==100 and mined==100)
    assert(s.count_entities_filtered{name="big-rock"}==1 and s.count_entities_filtered{type="item-entity"}==0)
    for _,bot in ipairs(robots) do bot.destroy() end
    inv.destroy()
    bots, pre, mined = {}, 0, 0
    assert(not storage.tokens.maps_expanse_main.robot_until_tick)
    log("[rock] 同一实体同一刻模拟 100 架机器人，销毁前零掉落、无堆叠")
end

local function drive()
    if game.tick < 30 then return end
    local p, s = game.players[1], game.surfaces.nauvis
    local st = storage.tokens.maps_expanse_main
    if not port then
        -- 避开自动拾取半径，避免统计时铀矿已进入玩家背包。
        assert(p.teleport({1.5,13.5},s))
        p.force.technologies["uranium-processing"].researched=true
        tank1=assert(s.create_entity{name="storage-tank",position={7.5,1.5},force=p.force})
        tank2=assert(s.create_entity{name="storage-tank",position={12.5,6.5},force=p.force})
        for _,tank in pairs{tank1,tank2} do tank.insert_fluid{name="sulfuric-acid",amount=22} end
        port = assert(s.create_entity{name="roboport",position={3,10},force=p.force})
        port.energy = 100000000
        assert(port.insert{name="construction-robot",count=100}==100)
        assert(s.create_entity{name="storage-chest",position={7,12},force=p.force})
    end
    port.energy = 100000000
    local n = s.count_entities_filtered{type="construction-robot"}
    peak = math.max(n,peak)
    local rocks = s.find_entities_filtered{name="big-rock",position={11,3},radius=0.1}
    if rounds==10 then
        if not started then
            assert(#rocks==1 and st.robot_until_tick==last_mined+180)
            if game.tick<st.robot_until_tick then
                rocks[1].order_deconstruction(p.force,p)
                assert(not rocks[1].to_be_deconstructed(p.force))
                return
            end
            local hand=0
            for _,item in pairs(s.find_entities_filtered{type="item-entity"}) do
                hand=hand+item.stack.count
                item.destroy()
            end
            assert(hand>=53 and hand<=107)
            log("[rock] 手挖即时补石，冷却期间连续红图均被取消")
            -- 构造同一位置遗留 50 块巨石，实际调度多架机器人拆除。
            started=game.tick
            bots,pre,mined,peak={},0,0,0
            for i=1,49 do
                local duplicate=assert(s.create_entity{name="big-rock",position={11,3}})
                duplicate.order_deconstruction(p.force,p)
            end
            rocks[1].order_deconstruction(p.force,p)
            return
        end
        if game.tick-started>900 then
            local total=0
            for _,item in pairs(s.find_entities_filtered{type="item-entity"}) do total=total+item.stack.count end
            log("[rock] legacy pile: robots="..table_size(bots).." peak="..peak.." pre="..pre.." mined="..mined.." rocks="..#rocks.." ore="..total)
            assert(peak>1 and table_size(bots)>1 and #rocks==1 and total>=53 and total<=107)
            script.finish_test(true)
        end
        return
    end
    assert(#rocks<=1,"巨石堆叠")
    if game.tick < 120 then return end
    if old and not old.valid and #rocks==1 then
        assert(st.rock~=id and st.rock)
        assert(game.tick-last_mined<=1,'机器人重生间隔异常 '..(game.tick-last_mined))
        -- 模拟同一代的延迟重复通知，不得二次结算。
        local ev=defines.events.on_object_destroyed
        for i=1,100 do script.get_event_handler(ev){name=ev,tick=game.tick,registration_number=id} end
        local total, uranium=0,0
        for _,item in pairs(s.find_entities_filtered{type="item-entity"}) do
            if item.stack.name=="uranium-ore" then uranium=uranium+item.stack.count
            else total=total+item.stack.count end
            item.destroy()
        end
        rounds=rounds+1
        log("[rock] round="..rounds.." pre="..pre.." mined="..mined.." ore="..total.." peak="..peak)
        assert(total>=53 and total<=107 and mined==rounds and pre==rounds)
        assert(uranium>=2 and uranium<=3,"铀矿掉落异常 "..uranium)
        assert(tank1.get_fluid_count("sulfuric-acid")+tank2.get_fluid_count("sulfuric-acid")==44-4*rounds)
        sum=sum+total
        old=nil
        if rounds==10 then
            log("[rock] bots="..table_size(bots).." total="..sum.." peak="..peak)
            assert(p.mine_entity(rocks[1],true))
            started=nil
            return
        end
    end
    if not old and rounds>0 and game.tick<last_mined+180 then
        assert(#rocks==1 and st.robot_until_tick==last_mined+180)
        rocks[1].order_deconstruction(p.force,p)
        assert(not rocks[1].to_be_deconstructed(p.force))
        return
    end
    if not old then
        old=assert(rocks[1])
        id=assert(st.rock)
        if rounds==0 then stress(p,s,old) end
        started=game.tick
        for i=1,100 do old.order_deconstruction(p.force,p) end
        assert(old.to_be_deconstructed(p.force))
    end
    assert(game.tick-started<2400,"机器人拆除超时 peak="..peak.." pre="..pre.." mined="..mined)
end
Event.add(defines.events.on_tick,function()
    local ok,err=xpcall(drive,debug.traceback)
    if not ok then log("[rock] 失败 "..err) script.finish_test(false) end
end)
