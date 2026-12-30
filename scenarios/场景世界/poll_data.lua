--[[
投票数据与逻辑。

- 数据保存在 storage.polls，跨地图重置保留。
- 每票按玩家名记录，可改票。
- 每个玩家同时只能发起 1 个进行中的投票；全场最多 5 个进行中投票。
- 投票默认持续 5 分钟，结束后保留在列表里，发起者或管理员可删除。
]]--

local Config = require("config")

local Poll = {}

local function ensure()
  storage.polls = storage.polls or { next_id = 1, list = {} }
  storage.polls.list = storage.polls.list or {}
  storage.polls.next_id = storage.polls.next_id or 1
end

local function trim(text)
  return (tostring(text or ""):match("^%s*(.-)%s*$"))
end

-- 按 UTF-8 字符计数，避免把中文按字节算成三个字。
local function char_count(text)
  local count = 0
  for _ in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    count = count + 1
  end
  return count
end

function Poll.ensure()
  ensure()
end

function Poll.list()
  ensure()
  return storage.polls.list
end

function Poll.get(poll_id)
  ensure()
  for _, poll in ipairs(storage.polls.list) do
    if poll.id == poll_id then
      return poll
    end
  end
  return nil
end

function Poll.is_open(poll)
  return poll ~= nil and (poll.end_tick == -1 or game.tick < poll.end_tick)
end

function Poll.remaining_seconds(poll)
  if not poll or poll.end_tick == -1 then
    return -1
  end
  return math.max(0, math.ceil((poll.end_tick - game.tick) / 60))
end

function Poll.remaining_text(poll)
  local seconds = Poll.remaining_seconds(poll)
  if seconds < 0 then
    return "永久"
  end
  if seconds == 0 then
    return "已结束"
  end
  local minutes = math.floor(seconds / 60)
  seconds = seconds % 60
  return string.format("%d分%02d秒", minutes, seconds)
end

function Poll.voter_count(poll)
  local count = 0
  for _ in pairs(poll.voters or {}) do
    count = count + 1
  end
  return count
end

function Poll.total_votes(poll)
  local count = 0
  for _, option in ipairs(poll.options or {}) do
    count = count + (option.votes or 0)
  end
  return count
end

function Poll.can_manage(poll, player)
  return poll ~= nil and player ~= nil
    and (player.admin == true or poll.created_by == player.name)
end

function Poll.create(question, answers, player)
  ensure()
  question = trim(question)
  if question == "" then
    return false, "问题不能为空。"
  end
  if char_count(question) > Config.poll.max_question_chars then
    return false, string.format("问题最多 %d 个字。", Config.poll.max_question_chars)
  end

  local options = {}
  local seen = {}
  for index = 1, Config.poll.max_options do
    local text = trim(answers and answers[index])
    if text ~= "" then
      if char_count(text) > Config.poll.max_option_chars then
        return false, string.format("每个选项最多 %d 个字。", Config.poll.max_option_chars)
      end
      local key = string.lower(text)
      if seen[key] then
        return false, "选项不能重复。"
      end
      seen[key] = true
      options[#options + 1] = text
    end
  end
  if #options < 2 then
    return false, "至少需要两个非空选项。"
  end

  local open_count = 0
  local mine = 0
  for _, poll in ipairs(Poll.list()) do
    if Poll.is_open(poll) then
      open_count = open_count + 1
      if poll.created_by == player.name then
        mine = mine + 1
      end
    end
  end
  if open_count >= Config.poll.max_open then
    return false, "进行中的投票太多，请等现有投票结束。"
  end
  if mine >= Config.poll.max_open_per_player then
    return false, "你已有一个进行中的投票。"
  end

  local id = storage.polls.next_id
  storage.polls.next_id = id + 1
  local poll = {
    id = id,
    question = question,
    created_by = player.name,
    created_tick = game.tick,
    end_tick = game.tick + Config.poll.duration_ticks,
    options = {},
    voters = {},
    announced = false,
  }
  for _, text in ipairs(options) do
    poll.options[#poll.options + 1] = { text = text, votes = 0 }
  end
  table.insert(storage.polls.list, 1, poll)

  while #storage.polls.list > Config.poll.max_records do
    local removed = false
    for index = #storage.polls.list, 1, -1 do
      local item = storage.polls.list[index]
      if not Poll.is_open(item) then
        table.remove(storage.polls.list, index)
        removed = true
        break
      end
    end
    if not removed then
      break
    end
  end

  game.print("[投票] " .. player.name .. " 发起了投票 #" .. id .. "：" .. question)
  if Poll.on_created then Poll.on_created(poll) end
  return true, poll
end

function Poll.vote(player, poll_id, option_index)
  ensure()
  local poll = Poll.get(poll_id)
  if not poll then
    return false, "投票不存在。"
  end
  if not Poll.is_open(poll) then
    return false, "投票已结束。"
  end
  local option = poll.options[option_index]
  if not option then
    return false, "选项不存在。"
  end

  local previous = poll.voters[player.name]
  if previous == option_index then
    return false, "你已经投过这个选项。"
  end
  if previous and poll.options[previous] then
    poll.options[previous].votes = math.max(0, poll.options[previous].votes - 1)
  end
  option.votes = (option.votes or 0) + 1
  poll.voters[player.name] = option_index
  if Poll.on_voted then Poll.on_voted(player) end
  return true
end

function Poll.delete(poll_id, player)
  ensure()
  for index, poll in ipairs(storage.polls.list) do
    if poll.id == poll_id then
      if player and not Poll.can_manage(poll, player) then
        return false, "只有发起者或管理员可以删除这个投票。"
      end
      table.remove(storage.polls.list, index)
      if Poll.on_deleted then Poll.on_deleted(poll.id) end
      return true, poll
    end
  end
  return false, "投票不存在。"
end

function Poll.tick()
  ensure()
  for _, poll in ipairs(storage.polls.list) do
    if not poll.announced and poll.end_tick ~= -1 and game.tick >= poll.end_tick then
      poll.announced = true
      local parts = {}
      for _, option in ipairs(poll.options) do
        parts[#parts + 1] = option.text .. "：" .. option.votes .. " 票"
      end
      game.print("[投票] #" .. poll.id .. " 已结束：" .. poll.question
        .. " — " .. table.concat(parts, " / "))
    end
  end
end

return Poll
