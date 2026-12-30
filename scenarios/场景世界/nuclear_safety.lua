-- 只限制发射。原子弹仍可研发、生产和运输，退弹时保留品质。
local Safety = {}
local Maps
local inv = defines.inventory
local bomb = "atomic-bomb"
local rocket = "atomic-rocket"
local launchers = {"rocket-turret", "spidertron"}

local function active()
  local run = storage.run
  if not run or not run.active or storage.reset.state == "running" then return end
  local features = Maps.active().features
  if not features or features.nuclear_safety ~= false then return run end
end

-- die() 跳过受伤事件，必须在调用前降温。死亡事件已经太迟。
function Safety.cool(e)
  if e.valid and e.type == "reactor" and e.temperature > 900 and active() then
    e.temperature = 900
  end
end

local function notify(player, state)
  if not player or not player.valid then return end
  local last = state.notices[player.index]
  if last and game.tick - last < 180 then return end
  state.notices[player.index] = game.tick
  player.print("[item=atomic-bomb] 本服务器禁止发射原子弹。已退弹，请检查背包、货舱或地面。")
end

local function unload(e, ammo, dest, state, player)
  if not ammo or ammo.is_empty() then return end
  for i=1,#ammo do
    local stack = ammo[i]
    if stack.valid_for_read and stack.name == bomb then
      if dest then dest.transfer_from_stack(stack) end
      if stack.valid_for_read then
        local drops = e.surface.spill_item_stack{
          position=e.position, stack=stack, allow_belts=false,
          drop_full_stack=true, use_start_position_on_failure=true,
        }
        if #drops > 0 then stack.clear() end
      end
      if player then
        notify(player, state)
      else
        for _,p in pairs(game.connected_players) do
          if p.opened == e or p.vehicle == e then notify(p, state) end
        end
      end
    end
  end
end

local function check_player(p, state)
  local e = p and p.character
  if e and e.valid then
    unload(e, e.get_inventory(inv.character_ammo), e.get_inventory(inv.character_main), state, p)
  end
end

local function check_launcher(e, state, player)
  if e.name == "spidertron" then
    unload(e, e.get_inventory(inv.spider_ammo), e.get_inventory(inv.spider_trunk), state, player)
  elseif e.name == "rocket-turret" then
    local ammo = e.get_inventory(inv.turret_ammo)
    if not ammo or ammo.is_empty() then return end
    local platform = e.surface.platform
    local hub = platform and platform.hub
    local dest = player and player.character and player.character.get_inventory(inv.character_main)
    if not dest and hub and hub.valid then dest = hub.get_inventory(inv.hub_main) end
    unload(e, ammo, dest, state, player)
  end
end

local function track(e, state)
  if not e or not e.valid or (e.name ~= "rocket-turret" and e.name ~= "spidertron") then return end
  local id = e.unit_number
  if state.entities[id] then return end
  state.entities[id] = e
  state.count = state.count + 1
  check_launcher(e, state)
end

local function start(run)
  local state = {entities={}, count=0, notices={}}
  run.nuclear_safety = state
  for _,p in pairs(game.players) do check_player(p, state) end
  return state
end

-- 只读引擎维护的实体计数。仅漏登记（例如旧档）或有核弹在飞时才查表面。
function Safety.tick()
  local run = active()
  if not run then return end
  local state = run.nuclear_safety or start(run)
  local total, flying = 0, 0
  for _,force in pairs(game.forces) do
    total = total + force.get_entity_count("spidertron") + force.get_entity_count("rocket-turret")
    flying = flying + force.get_entity_count(rocket)
  end
  if flying > 0 then
    for _,s in pairs(game.surfaces) do
      for _,projectile in pairs(s.find_entities_filtered{name=rocket}) do
        projectile.destroy()
      end
    end
  end
  -- 脚本写入弹药槽不一定触发玩家装填事件。
  for _,p in pairs(game.connected_players) do check_player(p, state) end
  for id,e in pairs(state.entities) do
    if e.valid then
      check_launcher(e, state)
    else
      state.entities[id] = nil
      state.count = state.count - 1
    end
  end
  if state.count < total then
    for _,s in pairs(game.surfaces) do
      for _,e in pairs(s.find_entities_filtered{name=launchers}) do track(e, state) end
    end
  end
end

function Safety.ammo(event)
  local run = active()
  if not run then return end
  local state = run.nuclear_safety or start(run)
  local player = game.get_player(event.player_index)
  if event.entity and event.entity.valid then
    check_launcher(event.entity, state, player)
  else
    check_player(player, state)
  end
end

local function built(event)
  local run = active()
  if run and run.nuclear_safety then track(event.destination or event.entity, run.nuclear_safety) end
end

function Safety.register(Event, maps)
  Maps = maps
  local events = defines.events
  Event.add(events.on_entity_damaged, function(event) Safety.cool(event.entity) end)
  Event.add(events.on_player_ammo_inventory_changed, Safety.ammo)
  Event.add(events.on_player_joined_game, Safety.ammo)
  Event.add(events.on_player_fast_transferred, Safety.ammo)
  for _,name in ipairs({"on_built_entity","on_robot_built_entity","on_space_platform_built_entity",
                         "on_entity_cloned","script_raised_built","script_raised_revive"}) do
    Event.add(events[name], built)
  end
  Event.add(events.on_tick, Safety.tick)
end

return Safety
