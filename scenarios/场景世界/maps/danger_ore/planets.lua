-- 实际星球沿用原版尺寸、地形和实体生成。市场由框架在重建后放置。
local Planets = {}
local planet_order = { "vulcanus", "fulgora", "gleba", "aquilo" }
local mineral_scale = { vulcanus = 0.17, fulgora = 0.17, aquilo = 3 }

local terrain_controls = {
  gleba = { key = "gleba_enemy_base", frequency = 6, size = 6 },
  fulgora = { key = "fulgora_islands", frequency = 6, size = 1 / 6 },
}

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
