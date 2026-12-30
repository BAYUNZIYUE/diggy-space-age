local Config = require("config")
local Maps = require("maps.init")
local T = require("ui.tokens")
local H = require("ui.helpers")
local Panel = require("ui.components.panel")
local QQ_GROUP = "747687387"
local GROUP_FONT = "default-large-bold"
local gold = T.color.header_coins
local chat_group = string.format("[font=%s][color=#%02x%02x%02x]%s[/color][/font]",
  GROUP_FONT, gold.r * 255, gold.g * 255, gold.b * 255, QQ_GROUP)

-- 两个固定标签放在 panel.controls（滚动区外），切换/缩放时只有内容区重建。
local Screen = {
  title = "[img=utility/bookmark] 场景",
  title_color = T.color.header_player,
  width = 648,
  content_height = 420,
  controls = true,
}

local TABS = {
  { id = "map", caption = "当前地图" },
  { id = "world", caption = "场景世界" },
}

-- 按存档、地图和玩家去重，重开同图或切回时保留记录。
function Screen.welcome(player)
  local map = Maps.active()
  local ui = storage.ui
  ui.welcomed = ui.welcomed or {}
  local seen = ui.welcomed[map.id] or {}
  if seen[player.index] then return end

  local title = "欢迎来到[场景世界]！这里是" .. Maps.title(map) .. "。"
  local invite = "想找人一起建工厂、聊蓝图、玩场景？来加入QQ 群: " .. chat_group .. "！"
  player.print(title, { color = T.color.accent })
  player.print(invite, { color = T.color.header_walk })
  seen[player.index] = true
  ui.welcomed[map.id] = seen
end

local function selected_tab(panel)
  local frame = panel.frame
  local tab = frame and frame.tags and frame.tags.scene_tab
  return tab == "world" and "world" or "map"
end

-- LuaGuiElement.tags 需要整体赋值才会保存到控件上。
local function set_tab(frame, tab)
  local tags = {}
  for key, value in pairs(frame.tags or {}) do
    tags[key] = value
  end
  tags.scene_tab = tab
  frame.tags = tags
end

local function build_controls(panel)
  local controls = panel.controls
  if not controls or controls.sf_scene_tabs then
    return
  end
  local tabs = controls.add { type = "flow", name = "sf_scene_tabs", direction = "horizontal" }
  tabs.style.horizontal_spacing = T.spacing.xs
  tabs.style.horizontally_stretchable = true
  for _, def in ipairs(TABS) do
    local button = H.select_button(tabs, def.caption, "sf_scene_tab_" .. def.id, {
      height = T.height.standard,
      tooltip = def.caption,
    })
    button.style.horizontally_stretchable = true
    button.style.minimal_width = 0
  end
end

local function apply_tab_state(panel, selected)
  local controls = panel.controls
  local tabs = controls and controls.sf_scene_tabs
  if not tabs then
    return
  end
  tabs.style.horizontally_stretchable = true
  for _, def in ipairs(TABS) do
    local button = tabs["sf_scene_tab_" .. def.id]
    if button then
      button.caption = def.caption
      button.toggled = def.id == selected
      -- 两个标签都拉伸占满：各自正好一半宽度。
      button.style.horizontally_stretchable = true
      button.style.minimal_width = 0
    end
  end
end

local function page_heading(body, title, name, width)
  local heading = H.label(body, title, {
    name = name, font = T.font.h1, color = T.color.header_player,
    width = width, align = "center", wrap = true,
  })
  heading.style.top_margin = 2
  heading.style.bottom_margin = 0
  local line = H.separator(body, { top = 0, bottom = 0 })
  H.set_width(line, width)
end

-- width 是区块宽度（保持原样），text_width 是副标题下正文的宽度（对话框的 3/4）。
local function block(body, width, text_width, icon, title, text, color, first, name)
  local group = body.add { type = "flow", direction = "vertical" }
  group.style.width = width
  group.style.vertical_spacing = 0
  if name then
    group.name = name
  end
  local header = H.section(group, icon, title, nil, color)
  if first then
    header.style.top_margin = 0
  end
  header.style.bottom_margin = 2
  H.label(group, text, { width = text_width, wrap = true, color = T.color.text_primary })
  return group
end

local function draw_map(body, props, width, text_width)
  page_heading(body, props.map_name, "sf_map_intro_title", width)
  local draw = props.map.ui and props.map.ui.draw_map
  if draw then
    draw(body, width, text_width, block)
  else
    block(body, width, text_width, "side_menu_map_icon", "地图说明",
      props.map.desc, T.color.header_built, true, "sf_map_summary")
  end
end

