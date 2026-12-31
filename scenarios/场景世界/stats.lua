--[[
在线统计：建造 / 挖掘 / 行走 / 击杀 / 时长 / 分数。

数据每场归零，地图重置后重新统计。
按本局全体玩家的五项贡献占比计分，活跃时长另作榜单候选门槛。
]]--

local Config = require("config")
local Contribution = require("contribution")

local Economy = require("economy")
local Stats = {}

local function get_player(name)
  return game.get_player(name)
end

function Stats.ensure()
  storage.stats = storage.stats or { by_name = {} }
  storage.stats.by_name = storage.stats.by_name or {}
end

function Stats.is_muted()
  local reset = storage.reset
  if reset and reset.state and reset.state ~= "idle" then
    return true
  end
  local run = storage.run
  if not run or not run.active then
    return true
  end
  return false
end

function Stats.ensure_player(name)
  Stats.ensure()
  local entry = storage.stats.by_name[name]
  if not entry then
    entry = {
      name = name,
      built = 0,
      mined = 0,
      walk_m = 0,
      kills = 0,
      deaths = 0,
      kill_score = 0,
      online_ticks = 0,
      active_ticks = 0,
      afk_ticks = 0,
      online_baseline = nil,
      last_pos = nil,
      last_surface_index = nil,
    }
    storage.stats.by_name[name] = entry
  end

  if entry.online_baseline == nil then
    local player = get_player(name)
    entry.online_baseline = player and player.online_time or 0
  end

  return entry
end

function Stats.reset(run_start_tick)
  storage.stats = { by_name = {}, run_id = storage.run and storage.run.id or 0 }
  for _, player in pairs(game.connected_players) do
    local entry = Stats.ensure_player(player.name)
    entry.online_baseline = player.online_time
    entry.online_ticks = 0
    entry.last_pos = nil
    entry.last_surface_index = nil
  end
end

function Stats.on_player_joined(name)
  local entry = Stats.ensure_player(name)
  entry.last_afk = nil
  entry.last_pos = nil
  entry.last_surface_index = nil
end

local function credit_built(player)
  if not player or not player.valid then
    return
  end
  local entry = Stats.ensure_player(player.name)
  entry.built = entry.built + 1
end

function Stats.on_built(event)
  if Stats.is_muted() then
    return
  end
  local player = game.get_player(event.player_index)
  local entity = event.entity
  if not player or not entity or not entity.valid then
    return
  end
  if entity.type == "entity-ghost" or entity.type == "tile-ghost" or entity.type == "item-entity" then
    return
  end
  credit_built(player)
end

function Stats.on_robot_built(event)
  if Stats.is_muted() then
    return
  end
  local robot = event.robot
  if not robot or not robot.valid then
    return
  end
  credit_built(robot.last_user)
end

--- 只统计玩家手动挖掉的实体；矿物、树木、岩石等都会计入。
function Stats.on_mined(event)
  if Stats.is_muted() then
    return
  end
  local player = game.get_player(event.player_index)
  local entity = event.entity
  if not player or not entity or not entity.valid then
    return
  end
  if entity.type == "entity-ghost" or entity.type == "tile-ghost" or entity.type == "item-entity" then
    return
  end
  local entry = Stats.ensure_player(player.name)
  entry.mined = (entry.mined or 0) + 1
end

function Stats.on_platform_built(event)
  if Stats.is_muted() then
    return
  end
  local platform = event.platform
  if not platform or not platform.valid then
    return
  end
  local surface = platform.surface
  if not surface or not surface.valid then
    return
  end
  local chosen = nil
  for _, player in pairs(game.connected_players) do
    local character = player.character
    if character and character.valid and character.surface == surface then
      if not chosen or player.index < chosen.index then
        chosen = player
      end
    end
  end
  if chosen then
    credit_built(chosen)
  end
end

local function get_player_from_cause(cause)
  if not cause or not cause.valid then
    return nil
  end
  local t = cause.type
  if t == "character" then
    return cause.player
  end
  if t == "combat-robot" then
    return cause.last_user
  end
  if t == "car" or t == "spider-vehicle" then
    local driver = cause.get_driver()
    if driver and driver.player then
      return driver.player
    end
    local passenger = cause.get_passenger()
    if passenger and passenger.player then
      return passenger.player
    end
    return nil
  end
  if t == "locomotive" or t == "cargo-wagon" or t == "artillery-wagon" or t == "fluid-wagon" then
    local train = cause.train
    if train and train.passengers then
      local chosen = nil
      for _, passenger in pairs(train.passengers) do
        if passenger.valid and (not chosen or passenger.index < chosen.index) then
          chosen = passenger
        end
      end
      return chosen
    end
    return nil
  end
  if cause.last_user then
    return cause.last_user
  end
  return nil
