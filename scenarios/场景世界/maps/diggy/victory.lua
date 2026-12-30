-- Diggy：§2.10 七类科技包真实消耗统计与自动记榜。
local Event = require("utils.event")
local Rules = require("maps.diggy.rules")
local State = require("maps.diggy.state")

local Victory = {}
local V = Rules.VICTORY

local function loaded_module(name)
  return package.loaded[name] or package.loaded["__level__/" .. name .. ".lua"]
end

local function targets()
  local list = {}
  for _, entry in ipairs(V.ITEMS) do
    list[#list + 1] = {
      pack = entry.pack, label = entry.label, target = V.TARGET,
      icon = "item/" .. entry.pack,
    }
  end
  return list
end
Victory.targets = targets

--- 纯函数：构造快照评估七项是否全部达标；total 为各项封顶后的总进度。
function Victory.evaluate(values)
  values = values or {}
  local rows, total, total_target, ready = {}, 0, 0, true
  local missing = {}
  for _, entry in ipairs(targets()) do
    local current = math.max(0, math.floor((values[entry.pack] or 0) + 0.5))
    local met = current >= entry.target
    total_target = total_target + entry.target
    total = total + math.min(current, entry.target)
    if not met then
      ready = false
      missing[#missing + 1] = entry.pack
    end
    rows[#rows + 1] = {
      pack = entry.pack, label = entry.label, current = current,
      target = entry.target, met = met, icon = entry.icon,
    }
  end
  return { rows = rows, total = total, total_target = total_target, ready = ready, missing = missing }
end

--- §6.2 Lean 对齐用纯函数：一次通关门控检查（七项达标且未静音且未完成才使 achieveCount+1）。
function Victory.simulate_check(values, muted, completed, achieve_count)
  local eval = Victory.evaluate(values)
  local ready = eval.ready and not muted
  completed = completed == true
  achieve_count = achieve_count or 0
  if ready and not completed then
    return { ready = ready, completed = true, achieve_count = achieve_count + 1 }
  end
  return { ready = ready, completed = completed, achieve_count = achieve_count }
end

--- 从所有有效表面（含太空平台表面）读取 output_count；阶段 A 已验证 output=经济流出(消耗)。
--- 已知边界（M8 实测）：真实回收机启用隐藏 recycling 配方后消耗科技包也会计入
--- output_count（automation-science-pack 回收时约每次消耗 +1，回收返还计入 input_count）；
--- 当前接受引擎“任意机器消耗”口径，无法从聚合统计区分实验室与回收机。
function Victory.collect_values()
  local values = {}
  for _, entry in ipairs(V.ITEMS) do
    local sum = 0
    for _, surface in pairs(game.surfaces) do
      if surface and surface.valid then
        local ok, stats = pcall(function()
          return game.forces.player.get_item_production_statistics(surface)
        end)
        if ok and stats then
          local ok_count, count = pcall(function() return stats.get_output_count(entry.pack) end)
          if ok_count and type(count) == "number" and count > 0 then sum = sum + count end
        end
      end
    end
    values[entry.pack] = sum
  end
  return values
end

--- 将一份统计快照写入本局状态，保留最近快照，异常只记数不累加。
function Victory.apply_snapshot(state, values, tick)
  if not state or not state.victory then return nil end
  values = values or {}
  tick = tick or game.tick
  local v = state.victory
  v.last = v.last or {}
  local eval = Victory.evaluate(values)
  for _, row in ipairs(eval.rows) do
    local current = row.current
    local previous = v.last[row.pack] or 0
    if current < previous then
      v.anomalies = (v.anomalies or 0) + 1
      v.last_anomaly = {
        pack = row.pack, previous = previous, current = current, tick = tick,
      }
    end
    v.last[row.pack] = current
  end
  v.last_tick = tick
  v.ready = eval.ready

  if eval.ready and not v.achieved then
    local Stats = loaded_module("stats")
    local Milestones = loaded_module("milestones")
    if Stats and Milestones and not Stats.is_muted() then
      local achieved = Milestones.achieve("victory", tick)
      if achieved or (storage.milestones and storage.milestones.victory) then
        v.achieved = true
      end
    end
  end
  return eval
end

function Victory.sample(state)
  state = state or State.active(false)
  if not state then return nil end
  return Victory.apply_snapshot(state, Victory.collect_values(), game.tick)
end

--- 只读面板/顶栏数据，不采样、不结算。
function Victory.get_info(state)
  state = state or State.current()
  local values = state and state.victory and state.victory.last or {}
  return {
    evaluation = Victory.evaluate(values),
    achieved = state and state.victory and state.victory.achieved == true or false,
    anomalies = state and state.victory and state.victory.anomalies or 0,
    last_tick = state and state.victory and state.victory.last_tick or -1,
    last_anomaly = state and state.victory and state.victory.last_anomaly or nil,
    sampled = state and state.victory and (state.victory.last_tick or -1) >= 0 or false,
  }
end

function Victory.leave(state)
  -- 本局快照与任务随 storage.run 重建；这里无需处理渲染或闭包。
end

Event.on_nth_tick(V.SAMPLE_INTERVAL, function()
  local state = State.active(false)
  if state then Victory.sample(state) end
end)

return Victory
