local T = require("ui.tokens")
local Util = require("ui.util")
local DataTable = require("ui.components.data_table")
local PlayerIcons = require("ui.player_icons")

local Screen = {
  title = "[img=utility/side_menu_players_icon] 在线",
  title_color = T.color.header_online,
  width = 648,
  content_height = 500,
}

local function columns(width)
  local player = width >= 760 and 170 or math.max(96, math.floor(width * 0.2))
  local online = width >= 700 and 110 or 86
  local stat = math.max(42, math.floor((width - 78 - player - online) / 6))
  return {
    { label = "玩家ID", width = player, align = "left", header_color = T.color.header_player },
    { label = "在线", width = online, align = "right", header_color = T.color.header_online },
    { label = "建筑", width = stat, align = "right", header_color = T.color.header_built },
    { label = "行走", width = stat + 16, align = "right", header_color = T.color.header_walk },
    { label = "挖掘", width = stat, align = "right", header_color = T.color.header_mined },
    { label = "击杀", width = stat, align = "right", header_color = T.color.header_kills },
    { label = "死亡", width = stat, align = "right", header_color = T.color.header_deaths },
    { label = "金币", width = stat, align = "right", header_color = T.color.header_coins },
  }
end

-- 在线时长统一用小时（h）显示，保留一位小数并去掉多余的 .0。
local function format_hours(ticks)
  local hours = math.max(0, (tonumber(ticks) or 0) / (60 * 60 * 60))
  local text
  if hours >= 100 then
    text = string.format("%.0f", hours)
  else
    text = string.format("%.1f", hours):gsub("%.0$", "")
  end
  return text .. "h"
end

local function lighten(color)
  if not color then
    return T.color.text_primary
  end
  return {
    r = 0.4 + color.r * 0.6,
    g = 0.4 + color.g * 0.6,
    b = 0.4 + color.b * 0.6,
    a = 1,
  }
end

local function player_cell(snapshot, self_name)
  local player = game.get_player(snapshot.name)
  local admin = player and player.admin or false
  local icon = PlayerIcons.for_ticks(snapshot.online_total or snapshot.online_ticks or 0)
  local tag = admin and " [color=red][A][/color]" or ""
  local tooltip = (admin and "[A] " or "") .. snapshot.name .. "\n" .. Util.contribution(snapshot)
    .. "\n贡献分每分钟更新，活跃满 30 分钟可参评前六名。"
  return {
    text = "[img=" .. icon .. "] " .. snapshot.name .. tag,
    tooltip = tooltip,
    color = lighten(player and player.color),
    font = snapshot.name == self_name and T.font.bold or T.font.body,
  }
end

local function compact(n,walk)
  n=n or 0
  if n<1000 then return tostring(n)..(walk and "m" or "") end
  local scale,unit=1000,"k"
  if n>=1000000000 then scale,unit=1000000000,"G"
  elseif n>=1000000 then scale,unit=1000000,"M" end
  local value=string.format(n/scale>=100 and "%.0f" or "%.1f",n/scale):gsub("%.0$","")
  return {text=value..unit..(walk and "m" or ""),tooltip=tostring(n)..(walk and " m" or "")}
end

function Screen.refresh(player, panel, props)
  local rows = {}
  for i, snapshot in ipairs(props.snapshots) do
    rows[i] = {
      player_cell(snapshot, props.self_name),
      format_hours(snapshot.online_total or snapshot.online_ticks or 0),
      compact(snapshot.built),
      compact(snapshot.walk_m,true),
      compact(snapshot.mined),
      compact(snapshot.kills),
      compact(snapshot.deaths),
      compact(snapshot.coins),
    }
  end
  DataTable.update(DataTable.get(panel.content, panel.content), columns(panel.width), rows)
end

function Screen.resize(player, panel)
  DataTable.resize(DataTable.get(panel.content, panel.content), columns(panel.width))
end

function Screen.build(player, panel, props)
  panel.action.visible = false
  DataTable.create(panel.content, panel.content, columns(panel.width), "本存档暂无数据")
  Screen.refresh(player, panel, props)
end

return Screen
