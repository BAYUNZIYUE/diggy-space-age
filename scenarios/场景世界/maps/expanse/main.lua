-- a map where you feed hungry boxes, which unlocks new territory, with even more hungry boxes by mewmew

--CONFIGS
local cell_size = 16                 -- size of each territory to unlock
local Planets = require 'maps.expanse.planets'
local limited_planets = Planets.limited
local limited_planet_size = Planets.size

local SA = script.active_mods['space-age']
require 'maps.expanse.backpack_research'
require 'utils.table'

local Event = require 'utils.event'
local Functions = require 'maps.expanse.functions'
local coin_income_per_cell = Functions.coin_income_per_cell
local Terrain = require 'maps.expanse.terrain'
local Deposits = require 'maps.expanse.deposits'
local Global = require 'utils.global'
local FT = require 'utils.functions.flying_texts'
local Raffle = require 'utils.math.raffle'
local Economy = require 'economy'

local expanse = {
    events = {
        gui_update = Event.generate_event_name('expanse_gui_update'),
        invasion_warn = Event.generate_event_name('invasion_warn'),
        invasion_detonate = Event.generate_event_name('invasion_detonate'),
        invasion_trigger = Event.generate_event_name('invasion_trigger'),
    }
}

-- 对外接口单独放在模块表里，不能挂到 `expanse` 上：
-- `expanse` 会被 Global.register 写入 storage.tokens，函数无法存档。
local API = {}

-- 自定义事件名每次加载都会重新生成；读档时要把旧存档里的数字换成当前这局的 ID。
local event_names = expanse.events
Global.register(
    expanse,
    function (tbl)
        expanse = tbl
    end
)

local restricted_recipes = {}
local restricted_items = {}
local restrictions_built = false
-- 这三种设备要求在玄冥制造。放置只检查实体自身的环境条件。
local manufacture_only = {
    ['cryogenic-plant'] = true,
    ['fusion-reactor'] = true,
    ['fusion-generator'] = true,
}

local function classify_conditions(conditions)
    if not conditions then return nil end
    local space = false
    local aquilo = false
    for _, condition in pairs(conditions) do
        if condition.property == 'gravity' and condition.max == 0 then
            space = true
        elseif condition.property == 'pressure' then
            if condition.max == 0 then
                space = true
            elseif condition.max and condition.max <= 600 then
                aquilo = true
            end
        end
    end
    if space then return 'space' end
    if aquilo then return 'aquilo' end
    return nil
end

local function count_keys(tbl)
    local count = 0
    for _ in pairs(tbl) do
        count = count + 1
    end
    return count
end

local function build_restrictions()
    if restrictions_built then return end
    restrictions_built = true

    for name, entity_prototype in pairs(prototypes.entity) do
        local ok, conditions = pcall(function() return entity_prototype.surface_conditions end)
        if ok and classify_conditions(conditions) then
            restricted_items[name] = true
        end
    end

    for name, recipe_prototype in pairs(prototypes.recipe) do
        local ok, conditions = pcall(function() return recipe_prototype.surface_conditions end)
        local recipe_restricted = ok and classify_conditions(conditions) ~= nil
        if recipe_restricted then
            restricted_recipes[name] = true
        end

        local ok_products, products = pcall(function() return recipe_prototype.products or recipe_prototype.results end)
        if ok_products then
            for _, product in pairs(products or {}) do
                if not product.type or product.type == 'item' then
                    local item_prototype = prototypes.item[product.name]
                    if recipe_restricted and not manufacture_only[product.name] then
                        restricted_items[product.name] = true
                        if item_prototype and item_prototype.place_result then
                            restricted_items[item_prototype.place_result] = true
                        end
                    elseif item_prototype and item_prototype.place_result and restricted_items[item_prototype.place_result] then
                        restricted_recipes[name] = true
                        restricted_items[product.name] = true
                        restricted_items[item_prototype.place_result] = true
                    end
                end
            end
        end
    end

    if script.test_arg == 'expanse_check' then
        for n in pairs(manufacture_only) do
            assert(restricted_recipes[n] and not restricted_items[n], n)
        end
        assert(count_keys(restricted_recipes)==11 and restricted_items.thruster and restricted_items.crusher)
    end
    log('[Expanse] dynamic restrictions: recipes=' .. count_keys(restricted_recipes) .. ' items=' .. count_keys(restricted_items))
end

local function check_machine_recipe(entity, player_index)
    if not entity or not entity.valid then return end
    if entity.type ~= 'assembling-machine' and entity.type ~= 'furnace' and entity.type ~= 'rocket-silo' then return end
    if entity.surface.index ~= expanse.active_surface_index then return end
    build_restrictions()

    local ok, recipe = pcall(function() return entity.get_recipe() end)
    if not ok or not recipe then return end
    if not restricted_recipes[recipe.name] then return end

    local ok_set = pcall(function() entity.set_recipe(nil) end)
    if ok_set then
        local player = player_index and game.get_player(player_index)
        if player and player.valid then
            player.print('[Expanse] This recipe requires Aquilo or space pressure and cannot be used on Earth.')
        end
    end
end

local function on_pre_player_crafted_item(event)
    local player = game.get_player(event.player_index)
    if not player or not player.valid then return end
    if player.surface.index ~= expanse.active_surface_index then return end
    build_restrictions()

    local recipe = event.recipe
    if recipe and restricted_recipes[recipe.name] then
        for i, queued in ipairs(player.crafting_queue or {}) do
            if queued.recipe == recipe.name then
                player.cancel_crafting{index = i, count = math.min(queued.count, event.queued_count or queued.count)}
                break
            end
        end
        player.print('[Expanse] This recipe requires Aquilo or space pressure and cannot be crafted on Earth.')
    end
end

local function on_entity_settings_pasted(event)
    check_machine_recipe(event.destination, event.player_index)
end

