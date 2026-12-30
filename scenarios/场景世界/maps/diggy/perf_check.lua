-- Diggy M7 压力与性能专项：跨 512/2048 无硬边界、1024 格多 chunk 队列与分帧预算。
local Event = require("utils.event")
local Reset = require("reset")
local Rules = require("maps.diggy.rules")
local State = require("maps.diggy.state")
local Frontier = require("maps.diggy.frontier")

local stage = 0
local stage_tick = 0
local run_before = 0
local perf = nil

local function logf(text)
  log("[diggy-perf] " .. text)
end

local function wait_or_fail()
  if game.tick - stage_tick > 7200 then error("Diggy 性能检查超时 stage=" .. tostring(stage), 0) end
end

local function open_step(state, surface, x, y)
  local ss = state.surfaces[surface.name]
  if State.is_opened(ss, x, y) then return false end
  if State.cover_count(ss, x, y) == 0 then
    assert(Frontier.make_wall(surface, x, y), "远距推进无法创建前沿覆盖：" .. x .. "," .. y)
  end
  local covers = State.cover_count(ss, x, y)
  assert(covers > 0, "远距推进缺少可挖覆盖：" .. x .. "," .. y)
  for i = 1, covers do
    local result = Frontier.dig_tile(surface, x, y, "test")
    assert(result == (i < covers and "cover" or "queued"), "远距推进 dig_tile 返回异常：" .. tostring(result))
  end
  Frontier.flush()
  assert(State.is_opened(ss, x, y), "远距推进后目标格未首开：" .. x .. "," .. y)
  local tile = surface.get_tile(x, y)
  assert(tile.valid and tile.name ~= "out-of-map", "远距推进后目标格仍是虚空：" .. x .. "," .. y)
  return true
end

local function run_boundaries(state)
  local surface = game.surfaces.nauvis
  local ss = state.surfaces.nauvis
  local before = {}
  local function corridor(x0, x1, y, label)
    logf("phase boundary-start label=" .. label)
    local opened = 0
    for x = x0, x1 do
      if open_step(state, surface, x, y) then opened = opened + 1 end
      assert(State.is_opened(ss, x, y), label .. " 连续推进中断于 " .. x .. "," .. y)
      assert(surface.get_tile(x, y).name ~= "out-of-map", label .. " 推进格仍是虚空 " .. x .. "," .. y)
    end
    assert(opened > 0, label .. " 未实际新开任何格")
    logf(string.format("boundary %s opened=%d range=%d..%d y=%d", label, opened, x0, x1, y))
  end
  corridor(500, 520, 700, "cross-512")
  corridor(2035, 2055, 700, "cross-2048")
  logf("phase boundary-done")
  return before
end

local function start_queue(state)
  local surface = game.surfaces.nauvis
  local ss = state.surfaces.nauvis
  local base_x, base_y, size = 2512, 2512, 32
  local chunk_keys = {}
  for cy = 78, 79 do
    for cx = 78, 79 do chunk_keys[#chunk_keys + 1] = State.chunk_key(cx, cy) end
  end
  for _, key in ipairs(chunk_keys) do
    assert(not ss.built_chunks[key], "性能测试目标 chunk 已提前生成：" .. key)
  end
  logf("phase build-start")
  local before_opens = ss.stats.first_opens
  local queued = 0
  for y = base_y, base_y + size - 1 do
    for x = base_x, base_x + size - 1 do
      assert(Frontier.make_wall(surface, x, y), "性能测试墙创建失败：" .. x .. "," .. y)
      local covers = State.cover_count(ss, x, y)
      assert(covers > 0, "性能测试墙覆盖为空：" .. x .. "," .. y)
      for i = 1, covers do
        local result = Frontier.dig_tile(surface, x, y, "test")
        assert(result == (i < covers and "cover" or "queued"), "性能测试队列登记失败：" .. tostring(result))
        queued = queued + 1
      end
    end
  end
  assert(#state.jobs.digs == queued and queued >= 1000, "性能测试操作队列不足 1000：" .. queued)
  for _, key in ipairs(chunk_keys) do
    assert(ss.built_chunks[key], "性能测试未登记目标多 chunk：" .. key)
  end
  local generated = 0
  for cx = 78, 79 do
    for cy = 78, 79 do
      if surface.is_chunk_generated({ cx, cy }) then generated = generated + 1 end
    end
  end
  assert(generated == 4, "性能测试未生成 4 个目标 chunk：" .. generated)
  logf(string.format("build tiles=%d chunks=%d queue=%d tick=%d", size * size, generated, queued, game.tick))
  perf = {
    base_x = base_x, base_y = base_y, size = size, chunk_keys = chunk_keys,
    initial_queue = queued, before_opens = before_opens, last_queue = queued,
    ticks = 0, processed = 0, max_queue = queued,
  }
end

Event.on_nth_tick(1, function()
  local ok, err = xpcall(function()
    if stage == 0 then
      if game.tick >= 30 and Reset.get_state() == "idle" then
        run_before = storage.run.id
        stage_tick = game.tick
        assert(Reset.begin("diggy"))
        stage = 1
      end
    elseif stage == 1 then
      local state = storage.run and storage.run.diggy
      if storage.reset.state == "idle" and storage.run.id > run_before and state and not state.prune_pending then
        logf(string.format("phase workspace-ready tick=%d seed=%d", game.tick, state.seed))
        run_boundaries(state)
        start_queue(state)
        stage_tick = game.tick
        stage = 2
      else
        wait_or_fail()
      end
    elseif stage == 2 then
      local state = assert(State.active(false))
      local remaining = #state.jobs.digs
      local before = perf.last_queue
      local processed = before - remaining
      assert(processed >= 0 and processed <= Rules.DIG_BUDGET, "单 tick 处理量越界：" .. processed)
      assert(processed == math.min(Rules.DIG_BUDGET, before), "单 tick 未按预算推进：" .. processed)
      perf.ticks = perf.ticks + 1
      perf.processed = perf.processed + processed
      perf.last_queue = remaining
      logf(string.format("tick game_tick=%d queue_before=%d processed=%d queue_after=%d stress_queue=%d",
        game.tick, before, processed, remaining, #state.jobs.stress_cells))
      if remaining == 0 then
        local surface = game.surfaces.nauvis
        local ss = state.surfaces.nauvis
        local opened = 0
        for y = perf.base_y, perf.base_y + perf.size - 1 do
          for x = perf.base_x, perf.base_x + perf.size - 1 do
            assert(State.is_opened(ss, x, y), "性能测试队列完成后目标格未打开：" .. x .. "," .. y)
            local tile = surface.get_tile(x, y)
            assert(tile.valid and tile.name ~= "out-of-map", "性能测试完成后仍是虚空：" .. x .. "," .. y)
            opened = opened + 1
          end
        end
        assert(opened == perf.size * perf.size and perf.processed == perf.initial_queue,
          "性能测试处理格数不符")
        assert(ss.stats.first_opens >= perf.before_opens + opened, "性能测试首开统计不足")
        for _, key in ipairs(perf.chunk_keys) do
          assert(ss.built_chunks[key], "性能测试 chunk 登记丢失：" .. key)
        end
        logf(string.format("全部通过 tiles=%d chunks=4 queue_initial=%d processed=%d ticks=%d budget=%d",
          opened, perf.initial_queue, perf.processed, perf.ticks, Rules.DIG_BUDGET))
        script.finish_test(true)
      else
        wait_or_fail()
      end
    end
  end, debug.traceback)
  if not ok then
    log("[diggy-perf] 失败 " .. tostring(err))
    script.finish_test(false)
  end
end)

return {}
