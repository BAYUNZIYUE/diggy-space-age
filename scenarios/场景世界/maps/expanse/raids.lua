-- 16×16 地块的中心可向四周偏半格，半径 7 保证红圈及出虫坐标不越界。
local Sites = require("raid.sites")
local Raids = {enabled=true, protection=14400, radius=7}

-- 已开地块四向连通。从最北一行的左端起步，始终让外侧虚空在左手边。
-- 遇到对角相接的地块优先左转，不钻入封闭的内洞。只遍历一次外轮廓。
local function rim(surface, state)
  local grid, n = state.grid, state.square_size
  local sx, sy = 0, 0
  for key in pairs(grid) do
    local a, b = key:match("^(-?%d+)_(-?%d+)$")
    a, b = tonumber(a), tonumber(b)
    if b and (b < sy or b == sy and a < sx) then sx, sy = a, b end
  end
  local list, seen = {}, {}
  local x, y, dx, dy = sx, sy, 0, -1
  if not grid[x.."_"..y] then return list end
  repeat
    local key = x.."_"..y
    local cx, cy = x+n/2, y+n/2
    local step = n/2+0.5
    if not seen[key] and surface.get_tile(cx+step*dx, cy+step*dy).name == "out-of-map" then
      seen[key] = true
      list[#list+1] = {x=cx, y=cy}
    end
    local u, v = x-dy*n, y+dx*n
    if grid[(u+dx*n).."_"..(v+dy*n)] then
      x, y, dx, dy = u+dx*n, v+dy*n, dy, -dx
    elseif grid[u.."_"..v] then
      x, y = u, v
    else
      dx, dy = -dy, dx
    end
  until x == sx and y == sy and dx == 0 and dy == -1
  return list
end

local function land(surface, p)
  local tile = surface.get_tile(p)
  return tile.name ~= "out-of-map" and not tile.collides_with("water_tile")
end

function Raids.positions(ctx)
  local s, m = ctx.surface, ctx.market.position
  local cells = rim(s, storage.tokens.maps_expanse_main)
  local fallback
  for i = #cells, 1, -1 do
    local j = math.random(i)
    local c = cells[j]
    cells[j] = cells[i]
    for _, offset in ipairs{{0,0},{-0.5,0.5},{0.5,-0.5},{-0.5,-0.5}} do
      local p = {x=c.x+offset[1], y=c.y+offset[2]}
      if (p.x-m.x)^2+(p.y-m.y)^2 >= 256 and land(s,p) then
        if not Sites.buildings(s,p,Raids.radius) then return {p} end
        fallback = fallback or p
        break
      end
    end
  end
  return fallback and {fallback} or {}
end

-- 预警期间地形可能改变。不能再从内圈进攻，也不能换点偷袭。
function Raids.valid_site(surface, p)
  if not land(surface,p) then return false end
  for _, c in ipairs(rim(surface, storage.tokens.maps_expanse_main)) do
    if math.abs(c.x-p.x)<=0.5 and math.abs(c.y-p.y)<=0.5 then return true end
  end
  return false
end

return Raids
