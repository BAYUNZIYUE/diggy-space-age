--[[
原版样式名常量 + 容错赋值。

真实样式名取自 Factorio 2.1.25 `--dump-data` 的 `gui-style.default`。
字体名取自同一次 dump 的 `font`。

实测结论（2026-12-02，Factorio 2.1.25）：
1. 直接改 element.style.font_color 不会污染同类控件，两个默认 button 互不影响。
   因此颜色可以直接写在元素 style 上，不需要“唯一 style 名”兜底。
2. 运行时 element.style.name = "唯一名" 不可用（Unknown style），规范里的该兜底方案不采用。
3. table 的 draw_horizontal_lines / draw_vertical_lines / draw_horizontal_line_after_headers /
   column_alignments / vertical_centering 在 LuaStyle 上不存在或只读，
   表格线/列对齐改为逐单元格 label 设置 + line 分隔。
4. tab.badge_text、minimap、empty-widget、富文本图标均可用。
]]--

local Style = {}

Style.names = {
  -- 外框 / 容器
  panel_outer = "frame",                         -- 原版默认窗口外框（深色）
  panel_outer_fallback = "non_draggable_frame",  -- frame 的派生样式
  panel_deep = "deep_frame_in_shallow_frame",    -- 内凹深色分区
  panel_inside = "inside_shallow_frame",         -- 浅色内框
  panel_shallow = "shallow_frame",               -- 浅色外框

  -- 标题 / 分组
  title_label = "heading_2_label",               -- 原版 H2 标题 label
  title_frame = "subheader_frame",               -- 原版分组标题条 frame
  section_label = "subheader_label",             -- 原版分组标题 label
  caption_label = "caption_label",               -- 原版说明标题 label

  -- 按钮
  close_button = "close_button",                 -- 原版窗口右上角关闭按钮
  button = "button",                             -- 原版标准按钮
  button_primary = "green_button",               -- 原版绿色主按钮
  button_secondary = "dialog_button",            -- 原版对话框次要按钮
  button_danger = "red_button",                  -- 原版红色危险按钮
  button_select = "frame_button",               -- dark normal + vanilla pressed/selected faces
  button_icon = "tool_button",                   -- 原版工具栏图标按钮

  -- 内容
  content_scroll = "scroll_pane",                -- 原版滚动区
  content_scroll_deep = "deep_scroll_pane",      -- 深色滚动区
  table = "table",                               -- 原版表格
  table_bordered = "bordered_table",             -- 带边框表格
  tabbed = "tabbed_pane",                        -- 原版 tab 容器
  tab = "tab",                                   -- 原版 tab
  dropdown = "dropdown",                         -- 原版下拉框
  progress = "progressbar",                      -- 原版进度条
  minimap = "minimap",                           -- 原版小地图
  separator = "line",                            -- 原版分隔线
  separator_dark = "dark_line",                  -- 原版深色分隔线

  -- 文字
  label = "label",
  label_bold = "bold_label",
  label_semibold = "semibold_label",
  label_muted = "grey_label",
  label_info = "info_label",
  label_danger = "red_label",
  label_success = "green_label",
  label_accent = "orange_label",

  -- 消息框
  message_info = "neutral_message_frame",
  message_success = "positive_message_frame",
  message_error = "negative_message_frame",
}

local warned = {}

--- 容错设置样式：目标样式 → 兜底样式 → 不设置。
--- @param element LuaGuiElement
--- @param name string|nil
--- @param fallback string|nil
--- @return boolean
function Style.set(element, name, fallback)
  if not element or not element.valid then
    return false
  end

  local candidates = { name, fallback }
  for _, candidate in ipairs(candidates) do
    if candidate then
      local ok = pcall(function()
        element.style = candidate
      end)
      if ok then
        return true
      end
    end
  end

  if name and not warned[name] then
    warned[name] = true
    log("[ui/style] 样式不可用，已保留默认样式：" .. tostring(name))
  end
  return false
end

--- 容错写 LuaStyle 属性。
function Style.prop(element, property, value)
  if not element or not element.valid then
    return false
  end
  return pcall(function()
    element.style[property] = value
  end)
end

--- 内边距：优先 padding，失败则写四边。
function Style.pad(element, all, vertical, horizontal)
  if Style.prop(element, "padding", all) then
    return true
  end
  Style.prop(element, "top_padding", vertical or all)
  Style.prop(element, "bottom_padding", vertical or all)
  Style.prop(element, "left_padding", horizontal or all)
  Style.prop(element, "right_padding", horizontal or all)
  return true
end

--- 固定宽高。
function Style.size(element, width, height)
  if width then
    Style.prop(element, "minimal_width", width)
    Style.prop(element, "maximal_width", width)
  end
  if height then
    Style.prop(element, "minimal_height", height)
    Style.prop(element, "maximal_height", height)
  end
end

--- 文字颜色。
function Style.color(element, color)
  if color then
    Style.prop(element, "font_color", color)
  end
end

return Style