local function draw_world(body, props, width, text_width, panel_width)
  page_heading(body, "场景世界", "sf_world_intro_title", width)

  -- 地图数量与说明由 maps 注册表自动生成：新增地图后无需改场景面板。
  local map_count = #Maps.all
  local maps_group = body.add { type = "flow", direction = "vertical", name = "sf_world_maps_group" }
  maps_group.style.width = width
  maps_group.style.vertical_spacing = 0
  local maps_header = H.section(maps_group, "side_menu_map_icon",
    "地图重置与切换", nil, T.color.header_built)
  maps_header.name = "sf_world_maps"
  maps_header.style.top_margin = 0
  maps_header.style.bottom_margin = 2
  H.label(maps_group, string.format("当前已加入 %d 张地图，可在「地图重置」中切换：", map_count), {
    width = text_width, wrap = true, color = T.color.text_primary,
  })
  -- 每张地图的简介保持各自单独一行，不合并成一段；正文宽度统一为对话框的 3/4。
  for _, map in ipairs(Maps.all) do
    local intro = map.intro or map.desc or ""
    H.label(maps_group, "· " .. map.name .. "：" .. intro, {
      width = text_width, wrap = true, color = T.color.text_secondary,
    })
  end

  -- 分行说明通关条件和个人贡献门槛。
  block(body, width, text_width, "item/promethium-science-pack", "里程碑、通关与排行榜",
    "抵达外星、抵达边缘和通关分别记录用时并计入排行榜，重置后榜单保留。\n科研产能达 44 级或采矿产能达 222 级即可通关。点击顶栏黑瓶检测。\n本局活跃满 30 分钟可参评前六名，连续 5 分钟无操作后暂停累计。\n建造和活跃各占 35%，击杀占 20%，挖掘和行走各占 5%。\n在在线面板悬停玩家名可看明细，排行榜保留达成时的贡献。",
    T.color.header_online, false, "sf_world_milestones")

  -- 原「加入」页并入场景世界页；不再有「联机与排行」区块，加入我们上移为第三个副标题。
  local join = body.add { type = "flow", name = "sf_join_group", direction = "vertical" }
  join.style.width = width
  join.style.vertical_spacing = 0
  H.section(join, "side_menu_players_icon", "加入我们", nil, T.color.join_title).name = "sf_join_header"
  -- 加入我们下面的欢迎语和署名改为左对齐，宽度与其他副标题下的正文一致（对话框 3/4）。
  H.label(join, "欢迎加入 QQ 群，一起联机建厂、交流蓝图或反馈场景问题。", {
    name = "sf_join_welcome", width = text_width, wrap = true, align = "left", color = T.color.join_text,
  })
  H.label(join, "场景制作：CJS工厂群：" .. QQ_GROUP, {
    name = "sf_scene_credit", font = GROUP_FONT, color = T.color.gold,
    width = text_width, wrap = true, align = "left",
  })

  -- 版本号放在最底下右下角，使用亮色不压暗；—CJS群制作 与版本之间空 3 格（原 1 格再空 2 格）。
  H.label(body, "—CJS群制作   版本 " .. props.version, {
    name = "sf_world_version", color = T.color.text_primary,
    width = math.max(width, panel_width - 80), align = "right",
  })
end

local function render(player, panel, props)
  local selected = selected_tab(panel)
  build_controls(panel)
  apply_tab_state(panel, selected)
  panel.content.clear()
  panel.action.clear()
  -- 标题/副标题/区块保持原布局；只有副标题下的正文段落宽度改为对话框的 3/4。
  local width = panel.width - 100
  local text_width = math.floor(panel.width * 3 / 4)
  if selected == "world" then
    draw_world(panel.content, props, width, text_width, panel.width)
  else
    draw_map(panel.content, props, width, text_width)
  end
end

function Screen.build(player, panel, props)
  if not panel.frame.tags.scene_tab then
    set_tab(panel.frame, "map")
  end
  render(player, panel, props)
end

Screen.resize = Screen.build

function Screen.on_click(player, event)
  local element = event.element
  local name = element and element.name
  local tab
  if name == "sf_scene_tab_map" then
    tab = "map"
  elseif name == "sf_scene_tab_world" then
    tab = "world"
  else
    return false
  end
  local frame = Panel.get(player)
  if not frame or frame.tags.panel_id ~= "scene" then
    return false
  end
  if frame.tags.scene_tab ~= tab then
    set_tab(frame, tab)
    local panel = Panel.parts(frame)
    render(player, panel, { map = Maps.active(), map_name = Maps.active().name, version = Config.version })
    panel.scroll.scroll_to_top()
  end
  return true, false
end

return Screen
