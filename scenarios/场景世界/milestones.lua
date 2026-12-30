--[[
里程碑检测：
- 抵达外星：玩家首次落到非 nauvis 的行星表面（不含太空平台表面）
- 抵达边缘：平台 last_visited_space_location == "solar-system-edge"（官方胜利条件）
- 通关达成：按当前地图的 victory.conditions 检查已研发等级，满足任意一项即达成

通关条件放在 maps/<地图>.lua：
  victory = {
    conditions = {
      { technologies = { "mining-productivity-3", ... }, name = "采矿产能", level = 222 },
      { technology = "research-productivity", name = "科研产能", level = 44 },
    },
  }
]]--

local Config = require("config")
local Maps = require("maps.init")
local Stats = require("stats")
local LB = require("leaderboard")
local Util = require("ui.util")

local Milestones = {}

local function empty_milestones()
  return {
    first_outer_planet = false,
    reach_edge = false,
    victory = false,
  }
end

function Milestones.ensure()
  storage.milestones = storage.milestones or empty_milestones()
  storage.milestones.first_outer_planet = storage.milestones.first_outer_planet == true
  storage.milestones.reach_edge = storage.milestones.reach_edge == true
  storage.milestones.victory = storage.milestones.victory == true
end

function Milestones.reset()
  storage.milestones = empty_milestones()
end

local function completed_count()
  local completed = 0
  for _, category in ipairs(Config.categories) do
    if storage.milestones[category.id] then
      completed = completed + 1
    end
  end
  return completed
end

--- 0 个完成 → 第一阶段；1 个 → 第二阶段；2 个及以上 → 第三阶段。
function Milestones.get_stage()
  Milestones.ensure()
  local completed = completed_count()
  return math.min(3, completed + 1), completed
end

--- 返回三项里程碑的完成状态。
function Milestones.get_category_status()
  Milestones.ensure()
  local list = {}
  for _, category in ipairs(Config.categories) do
    list[#list + 1] = {
      id = category.id,
      name = category.name,
      completed = storage.milestones[category.id] == true,
    }
  end
  return list
end

-- 无限科技的 level 指向下一档。前置独立科技也算在总等级中。
local function researched_level(technology)
  local level = technology.level
  if technology.researched then return level end
  if level > technology.prototype.level then return level - 1 end
  local stem = technology.name:match("^(.-)%-%d+$")
  if stem then
    for i = level - 1, 1, -1 do
      local previous = game.forces.player.technologies[stem .. "-" .. i]
      if previous and previous.researched then return i end
    end
  end
  return 0
end

--- 通关条件里的科技名支持单值或多版本候选。
local function technology_level(condition)
  local names = condition.technologies or { condition.technology }
  for _, name in ipairs(names) do
    if name then
      local technology = game.forces.player.technologies[name]
      if technology then
        return researched_level(technology), name
      end
    end
  end
  return 0, names[1]
end

function Milestones.condition_status(condition)
  local current, technology = technology_level(condition)
  local required = condition.level or 1
  return {
    name = condition.name or technology or "—",
    technology = technology,
    current = current,
    level = required,
    met = current >= required,
  }
end

function Milestones.get_victory_info()
  Milestones.ensure()
  local map = Maps.active()
  local configured = map and map.victory and map.victory.conditions
  if not configured or #configured == 0 then
    configured = Config.victory_defaults.conditions
  end
  local conditions = {}
  local ready = false
  for _, condition in ipairs(configured or {}) do
    local status = Milestones.condition_status(condition)
    conditions[#conditions + 1] = status
    if status.met then
      ready = true
    end
  end
  return {
    completed = storage.milestones.victory == true,
    ready = ready,
    conditions = conditions,
  }
end

function Milestones.achieve(category_id, achieved_tick)
  Milestones.ensure()
  if Stats.is_muted() then
    return false
  end
  if storage.milestones[category_id] then
    return false
  end
  local completed_before = completed_count()
  storage.milestones[category_id] = true

  local run = storage.run
  if not run then
    return false
  end

  local ticks = math.max(0, achieved_tick - run.start_tick)
  local min_ticks = Config.leaderboard.min_ticks[category_id] or 0
  local min_label = Config.leaderboard.min_labels[category_id] or Util.format_ticks(min_ticks)
  local eligible = ticks >= min_ticks

  if eligible then
    local players = Stats.top_players(Config.leaderboard.top_players)
    LB.record(category_id, achieved_tick, run, players)
  end

  local category = Config.category_by_id[category_id]
  local name = category and category.name or category_id
  local message = "[里程碑] " .. name .. " 达成！用时 " .. Util.format_ticks(ticks)
  if not eligible then
    message = message .. "，未达到入榜门槛 ≥" .. min_label .. "，本局不进入排行榜。"
  end
  game.print(message)

  local completed_after = completed_before + 1
  if completed_after <= 3 and Milestones.on_stage_completed then
    local stage_titles = { "第一阶段已达成", "第二阶段已达成", "第三阶段已达成" }
    Milestones.on_stage_completed(name .. "，" .. stage_titles[completed_after], "可以继续游戏")
  end
  return true
end

function Milestones.on_player_changed_surface(event)
  local player = game.get_player(event.player_index)
  if not player then
    return
  end
  local surface = player.character and player.character.valid and player.character.surface
    or game.surfaces[event.surface_index]
  if not surface or not surface.valid then
    return
  end
  if surface.platform then
    return
  end
  local planet = surface.planet
  if not planet or planet.name == Config.reset.default_surface then
    return
  end
  Milestones.achieve("first_outer_planet", event.tick)
end

function Milestones.on_space_platform_changed_state(event)
  local platform = event.platform
  if not platform or not platform.valid then
    return
  end
  local location = platform.last_visited_space_location
  if not location then
    return
  end
  if location.name == "solar-system-edge" then
    Milestones.achieve("reach_edge", event.tick)
  end
end

--- 顶部「通关检测」按钮：按当前地图的通关条件检查已研发等级。
function Milestones.on_detect_click(player)
  Milestones.ensure()
  if not player or not player.valid then
    return false
  end
  if not Maps.victory_enabled() then
    player.print("[通关检测] 当前地图已显式隐藏通关检测。")
    return false
  end
  if Stats.is_muted() then
    player.print("[通关检测] 地图重置期间无法检测。")
    return false
  end

  local info = Milestones.get_victory_info()
  if #info.conditions == 0 then
    player.print("[通关检测] 当前地图还没有配置通关条件。")
    return false
  end
  local achieved = info.ready and not info.completed and Milestones.achieve("victory", game.tick)
  local parts = {}
  for _, condition in ipairs(info.conditions) do
    parts[#parts+1] = string.format("%s %d/%d", condition.name, condition.current, condition.level)
  end
  local status = storage.milestones.victory and "已通关" or "满足任一即可通关"
  -- 分两条独立消息打印，确保第二行 [当前进度] 与第一行 [通关检测] 一样从最左侧开始。
  player.print("[通关检测] " .. table.concat(parts, "  ·  ") .. "  （" .. status .. "）")
  player.print(string.format("[color=#7fc8f8][当前进度]：%d/%d 里程碑[/color]", completed_count(), #Config.categories))
  return achieved or false
end

return Milestones
