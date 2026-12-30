-- Diggy：坐标种子与确定性工具。不得在这里使用 math.random。
local Hash = {}

local MOD = 2147483647
local band, bxor, rshift = bit32.band, bit32.bxor, bit32.rshift

-- 32 位 FNV 风格混合；乘法因子使中间值保持在 2^53 精确整数范围内。
local function avalanche(x)
  x = band(x, 0xffffffff)
  x = bxor(x, rshift(x, 16))
  x = band(x * 65599)
  x = bxor(x, rshift(x, 13))
  x = band(x * 48271)
  x = bxor(x, rshift(x, 16))
  return x
end

local function add(h, value)
  return avalanche(bxor(band(h, 0xffffffff), band(value, 0xffffffff)))
end

local function text_number(text)
  local h = 17
  for i = 1, #text do
    h = add(h, text:byte(i))
  end
  return h
end

local function coord_number(value)
  local n = math.floor(value)
  return n % MOD
end

function Hash.integer(seed, surface_name, x, y, stream)
  local h = add(0x811c9dc5, math.floor(seed or 1) % MOD)
  h = add(h, text_number(tostring(surface_name)))
  h = add(h, coord_number(x))
  h = add(h, coord_number(y))
  h = add(h, text_number(tostring(stream or "default")))
  return h % MOD
end

function Hash.unit(seed, surface_name, x, y, stream)
  return (Hash.integer(seed, surface_name, x, y, stream) + 0.5) / (MOD + 1)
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
