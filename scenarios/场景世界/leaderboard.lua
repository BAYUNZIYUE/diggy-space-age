--[[
排行榜：3 类里程碑 × maps/ 注册表中的地图，跨地图重置保留。

数据位置：存档内的 storage.lb（不是场景目录里的文件）。
  storage.lb[preset_id][category_id].records
每条记录是某一代 run 的达成成绩：
  ticks / achieved_tick / run_id / preset_id / players(达成时按 top_players 截取的得分快照)
每个子榜按用时升序、达成 tick 升序，最多保留 66 条。

删除记录：管理员用 /dlc_lb_list、/dlc_lb_delete、/dlc_lb_clear 命令，
不要修改场景 Lua 文件来删除已有存档中的记录。
]]--

local Config = require("config")
local LB = {}

-- 排行榜选项由各玩家的 HUD 保存，这里只管理跨局记录。
local function buckets(preset_id)
  storage.lb = storage.lb or {}
  storage.lb[preset_id] = storage.lb[preset_id] or {}
  return storage.lb[preset_id]
end

function LB.get_records(preset_id, category_id)
  local bucket = buckets(preset_id)
  bucket[category_id] = bucket[category_id] or {}
  local category = bucket[category_id]

  -- 兼容设计文档早期结构 { best=..., history=... }，避免旧存档记录被当成空。
  if not category.records then
    if category.history then
      category.records = category.history
    elseif category.best then
      category.records = { category.best }
    else
      category.records = {}
    end
  end
  return category.records
end

--- 删除某地图/里程碑的第 rank 条记录。只改存档内的 storage.lb。
function LB.delete_record(preset_id, category_id, rank)
  if not Config.preset_by_id[preset_id] or not Config.category_by_id[category_id] then
    return false
  end
  local records = LB.get_records(preset_id, category_id)
  rank = tonumber(rank)
  if not rank or rank < 1 or rank > #records or rank % 1 ~= 0 then
    return false
  end
  table.remove(records, rank)
  if LB.on_record_changed then LB.on_record_changed(preset_id) end
  return true
end

--- 清理低于里程碑入榜门槛的历史记录，返回删除条数。
function LB.purge_below_gate()
  local removed = 0
  local changed = {}
  for _, preset in ipairs(Config.presets) do
    local removed_here = 0
    for _, category in ipairs(Config.categories) do
      local records = LB.get_records(preset.id, category.id)
      local min_ticks = Config.leaderboard.min_ticks[category.id] or 0
      for index = #records, 1, -1 do
        if (records[index].ticks or 0) < min_ticks then
          table.remove(records, index)
          removed = removed + 1
          removed_here = removed_here + 1
        end
      end
    end
    if removed_here > 0 then
      changed[preset.id] = true
    end
  end

  if LB.on_record_changed then
    for preset_id in pairs(changed) do
      LB.on_record_changed(preset_id)
    end
  end
  return removed
end

--- 清空某地图/里程碑的全部记录。
function LB.clear(preset_id, category_id)
  if not Config.preset_by_id[preset_id] or not Config.category_by_id[category_id] then
    return false
  end
  buckets(preset_id)[category_id] = { records = {} }
  if LB.on_record_changed then LB.on_record_changed(preset_id) end
  return true
end

function LB.record(category_id, achieved_tick, run, players, recorded_limit)
  if not run or not run.active then
    return false
  end
  if not Config.category_by_id[category_id] then
    return false
  end

  local preset_id = run.preset_id or Config.presets[1].id
  local records = LB.get_records(preset_id, category_id)

  for _, existing in ipairs(records) do
    if existing.run_id == run.id then
      return false
    end
  end

  records[#records + 1] = {
    ticks = math.max(0, achieved_tick - run.start_tick),
    achieved_tick = achieved_tick,
    run_id = run.id,
    preset_id = preset_id,
    players = players or {},
    recorded_limit = recorded_limit,
  }

  table.sort(records, function(a, b)
    if a.ticks ~= b.ticks then
      return a.ticks < b.ticks
    end
    if a.achieved_tick ~= b.achieved_tick then
      return a.achieved_tick < b.achieved_tick
    end
    return (a.run_id or 0) < (b.run_id or 0)
  end)

  local displayed = true
  while #records > Config.leaderboard.max_records do
    local removed = table.remove(records)
    if removed.run_id == run.id then displayed = false end
  end

  if displayed and LB.on_record_changed then LB.on_record_changed(preset_id) end
  return true
end

-- 仅给已导入、用时和前缀名单完全相同的原档追加指定的备份名次。
local function supplement(record, item)
  local limit = item.recorded_limit
  if not limit or not item.players or #item.players <= limit or record.run_id ~= 0
      or record.ticks ~= item.ticks or #(record.players or {}) ~= limit then return false end
  for i=1,limit do
    if record.players[i].name ~= item.players[i].name then return false end
  end
  for i, source in ipairs(item.players) do
    local saved = record.players[i] or {}
    for key, value in pairs(table.deepcopy(source)) do
      if saved[key] == nil then saved[key] = value end
    end
    record.players[i] = saved
  end
  record.recorded_limit = limit
  record.achieved_tick = item.achieved_tick or record.achieved_tick
  return true
end

-- 0 代保留给原档成绩，不占用新场景从 1 开始的局号。
function LB.seed()
  storage.lb_imported = storage.lb_imported or {}
  for _, map in ipairs(Config.presets) do
    local imported = storage.lb_imported[map.id]
    if map.initial_records then
      for _, category in ipairs(Config.categories) do
        local item = map.initial_records[category.id]
        if item and (not imported or item.recorded_limit) then
          -- 原档有统计时一并保留。存档使用独立副本，兼容只有有序名单的历史成绩。
          local players = {}
          if item.players then
            players = table.deepcopy(item.players)
          else
            for i, id in ipairs(item.ids) do players[i] = {name=id} end
          end
          local duplicate = imported
          for _, old in ipairs(LB.get_records(map.id, category.id)) do
            if supplement(old, item) then
              duplicate = true
              if LB.on_record_changed then LB.on_record_changed(map.id) end
              break
            end
            if old.ticks == item.ticks and #(old.players or {}) == #players then
              local same = true
              for i, player in ipairs(players) do
                if old.players[i].name ~= player.name then same = false break end
              end
              if same then duplicate = true break end
            end
          end
          if not duplicate then
            local achieved = item.achieved_tick or item.ticks
            LB.record(category.id, achieved, {active=true, id=0, start_tick=achieved-item.ticks, preset_id=map.id}, players, item.recorded_limit)
          end
        end
      end
      storage.lb_imported[map.id] = true
    end
  end
end

return LB