local function scan_earth_machines()
    local surface = game.surfaces[expanse.active_surface_index]
    if not surface then return end
    -- 每分钟获取一次列表，分摊到后续 tick，避免大型工厂同一帧扫描全部配方。
    if not expanse.machine_scan or game.tick % 3600 == 0 then
        expanse.machine_scan = surface.find_entities_filtered({type = {'assembling-machine', 'furnace', 'rocket-silo'}})
    end
    local queue = expanse.machine_scan
    if #queue == 0 then return end
    local remaining_batches = 360 - math.floor(game.tick % 3600 / 10)
    local batch = math.max(32, math.ceil(#queue / remaining_batches))
    for _ = 1, math.min(#queue, batch) do
        check_machine_recipe(table.remove(queue))
    end
end

local function scan_open_machine_guis()
    for _, player in pairs(game.connected_players) do
        if player.surface.index == expanse.active_surface_index then
            local opened = player.opened
            if opened and opened.valid and opened.object_name == 'LuaEntity' then
                check_machine_recipe(opened, player.index)
            end
        end
    end
end

local function on_built_entity(event)
    local entity = event.entity
    if not entity or not entity.valid then return end
    build_restrictions()

    local surface = entity.surface
    if surface.index ~= expanse.active_surface_index then return end

    if restricted_items[entity.name] then
        local player = event.player_index and game.get_player(event.player_index)
        local placed = entity.prototype.items_to_place_this
        local stack = placed and placed[1]
        local refund = stack and {name = stack.name, count = stack.count, quality = entity.quality.name}
        entity.destroy()
        if player and player.valid then
            if refund then player.insert(refund) end
            player.print('[Expanse] This building requires Aquilo or space pressure and cannot be placed on Earth.')
        else
            game.print('[Expanse] Blocked restricted building on Earth.')
        end
        return
    end

    check_machine_recipe(entity, event.player_index)
end

-- 重置时旧周目已停用，首局也可能尚未写入 active_surface_index。
-- 预生成区块整块置空，稍后由 expand 铺回首块地。
local function paint_void(surface, left, keep_spawn)
    local tiles = {}
    for x = left.x, left.x + 31 do
        for y = left.y, left.y + 31 do
            if not keep_spawn or x < 0 or y < 0 or x >= cell_size or y >= cell_size then
                tiles[#tiles+1] = {name='out-of-map', position={x,y}}
            end
        end
    end
    if keep_spawn then surface.set_tiles(tiles, true) else surface.set_tiles(tiles, true, true, true) end
end

-- 只在清图后、首块地尚未展开时运行。检查已经生成过、不会再触发生成事件的区块。
local function clear_early_chunks(surface)
    for chunk in surface.get_chunks() do
        local x,y = chunk.x*32,chunk.y*32
        local area = {left_top={x=x,y=y}, right_bottom={x=x+32,y=y+32}}
        if surface.count_tiles_filtered{area=area, name='out-of-map'} ~= 1024 then
            paint_void(surface, area.left_top, false)
        end
    end
end

local function reset()
    game.difficulty_settings.spoil_time_modifier = 1
    local enemy = game.forces.enemy
    enemy.set_gun_speed_modifier('rocket', 2)
    enemy.set_gun_speed_modifier('bullet', 2)
    enemy.set_gun_speed_modifier('beam', 2)
    enemy.set_ammo_damage_modifier('rocket', 2)
    enemy.set_ammo_damage_modifier('bullet', 2)
    enemy.set_ammo_damage_modifier('beam', 2)
    expanse.machine_scan = {}
    expanse.grid = {}
    Deposits.reset(expanse)
    for _, container in pairs(expanse.containers or {}) do
        if container.pair_text_id and container.pair_text_id.valid then
            container.pair_text_id.destroy()
        end
    end
    expanse.containers = {}
    for _, placeholder in pairs(expanse.pair_placeholders or {}) do
        if placeholder.entity and placeholder.entity.valid then
            placeholder.entity.destroy()
        end
    end
    expanse.pair_placeholders = {}
    expanse.pair_placeholder_by_original = {}
    expanse.cost_stats = {}
    expanse.invasion_candidates = {}
    expanse.lightning_tiles = {}
    expanse.schedule = {}
    expanse.size = 1
    expanse.pending_research_land = 0
    expanse.rock = nil
    expanse.rock_due = nil
    expanse.robot_until_tick = nil
    expanse.robot_mined_tick = nil
    expanse.biome_offset = math.random(1, 4)
    expanse.unlocked_biomes = 0
    Terrain.reset_regions(expanse)
    expanse.gleba_soils = false
    expanse.tiered_specials = {
        [1] = {unlocks = 0, tiles = 0},
        [2] = {unlocks = 0, tiles = 0},
        [3] = {unlocks = 0, tiles = 0},
        [4] = {unlocks = 1, tiles = 0}, --silo only
        [5] = {unlocks = SA and 5 or 1, tiles = 0}, --silos
        [6] = {unlocks = 80, tiles = 0}, --vulcanus
        [7] = {unlocks = 80, tiles = 0}, --fulgora
        [8] = {unlocks = 80, tiles = 0}, --gleba
        [9] = {unlocks = 80, tiles = 0}, --aquilo
        [10] = {unlocks = 50000, tiles = 0, specials = 1}, --all

    }

    local map_gen_settings = {
        ['water'] = 0,
        ['starting_area'] = 1,
        ['cliff_settings'] = { cliff_elevation_interval = 0, cliff_elevation_0 = 0 },
        ['default_enable_all_autoplace_controls'] = false,
        ['autoplace_settings'] = {
            ['entity'] = { treat_missing_as_default = false },
            ['tile'] = { treat_missing_as_default = false },
            ['decorative'] = { treat_missing_as_default = true, settings = {}}
        },
        autoplace_controls = {
            ['coal'] = { frequency = 0, size = 0, richness = 0 },
            ['stone'] = { frequency = 0, size = 0, richness = 0 },
            ['copper-ore'] = { frequency = 0, size = 0, richness = 0 },
            ['iron-ore'] = { frequency = 0, size = 0, richness = 0 },
            ['uranium-ore'] = { frequency = 0, size = 0, richness = 0 },
            ['crude-oil'] = { frequency = 0, size = 0, richness = 0 },
            ['trees'] = { frequency = 0, size = 0, richness = 0 },
            ['enemy-base'] = { frequency = 0, size = 0, richness = 0 }
        }
    }
    -- 火箭、平台和返回舱必须使用与 Nauvis 关联的表面。仅把原生地形放到隐藏模板。
    local surface = game.planets.nauvis.surface
    local source_settings = surface.map_gen_settings
    Deposits.configure(source_settings, surface.map_gen_settings)
    local source = game.surfaces[expanse.source_surface]
    if source then
        source.map_gen_settings = source_settings
    else
        source = game.create_surface(expanse.source_surface, source_settings)
    end
    game.forces.player.set_surface_hidden(source, true)
    expanse.active_surface_index = surface.index
    surface.map_gen_settings = map_gen_settings
    surface.ignore_surface_conditions = true
    -- reset.wipe 已清空表面，再次 clear 会在下一 tick 删除刚创建的出生区。
    clear_early_chunks(surface)
    surface.request_to_generate_chunks({0, 0}, 1)
    surface.force_generate_chunk_requests()
    local center = math.floor((expanse.square_size-1) / 2) + 0.5
    game.forces.player.set_spawn_position({center, center - 3}, surface)
    local techs = game.forces.player.technologies
    for _, tech in pairs(techs) do
        tech.visible_when_disabled = true
        tech.enabled = true
    end

    Functions.expand(expanse, { x = 0, y = 0 })
    Functions.ensure_spawn_edges(expanse, surface)

end

local function on_resource_depleted(event)
    local ore = event.entity
    if ore and ore.valid and ore.surface.index == expanse.active_surface_index then
        local distance = math.sqrt(ore.position.x ^ 2 + ore.position.y ^ 2)
        if ore.name == 'stone' and distance > 100 then
            if math.random(1, 4) == 1 then
                ore.surface.create_entity({ name = 'uranium-ore', position = ore.position, amount = 2 * (200 + math.floor(distance) * math.random(1, 3)) })
            end
        end
    end
end

local function on_chunk_generated(event)
    local surface = event.surface

    if surface.index ~= expanse.active_surface_index then
        if surface.planet and surface.name ~= 'nauvis' then
            Planets.double_resources(surface, event.area)
        end
        return
    end
    paint_void(surface, event.area.left_top, true)
end

local function on_area_cloned(event)
    local source_surface = event.source_surface
    local dest_surface = event.destination_surface
    if source_surface.name ~= expanse.source_surface or dest_surface.index ~= expanse.active_surface_index then return end
    for _, cloned_entity in pairs(dest_surface.find_entities(event.destination_area)) do
        cloned_entity.disabled_by_script = false
        if cloned_entity.type == 'unit-spawner' then
            Functions.spawn_units(cloned_entity)
        end
    end
    for _, source_entity in pairs(source_surface.find_entities(event.source_area)) do
        source_entity.destroy()
    end
end

local function record_expansion(player, surface, expansion_position)
    if not surface or not surface.valid then return end
    expanse.size = (expanse.size or 1) + 1
    local gps = { 'expanse.gps', math.floor(expansion_position.x), math.floor(expansion_position.y), surface.name }
    if player then
        local color = player.color
        local name = { 'expanse.colored_text', color.r * 0.6 + 0.35, color.g * 0.6 + 0.35, color.b * 0.6 + 0.35, player.name }
        game.print({ 'expanse.tile_unlock', name, gps })
    else
        game.print({'', '[无限科技] 已免费解锁一块地，共 ' .. expanse.size .. ' 块。', gps})
    end
    -- 所有开地入口均只在成功后抽一次，水域豁免与原入侵阈值不变。
    if math.random(1, 4) == 1 then
        if surface and surface.count_tiles_filtered({ position = expansion_position, radius = 6, collision_mask = 'water_tile' }) > 40 then
            return
        end
        local render = rendering.draw_sprite {
            sprite = 'utility/danger_icon',
            surface = surface,
            target = expansion_position,
            x_scale = 2,
            y_scale = 2
        }
        table.insert(expanse.invasion_candidates, { surface_index = surface.index, position = expansion_position, render = render })
        Functions.check_invasion(expanse)
    end
end

local function container_opened(event)
    local entity = event.entity
    if not entity then
        return
    end
    if not entity.valid then
        return
    end
    if entity.name ~= 'requester-chest' or not entity.unit_number then
        return
    end
    if entity.surface.index ~= expanse.active_surface_index or entity.force ~= game.forces.neutral then
        return
    end
    local surface = entity.surface
    local expansion_position = Functions.set_container(expanse, entity, event.player_index)
    if expansion_position then
        record_expansion(game.players[event.player_index], surface, expansion_position)
    end
end

local function on_gui_opened(event)
    container_opened(event)
end

local function on_gui_closed(event)
    container_opened(event)
    check_machine_recipe(event.entity, event.player_index)
end

local function uranium_mining(surface, pos)
    if not game.forces.player.technologies['uranium-processing'].researched then return end
    for _, tank in pairs(surface.find_entities_filtered{name='storage-tank',position=pos,radius=8}) do
        if tank.get_fluid_count('sulfuric-acid') > 5 then
            local removed = tank.remove_fluid(1, 4)
            if removed and removed.name == 'sulfuric-acid' and removed.amount == 4 then
                surface.spill_item_stack{position=pos,stack={name='uranium-ore',count=math.random(1,3)==1 and 2 or 3},enable_looted=true,allow_belts=true}
                FT.flying_text(nil, surface, tank.position, '-4 [fluid=sulfuric-acid]', {r=0.88,g=0.02,b=0.02})
                return
            end
        end
    end
end

local function spawn_rock_pos()
    local a = math.floor((expanse.square_size-1) * 0.5)
    return {x=a+4, y=a-4}
end

local function restore_rock(surface, pos)
    local rocks = surface.find_entities_filtered{name='big-rock',position=pos,radius=0.01}
    local rock = rocks[1] or surface.create_entity{name='big-rock',position=pos}
    if rock then
        expanse.rock = script.register_on_object_destroyed(rock)
        expanse.rock_due = nil
    else
        expanse.rock_due = game.tick + 60
    end
    for i=2,#rocks do rocks[i].destroy() end
end

local function check_rock_timer()
    if expanse.rock_due and game.tick >= expanse.rock_due and not expanse.rock then
        restore_rock(game.surfaces[expanse.active_surface_index], spawn_rock_pos())
    end
end

-- 只按登记号结算一次。立即补石，冷却期内的在途机器人不再发奖。
local function on_rock_destroyed(event)
    if not expanse.rock or event.registration_number ~= expanse.rock then return end
    expanse.rock = nil
    local surface = game.surfaces[expanse.active_surface_index]
    local pos = spawn_rock_pos()
    restore_rock(surface,pos)
    local mined = expanse.robot_mined_tick
    expanse.robot_mined_tick = nil
    if mined then
        if mined < (expanse.robot_until_tick or 0) then return end
        expanse.robot_until_tick = mined + 180
    end

    local techs = game.forces.player.technologies
    local inf_ores = {
        ['iron-ore'] = 15,
        ['copper-ore'] = 8,
        ['coal'] = 4,
        ['stone'] = 6,
        ['scrap'] = (SA and techs['recycling'].researched) and 2 or nil,
        ['tungsten-ore'] = (SA and techs['foundry'].researched) and 1 or nil,
        ['calcite'] = (SA and techs['calcite-processing'].researched) and 0.5 or nil
    }
    local roll = Raffle.raffle(inf_ores)
    surface.spill_item_stack{position=pos, stack={name=roll, count=math.floor(math.random(80,160)*2/3+0.5)}, enable_looted=true, allow_belts=true}
    uranium_mining(surface,pos)
end

-- 出生地永久巨石只保留销毁后按算法洒落的矿物，不掉原版巨石自带的 20 石头。
local function is_spawn_rock(entity)
    if not entity or not entity.valid or entity.name ~= 'big-rock' then return false end
    if entity.surface.index ~= expanse.active_surface_index then return false end
    local a = math.floor((expanse.square_size-1) * 0.5)
    return math.abs(entity.position.x - (a + 4)) < 0.01 and math.abs(entity.position.y - (a - 4)) < 0.01
end

local function robot_cooling()
    return game.tick < (expanse.robot_until_tick or 0)
end

local function check_rock_order(event)
    if not robot_cooling() or not is_spawn_rock(event.entity) then return end
    for _, force in pairs(game.forces) do
        if event.entity.to_be_deconstructed(force) then event.entity.cancel_deconstruction(force) end
    end
end

local function clear_spawn_rock_drop(event)
    if is_spawn_rock(event.entity) and event.buffer and event.buffer.valid then
        event.buffer.clear()
        if event.name == defines.events.on_robot_mined_entity and expanse.rock
            and script.register_on_object_destroyed(event.entity) == expanse.rock then
            expanse.robot_mined_tick = game.tick
        end
    end
end

local function limit_planet_surface(surface)
    if not surface or not surface.valid then return end
    if not limited_planets[surface.name] then return end

    local size = limited_planet_size
    local mgs = surface.map_gen_settings
    if mgs.width == size and mgs.height == size then return end
    do
        expanse.saved_planet_sizes = expanse.saved_planet_sizes or {}
        if not expanse.saved_planet_sizes[surface.name] then
            expanse.saved_planet_sizes[surface.name] = {
                width = mgs.width,
                height = mgs.height,
            }
        end
        mgs.width = size
        mgs.height = size
        surface.map_gen_settings = mgs
    end

    local half = size / 2
    local min_chunk_x = math.floor(-half / 32)
    local max_chunk_x = math.floor((half - 1) / 32)
    local min_chunk_y = min_chunk_x
    local max_chunk_y = max_chunk_x

    local to_delete = {}
    for chunk in surface.get_chunks() do
        if chunk.x < min_chunk_x or chunk.x > max_chunk_x or chunk.y < min_chunk_y or chunk.y > max_chunk_y then
            to_delete[#to_delete + 1] = { x = chunk.x, y = chunk.y }
        end
    end
    for _, chunk in pairs(to_delete) do
        surface.delete_chunk(chunk)
    end

    log('[Expanse] ' .. surface.name .. ' limited to ' .. size .. 'x' .. size)
end

-- 原生地图边界限制角色活动，远程查看行星时无需传送玩家。
local function limit_existing_planets()
    for _, name in ipairs(Planets.order) do
        local planet = game.planets[name]
        if planet then
            local surface = planet.surface or planet.create_surface()
            limit_planet_surface(surface)
            Planets.prepare(surface)
        end
    end
end

local function on_init()
    expanse.source_surface = 'expanse_source'
    if not expanse.price_distance_modifier then
        expanse.price_distance_modifier = 0.006
    end
    if not expanse.max_ore_price_modifier then
        expanse.max_ore_price_modifier = 0.33
    end
    expanse.square_size = cell_size



    if not expanse.saved_map_settings then
        local ms = game.map_settings
        expanse.saved_map_settings = {
            enemy_expansion = {
                enabled = ms.enemy_expansion.enabled,
                max_expansion_cooldown = ms.enemy_expansion.max_expansion_cooldown,
                min_expansion_cooldown = ms.enemy_expansion.min_expansion_cooldown,
                settler_group_max_size = ms.enemy_expansion.settler_group_max_size,
                settler_group_min_size = ms.enemy_expansion.settler_group_min_size,
            },
            enemy_evolution = {
                destroy_factor = ms.enemy_evolution.destroy_factor,
                pollution_factor = ms.enemy_evolution.pollution_factor,
                time_factor = ms.enemy_evolution.time_factor,
            },
            spoil_time_modifier = game.difficulty_settings.spoil_time_modifier,
        }
    end

    game.map_settings.enemy_expansion.enabled = true
    game.map_settings.enemy_expansion.max_expansion_cooldown = 1800
    game.map_settings.enemy_expansion.min_expansion_cooldown = 1800
    game.map_settings.enemy_expansion.settler_group_max_size = 16
    game.map_settings.enemy_expansion.settler_group_min_size = 8
    game.map_settings.enemy_evolution.destroy_factor = 0.003   --default game: 0.002
    game.map_settings.enemy_evolution.pollution_factor = 6e-07 --default game: 9e-07
    game.map_settings.enemy_evolution.time_factor = 2e-06      --default game: 4e-06

    --Settings for cave miner
    --[[
	expanse.override_nauvis = false
	expanse.price_distance_modifier = 0.0035
	expanse.max_ore_price_modifier = 0.25
	game.forces.player.technologies.landfill.researched = true
	]]
    reset()
    limit_existing_planets()
end

-- 科技与市场共用随机开地。扣费和二次确认只由市场购买事件处理。
local function award_research_land()
    if API.buy_land() then
        expanse.pending_research_land = expanse.pending_research_land - 1
        return true
    end
end

local function on_tick()
    API.ensure_loaded()
    -- 暂无可用主箱时保留本局奖励，按秒限速补发。
    if (expanse.pending_research_land or 0) > 0 and storage.reset.state == 'idle' then
        award_research_land()
    end
    -- 保留入队顺序，先摘出本批任务再派发。没有任务到期时不复制队列。
    local schedule, tick = expanse.schedule, game.tick
    local due
    for i, task in ipairs(schedule) do
        if task.tick <= tick then
            due = due or {}
            due[#due + 1] = task
        elseif due then
            schedule[i - #due] = task
        end
    end
    if not due then return end
    for i = #schedule, #schedule - #due + 1, -1 do schedule[i] = nil end
    for _, task in ipairs(due) do
        if not storage.run.active then break end
        script.raise_event(event_names[task.event], task.parameters)
    end
end

--- 以物换地 自己的土地收益；与场景世界框架的时间收益叠加。
local function give_map_income()
    return Economy.grant_income(API.get_map_income_per_minute())
end

local function on_research_finished(event)
    local research = event.research
    local force = research.force
    if not event.by_script and research.prototype.max_level == 4294967295
        and force == game.forces.player and storage.reset.state == "idle" then
        expanse.pending_research_land = (expanse.pending_research_land or 0) + 1
        if not award_research_land() then
            game.print('[无限科技] 暂无可用蓝箱地块，待自动补发 ' .. expanse.pending_research_land .. ' 块。')
        end
    end
end

local function cmd_handler(admin_required)
	local player = game.player
	local p
	if not (player and player.valid) then
		p = log
	else
		p = player.print
	end
	if player and admin_required and not player.admin then
		p('You are not an admin!')
		return false, nil, p
	end
	return true, player or {name = 'Server'}, p
end

commands.add_command(
    'chest-value',
    'Shows value of the chest nearby',
    function()
        local s, player = cmd_handler(false)
        if s and player and player.valid and API.is_active() then
            Functions.chest_value(expanse, player)
        end
    end
)

local function unlock_nearest_chest(player)
    if not player or not player.valid then return end
    local surface = player.surface
    if surface.index ~= expanse.active_surface_index then
        player.print('[Expanse] You must be on the Expanse surface.')
        return
    end
    local chests = surface.find_entities_filtered({
        name = 'requester-chest',
        force = 'neutral',
        position = player.position,
        radius = 48
    })
    local real_chests = {}
    for _, chest in pairs(chests) do
        local placeholder = expanse.pair_placeholders and expanse.pair_placeholders[chest.unit_number]
        local container = expanse.containers and expanse.containers[chest.unit_number]
        if not placeholder and not (container and container.is_pair_copy) then
            real_chests[#real_chests + 1] = chest
        end
    end
    chests = real_chests
    if #chests == 0 then
        player.print('[Expanse] No hungry chest within 48 tiles.')
        return
    end
    table.sort(chests, function(a, b)
        local ax = a.position.x - player.position.x
        local ay = a.position.y - player.position.y
        local bx = b.position.x - player.position.x
        local by = b.position.y - player.position.y
        return ax * ax + ay * ay < bx * bx + by * by
    end)
    local chest = chests[1]
    if not expanse.containers[chest.unit_number] then
        local opened = Functions.set_container(expanse, chest)
        if opened then return record_expansion(player, surface, opened) end
    end
    local container = expanse.containers[chest.unit_number]
    if not container then
        player.print('[Expanse] Chest is not ready.')
        return
    end
    local left_top = container.left_top
    local position = Functions.finish_container(expanse, container)
    if not position then return end
    record_expansion(player, surface, position)
    log('[Expanse] force-unlocked a tile at ' .. left_top.x .. ', ' .. left_top.y)
end

commands.add_command(
    'expanse-unlock',
    'Instantly unlock the nearest hungry chest (testing).',
    function(event)
        local player = (event.player_index and game.get_player(event.player_index)) or game.player
        if player and player.admin and API.is_active() then unlock_nearest_chest(player) end
    end
)

commands.add_command(
    'expanse-clean-terrain',
    'Replaces lava and oil-ocean tiles on the Expanse surface with water.',
    function()
        local s = cmd_handler(true)
        if not s or not API.is_active() then return end
        local surface = game.surfaces[expanse.active_surface_index]
        if not surface then return end
        local count = Terrain.clean_forbidden_tiles(surface)
        game.print('[Expanse] Replaced ' .. count .. ' forbidden terrain tiles.')
        log('[Expanse] clean-terrain replaced ' .. count .. ' tiles')
    end
)


if script.test_arg == 'unlock_chest' then
    local done = false
    Event.on_nth_tick(120, function()
        if done then return end
        done = true
        local player = game.players[1]
        if player and player.valid then
            unlock_nearest_chest(player)
        end
    end)
end

if script.test_arg == 'planet_limit_test' then
    Event.on_nth_tick(120, function()
        local surface = game.surfaces['vulcanus_test'] or game.create_surface('vulcanus_test', { width = 200, height = 200 })
        limited_planets[surface.name] = true
        limit_planet_surface(surface)
        log('[Expanse][TEST] vulcanus_test map size=' .. tostring(surface.map_gen_settings.width) .. 'x' .. tostring(surface.map_gen_settings.height))
    end)
end

if script.test_arg == 'terrain_rules_test' then
    local done = false
    Event.on_nth_tick(120, function()
        if done then return end
        done = true
        local surface = game.surfaces['terrain_rules_test'] or game.create_surface('terrain_rules_test', { width = 64, height = 64 })
        local left_top = { x = 0, y = 0 }
        local cell_size = 15
        surface.set_tiles({
            { name = 'water', position = { 0, 0 } },
            { name = 'deepwater', position = { 1, 0 } },
            { name = 'lava', position = { 2, 0 } },
            { name = 'lava-hot', position = { 3, 0 } },
            { name = 'ammoniacal-ocean', position = { 4, 0 } },
            { name = 'oil-ocean-shallow', position = { 5, 0 } },
            { name = 'oil-ocean-deep', position = { 6, 0 } },
            { name = 'dirt-1', position = { 7, 0 } },
            { name = 'ammoniacal-ocean-2', position = { 8, 0 } },
        }, true)
        Terrain.convert_tiles(surface, left_top, 6, cell_size)
        local cleaned = Terrain.remove_forbidden_tiles(surface, left_top, cell_size)
        surface.set_tiles({ { name = 'lava', position = { 32, 32 } } }, true)
        local cleaned_all = Terrain.clean_forbidden_tiles(surface)
        local names = {}
        for x = 0, 8 do
            names[#names + 1] = surface.get_tile(x, 0).name
        end
        log('[Expanse][TEST] terrain rules cleaned=' .. cleaned .. ' cleaned_all=' .. cleaned_all .. ' tiles=' .. table.concat(names, ',') .. ' far=' .. surface.get_tile(32, 32).name)
    end)
end

if script.test_arg == 'equipment_grid_test' then
    Event.on_nth_tick(120, function()
        local player = game.players[1]
        if player and player.valid and player.character then
            player.opened = player.character.grid
            log('[Expanse][TEST] opened equipment grid')
        end
    end)
end

if script.test_arg == 'pair_spawn_test' then
    local done = false
    Event.on_nth_tick(120, function()
        if done then return end
        done = true
        Functions.expand(expanse, { x = 90, y = 0 })
        local count = 0
        for _ in pairs(expanse.pair_placeholders or {}) do
            count = count + 1
        end
        log('[Expanse][TEST] pair spawn placeholders=' .. count)
    end)
end

if script.test_arg == 'reroll_test' then
    local done = false
    Event.on_nth_tick(120, function()
        if done then return end
        done = true
        local surface = game.surfaces['reroll_test'] or game.create_surface('reroll_test', { width = 64, height = 64 })
        local area = { { 24, 24 }, { 52, 52 } }
        for _, entity in pairs(surface.find_entities_filtered({ area = area })) do
            entity.destroy()
        end
        local grass = {}
        for x = 24, 51 do
            for y = 24, 51 do
                grass[#grass + 1] = { name = 'grass-1', position = { x, y } }
            end
        end
        surface.set_tiles(grass, true)

        local tiles = {}
        for x = 30, 44 do
            for y = 30, 44 do
                tiles[#tiles + 1] = { name = 'out-of-map', position = { x, y } }
            end
        end
        surface.set_tiles(tiles, true)

        local chest = surface.create_entity({ name = 'requester-chest', position = { 37, 45 }, force = 'neutral' })
        if not chest then
            return
        end
        local chest_unit = chest.unit_number
        chest.destructible = false
        chest.minable_flag = false
        local placeholder = Functions.create_pair_placeholder(expanse, chest, { x = 30, y = 30 })
        local container = {
            entity = chest,
            left_top = { x = 30, y = 30 },
            price = { { name = 'iron-plate', count = 1, quality = 'uncommon' } },
            unit_number = chest.unit_number,
            pair_dirty = true
        }
        expanse.containers[chest.unit_number] = container
        Functions.ensure_pair(expanse, container)

        local copy = container.pair_copy_unit and expanse.containers[container.pair_copy_unit]
        if copy then
            local inventory = copy.entity.get_inventory(defines.inventory.chest)
            inventory.insert({ name = 'coin', count = Functions.reroll_cost(expanse) })
            Functions.set_container(expanse, copy.entity)
            local new_original = expanse.containers[chest_unit]
            local new_copy = new_original and new_original.pair_copy_unit and expanse.containers[new_original.pair_copy_unit]
            log('[Expanse][TEST] reroll copy_valid=' .. tostring(copy.entity.valid) .. ' new_original=' .. tostring(new_original ~= nil) .. ' new_copy=' .. tostring(new_copy ~= nil) .. ' price_items=' .. tostring(new_original and #new_original.price))
            if new_original then
                new_original.price = {}
                Functions.set_container(expanse, chest)
                log('[Expanse][TEST] reroll finish original_valid=' .. tostring(chest.valid))
            end
            if new_copy then
                local new_copy_unit = new_copy.unit_number
                if new_copy.entity and new_copy.entity.valid then
                    new_copy.entity.destroy()
                end
                expanse.containers[new_copy_unit] = nil
            end
        else
            log('[Expanse][TEST] reroll copy missing')
        end
        if placeholder and placeholder.valid then
            placeholder.destroy()
        end
        if chest.valid then
            chest.destroy()
        end
        expanse.containers[chest_unit] = nil
    end)
end

if script.test_arg == 'chest_pair_test' then
    local done = false
    Event.on_nth_tick(120, function()
        if done then return end
        done = true
        local surface = game.surfaces['chest_pair_test'] or game.create_surface('chest_pair_test', { width = 64, height = 64 })
        local area = { { 12, 12 }, { 52, 52 } }
        for _, entity in pairs(surface.find_entities_filtered({ area = area })) do
            entity.destroy()
        end
        local grass = {}
        for x = 12, 51 do
            for y = 12, 51 do
                grass[#grass + 1] = { name = 'grass-1', position = { x, y } }
            end
        end
        surface.set_tiles(grass, true)

        local tiles = {}
        for x = 30, 44 do
            for y = 30, 44 do
                tiles[#tiles + 1] = { name = 'out-of-map', position = { x, y } }
            end
        end
        surface.set_tiles(tiles, true)

        local tiles2 = {}
        for x = 15, 29 do
            for y = 30, 44 do
                tiles2[#tiles2 + 1] = { name = 'out-of-map', position = { x, y } }
            end
        end
        surface.set_tiles(tiles2, true)

        local chest = surface.create_entity({ name = 'requester-chest', position = { 37, 45 }, force = 'neutral' })
        if not chest then
            log('[Expanse][TEST] chest pair: failed to create original chest')
            return
        end
        chest.destructible = false
        chest.minable_flag = false

        local placeholder = Functions.create_pair_placeholder(expanse, chest, { x = 30, y = 30 })
        local placeholder_blocked = false
        if placeholder then
            Functions.set_container(expanse, placeholder)
            placeholder_blocked = expanse.containers[placeholder.unit_number] == nil
        end

        local price = {
            { name = 'iron-plate', count = 5, quality = 'normal' },
            { name = 'copper-plate', count = 2, quality = 'uncommon' },
            { name = 'iron-plate', count = 1, quality = 'rare' },
            { name = 'steel-plate', count = 1, quality = 'epic' },
            { name = 'processing-unit', count = 1, quality = 'legendary' }
        }
        local container = {
            entity = chest,
            left_top = { x = 30, y = 30 },
            price = price,
            unit_number = chest.unit_number,
            pair_dirty = true
        }
        expanse.containers[chest.unit_number] = container
        Functions.ensure_pair(expanse, container)

        local copy = container.pair_copy_unit and expanse.containers[container.pair_copy_unit]
        local summary = {}
        if copy then
            for _, item in pairs(copy.price) do
                summary[#summary + 1] = item.name .. '=' .. item.count .. '/' .. item.quality
            end
        end
        local converted = copy and placeholder and copy.unit_number == placeholder.unit_number
        log('[Expanse][TEST] chest pair placeholder=' .. tostring(placeholder ~= nil) .. ' blocked=' .. tostring(placeholder_blocked) .. ' converted=' .. tostring(converted) .. ' copy=' .. tostring(copy ~= nil) .. ' text=' .. tostring(container.pair_text_id and container.pair_text_id.valid) .. ' items=' .. table.concat(summary, ','))

        local chest_unit = chest.unit_number
        local copy_unit = copy and copy.unit_number
        if copy then
            copy.price = {}
            Functions.set_container(expanse, copy.entity)
            log('[Expanse][TEST] chest pair finish original_valid=' .. tostring(chest.valid) .. ' copy_valid=' .. tostring(copy.entity and copy.entity.valid) .. ' text=' .. tostring(container.pair_text_id and container.pair_text_id.valid))
        end

        if container.pair_text_id and container.pair_text_id.valid then
            container.pair_text_id.destroy()
        end
        container.pair_text_id = nil
        if copy then
            if copy.entity and copy.entity.valid then
                copy.entity.destroy()
            end
            expanse.containers[copy_unit] = nil
        end
        container.pair_copy_unit = nil
        if chest and chest.valid then
            chest.destroy()
        end
        expanse.containers[chest_unit] = nil

        local chest2 = surface.create_entity({ name = 'requester-chest', position = { 22, 45 }, force = 'neutral' })
        if chest2 then
            local chest2_unit = chest2.unit_number
            chest2.destructible = false
            chest2.minable_flag = false
            local placeholder2 = Functions.create_pair_placeholder(expanse, chest2, { x = 15, y = 30 })
            local container2 = {
                entity = chest2,
                left_top = { x = 15, y = 30 },
                price = { { name = 'iron-plate', count = 5, quality = 'normal' } },
                unit_number = chest2.unit_number,
                pair_dirty = true
            }
            expanse.containers[chest2.unit_number] = container2
            Functions.ensure_pair(expanse, container2)
            log('[Expanse][TEST] chest pair noquality placeholder_valid=' .. tostring(placeholder2 ~= nil and placeholder2.valid) .. ' copy=' .. tostring(container2.pair_copy_unit ~= nil))
            if chest2.valid then
                chest2.destroy()
            end
            expanse.containers[chest2_unit] = nil
        end
    end)
end

local function is_active()
    return storage ~= nil
        and storage.run ~= nil
        and storage.run.preset_id == 'expanse'
        and storage.run.active ~= false
end

local function gated(handler)
    return function(event)
        if not is_active() then
            return
        end
        return handler(event)
    end
end

Event.on_nth_tick(60, gated(on_tick))
Event.add(defines.events.on_chunk_generated, function(event)
    if is_active() then return on_chunk_generated(event) end
    -- 清图后到重建前，只有目标为以物换地的 Nauvis 继续处理虚空。
    local r = storage.reset
    if r and r.state == 'running' and r.preset_id == 'expanse' and event.surface.name == 'nauvis'
        and r.phase ~= 'move_out' then
        paint_void(event.surface, event.area.left_top, false)
    end
end)
Event.add(defines.events.on_area_cloned, gated(on_area_cloned))
Event.add(defines.events.on_resource_depleted, gated(on_resource_depleted))
Event.add(defines.events.on_gui_closed, gated(on_gui_closed))
Event.add(defines.events.on_gui_opened, gated(on_gui_opened))
Event.add(defines.events.on_pre_player_crafted_item, gated(on_pre_player_crafted_item))
Event.add(defines.events.on_entity_settings_pasted, gated(on_entity_settings_pasted))
Event.on_nth_tick(10, gated(scan_open_machine_guis))
Event.on_nth_tick(10, gated(scan_earth_machines))
Event.add(defines.events.on_marked_for_deconstruction, gated(check_rock_order))
Event.add(defines.events.on_player_mined_entity, gated(clear_spawn_rock_drop))
Event.add(defines.events.on_robot_mined_entity, gated(clear_spawn_rock_drop))
Event.add(defines.events.on_research_finished, gated(on_research_finished))
Event.add(defines.events.on_research_finished, gated(Planets.sync_samples))
Event.add(defines.events.on_research_reversed, gated(Planets.sync_samples))
Event.add(defines.events.on_player_changed_surface, gated(function(event)
    local player = game.get_player(event.player_index)
    if player and player.valid then
        limit_planet_surface(player.surface)
    end
end))
if defines.events.on_surface_created then
    Event.add(defines.events.on_surface_created, gated(function(event)
        local surface = event.surface or (event.surface_index and game.get_surface(event.surface_index))
        if surface then
            limit_planet_surface(surface)
        end
    end))
end
Event.add(defines.events.on_built_entity, gated(on_built_entity))
Event.add(defines.events.on_robot_built_entity, gated(on_built_entity))
Event.add(defines.events.on_object_destroyed, gated(on_rock_destroyed))
Event.add(defines.events.on_tick, gated(check_rock_timer))
Event.add(expanse.events.gui_update, gated(function() end))
Event.add(expanse.events.invasion_warn, gated(Functions.invasion_warn))
Event.add(expanse.events.invasion_detonate, gated(Functions.invasion_detonate))
Event.add(expanse.events.invasion_trigger, gated(Functions.invasion_trigger))
--- 初始化/重置由场景世界的 reset.lua 在切到本图时调用。
function API.init()
    on_init()
    return game.surfaces[expanse.active_surface_index]
end

--- 离开以物换地时恢复全局地图/敌人设置，避免影响其他地图。
function API.restore_map_settings()
    local surface = game.surfaces[expanse.active_surface_index]
    if surface then surface.ignore_surface_conditions = false end
    for _, candidate in ipairs(expanse.invasion_candidates or {}) do
        if candidate.render and candidate.render.valid then candidate.render.destroy() end
    end
    expanse.machine_scan = nil
    expanse.schedule = {}
    expanse.invasion_candidates = {}
    expanse.containers = {}
    expanse.grid = {}
    Deposits.reset(expanse)
    expanse.pair_placeholders = {}
    expanse.pair_placeholder_by_original = {}
    local saved = expanse.saved_map_settings
    expanse.saved_map_settings = nil
    if saved then
        local ms = game.map_settings
        for key, value in pairs(saved.enemy_expansion or {}) do
            ms.enemy_expansion[key] = value
        end
        for key, value in pairs(saved.enemy_evolution or {}) do
            ms.enemy_evolution[key] = value
        end
        game.difficulty_settings.spoil_time_modifier = saved.spoil_time_modifier or 1
    end
    for name, size in pairs(expanse.saved_planet_sizes or {}) do
        local surface = game.surfaces[name]
        if surface and surface.valid then
            local mgs = surface.map_gen_settings
            mgs.width = size.width
            mgs.height = size.height
            surface.map_gen_settings = mgs
        end
    end
    expanse.saved_planet_sizes = nil
    local enemy = game.forces.enemy
    for _, weapon in ipairs({ 'rocket', 'bullet', 'beam' }) do
        pcall(function() enemy.set_gun_speed_modifier(weapon, 0) end)
        pcall(function() enemy.set_ammo_damage_modifier(weapon, 0) end)
    end
end

--- 不依赖 game 的状态初始化；on_load 阶段不能访问 game。
local function ensure_state()
    expanse.events = event_names
    expanse.size = expanse.size or 1
    expanse.grid = expanse.grid or {}
    if not expanse.ore_centers then Deposits.reset(expanse) end
    expanse.containers = expanse.containers or {}
    expanse.pair_placeholders = expanse.pair_placeholders or {}
    expanse.pair_placeholder_by_original = expanse.pair_placeholder_by_original or {}
    expanse.cost_stats = expanse.cost_stats or {}
    expanse.invasion_candidates = expanse.invasion_candidates or {}
    expanse.schedule = expanse.schedule or {}

end

--- 读档/切图后尽最大努力恢复表面索引和基础运行时表。
function API.ensure_loaded()
    if not is_active() then
        return nil
    end
    ensure_state()
    -- 旧局曾关闭原子弹科技和配方。升级时只恢复已满足的解锁。
    local force = game.forces.player
    local tech = force.technologies['atomic-bomb']
    if not tech.enabled then
        tech.enabled = true
        if tech.researched then force.recipes['atomic-bomb'].enabled = true end
    end
    local surface = expanse.active_surface_index and game.surfaces[expanse.active_surface_index]
    if not surface then
        surface = game.planets.nauvis.surface
        if surface and surface.valid then
            expanse.active_surface_index = surface.index
        end
    end
    return surface
end

-- 主副箱都保存在 containers 中，price 已扣除结算过的交货。
function API.market_demand()
    local demand = {}
    for _,c in pairs(expanse.containers or {}) do
        if c.entity and c.entity.valid then
            for _,item in ipairs(c.price or {}) do
                if item.count > 0 then demand[item.name] = true end
            end
        end
    end
    return demand
end

-- 先按主箱编号排序，再读取当前页坐标。无分页参数时仍返回完整列表。
function API.get_chests(page, page_size)
    local containers = expanse.containers or {}
    local units = {}
    for unit, c in pairs(containers) do
        if not c.is_pair_copy and c.entity and c.entity.valid and c.price then
            units[#units + 1] = unit
        end
    end
    table.sort(units)
    local count = #units
    local first, last, pages = 1, count
    if page_size then
        pages = math.max(1, math.ceil(count / page_size))
        page = math.max(1, math.min(page or 1, pages))
        first, last = (page - 1) * page_size + 1, math.min(page * page_size, count)
    end

    local cost = Functions.reroll_cost(expanse)
    local list = {}
    for i = first, last do
        local c = containers[units[count - i + 1]]
        list[#list + 1] = {
            position = c.entity.position,
            price = c.price,
            reroll_cost = cost,
            rerolled = c.rerolled == true,
            alternative = c.pair_copy_unit and containers[c.pair_copy_unit],
            unit_number = c.unit_number,
        }
    end
    if page_size then return list, count, page, pages end
    return list
end

function API.buy_land(player)
    if not is_active() then return false end
    local surface = game.surfaces[expanse.active_surface_index]
    if not surface then return false end
    local position = Functions.buy_land(expanse)
    if not position then return false end
    record_expansion(player, surface, position)
    return true
end

function API.get_map_income_per_minute()
    return coin_income_per_cell * math.min(Functions.income_cell_limit,expanse.size or 1)
end

function API.get_framework_income_per_minute()
    return Economy.income_per_minute()
end

function API.get_income_per_minute()
    return Functions.income(expanse)
end

function API.get_invasion_info()
    local surface = game.surfaces[expanse.active_surface_index or '']
    if not surface or not surface.valid then
        return { current = 0, possible = 0, groups = 0, waves = 0 }
    end
    local numbers = Functions.invasion_numbers(expanse)
    local next_strike, waves
    for _, task in ipairs(expanse.schedule or {}) do
        if task.event == 'invasion_detonate' then
            next_strike = math.min(next_strike or task.tick, task.tick)
        elseif task.event == 'invasion_trigger' then
            waves = (waves or 0) + 1
        end
    end
    return {
        seconds = next_strike and math.max(0, math.ceil((next_strike - game.tick) / 60)),
        waves = waves or 0,
        current = #(expanse.invasion_candidates or {}),
        possible = numbers.candidates,
        groups = numbers.groups,
    }
end

function API.land_detail()
    return "已解锁 "..(expanse.size or 1).." 块，每块 3 金，最多计 300 块。"
end

function API.get_income_state(player)
    local state = Economy.state(player)
    state.size = expanse.size or 1
    return state
end

function API.get_ui_state(player)
    local state = API.get_income_state(player)
    state.chests = API.get_chests()
    state.chest_count = #state.chests
    state.invasion = API.get_invasion_info()
    return state
end

function API.get_directions()
    return expanse.directions
end

API.is_active = is_active
API.events = expanse.events
API.grant_map_income = give_map_income
API.coin_income_per_cell = coin_income_per_cell
return API
