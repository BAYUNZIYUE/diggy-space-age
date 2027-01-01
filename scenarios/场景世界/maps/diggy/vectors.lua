-- Diggy：§6.2 Lean 规范化测试向量（Lua 生产纯函数输出）。
-- 输出顺序与 proofs/diggy/vectors/vectors.jsonl 完全一致；每行前缀 [diggy-vector]。
local Rules = require("maps.diggy.rules")
local Stress = require("maps.diggy.stress")
local Frontier = require("maps.diggy.frontier")
local Victory = require("maps.diggy.victory")

local Vectors = {}

local function json_bool(value) return value and "true" or "false" end
local function integer(value) return string.format("%d", value) end
local function json_coord(point)
  return "[" .. integer(point[1]) .. "," .. integer(point[2]) .. "]"
end
local function json_coords(points)
  local parts = {}
  for i, point in ipairs(points or {}) do parts[i] = json_coord(point) end
  return "[" .. table.concat(parts, ",") .. "]"
end
local function json_supports(supports)
  local parts = {}
  for i, support in ipairs(supports) do
    parts[i] = "[" .. integer(support[1]) .. "," .. integer(support[2]) .. "]"
  end
  return "[" .. table.concat(parts, ",") .. "]"
end
local function emit(line)
  log("[diggy-vector] " .. line)
end

local function cell_weight(radius, ox, oy)
  return Stress.mask_weight(radius, ox, oy)
    + Stress.mask_weight(radius, ox - 1, oy)
    + Stress.mask_weight(radius, ox, oy - 1)
    + Stress.mask_weight(radius, ox - 1, oy - 1)
end

local function emit_kernel()
  for _, radius in ipairs(Rules.STRESS.RADII) do
    local mask = assert(Stress.masks[radius], "缺少核半径：" .. radius)
    local sum_cell_weight, sum_kernel_micro = 0, 0
    for ox = -radius - 1, radius + 1 do
      for oy = -radius - 1, radius + 1 do
        sum_cell_weight = sum_cell_weight + cell_weight(radius, ox, oy)
        sum_kernel_micro = sum_kernel_micro + Stress.kernel_micro(radius, ox, oy)
      end
    end
    local weight_sum = mask.sum
    local quantization_error = 4 * weight_sum * sum_kernel_micro - Rules.STRESS.MICRO * sum_cell_weight
    emit(string.format(
      "{\"kind\":\"kernel_summary\",\"R\":%d,\"nonzero_points\":%d,\"weight_sum\":%d,"
        .. "\"sum_cell_weight\":%d,\"sum_kernel_micro\":%d,\"quantization_error\":%d}",
      radius, mask.points, weight_sum, sum_cell_weight, sum_kernel_micro, quantization_error))
    for ox = -radius - 1, radius + 1 do
      for oy = -radius - 1, radius + 1 do
        local micro = Stress.kernel_micro(radius, ox, oy)
        if micro ~= 0 then
          emit(string.format(
            "{\"kind\":\"kernel\",\"R\":%d,\"ox\":%d,\"oy\":%d,\"cell_weight\":%d,"
              .. "\"weight_sum\":%d,\"kernel_micro\":%d}",
            radius, ox, oy, cell_weight(radius, ox, oy), weight_sum, micro))
        end
      end
    end
  end
end

local function emit_quality()
  -- 品质等级使用 Factorio 实际 level 0/1/2/3/5；半径取普通石墙的新支撑表 [7,8,9,11,13]。
  for _, level in ipairs({ 0, 1, 2, 3, 5 }) do
    emit(string.format("{\"kind\":\"quality\",\"level\":%d,\"R\":%d}",
      level, Stress.quality_radius(level, "stone-wall")))
  end
end

local function stress_line(id, open_micro, supports, floor_centi)
  local support_micro = 0
  for _, support in ipairs(supports) do
    support_micro = support_micro + support[1] * support[2]
  end
  local value = Stress.score(open_micro, support_micro, floor_centi)
  local level = Stress.level(value)
  local expiry = level == 2 and "collapse" or "cancel"
  emit(string.format(
    "{\"kind\":\"stress\",\"id\":\"%s\",\"open_micro\":%d,\"supports\":%s,"
      .. "\"floor_centi\":%d,\"stress\":%d,\"warning\":%s,\"collapse\":%s,\"expiry\":\"%s\"}",
    id, open_micro, json_supports(supports), floor_centi, value,
    json_bool(level >= 1), json_bool(level == 2), expiry))
end

