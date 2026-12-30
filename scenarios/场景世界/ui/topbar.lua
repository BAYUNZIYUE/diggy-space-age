local Config = require("config")
local Maps = require("maps.init")
local Panels = require("ui.panels")
local Panel = require("ui.components.panel")
local Reset = require("reset")
local Milestones = require("milestones")
local T = require("ui.tokens")
local Style = require("ui.style")
local H = require("ui.helpers")
local Util = require("ui.util")
local Layout = require("ui.layout")

local Economy = require("economy")
local Cleanup = require("ui.cleanup")
local RaidUI = require("raid.ui")
local Topbar = {}
local BAR = "sf_top_bar"
local PREFIX = "sf_top_"

-- 每秒刷新的按钮会重写整个标题，和初次构建共用配置里的图标。
local icons = {}
for _, item in ipairs(Config.top_buttons) do
  icons[item.id] = "[img=" .. item.icon .. "]"
end

local function bar_for(player)
  local host = player.gui.top.sf_hud
  return host and host[BAR]
end

-- 侧栏图标的 64 像素画布只有中间 32 像素是图案。用整行高度绘制，
-- 使图案约为 16 像素，与其余按钮的行内物品图标接近。
local function add_button(group, item, narrow)
  local name = PREFIX .. item.id
  local separate = not narrow and item.icon:match("^utility/side_menu_")
  local parent = group
  if separate then
    parent = group.add { type = "flow", name = name, direction = "vertical" }
    parent.style.vertical_spacing = 0
  end
  local caption = (narrow or separate) and item.caption or "[img=" .. item.icon .. "] " .. item.caption
  local button = H.select_button(parent, caption, name, { tooltip = item.tooltip, height = T.height.standard })
  if item.id == "online" then button.tags = { prefix = caption } end
  if item.id == "raid" or item.id == "income" or item.id == "online" then
    button.style.left_padding = T.spacing.xs
    button.style.right_padding = T.spacing.xs
  end
  if separate then
    local size = T.height.standard
    button.style.left_padding = size - T.spacing.xs
    local icon = parent.add { type = "sprite", name = "sf_button_icon", sprite = item.icon }
    icon.resize_to_sprite = false
    Style.size(icon, size, size)
    icon.style.stretch_image_to_widget_size = true
    -- 图标覆盖在按钮的左内边距上，不额外占行，点击和悬停都交给下方按钮。
    icon.style.top_margin = -size
    icon.ignored_by_interaction = true
  end
end

local function button_in(slot)
  if slot and slot.type == "flow" then return slot[slot.name] end
  return slot
end

function Topbar.button(group, id)
  return button_in(group[PREFIX .. id])
end

