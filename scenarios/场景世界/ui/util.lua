--[[
UI / 格式化公用工具。
]]--

local Config = require("config")

local Util = {}

-- 游戏内时间：HH:MM:SS（60 tick = 1 秒）
function Util.format_ticks(ticks)
  ticks = math.max(0, math.floor(tonumber(ticks) or 0))
  local total_seconds = math.floor(ticks / 60)
  local hours = math.floor(total_seconds / 3600)
  local minutes = math.floor((total_seconds % 3600) / 60)
  local seconds = total_seconds % 60
  return string.format("%02d:%02d:%02d", hours, minutes, seconds)
end

-- 顶部游戏时间：Xd Yh Zm（只显示到分钟；数字和单位之间保留空格）
function Util.format_dhm(ticks)
  local total_minutes = math.max(0, math.floor((tonumber(ticks) or 0) / (60 * 60)))
  local days = math.floor(total_minutes / 1440)
  local hours = math.floor((total_minutes % 1440) / 60)
  local minutes = total_minutes % 60
  return string.format("%dd %dh %dm", days, hours, minutes)
end

-- 只使用传入快照，历史成绩不查当前玩家、本局总量或当前权重。
function Util.contribution(snapshot)
  local s = snapshot.shares
  local online = snapshot.online_ticks
  local active = snapshot.active_ticks
  local times = string.format("本局在线 %s  活跃 %s  挂机 %s  活跃率 %.1f%%",
    Util.format_ticks(online), Util.format_ticks(active), Util.format_ticks(snapshot.afk_ticks),
    online > 0 and 100 * active / online or 0)
  if not s then return "等待贡献结算\n" .. times end
  local total = s.built + s.active_ticks + s.kill_score + s.mined + s.walk_m
  return string.format("贡献 %.2f%%（%d 分）\n建造 %.2f%%  活跃 %.2f%%  击杀 %.2f%%  挖掘 %.2f%%  行走 %.2f%%\n%s",
    total * 100, snapshot.score, s.built * 100, s.active_ticks * 100, s.kill_score * 100,
    s.mined * 100, s.walk_m * 100, times)
end

function Util.preset_ids()
  return Config.preset_ids
end

function Util.preset_name(id)
  local preset = Config.preset_by_id[id]
  return preset and preset.name or id
end

function Util.category_name(id)
  local category = Config.category_by_id[id]
  return category and category.name or id
end

function Util.clear_children(element)
  if not element or not element.valid then
    return
  end
  for i = #element.children, 1, -1 do
    local child = element.children[i]
    if child and child.valid then
      child.destroy()
    end
  end
end

function Util.find_by_name(element, name)
  if not element or not element.valid then
    return nil
  end
  for _, child in ipairs(element.children) do
    if child.name == name then
      return child
    end
    local found = Util.find_by_name(child, name)
    if found then
      return found
    end
  end
  return nil
end

return Util
