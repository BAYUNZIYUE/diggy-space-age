-- Diggy：坐标种子与确定性工具。不得在这里使用 math.random。
local Hash = {}

local MOD = 2147483647

local function fold(h, value)
  -- 乘积上限约 1.41e14，低于 Lua number 的精确整数上限 2^53。
  return (h * 65599 + value) % MOD
end

local function text_number(text)
  local h = 17
  for i = 1, #text do
    h = fold(h, text:byte(i))
  end
  return h
end

local function coord_number(value)
  local n = math.floor(value)
  return n % 2147483647
end

function Hash.integer(seed, surface_name, x, y, stream)
  local h = fold(1, math.floor(seed or 1) % MOD)
  h = fold(h, text_number(tostring(surface_name)))
  h = fold(h, coord_number(x))
  h = fold(h, coord_number(y))
  h = fold(h, text_number(tostring(stream or "default")))
  -- 再做两轮雪崩，减少相邻坐标在短字符串流上的线性相关。
  h = fold(h, (h % 65521) + math.floor(h / 65521))
  h = fold(h, (h % 32749) * 3 + 1013904223 % MOD)
  return h
end

function Hash.unit(seed, surface_name, x, y, stream)
  return (Hash.integer(seed, surface_name, x, y, stream) + 0.5) / MOD
end

function Hash.index(seed, surface_name, x, y, stream, count)
  if count <= 1 then return 1 end
  return math.floor(Hash.unit(seed, surface_name, x, y, stream) * count) + 1
end

local function smooth(t)
  return t * t * (3 - 2 * t)
end

-- 固定格的二维值噪声；输出 [0,1)。只用于矿脉边缘等纯几何结果。
function Hash.noise2(seed, surface_name, x, y, scale, stream)
  local sx, sy = x / scale, y / scale
  local x0, y0 = math.floor(sx), math.floor(sy)
  local tx, ty = smooth(sx - x0), smooth(sy - y0)
  local a = Hash.unit(seed, surface_name, x0, y0, stream)
  local b = Hash.unit(seed, surface_name, x0 + 1, y0, stream)
  local c = Hash.unit(seed, surface_name, x0, y0 + 1, stream)
  local d = Hash.unit(seed, surface_name, x0 + 1, y0 + 1, stream)
  local top = a + (b - a) * tx
  local bottom = c + (d - c) * tx
  return top + (bottom - top) * ty
end

function Hash.weighted(entries, roll)
  local total = 0
  for _, entry in ipairs(entries) do total = total + entry.weight end
  local cursor = roll * total
  for _, entry in ipairs(entries) do
    cursor = cursor - entry.weight
    if cursor < 0 then return entry end
  end
  return entries[#entries]
end

function Hash.position_less(a, b)
  if a.surface_name ~= b.surface_name then return tostring(a.surface_name) < tostring(b.surface_name) end
  if a.y ~= b.y then return a.y < b.y end
  if a.x ~= b.x then return a.x < b.x end
  return (a.cause_id or 0) < (b.cause_id or 0)
end

return Hash
