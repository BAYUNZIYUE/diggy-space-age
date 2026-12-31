-- 实际星球沿用原版尺寸、地形和实体生成。市场由框架在重建后放置。
local Event = require("utils.event")
local Rules = require("maps.danger_ore.rules")
local Planets = {}
local planet_order = { "vulcanus", "fulgora", "gleba", "aquilo" }
local mineral_scale = { vulcanus = 0.17, fulgora = 0.17, aquilo = 3 }

local terrain_controls = {
  gleba = { key = "gleba_enemy_base", frequency = 6, size = 6 },
  fulgora = { key = "fulgora_islands", frequency = 0.17, size = 1 / 6 },
}

-- 原版植物滑块只改变植被。按区块分别保留两种天然果土的约 1/6，
-- 优先围绕已有果树留成片土壤。只处理新生成的实际句芒星，不动湿地和人工土。
local soils = {
  {tile="natural-yumako-soil", plant="yumako-tree", ground="lowland-olive-blubber"},
  {tile="natural-jellynut-soil", plant="jellystem", ground="lowland-red-vein"},
}

local function trim_soil(surface, area, soil, changes)
  local tiles = surface.find_tiles_filtered { area=area, name=soil.tile }
  local keep = math.max(1, math.floor(#tiles / 6 + 0.5))
  if #tiles <= keep then return end
  local left = area.left_top
  local plants = {}
  local center, best
  for _, plant in ipairs(surface.find_entities_filtered { area=area, name=soil.plant, force="neutral" }) do
    local p = plant.position
    local x, y = math.floor(p.x)-left.x, math.floor(p.y)-left.y
    if x >= 0 and x < 32 and y >= 0 and y < 32 then
      local key = y*32+x
      plants[key] = plant
      local rank = ((x-16)^2 + (y-16)^2)*1024 + key
      if not best or rank < best then center, best = {x=x,y=y}, rank end
    end
  end
  center = center or {x=16, y=16}
  local cells = {}
  for i, tile in ipairs(tiles) do
    local p = tile.position
    local x, y = p.x-left.x, p.y-left.y
    local key = y*32+x
    cells[i] = {pos=p, plant=plants[key], rank=((x-center.x)^2 + (y-center.y)^2)*1024 + key}
  end
  table.sort(cells, function(a,b) return a.rank < b.rank end)
  for i=keep+1,#cells do
    local cell = cells[i]
    if cell.plant and cell.plant.valid then cell.plant.destroy() end
    changes[#changes+1] = {name=soil.ground, position=cell.pos}
  end
end

local function limit_soil(surface, area)
  local changes = {}
  for _, soil in ipairs(soils) do trim_soil(surface, area, soil, changes) end
  if #changes > 0 then surface.set_tiles(changes, false) end
end

Event.add(defines.events.on_chunk_generated, function(event)
  if event.surface.name ~= "gleba" then return end
  local run = storage.run
  if not run or not run.active or run.preset_id ~= Rules.ID then return end
  local saved = run.danger_ore and run.danger_ore.saved_planets
  if saved and saved.gleba then limit_soil(event.surface, event.area) end
end)

local function configure_planet(state, name)
  local planet = game.planets[name]
  if not planet then return end
  local surface = planet.surface or planet.create_surface()
  local mgs = surface.map_gen_settings
  local saved = { controls = {}, entities = {} }
  state.saved_planets[name] = saved

  local scale = mineral_scale[name]
  local terrain = terrain_controls[name]
  for key, entry in pairs(mgs.autoplace_controls) do
    local control = prototypes.autoplace_control[key]
    if scale and control and control.category == "resource" then
      saved.controls[key] = entry
      mgs.autoplace_controls[key] = {
        frequency = scale, size = scale, richness = key == "lithium_brine" and 5 or scale,
      }
    elseif terrain and key == terrain.key then
      saved.controls[key] = entry
      mgs.autoplace_controls[key] = {
        frequency = terrain.frequency, size = terrain.size, richness = entry.richness,
      }
    end
  end

  -- 保留玄冥原有的实体级资源设置，其余星球只调原版地图滑块。
  if name == "aquilo" then
    local entities = mgs.autoplace_settings.entity.settings
    for key, entry in pairs(entities) do
      local proto = prototypes.entity[key]
      if proto and proto.type == "resource" then
        saved.entities[key] = entry
        entities[key] = { frequency = 3, size = 3, richness = key == "lithium-brine" and 5 or 3 }
      end
    end
  end
  surface.map_gen_settings = mgs
  if name == "gleba" then
    -- 重建时可能已有引擎提前生成的区块，设置完成前的事件由这里补齐。
    for chunk in surface.get_chunks() do
      if surface.is_chunk_generated(chunk) then limit_soil(surface, chunk.area) end
    end
  end
end

function Planets.setup(state)
  state.saved_planets = {}
  for _, name in ipairs(planet_order) do
    configure_planet(state, name)
  end
end

function Planets.restore(state)
  if not state or not state.saved_planets then return end
  for name, saved in pairs(state.saved_planets) do
    local surface = game.surfaces[name]
    if surface and surface.valid then
      local mgs = surface.map_gen_settings
      for key, entry in pairs(saved.controls) do
        mgs.autoplace_controls[key] = entry
      end
      for key, entry in pairs(saved.entities) do
        mgs.autoplace_settings.entity.settings[key] = entry
      end
      surface.map_gen_settings = mgs
    end
  end
  state.saved_planets = nil
end

return Planets
