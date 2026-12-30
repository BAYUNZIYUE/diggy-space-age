-- 公共收益面板。地图仅提供额外收益与说明。
local T = require("ui.tokens")
local H = require("ui.helpers")
local Maps = require("maps.init")
local Research = require("research_income")
local Economy = require("economy")
local Market = require("market")

local Screen = {
  title = "[img=item/coin] 金币收益",
  title_color = T.color.gold,
  width = 648,
  content_height = 500,
}

local function time_text(hours)
  local total_minutes = math.floor((hours or 0) * 60)
  local h = math.floor(total_minutes / 60)
  local m = total_minutes % 60
  return string.format("%d 小时 %d 分", h, m)
end

local function next_text(current, upcoming)
  if upcoming <= current then return "已达上限" end
  local minutes = math.max(1, math.ceil(Economy.hours_to_next_income_step() * 60))
  return string.format("约 %d 分钟后", minutes)
end

local function countdown(interval)
  local seconds = math.ceil((interval - (game.tick - storage.run.start_tick) % interval) / 60)
  return string.format("%d 分 %02d 秒", math.floor(seconds / 60), seconds % 60)
end

function Screen.build(player, panel)
  panel.content.clear()
  panel.action.clear()
  local width = panel.width - 62
  local cfg = Maps.active().economy or {}
  local function row(name,title)
    H.info_row(panel.content, title, "", {name = name, label_width = 195})
  end
  H.section(panel.content, "item/coin", "每分钟收益", nil, T.color.header_coins)
  row("sf_income_per_minute","个人实得")
  row("sf_income_standard","分配前 / 活跃时")
  row("sf_income_players","有效玩家 / 阵营在线")
  row("sf_income_factor","个人发放比例")
  row("sf_income_total","阵营每分钟")
  local rules = cfg.multiplayer == false and "每人全额领取。" or
    (cfg.share_rule or "前 12 金不分摊，超出部分除以有效人数的平方根，向下取整。")
  if cfg.afk_penalty ~= false then rules = rules.."挂机 10 分钟减半，15 分钟暂停。" end
  H.label(panel.content,rules,{color=T.color.text_secondary,width=width,wrap=true})
  if cfg.extra_income then
    H.section(panel.content,"side_menu_map_icon",cfg.extra_title or "地图收益",nil,T.color.header_kills)
    if cfg.extra_detail then row("sf_income_size","计算方式") end
    row("sf_income_map",cfg.extra_title or "地图收益")
  end
  if cfg.time_income ~= false then
    H.section(panel.content,"utility/clock","时间收益",nil,T.color.header_online)
    row("sf_income_hours","本局时间")
    row("sf_income_framework","时间工资")
    row("sf_income_next","下一档")
  end
  if cfg.research_income then
    H.section(panel.content,"item/lab","科技收益","完成 / 总数 · 金/分钟",T.color.header_built)
    for i,tier in ipairs(Research.tiers) do row("sf_tier_"..i,tier[1]) end
    row("sf_research","科技合计 / 上限")
  end
  local raid=Maps.active().raid
  if cfg.kill_income or (raid and raid.enabled) then
    local detail=cfg.kill_income and "自然敌人 ×"..(cfg.kill_multiplier or 1) or ""
    if raid and raid.enabled then detail=detail.."  突袭单独计奖" end
    H.section(panel.content,"item/coin","击杀奖励",detail,T.color.header_kills)
    row("sf_kills_split","个人击杀 / 公共分配")
    row("sf_kills_total","个人 / 全场累计应得")
  end
  H.section(panel.content,"item/coin","本局收支",nil,T.color.gold)
  row("sf_income_received","本局累计到账")
  row("sf_income_coin","背包金币")
  row("sf_income_pending","待补发")
  row("sf_income_pay","下次发放")
  row("sf_income_market","市场换货")
  row("sf_spend","个人消费")
  local labels = "市场 / 刷新"
  for _,entry in ipairs(cfg.spend_detail or {}) do labels = labels.." / "..entry[1] end
  row("sf_detail",labels)
  row("sf_flow","全场发行 / 回收")
  row("sf_ratio","净发行 / 回收率")
  Screen.refresh(player,panel)
  H.label(panel.content, "离线不计收益。仅补发在线时背包放不下的金币，重置后清零。", {
    color = T.color.text_secondary,
    width = width,
    wrap = true,
  })
end

function Screen.refresh(player, panel)
  local state = Economy.state(player)
  local cfg = Maps.active().economy or {}
  local function update(name, text)
    local row = panel.content[name .. "_row"]
    local label = row and row[name]
    if label and label.caption ~= text then
      label.caption = text
    end
  end
  local run=storage.run
  local raid=Maps.active().raid
  if cfg.kill_income or (raid and raid.enabled) then
    local kills = run.kill_income or {direct={},shared={},total=0}
    local direct, shared = kills.direct[player.index] or 0, kills.shared[player.index] or 0
    update("sf_kills_split",direct.." / "..shared)
    update("sf_kills_total",(direct+shared).." / "..kills.total)
  end
  local row=(run.spent or {})[player.index] or {}
  local issued,sink=run.issued or 0,run.sink or 0
  update("sf_spend",tostring(row.total or 0))
  local detail = (row.market or 0).." / "..(row.refresh or 0)
  for _,entry in ipairs(cfg.spend_detail or {}) do detail = detail.." / "..(row[entry[2]] or 0) end
  update("sf_detail",detail)
  update("sf_flow",issued.." / "..sink)
  update("sf_ratio",(issued-sink).." / "..(issued>0 and string.format("%.1f%%",100*sink/issued) or "—"))
  update("sf_income_standard",string.format("%.2f / %d 金每分钟",state.standard,state.full_rate))
  update("sf_income_players",state.recipients.." / "..#player.force.connected_players)
  update("sf_income_factor",string.format("%.0f%%",Economy.activity(player)*100))
  if cfg.extra_detail then update("sf_income_size",cfg.extra_detail()) end
  if cfg.extra_income then update("sf_income_map","+"..state.map_income_per_minute.." 金币/分钟/人") end
  if cfg.time_income ~= false then
    update("sf_income_hours",time_text(Economy.hours_played()))
    update("sf_income_framework","+"..state.time.." 金币/分钟/人")
    local upcoming = Economy.next_hour_income()
    update("sf_income_next","+"..upcoming.." 金币/分钟/人 · "..next_text(state.time, upcoming))
  end
  if cfg.research_income then
    local data = Research.get(player.force)
    for i,tier in ipairs(Research.tiers) do
      local n = data.counts[i] or 0
      local count = i == 16 and n.." 级" or n.." / "..(data.totals[i] or 0)
      update("sf_tier_"..i,string.format("%s   ·   +%.2f",count,n*tier[2]*math.max(0,cfg.research_multiplier or 1)/100))
    end
    update("sf_research",string.format("%.2f / %d 金每分钟",state.research,Research.cap))
  end
  update("sf_income_per_minute",string.format("+%d 金币/分钟/人",state.income_per_minute))
  update("sf_income_total", string.format("+%d 金币/分钟", state.total_rate))
  update("sf_income_received", tostring(state.received))
  update("sf_income_coin", tostring(state.coin_count or 0))
  update("sf_income_pending", tostring(state.pending))
  update("sf_income_pay", countdown(3600))
  update("sf_income_market", countdown(Market.refresh_ticks))
end

Screen.resize = Screen.build

return Screen
