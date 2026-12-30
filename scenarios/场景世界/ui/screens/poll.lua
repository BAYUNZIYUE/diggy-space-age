--[[
投票面板：发起投票、查看进行中投票、投票/改票、查看结果。

界面每秒刷新倒计时；只有问题/选项/票数/状态变化时才重建控件，
避免正在输入的问题被每秒刷新清空。
]]--

local Config = require("config")
local Poll = require("poll_data")
local T = require("ui.tokens")
local Style = require("ui.style")
local H = require("ui.helpers")
local Buttons = require("ui.components.buttons")
local Panel = require("ui.components.panel")

local Screen = {}

Screen.id = "poll"
Screen.title = "[img=item/programmable-speaker] 投票"
Screen.title_color = T.color.header_online
Screen.width = 648
Screen.content_height = 560

local function content_width(panel)
  return math.max(260, panel.width - 62)
end

local function read_draft(panel)
  local form = panel.content.sf_poll_form
  if not form then return {} end
  local answers = {}
  for index = 1, Config.poll.max_options do
    answers[index] = form.sf_poll_answers["sf_poll_answer_" .. index].text
  end
  return { question = form.sf_poll_question.text, answers = answers }
end

local function signature(panel, props)
  local parts = {
    tostring(panel.width),
    tostring(props.is_admin == true),
    tostring(props.self_name or ""),
  }
  for _, poll in ipairs(props.polls or {}) do
    parts[#parts + 1] = tostring(poll.id)
    parts[#parts + 1] = tostring(poll.question or "")
    parts[#parts + 1] = tostring(poll.created_by or "")
    parts[#parts + 1] = tostring(poll.end_tick or 0)
    parts[#parts + 1] = Poll.is_open(poll) and "open" or "closed"
    parts[#parts + 1] = tostring(poll.voters and poll.voters[props.self_name] or 0)
    for _, option in ipairs(poll.options or {}) do
      parts[#parts + 1] = tostring(option.text or "")
      parts[#parts + 1] = tostring(option.votes or 0)
    end
  end
  return table.concat(parts, "\1")
end

local function build_form(panel, props, draft)
  local content = panel.content
  local width = content_width(panel)
  local inner = math.max(200, width - T.spacing.sm * 2)
  H.section(content, nil, "发起投票",
    string.format("每个玩家最多 %d 个进行中", Config.poll.max_open_per_player),
    T.color.header_player)

  local form = content.add { type = "frame", direction = "vertical", name = "sf_poll_form" }
  Style.set(form, Style.names.panel_deep)
  Style.pad(form, T.spacing.sm)
  Style.prop(form, "vertical_spacing", T.spacing.xs)
  H.set_width(form, width)

  H.label(form, "问题", { font = T.font.bold, color = T.color.text_primary })
  local question = form.add {
    type = "textfield",
    name = "sf_poll_question",
    text = draft.question or "",
    tooltip = string.format("最多 %d 个字", Config.poll.max_question_chars),
  }
  Style.size(question, inner, T.height.standard)

  H.label(form, "选项（至少填写 2 个）", {
    font = T.font.bold,
    color = T.color.text_primary,
  })

  local narrow = inner < 500
  local grid = form.add { type = "table", name = "sf_poll_answers", column_count = narrow and 2 or 4 }
  grid.style.horizontal_spacing = T.spacing.xs
  grid.style.vertical_spacing = T.spacing.xs
  local label_width = 42
  local option_width = narrow and math.max(120, inner - label_width - T.spacing.sm)
    or math.max(90, math.floor((inner - label_width * 2 - T.spacing.xs * 3) / 2))
  for index = 1, Config.poll.max_options do
    H.label(grid, "选项" .. index, {
      width = label_width,
      font = T.font.small,
      color = T.color.text_secondary,
    })
    local field = grid.add {
      type = "textfield",
      name = "sf_poll_answer_" .. index,
      text = draft.answers and draft.answers[index] or "",
      tooltip = string.format("最多 %d 个字；后两个可以留空", Config.poll.max_option_chars),
    }
    Style.size(field, option_width, T.height.standard)
  end

  local footer = form.add { type = "flow", direction = "horizontal" }
  footer.style.horizontal_spacing = T.spacing.sm
  footer.style.vertical_align = "center"
  Buttons.primary(footer, "发起投票", "sf_poll_create", { width = 120 })
  H.label(footer, string.format("持续 %d 分钟 · 可改票 · 结束后保留结果",
    math.max(1, math.floor(Config.poll.duration_ticks / 3600))), {
    width = math.max(120, inner - 128),
    font = T.font.small,
    color = T.color.text_secondary,
    wrap = true,
  })
  H.label(form, string.format("问题最多 %d 字，选项最多 %d 字；选项不能重复。",
    Config.poll.max_question_chars, Config.poll.max_option_chars), {
    font = T.font.small,
    color = T.color.text_secondary,
    width = inner,
    wrap = true,
  })
end

local function can_manage(poll, props)
  return props.is_admin == true or poll.created_by == props.self_name
end

local function build_time_label(header, poll)
  local remaining = Poll.remaining_seconds(poll)
  H.label(header, Poll.remaining_text(poll), {
    name = "sf_poll_time_" .. poll.id,
    width = 98,
    align = "right",
    font = T.font.small,
    color = remaining >= 0 and remaining <= 60 and T.color.danger or T.color.header_online,
  })
end

-- 进行中和已结束的投票共用标题、票数和管理操作。
local function build_card(parent, poll, props, width, open)
  local inner = math.max(180, width - T.spacing.sm * 2)
  local card = parent.add { type = "frame", direction = "vertical", name = "sf_poll_card_" .. poll.id }
  Style.set(card, Style.names.panel_deep)
  Style.pad(card, T.spacing.sm)
  Style.prop(card, "vertical_spacing", T.spacing.xs)
  H.set_width(card, width)

  local header = card.add { type = "flow", direction = "horizontal", name = "sf_poll_header" }
  header.style.horizontally_stretchable = true
  header.style.vertical_align = "center"
  H.label(header, "#" .. poll.id .. "  " .. poll.question, {
    font = T.font.bold,
    color = open and T.color.accent or T.color.text_primary,
    stretch = true,
    wrap = true,
  })
  if open then
    build_time_label(header, poll)
  else
    H.label(header, "已结束", { width = 72, align = "right", font = T.font.small, color = T.color.text_secondary })
  end
  H.label(card, string.format("由 %s 发起 · %d 人已投", poll.created_by,
    Poll.voter_count(poll)), {
    font = T.font.small,
    color = T.color.text_secondary,
  })

  local my_vote = poll.voters and poll.voters[props.self_name]
  local total_votes = Poll.total_votes(poll)
  local best = 0
  if not open then
    for _, option in ipairs(poll.options) do best = math.max(best, option.votes or 0) end
  end
  for index, option in ipairs(poll.options) do
    local votes = option.votes or 0
    local percent = total_votes > 0 and math.floor(votes * 100 / total_votes + 0.5) or 0
    local caption = string.format("%s    %d 票（%d%%）", option.text, votes, percent)
    if open then
      local selected = my_vote == index
      local button = H.button(card, (selected and "已投 · " or "") .. caption, "sf_poll_vote_" .. poll.id .. "_" .. index, {
        width = inner, height = T.height.compact, align = "left",
        font = selected and T.font.bold or T.font.body, toggled = selected,
        tooltip = selected and "这是你当前的选项；点其他选项可改票" or "点击投票",
      })
      button.style.left_padding = T.spacing.sm
    else
      local leading = best > 0 and votes == best
      H.label(card, (leading and "领先 · " or "") .. caption, {
        width = inner, wrap = true,
        font = leading and T.font.bold or T.font.body,
        color = leading and T.color.success or T.color.text_primary,
      })
    end
  end

  local footer = card.add { type = "flow", direction = "horizontal" }
  footer.style.horizontally_stretchable = true
  footer.style.vertical_align = "center"
  H.label(footer, string.format("共 %d 票", total_votes), {
    font = T.font.small,
    color = T.color.text_secondary,
    stretch = true,
  })
  if can_manage(poll, props) then
    Buttons.secondary(footer, "删除", "sf_poll_delete_" .. poll.id, {
      width = 64,
      height = T.height.compact,
    })
  end
end

local function build_list(panel, props)
  local content = panel.content
  local width = content_width(panel)
  local open, closed = {}, {}
  for _, poll in ipairs(props.polls or {}) do
    if Poll.is_open(poll) then
      open[#open + 1] = poll
    else
      closed[#closed + 1] = poll
    end
  end

  H.section(content, nil, "进行中", string.format("%d / %d", #open, Config.poll.max_open),
    T.color.header_online)
  if #open == 0 then
    H.empty_state(content, "side_menu_players_icon", "暂无进行中的投票，先发起一个吧。", 84)
  else
    for _, poll in ipairs(open) do
      build_card(content, poll, props, width, true)
    end
  end

  H.section(content, nil, "已结束", string.format("最近 %d 条", #closed),
    T.color.text_secondary)
  if #closed == 0 then
    H.label(content, "暂无已结束的投票。", {
      font = T.font.body,
      color = T.color.text_secondary,
    })
  else
    for _, poll in ipairs(closed) do
      build_card(content, poll, props, width, false)
    end
  end
end

local function update_countdowns(panel, props)
  for _, poll in ipairs(props.polls or {}) do
    if Poll.is_open(poll) then
      local card = panel.content["sf_poll_card_" .. poll.id]
      local label = card.sf_poll_header["sf_poll_time_" .. poll.id]
      if label and label.valid then
        local text = Poll.remaining_text(poll)
        if label.caption ~= text then label.caption = text end
        local remaining = Poll.remaining_seconds(poll)
        Style.color(label, remaining >= 0 and remaining <= 60 and T.color.danger or T.color.header_online)
      end
    end
  end
end

function Screen.refresh(player, panel, props)
  panel.action.visible = false
  local sig = signature(panel, props)
  if panel.content.tags.poll_signature ~= sig then
    local draft = read_draft(panel)
    panel.content.clear()
    panel.content.tags = { poll_signature = sig }
    build_form(panel, props, draft)
    build_list(panel, props)
  else
    update_countdowns(panel, props)
  end
end

Screen.build = Screen.refresh
Screen.resize = Screen.refresh

function Screen.on_click(player, event)
  local element = event.element
  if not element or not element.valid or type(element.name) ~= "string" then return false end
  local frame = Panel.get(player)
  if not frame or not frame.valid or frame.tags.panel_id ~= "poll" then return false end
  local panel = Panel.parts(frame)
  local name = element.name

  if name == "sf_poll_create" then
    local draft = read_draft(panel)
    local ok, message = Poll.create(draft.question, draft.answers, player)
    if not ok then
      player.print("[投票] " .. tostring(message))
      return true
    end
    -- 提交成功后立即重建列表，这次不继承旧表单。
    panel.content.sf_poll_form.destroy()
    return true, true
  end

  local poll_id, option_index = name:match("^sf_poll_vote_(%d+)_(%d+)$")
  if poll_id then
    local ok, message = Poll.vote(player, tonumber(poll_id), tonumber(option_index))
    if not ok then
      player.print("[投票] " .. tostring(message))
      return true
    end
    return true, true
  end

  poll_id = name:match("^sf_poll_delete_(%d+)$")
  if poll_id then
    local ok, message = Poll.delete(tonumber(poll_id), player)
    if not ok then
      player.print("[投票] " .. tostring(message))
      return true
    end
    return true, true
  end

  return false
end

return Screen
