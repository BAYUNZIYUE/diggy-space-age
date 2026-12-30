-- 只读本局统计，历史榜单直接使用达成时的快照。
local rules = require("config").score
local Contribution = {}

-- 以引擎累计在线时间之差计时。离线不跳时，同一刻重复结算也不重复加时。
function Contribution.sample(entry, player, max_delta)
  local online = math.max(0, player.online_time - entry.online_baseline)
  local delta = math.min(max_delta, online - (entry.online_ticks or 0))
  local previous = entry.last_afk
  entry.online_ticks, entry.last_afk = online, player.afk_time
  if delta <= 0 or not player.connected or not player.character
      or player.controller_type == defines.controllers.spectator then return end

  -- 跨过五分钟只扣超出的部分。刚恢复操作时，估算上次采样至最后动作之间的挂机段。
  local afk = player.afk_time
  local idle = math.min(delta, math.max(0, afk - rules.afk_after))
  if previous and afk < delta then
    local before = delta - afk
    idle = math.min(before, math.max(0, previous + before - rules.afk_after))
  end
  entry.active_ticks = (entry.active_ticks or 0) + delta - idle
  entry.afk_ticks = (entry.afk_ticks or 0) + idle
end

-- 全员参与分母，含离线和未满门槛的玩家。没有数据的项目不占权重。
function Contribution.calculate(entries)
  local totals, weight = {}, 0
  for _, item in ipairs(rules.weights) do
    local field, total = item[1], 0
    for _, entry in pairs(entries) do total = total + (entry[field] or 0) end
    totals[field] = total
    if total > 0 then weight = weight + item[2] end
  end

  local remainders, assigned = {}, 0
  for name, entry in pairs(entries) do
    local shares, points = {}, 0
    for _, item in ipairs(rules.weights) do
      local field = item[1]
      local share = totals[field] > 0 and item[2] / weight * ((entry[field] or 0) / totals[field]) or 0
      shares[field] = share
      points = points + share * rules.pool
    end
    entry.shares, entry.score = shares, math.floor(points)
    assigned = assigned + entry.score
    remainders[#remainders+1] = {name=name, fraction=points-entry.score}
  end
  if weight == 0 or assigned == rules.pool then return end
  -- 最大余数法补齐整分，余数相同时按玩家 ID 决定顺序。
  table.sort(remainders, function(a,b)
    if a.fraction ~= b.fraction then return a.fraction > b.fraction end
    return a.name < b.name
  end)
  for i=1,rules.pool-assigned do
    local entry = entries[remainders[i].name]
    entry.score = entry.score + 1
  end
end

return Contribution