--- 基础按钮 + 当前地图的专属按钮；insert_before 控制插入位置。
local function collect_buttons()
  local buttons = {}
  local function add(item)
    if item.insert_before then
      for index, existing in ipairs(buttons) do
        if existing.id == item.insert_before then
          table.insert(buttons, index, item)
          return
        end
      end
    end
    buttons[#buttons + 1] = item
  end

  for _, item in ipairs(Config.top_buttons) do
    if (item.id ~= "detect_victory" or Maps.victory_enabled())
        and (item.id ~= "raid" or Maps.raid_enabled())
        and (item.id ~= "income" or (Maps.active().economy or {}).panel ~= false) then
      add(item)
    end
  end
  for _, item in ipairs(Maps.ui_buttons()) do
    -- 框架保留的按钮不能被地图重复注册。
    if item.id ~= "detect_victory" and item.id ~= "income" and item.id ~= "raid" then
      add(item)
    end
  end
  return buttons
end

function Topbar.build(player)
  if not player or not player.valid then return end
  local legacy = player.gui.top[BAR]
  if legacy then legacy.destroy() end
  local hud = Panel.hud(player)
  local old = hud[BAR]
  if old then old.destroy() end

  local stacked, narrow, columns = Layout.topbar(player)
  local bar = hud.add { type = "frame", name = BAR, direction = stacked and "vertical" or "horizontal", index = 1 }
  Style.set(bar, Style.names.panel_outer)
  Style.pad(bar, T.spacing.xs)
  bar.style.top_margin = 2
  Style.prop(bar, "horizontal_spacing", T.spacing.sm)
  Style.prop(bar, "vertical_spacing", T.spacing.sm)
  if not stacked then bar.style.vertical_align = "center" end

  local row = bar.add { type = "flow", name = "sf_top_main", direction = narrow and "vertical" or "horizontal" }
  if narrow then row.style.vertical_spacing = T.spacing.sm
  else row.style.horizontal_spacing = T.spacing.sm end
  local brand = row.add { type = "flow", direction = "horizontal", name = "sf_top_brand" }
  brand.style.vertical_align = "center"
  brand.style.horizontal_spacing = 0
  -- Space Age's own 64×64 icon, exactly the rocket artwork used by the DLC.
  local rocket = brand.add {
    type = "sprite",
    name = PREFIX .. "rocket",
    sprite = "utility/space_age_icon",
    tooltip = "场景世界",
  }
  Style.size(rocket, T.height.standard, T.height.standard)
  rocket.resize_to_sprite = false
  rocket.ignored_by_interaction = true

  local buttons = collect_buttons()
  local group = row.add { type = "table", name = "sf_top_group", column_count = columns or #buttons }
  group.style.horizontal_spacing = T.spacing.xs
  group.style.vertical_spacing = T.spacing.xs
  for _, item in ipairs(buttons) do
    add_button(group, item, narrow)
  end

  local status = bar.add { type = "frame", name = "sf_top_status", direction = "horizontal" }
  Style.set(status, Style.names.panel_deep)
  -- 状态内框与左侧按钮同高：去掉上下内边距，只保留左右内边距。
  Style.prop(status, "top_padding", 0)
  Style.prop(status, "bottom_padding", 0)
  Style.prop(status, "left_padding", T.spacing.sm)
  -- 右侧不留内边距：清理按钮右侧只保留顶栏外框自身的 4px 缝隙。
  Style.prop(status, "right_padding", 0)
  Style.prop(status, "left_margin", T.spacing.sm)
  status.style.vertical_align = "center"
  Style.size(status, nil, T.height.standard)
  local labels = status.add { type = "flow", name = "sf_status_labels", direction = "horizontal" }
  -- 状态文字行占满 32px 高度并在内部垂直居中，保证与左侧按钮文字对齐。
  Style.size(labels, nil, T.height.standard)
  labels.style.horizontal_spacing = T.spacing.lg
  labels.style.vertical_align = "center"
  labels.ignored_by_interaction = true
  local evolution = H.label(labels, "", { name = PREFIX .. "evolution", font = T.font.body, color = T.color.text_primary })
  Style.prop(evolution, "vertical_align", "center")
  evolution.ignored_by_interaction = true
  local playtime = H.label(labels, "", { name = PREFIX .. "playtime", font = T.font.body, color = T.color.text_primary })
  Style.prop(playtime, "vertical_align", "center")
  playtime.ignored_by_interaction = true

  Cleanup.build(player, status)
  Topbar.update_displays(player)
end

function Topbar.update_toggled(player)
  local bar = bar_for(player)
  if not bar then return end
  local group = bar.sf_top_main.sf_top_group
  local open = Panels.get_open_panel(player)
  local resetting = Reset.get_state() ~= "idle"
  for _, slot in ipairs(group.children) do
    local button = button_in(slot)
    local id = button.name:sub(#PREFIX + 1)
    button.toggled = open == id
    button.enabled = not resetting or id == "map_reset"
  end
end

local function rich_color(text, color)
  return string.format("[color=%.3f,%.3f,%.3f]%s[/color]", color.r, color.g, color.b, text)
end

function Topbar.update_displays(player, rates)
  local bar = bar_for(player)
  if not bar then return end
  local surface = game.surfaces[Maps.active_surface_name()]
  local percent = surface and math.floor(game.forces.enemy.get_evolution_factor(surface) * 100) or 0
  local start_tick = storage.run and storage.run.start_tick or 0
  local status = bar.sf_top_status.sf_status_labels
  local function show(name, caption)
    local element = status[PREFIX .. name]
    if element.caption ~= caption then element.caption = caption end
  end
  show("evolution", rich_color("进化因子", T.color.header_kills)
    .. string.format("  [font=default-bold][color=white]%d%%[/color][/font]", percent))
  show("playtime", rich_color("游戏时间", T.color.header_online)
    .. "  [font=default-bold][color=white]" .. Util.format_dhm(game.tick - start_tick) .. "[/color][/font]")

  local group = bar.sf_top_main.sf_top_group
  local detect = Topbar.button(group, "detect_victory")
  if detect then
    local info = Milestones.get_victory_info()
    local tooltip
    if info.completed then
      tooltip = "通关已达成"
    elseif #info.conditions == 0 then
      tooltip = "点击检测（当前地图未配置通关条件）"
    else
      local parts = {}
      for _, condition in ipairs(info.conditions) do
        parts[#parts + 1] = string.format("%s 已研发 %d/%d", condition.name, condition.current, condition.level)
      end
      tooltip = "点击检测通关条件（" .. table.concat(parts, " 或 ") .. "）"
    end
    if detect.tooltip ~= tooltip then detect.tooltip = tooltip end
  end

  local online = Topbar.button(group, "online")
  if online then
    local caption = (online.tags.prefix or "在线") .. "  " .. #game.connected_players
    if online.caption ~= caption then online.caption = caption end
  end
  local income = Topbar.button(group, "income")
  if income then
    local force = player.force
    local payout = rates and rates[force.index] or Economy.payout(force)
    if rates then rates[force.index] = payout end
    local rate = math.floor(payout * Economy.activity(player))
    local caption = icons.income .. rate .. "/m"
    if income.caption ~= caption then income.caption = caption end
  end
  local raid = Topbar.button(group, "raid")
  -- 切图时旧按钮可能比旧地图配置晚一轮刷新才销毁。
  if raid and Maps.raid_enabled() then
    local caption = icons.raid .. "  " .. RaidUI.button_caption()
    if raid.caption ~= caption then raid.caption = caption end
  end
  for _, item in ipairs(Maps.ui_buttons()) do
    local button = Topbar.button(group, item.id)
    if button and item.id ~= "raid" and item.update then item.update(player, button) end
  end

  Topbar.update_toggled(player)
end

function Topbar.on_click(player, event)
  local element = event.element
  local bar = bar_for(player)
  if not bar or not element or not element.valid or type(element.name) ~= "string" then return false end
  local group = bar.sf_top_main.sf_top_group
  local id = element.name:sub(#PREFIX + 1)
  if Topbar.button(group, id) ~= element then return false end
  if not element.enabled then return true end
  if id == "detect_victory" then
    Milestones.on_detect_click(player)
  elseif Panels.has_screen(id) then
    Panels.toggle(player, id)
  else
    return false
  end
  return true
end

Panels.on_panel_changed = Topbar.update_toggled

return Topbar
