local Config = require("config")
local T = require("ui.tokens")
local H = require("ui.helpers")
local Style = require("ui.style")
local DataTable = require("ui.components.data_table")
local Util = require("ui.util")

local Screen = {
  title = "[img=utility/side_menu_achievements_icon] 排行榜",
  title_color = T.color.header_coins,
  width = 648,
  content_height = 246,
}

local function columns(width)
  local tight = width < 430
  local rank, time = tight and 40 or 52, tight and 76 or 88
  return {
    { label = "名次", width = rank, align = "center", header_color = T.color.header_coins },
    { label = "用时", width = time, align = "center", header_color = T.color.header_online },
    { label = "得分前 " .. Config.leaderboard.top_players .. " 的玩家", width = math.max(60, width - 62 - rank - time),
      header_color = T.color.header_built, wrap = true },
  }
end

local function contribution(record)
  -- 旧存档里可能没有按分数排序；显示前统一按分数从高到低拷贝一份。
  local snapshots = {}
  for _, snapshot in ipairs(record.players or {}) do
    snapshots[#snapshots + 1] = snapshot
  end
  if record.run_id ~= 0 then
    table.sort(snapshots, function(a, b)
      local score_a, score_b = a.score or 0, b.score or 0
      if score_a ~= score_b then return score_a > score_b end
      return tostring(a.name or "") < tostring(b.name or "")
    end)
  end

  local names, details, offline = {}, {}, {}
  if record.recorded_limit and #snapshots > record.recorded_limit then
    details[1] = string.format("前 %d 名为达成记录，第 %d～%d 名及统计取自较早备份。",
      record.recorded_limit, record.recorded_limit+1, #snapshots)
  elseif record.recorded_limit then
    details[1] = "旧版仅保存前 " .. record.recorded_limit .. " 名，包含已离线玩家。"
  end
  for index = 1, math.min(#snapshots, Config.leaderboard.top_players) do
    local snapshot = snapshots[index]
    local name = string.format("[color=%s]%s[/color]", T.color.leaderboard_ids[index], snapshot.name)
    names[#names + 1] = name
    if snapshot.offline then offline[#offline+1] = snapshot.name end
    if snapshot.shares then
      details[#details + 1] = string.format(
        "%d. %s  %s\n建造 %d  挖掘 %d  击杀 %d  行走 %dm",
        index, name, Util.contribution(snapshot), snapshot.built, snapshot.mined,
        snapshot.kills, snapshot.walk_m)
    elseif record.run_id ~= 0 or snapshot.score ~= nil then
      details[#details + 1] = string.format(
        "%d. %s：分数 %d / 建造 %d / 挖掘 %d / 击杀 %d / 行走 %dm / 在线 %s",
        index, name, snapshot.score or 0, snapshot.built or 0, snapshot.mined or 0,
        snapshot.kills or 0, snapshot.walk_m or 0,
        Util.format_dhm(snapshot.online_ticks or 0))
    end
  end
  if #offline > 0 then table.insert(details, 1, "达成时已离线：" .. table.concat(offline, " / ")) end
  return {
    text = #names > 0 and table.concat(names, " / ") or "—",
    font = T.font.bold,
    tooltip = #details > 0 and table.concat(details, "\n") or nil,
  }
end

local function set_control_width(panel)
  local controls = panel.controls
  local tabs = controls.sf_lb_tabs
  local map = controls.sf_lb_map_frame.sf_lb_map
  local wide = panel.width >= 490
  local unit = math.max(62, math.floor((panel.width - 24) / 3))
  for _, button in ipairs(tabs.children) do
    H.set_width(button, unit)
    button.style.left_padding = panel.width < 425 and 2 or T.spacing.xs
    button.style.right_padding = panel.width < 425 and 2 or T.spacing.xs
    button.style.font = panel.width < 425 and T.font.small or T.font.bold
  end
  H.set_width(map.sf_lb_preset, math.max(90, panel.width - (wide and 156 or 72)))
  map.sf_lb_map_count.visible = wide
  H.set_width(panel.action.sf_lb_summary, panel.width - 16)
end

function Screen.refresh(player, panel, props)
  local controls = panel.controls
  if controls.sf_lb_live then controls.sf_lb_live.destroy() end
  local menu = controls.sf_lb_map_frame.sf_lb_map.sf_lb_preset
  if menu.selected_index ~= props.preset_index then menu.selected_index = props.preset_index end
  for _, category in ipairs(props.categories) do
    local count = props.counts[category.id]
    local button = controls.sf_lb_tabs["sf_lb_tab_" .. category.id]
    local caption = string.format("%s (%d)", category.name, count)
    if button.caption ~= caption then button.caption = caption end
    button.toggled = category.id == props.category
  end
  local rows = {}
  local colors = { T.color.gold, T.color.silver, T.color.bronze }
  for rank, record in ipairs(props.records) do
    rows[rank] = {
      { text = string.format("%02d", rank), color = colors[rank], font = rank <= 3 and T.font.bold or T.font.body },
      { text = Util.format_ticks(record.ticks), color = rank == 1 and T.color.gold or nil, font = rank == 1 and T.font.bold or T.font.body },
      contribution(record),
    }
  end
  local data = DataTable.get(controls.sf_lb_columns, panel.content)
  local cols = columns(panel.width)
  -- 存档可能保留着升级前打开的榜单，同步旧表头和已有行的换行设置。
  if data.header.c3.caption ~= cols[3].label then DataTable.resize(data, cols) end
  DataTable.update(data, cols, rows)
  panel.action.sf_lb_summary.caption = string.format(
    "本图本里程碑 %d 条记录 · 入榜门槛：≥%s · 跨周目保留",
    #rows, props.gate_label or "—")
end

function Screen.resize(player, panel)
  set_control_width(panel)
  DataTable.resize(DataTable.get(panel.controls.sf_lb_columns, panel.content), columns(panel.width))
end

function Screen.build(player, panel, props)
  local controls = panel.controls
  local tabs = controls.add { type = "flow", name = "sf_lb_tabs", direction = "horizontal" }
  tabs.style.horizontal_spacing = T.spacing.xs
  local tab_colors = {
    first_outer_planet = T.color.gold,
    reach_edge = T.color.header_walk,
    victory = T.color.header_kills,
  }
  for _, cat in ipairs(props.categories) do
    local button = H.select_button(tabs, cat.name, "sf_lb_tab_" .. cat.id, {
      height = T.height.standard,
      tooltip = cat.name,
    })
    button.style.font_color = tab_colors[cat.id] or T.color.text_primary
  end
  local map_frame = controls.add { type = "frame", name = "sf_lb_map_frame", direction = "horizontal" }
  Style.set(map_frame, Style.names.panel_deep)
  Style.pad(map_frame, T.spacing.xs)
  map_frame.style.horizontally_stretchable = true
  local map = map_frame.add { type = "flow", name = "sf_lb_map", direction = "horizontal" }
  map.style.vertical_align = "center"
  map.style.horizontal_spacing = T.spacing.sm
  H.label(map, "地图", { color = T.color.header_online, font = T.font.bold })
  local items = {}
  for i, preset in ipairs(props.presets) do items[i] = preset.name end
  map.add { type = "drop-down", name = "sf_lb_preset", items = items, selected_index = props.preset_index }
  H.label(map, "共 " .. #items .. " 张地图", { name = "sf_lb_map_count", color = T.color.text_secondary })
  local header = controls.add { type = "flow", name = "sf_lb_columns", direction = "vertical" }
  header.style.left_padding = T.spacing.sm
  DataTable.create(header, panel.content, columns(panel.width), "暂无记录")
  H.action_note(panel, "").name = "sf_lb_summary"
  set_control_width(panel)
  Screen.refresh(player, panel, props)
end

return Screen
