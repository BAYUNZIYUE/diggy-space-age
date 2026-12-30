-- 危险矿场的选址与额外波排队。只扫描暗区前沿的四邻，绝不在暗区或施工中的区块发起突袭。
local Terraforming = require("maps.danger_ore.terraforming")
local Enemies = require("maps.danger_ore.enemies")
local Raids = { enabled = true, interval = 1200 }
local directions = {{1,0},{-1,0},{0,1},{0,-1}}

local function preparing(state, x, y)
  for _, job in ipairs(state.gen_queue or {}) do
    if job.left_x == x and job.left_y == y then return true end
  end
  return false
end

-- 优先使用区块中心。中心落水时仍在同一块内找陆地，保留半径 8 格的清除范围。
local function positions(surface, left)
  local center = {x=left.x+16, y=left.y+16}
  local tile = surface.get_tile(center)
  if tile.name ~= "out-of-map" and not tile.collides_with("water_tile") then return {center} end
  local p = surface.find_non_colliding_position("small-biter", center, 7, 0.5)
  return p and {p} or {}
end

function Raids.positions(ctx)
  local state = storage.run.danger_ore
  local surface = ctx.surface
  local seen, best, tied, choice = {}, -1, 0, nil
  for _, dark in ipairs(state.terra.queue) do
    for _, d in ipairs(directions) do
      local x, y = dark.x + 32*d[1], dark.y + 32*d[2]
      local key = x .. "," .. y
      if not seen[key] then
        seen[key] = true
        if Terraforming.is_developed(state,x/32,y/32) and surface.is_chunk_generated({x/32,y/32})
            and not preparing(state,x,y) then
          local left = {x=x,y=y}
          local pollution = surface.get_pollution(left)
          if pollution > best then
            best, tied, choice = pollution, 1, left
          elseif pollution == best then
            tied = tied + 1
            if math.random(tied) == 1 then choice = left end
          end
        end
      end
    end
  end
  return choice and positions(surface,choice) or {}
end

function Raids.take_extra(ctx)
  local state = storage.run.danger_ore
  local queue = state.terra.extra_raids
  local left = queue[1]
  if not left or preparing(state,left.x,left.y) then return end
  table.remove(queue,1)
  return positions(ctx.surface,left)
end

function Raids.allow_unit(ctx,name)
  local waves = storage.run.danger_ore.waves
  if name:find("demolisher",1,true) then return waves.vulcanus.active == true end
  if name:find("pentapod",1,true) then
    if not waves.gleba.active then return false end
    if name:find("stomper",1,true) and ctx.points then
      local p = ctx.points[1]
      if p and p.x*p.x+p.y*p.y < (Enemies.STOMPER_MIN_DISTANCE+8)^2 then return false end
    end
  end
  return true
end

return Raids
