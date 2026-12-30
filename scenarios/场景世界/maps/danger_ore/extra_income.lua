-- 危险矿场额外金币：采矿产能每级 +10（上限 +500）；科技 5 倍收入的 1400（框架 700 的 2 倍）上限补足。
local Event = require("utils.event")
local Rules = require("maps.danger_ore.rules")
local Research = require("research_income")

local Economy = {}

local function active_state()
  local run = storage.run
  if not run or not run.active or run.preset_id ~= Rules.ID then
    return nil
  end
  return run.danger_ore
end

local MINING_TECHS = {
  "mining-productivity",
  "mining-productivity-1",
  "mining-productivity-2",
  "mining-productivity-3",
  "mining-productivity-4",
}

local is_mining = {}
for _, name in ipairs(MINING_TECHS) do is_mining[name] = true end
local INFINITE = 4294967295

-- 包含触发式科技和有上限的各级前置。采矿产能自身不能成为解锁条件。
local function remaining(force)
  local count = 0
  for name, tech in pairs(force.technologies) do
    if not is_mining[name] and not tech.researched and tech.enabled
        and not tech.prototype.hidden and tech.prototype.max_level ~= INFINITE then
      count = count + 1
    end
  end
  return count
end

function Economy.sync_mining(state, force)
  local before = state.mining_remaining
  -- 旧局把采矿科技效果清零。只补回一次，不重置其他科技和地图修正。
  if before == nil and force.mining_drill_productivity_bonus == 0 then
    local levels = Economy.mining_levels(force)
    if levels > 0 then force.mining_drill_productivity_bonus = levels * 0.1 end
  end
  local left = remaining(force)
  state.mining_remaining = left
  if left > 0 then
    -- 保持原生按钮可点击，入队时立即撤下采矿产能，保留其他研究及已投入进度。
    local queue, keep = force.research_queue, {}
    for _, tech in ipairs(queue) do
      if not is_mining[tech.name] then keep[#keep+1] = tech end
    end
    if #keep ~= #queue then force.research_queue = keep end
  end
  if before and before > 0 and left == 0 and storage.reset.state == "idle" then
    game.print("[危险矿场] 其他有限科技已全部完成，现在可以研究采矿产能。")
  end
  return left
end

function Economy.mining_levels(force)
  local total = 0
  for _, name in ipairs(MINING_TECHS) do
    local tech = force.technologies[name]
    if tech then
      total = total + math.max(0, tech.level - tech.prototype.level + (tech.researched and 1 or 0))
    end
  end
  return total
end

function Economy.mining_bonus(force)
  return math.min(500, Economy.mining_levels(force) * 10)
end

function Economy.research_bonus_cents(cents)
  local scaled = (tonumber(cents) or 0) * 5 / 100
  return math.max(0, math.min(1400, scaled) - math.min(700, scaled))
end

function Economy.research_bonus(force)
  return Economy.research_bonus_cents(Research.get(force).cents)
end

function Economy.extra_income()
  local force = game.forces.player
  return Economy.mining_bonus(force) + Economy.research_bonus(force)
end

function Economy.extra_detail()
  local force = game.forces.player
  local levels = Economy.mining_levels(force)
  local mining = Economy.mining_bonus(force)
  local research = Economy.research_bonus(force)
  local state = active_state()
  local left = state and state.mining_remaining or 0
  local gate = left > 0 and string.format("（还差 %d 项有限科技）", left) or ""
  return string.format("采矿产能 %d 级%s，+%d 金/分钟（最高 +500）；科技 5 倍上限补足 +%.1f 金/分钟（科技最高 1400）",
    levels, gate, mining, research)
end

local function check_queue(event)
  local tech = event.research
  if not is_mining[tech.name] or tech.force ~= game.forces.player then return end
  local state = active_state()
  if not state or storage.reset.state == "running" then return end
  local left = Economy.sync_mining(state, tech.force)
  if left == 0 or not event.player_index then return end
  local player = game.get_player(event.player_index)
  if not player or (state.mining_notice_tick == game.tick and state.mining_notice_player == player.index) then return end
  state.mining_notice_tick, state.mining_notice_player = game.tick, player.index
  player.print(string.format("[危险矿场] 采矿产能暂未解锁，还差 %d 项有限科技。请先完成其他科技，无限科技和采矿产能 1、2、3 不计入。", left),
    {color={r=1,g=0.75,b=0.25}})
end

local function on_research_changed(event)
  local state = active_state()
  if not state or storage.reset.state == "running" then return end
  local tech = event.research
  if not tech or tech.force ~= game.forces.player then return end
  if tech.prototype.max_level ~= INFINITE or state.mining_remaining == nil then
    Economy.sync_mining(state, tech.force)
  end
  if is_mining[tech.name] and event.name == defines.events.on_research_finished then
    game.print(string.format("[危险矿场] 采矿产能 %d 级，采矿加成 +%.0f%%，额外收益 +%d 金/分钟（最高 +500）。",
      Economy.mining_levels(tech.force), tech.force.mining_drill_productivity_bonus * 100, Economy.mining_bonus(tech.force)))
  end
end

local function on_technology_effects_reset(event)
  local state = active_state()
  if state and storage.reset.state ~= "running" and event.force == game.forces.player then
    Economy.sync_mining(state, event.force)
  end
end

Event.add(defines.events.on_research_queued, check_queue)
Event.add(defines.events.on_research_started, check_queue)
Event.add(defines.events.on_research_finished, on_research_changed)
Event.add(defines.events.on_research_reversed, on_research_changed)
Event.add(defines.events.on_technology_effects_reset, on_technology_effects_reset)

-- 直接替换旧存档内嵌脚本时不一定触发配置变更或玩家加入。
Event.on_nth_tick(1, function()
  local state = active_state()
  if state and state.mining_remaining == nil and storage.reset.state == "idle" then
    Economy.sync_mining(state, game.forces.player)
  end
end)

return Economy
