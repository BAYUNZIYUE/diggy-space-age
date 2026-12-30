-- 仅在隔离场景 --test-arg cleanup_check 中运行。
local Event = require("utils.event")
local Reset = require("reset")
local blueprint, drop, bug, outside, body

local function test()
  local p = game.players[1]
  local s = game.surfaces.nauvis
  if game.tick == 30 then
    local status=p.gui.top.sf_hud.sf_top_bar.sf_top_status
    assert(not p.gui.screen.sf_cleanup_dock and not status.ignored_by_interaction)
    local frame=assert(status.sf_cleanup_frame, "缺少清理按钮外框")
    local middle=assert(frame.sf_cleanup_middle, "缺少清理按钮中行")
    local button=assert(middle.sf_top_cleanup, "缺少清理按钮")
    assert(status.sf_status_labels.sf_top_playtime and status.children[2]==frame)
    assert(button.style.maximal_width==30 and button.style.maximal_height==30)
    assert(status.style.right_padding==0, "状态栏右侧留白过大")
    assert(status.sf_status_labels.style.maximal_height==32 and status.sf_status_labels.style.vertical_align=="center",
      "进化因子/游戏时间文字未占满顶栏高度并垂直居中")
    local style = button.style
    assert(style.left_padding==0 and style.right_padding==0 and style.top_padding==0 and style.bottom_padding==0,
      "清理按钮内边距未清零")
    -- 32×32 外框由 1px 纯白像素条围成：上下 32×1，左右 1×30。
    for _, name in ipairs({"sf_cleanup_border_top", "sf_cleanup_border_bottom", "sf_cleanup_border_left", "sf_cleanup_border_right"}) do
      local border=frame[name] or middle[name]
      assert(border and border.sprite=="utility/white_square", "清理按钮缺少白色描边："..name)
      assert(border.style.stretch_image_to_widget_size==true, "白色描边未拉伸："..name)
      if name:find("top",1,true) or name:find("bottom",1,true) then
        assert(border.style.maximal_width==32 and border.style.maximal_height==1, "上下白边尺寸错误")
      else
        assert(border.style.maximal_width==1 and border.style.maximal_height==30, "左右白边尺寸错误")
      end
    end
    p.force.technologies["construction-robotics"].researched=true
    local chest=assert(s.create_entity{name="iron-chest",position={5.5,6.5},force=p.force})
    assert(chest.die(game.forces.enemy))
    for _,spec in ipairs{{"assembling-machine-3",{11.5,7.5}},{"transport-belt",{6.5,9.5}}} do
      local e=assert(s.create_entity{name=spec[1],position=spec[2],force=p.force})
      assert(e.die(game.forces.enemy))
    end
    body=assert(s.create_entity{name="character-corpse",position={7,2},player_index=p.index})
    blueprint=assert(s.create_entity{name="entity-ghost",inner_name="iron-chest",position={4.5,6.5},force=p.force})
    drop=assert(s.create_entity{name="item-on-ground",position={5,4},stack={name="iron-ore",count=5}})
    bug=assert(s.create_entity{name="small-biter",position={6,3},force="enemy"})
    assert(s.create_entity{name="small-biter-corpse",position={7,3}})
    s.request_to_generate_chunks({180,0},0)
    s.force_generate_chunk_requests()
    outside=assert(s.create_entity{name="small-biter-corpse",position={180,0}})
  elseif game.tick == 31 then
    local button=p.gui.top.sf_hud.sf_top_bar.sf_top_status.sf_cleanup_frame.sf_cleanup_middle.sf_top_cleanup
    local ghost=assert(s.find_entity("entity-ghost",{5.5,6.5}),"未生成重建残影")
    local assembler=assert(s.find_entity("assembling-machine-3-remnants",{11.5,7.5}),"缺少组装机残骸")
    local belt=assert(s.find_entity("transport-belt-remnants",{6.5,9.5}),"缺少传送带残骸")
    local ev=defines.events.on_gui_click
    script.get_event_handler(ev){name=ev,tick=game.tick,element=button,player_index=p.index,button=defines.mouse_button_type.left}
    assert(ghost.valid and body.valid and not assembler.valid and not belt.valid and not s.find_entity("small-biter-corpse",{7,3}))
    assert(blueprint.valid and drop.valid and bug.valid and outside.valid)
    log("[cleanup] 虫尸及组装机、传送带残骸清除；重建幽灵、玩家遗体、手放幽灵、活虫、掉落物、远处尸骸验证通过")
  elseif game.tick==34 then
    assert(Reset.begin("expanse"))
  elseif game.tick==90 then
    local status=p.gui.top.sf_hud.sf_top_bar.sf_top_status
    assert(Reset.get_state()=="idle" and status.children[2]==status.sf_cleanup_frame and not p.gui.screen.sf_cleanup_dock)
    log("[cleanup] 重置后清理图标仍在游戏时间右侧")
    script.finish_test(true)
  end
end
Event.add(defines.events.on_tick,function()
  local ok,err=xpcall(test,debug.traceback)
  if not ok then log("[cleanup] 失败 "..err) script.finish_test(false) end
end)
