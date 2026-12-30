--[[
地图重置面板：左侧地图列表（来自 maps/），右侧只读详情 + 危险操作分离。

约束：不做自由参数设置（种子/交换串/高级区），这是场景既定规则。
重置流程：勾选确认 → 重置（danger）→ 二次确认 → 10 秒倒计时 → 进度只读。
]]--

local T = require("ui.tokens")
local Style = require("ui.style")
local H = require("ui.helpers")
local Buttons = require("ui.components.buttons")
local PresetRow = require("ui.components.preset_row")

local Screen = {}

Screen.id = "map_reset"
Screen.title = "[img=utility/side_menu_map_icon] 地图重置"
Screen.title_color = T.color.header_built
Screen.width = 648
Screen.content_height = 520

local function build_progress(panel, props)
  local content, action = panel.content, panel.action
  H.section(content, "clock", "重置进度", nil, T.color.header_kills)

  local progress = props.progress or { phase_name = "准备中", percent = 0, processed = 0, total = 0 }
  -- 2.1.25 的元素类型是 progressbar（无连字符），写 progress-bar 会直接报 Unknown gui element type。
  local bar = content.add { type = "progressbar", name = "sf_map_progress" }
  Style.set(bar, Style.names.progress)
  Style.prop(bar, "bar_width", 12)
  bar.value = math.max(0, math.min(1, progress.percent or 0))

  H.label(content, string.format("%s  %d%%", progress.phase_name or "准备中",
    math.floor((progress.percent or 0) * 100)), {
    font = T.font.body,
    color = T.color.text_primary,
    bold = false,
  })

  if (progress.total or 0) > 0 then
    H.label(content, string.format("已处理 %d / %d", progress.processed or 0, progress.total or 0), {
      font = T.font.body,
      color = T.color.text_secondary,
    })
  end

  H.info_row(content, "目标地图", props.selected_preset_name or "—", { bold = true })

  H.action_note(panel, props.state == "countdown"
    and string.format("将在 %d 秒后重置为「%s」", props.countdown_seconds or 0, props.selected_preset_name or "—")
    or string.format("%s %d%%", progress.phase_name or "准备中", math.floor((progress.percent or 0) * 100)),
    T.color.info)

  if progress.market_destroyed then
    H.label(action, "出生市场已被摧毁，本局即将重置。", {font = T.font.body, color = T.color.danger})
  elseif props.state == "countdown" and props.is_admin then
    Buttons.secondary(action, "取消重置", "sf_map_cancel_countdown")
  elseif props.state == "countdown" then
    H.label(action, "仅管理员可取消。", { font = T.font.body, color = T.color.text_secondary })
  end
end

local function build_preview(parent, props, width)
  local preview = parent.add { type = "frame", name = "sf_map_preview", direction = "vertical" }
  Style.set(preview, Style.names.panel_deep, Style.names.panel_inside)
  Style.pad(preview, T.spacing.sm)
  Style.prop(preview, "minimal_height", 120)
  Style.prop(preview, "vertical_align", "center")
  H.set_width(preview, width)

  H.label(preview, props.selected_preset_name or "—", {
    name = "sf_map_preview_title",
    font = T.font.h2,
    color = T.color.accent,
  })
  local description = H.label(preview, props.selected_preset_desc or "", {
    name = "sf_map_preview_desc",
    font = T.font.body,
    color = T.color.text_primary,
    width = width - T.spacing.sm * 2,
    wrap = true,
  })
  Style.prop(description, "top_margin", T.spacing.xs)
end

local function build_idle(panel, props)
  local content, action = panel.content, panel.action
  local narrow = panel.width < 620
  local left_width = narrow and panel.width - 62 or 224
  local right_width = narrow and left_width or panel.width - 62 - left_width - T.spacing.md
  local split = content.add { type = "flow", direction = narrow and "vertical" or "horizontal" }
  Style.prop(split, "horizontal_spacing", T.spacing.md)
  Style.prop(split, "vertical_spacing", T.spacing.md)

  local left = split.add { type = "flow", direction = "vertical" }
  Style.prop(left, "vertical_spacing", T.spacing.xs)
  H.set_width(left, left_width)
  H.section(left, "side_menu_map_icon", "地图", nil, T.color.header_built)

  for _, preset in ipairs(props.presets or {}) do
    PresetRow.create(left, {
      name_id = "sf_map_preset_" .. preset.id,
      name = preset.name,
      selected = preset.id == props.selected_preset,
      enabled = props.is_admin and preset.id ~= props.selected_preset,
      width = left_width,
      tooltip = preset.name,
    })
  end

  local right = split.add { type = "flow", direction = "vertical" }
  Style.prop(right, "vertical_spacing", T.spacing.sm)
  Style.prop(right, "horizontally_stretchable", true)
  H.section(right, "search", "详情", nil, T.color.header_online)

  build_preview(right, props, right_width)

  H.info_row(right, "生成参数", "由 maps/<地图>.lua 的 map_gen_preset 决定")
  H.info_row(right, "重置范围", "所有星球 / 太空平台 / 玩家背包")

  H.label(right, "重置不可撤销。", {
    font = T.font.body,
    color = T.color.danger,
    width = right_width,
    wrap = true,
  })

  if props.confirm_preset then
    local warn = right.add { type = "frame", direction = "vertical" }
    Style.set(warn, Style.names.message_error)
    Style.pad(warn, T.spacing.sm)
    H.label(warn, "确认重置为「" .. tostring(props.confirm_preset_name) .. "」？", {
      font = T.font.bold,
      color = T.color.danger, width = right_width - 16, wrap = true,
    })
  end

  H.label(content, "若有管理员恶意重置，请在 CJS 游戏群举报。", {
    font = T.font.body,
    color = T.color.danger,
    width = panel.width - 62,
    wrap = true,
  })

  if props.confirm_preset then
    H.action_note(panel, "确认后倒计时 10 秒执行，期间可取消。")
    local buttons = action.add { type = "flow", direction = "horizontal" }
    buttons.style.horizontal_spacing = T.spacing.sm
    Buttons.secondary(buttons, "取消", "sf_map_abort", { enabled = props.is_admin })
    Buttons.danger(buttons, "确认重置", "sf_map_confirm", { enabled = props.is_admin })
    return
  end

  H.action_note(panel, "重置将清空所有星球与玩家背包，不可撤销。", T.color.danger)
  local buttons = action.add { type = "flow", direction = "horizontal" }
  buttons.style.horizontal_spacing = T.spacing.sm
  buttons.style.vertical_align = "center"
  local ack = buttons.add {
    type = "checkbox",
    name = "sf_map_ack",
    caption = "我确认",
    state = props.ack == true,
    enabled = props.is_admin,
  }
  Style.prop(ack, "font", T.font.body)

  Buttons.danger(buttons, "重置", "sf_map_reset", { enabled = props.is_admin and props.ack == true })
end

function Screen.refresh(player, panel, props)
  local progress = props.progress or {}
  local signature = table.concat({ panel.width, props.state, props.selected_preset,
    props.confirm_preset or "", tostring(props.ack), tostring(props.is_admin),
    props.countdown_seconds, progress.phase or "", progress.processed or 0, progress.total or 0 }, ":")
  if panel.content.tags.signature == signature then return end
  panel.content.tags = { signature = signature }
  panel.content.clear()
  panel.action.clear()
  if props.state == "running" or props.state == "countdown" then
    build_progress(panel, props)
  else
    build_idle(panel, props)
  end
end

Screen.build = Screen.refresh
Screen.resize = Screen.refresh

return Screen