end

function Stats.on_player_died(event)
  if Stats.is_muted() then
    return
  end
  local player = game.get_player(event.player_index)
  if not player or not player.valid then
    return
  end
  local entry = Stats.ensure_player(player.name)
  entry.deaths = (entry.deaths or 0) + 1
end

function Stats.on_entity_died(event)
  if Stats.is_muted() then
    return
  end
  local entity = event.entity
  local cause = event.cause
  if not entity or not entity.valid or not cause or not cause.valid then
    return
  end
  if entity.force and cause.force and entity.force.index == cause.force.index then
    return
  end

  local value = Config.kill_values[entity.name]
  if not value then
    return
  end

  local player = get_player_from_cause(cause)
  if not player or not player.valid then
    return
  end

  local entry = Stats.ensure_player(player.name)
  entry.kills = entry.kills + 1
  entry.kill_score = entry.kill_score + value
end

function Stats.sample_walk()
  if Stats.is_muted() then
    return
  end
  for _, player in pairs(game.connected_players) do
    local character = player.character
    if character and character.valid then
      local entry = Stats.ensure_player(player.name)
      local position = character.position
      local surface_index = character.surface_index

      if entry.last_pos and entry.last_surface_index == surface_index then
        local dx = position.x - entry.last_pos.x
        local dy = position.y - entry.last_pos.y
        local distance = math.sqrt(dx * dx + dy * dy)
        if distance <= Config.walk.teleport_threshold then
          entry.walk_m = entry.walk_m + distance
        end
      end

      entry.last_pos = { x = position.x, y = position.y }
      entry.last_surface_index = surface_index
    end
  end
end

function Stats.tick(force_score)
  if Stats.is_muted() then
    return
  end
  for _, player in pairs(game.connected_players) do
    local entry = Stats.ensure_player(player.name)
    Contribution.sample(entry, player, Config.ui.score_refresh_ticks)
  end
  local stats = storage.stats
  if force_score or not stats.next_score_tick or game.tick >= stats.next_score_tick then
    Contribution.calculate(stats.by_name)
    if not stats.next_score_tick or game.tick >= stats.next_score_tick then
      stats.next_score_tick = game.tick + Config.score.interval
    end
  end
end

function Stats.snapshot(name)
  local entry = Stats.ensure_player(name)
  local player = get_player(name)
  local online_total = entry.online_ticks or 0
  if player and player.valid then
    online_total = player.online_time or online_total
  end
  return {
    name = name,
    built = entry.built or 0,
    mined = entry.mined or 0,
    walk_m = math.floor(entry.walk_m or 0),
    kills = entry.kills or 0,
    deaths = entry.deaths or 0,
    kill_score = entry.kill_score or 0,
    online_ticks = entry.online_ticks or 0,
    online_total = online_total,
    active_ticks = entry.active_ticks or 0,
    afk_ticks = entry.afk_ticks or 0,
    coins = Economy.received(player),
    score = entry.score or 0,
    -- 每次计分都会新建 shares，已入榜的快照不会跟着下一分钟的排名变化。
    shares = entry.shares,
  }
end

-- 在线面板传 true；里程碑传 false，保留达成前已经离线的玩家。
function Stats.all_snapshots(online_only)
  Stats.ensure()
  local list = {}
  for name in pairs(storage.stats.by_name) do
    local player = online_only and get_player(name)
    if not online_only or (player and player.connected) then
      list[#list + 1] = Stats.snapshot(name)
    end
  end
  table.sort(list, function(a, b)
    if a.score ~= b.score then
      return a.score > b.score
    end
    return a.name < b.name
  end)
  return list
end

function Stats.top_players(count)
  Stats.tick(true)
  local threshold = Config.score.active_threshold_ticks
  -- 用本局全员统计。连接状态只供查看达成时的明细，不参与资格判断。
  local snapshots = Stats.all_snapshots(false)
  local result = {}
  for _, snapshot in ipairs(snapshots) do
    if snapshot.active_ticks >= threshold then
      local player = get_player(snapshot.name)
      snapshot.offline = not (player and player.connected)
      result[#result + 1] = snapshot
      if #result == (count or Config.leaderboard.top_players) then break end
    end
  end
  return result
end

return Stats