local function emit_stress()
  stress_line("warning_minus_1", 825000, { { 1, 1 } }, 0)
  stress_line("warning_exact", 825000, {}, 0)
  stress_line("warning_plus_1", 825001, { { 1, 399 } }, 0)
  stress_line("collapse_minus_1", 892500, { { 1, 1 } }, 0)
  stress_line("collapse_exact", 892500, {}, 0)
  stress_line("collapse_plus_1", 892501, { { 1, 399 } }, 0)
  stress_line("four_point_zero", 1000000, {}, 0)
  -- 硬圆模型下命中支撑按全额强度计入：support_micro = 1,000,000；未命中为 0。
  stress_line("wall_and_floor", 900000, { { 80, 1000000 } }, 60)
  stress_line("two_supports", 900000, { { 80, 1000000 }, { 20, 1000000 } }, 60)
end

local function emit_frontier(id, opened, newly)
  local covered = Frontier.canonical_frontier(opened, newly)
  emit(string.format(
    "{\"kind\":\"frontier\",\"id\":\"%s\",\"opened\":%s,\"newly_opened\":%s,\"covered\":%s}",
    id, json_coords(opened), json_coords(newly), json_coords(covered)))
end

local function emit_first_open(id, initial_opened, initial_awarded, point)
  local first, first_awarded = Frontier.first_open_pure({
    opened = initial_opened, awarded = initial_awarded,
  }, point)
  local second, second_awarded = Frontier.first_open_pure(first, point)
  emit(string.format(
    "{\"kind\":\"first_open\",\"id\":\"%s\",\"initial_opened\":%s,\"initial_awarded\":%s,"
      .. "\"point\":%s,\"first_awarded\":%s,\"second_awarded\":%s,"
      .. "\"opened_after\":%s,\"awarded_after\":%s}",
    id, json_coords(initial_opened), json_coords(initial_awarded), json_coord(point),
    json_bool(first_awarded), json_bool(second_awarded),
    json_coords(second.opened), json_coords(second.awarded)))
end

local function emit_frontier_vectors()
  emit_frontier("origin", {}, { { 0, 0 } })
  emit_frontier("exclude_open", { { 1, 0 } }, { { 0, 0 } })
  emit_frontier("order_ab", {}, { { 0, 0 }, { 10, 0 } })
  emit_frontier("order_ba", {}, { { 10, 0 }, { 0, 0 } })
  emit_first_open("new", {}, {}, { 0, 0 })
  emit_first_open("existing", { { 0, 0 } }, { { 0, 0 } }, { 0, 0 })
end

local VICTORY_PACKS = {
  { key = "automation", pack = "automation-science-pack" },
  { key = "logistic", pack = "logistic-science-pack" },
  { key = "chemical", pack = "chemical-science-pack" },
  { key = "metallurgic", pack = "metallurgic-science-pack" },
  { key = "electromagnetic", pack = "electromagnetic-science-pack" },
  { key = "agricultural", pack = "agricultural-science-pack" },
  { key = "cryogenic", pack = "cryogenic-science-pack" },
}

local function victory_values(outputs)
  local values = {}
  for _, entry in ipairs(VICTORY_PACKS) do values[entry.pack] = outputs[entry.key] end
  return values
end

local function emit_victory(id, outputs, muted)
  local values = victory_values(outputs)
  local once = Victory.simulate_check(values, muted, false, 0)
  local twice = Victory.simulate_check(values, muted, once.completed, once.achieve_count)
  local function outputs_json()
    local parts = {}
    for i, entry in ipairs(VICTORY_PACKS) do
      parts[i] = "\"" .. entry.key .. "\":" .. integer(outputs[entry.key])
    end
    return "{" .. table.concat(parts, ",") .. "}"
  end
  emit(string.format(
    "{\"kind\":\"victory\",\"id\":\"%s\",\"outputs\":%s,\"muted\":%s,\"ready\":%s,"
      .. "\"completed_after_once\":%s,\"achieve_count_once\":%d,\"achieve_count_twice\":%d}",
    id, outputs_json(), json_bool(muted), json_bool(once.ready),
    json_bool(once.completed), once.achieve_count, twice.achieve_count))
end

local function complete_outputs()
  local outputs = {}
  for _, entry in ipairs(VICTORY_PACKS) do outputs[entry.key] = Rules.VICTORY.TARGET end
  return outputs
end

local function missing_outputs(key)
  local outputs = complete_outputs()
  outputs[key] = Rules.VICTORY.TARGET - 1
  return outputs
end

local function emit_victory_vectors()
  emit_victory("all_ready", complete_outputs(), false)
  for _, entry in ipairs(VICTORY_PACKS) do
    emit_victory("missing_" .. entry.key, missing_outputs(entry.key), false)
  end
  emit_victory("all_ready_but_muted", complete_outputs(), true)
end

function Vectors.emit()
  emit_kernel()
  emit_quality()
  emit_stress()
  emit_frontier_vectors()
  emit_victory_vectors()
end

return Vectors
