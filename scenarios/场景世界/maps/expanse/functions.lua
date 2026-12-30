local Price_raffle = require 'maps.expanse.price_raffle'
local Safety = require 'nuclear_safety'
local BiterRaffle = require 'utils.functions.biter_raffle'
local Terrain = require 'maps.expanse.terrain'
local Deposits = require 'maps.expanse.deposits'
local Public = {}
local Economy = require 'economy'
local Planets = require 'maps.expanse.planets'
Public.coin_income_per_cell = 3
Public.income_cell_limit = 300

function Public.income(expanse)
    return (Economy.share(Economy.income_per_minute() + Public.coin_income_per_cell * math.min(Public.income_cell_limit, expanse.size or 1), game.forces.player))
end

function Public.reroll_cost(expanse)
    return 3 * Public.income(expanse)
end

local ores = { 'copper-ore', 'iron-ore', 'stone', 'coal' }
local price_modifiers = {
    ['unit-spawner'] = -256,
    ['unit'] = -16,
    ['turret'] = -128,
    ['tree'] = -8,
    ['simple-entity'] = 2,
    ['cliff'] = -128,
    ['water'] = -5,
    ['water-green'] = -5,
    ['deepwater'] = -5,
    ['deepwater-green'] = -5,
    ['water-mud'] = -6,
    ['water-shallow'] = -6
}

local qualities = {
    ['normal'] = 0,
    ['uncommon'] = 1,
    ['rare'] = 2,
    ['epic'] = 3,
    ['legendary'] = 5
}

local function get_cell_value(expanse, left_top, distance)
    local square_size = expanse.square_size
    local value = square_size ^ 2
    value = value * 8

    local source_surface = game.surfaces[expanse.source_surface]
    local area = { { left_top.x, left_top.y }, { left_top.x + square_size, left_top.y + square_size } }
    local entities = source_surface.find_entities(area)
    local tiles = source_surface.find_tiles_filtered({ area = area })

    for _, tile in pairs(tiles) do
        if price_modifiers[tile.name] then
            value = value + price_modifiers[tile.name]
        end
    end
    for _, entity in pairs(entities) do
        if price_modifiers[entity.type] then
            value = value + price_modifiers[entity.type]
        end
    end

    value = value * ((distance ^ 1.15) * expanse.price_distance_modifier)
    local ore_modifier = math.min(distance * (expanse.price_distance_modifier / 20), expanse.max_ore_price_modifier)

    for _, entity in ipairs(game.surfaces.expanse_minerals.find_entities_filtered{type='resource',area=area}) do
        local p = entity.position
        if p.x >= left_top.x and p.x < left_top.x + square_size and p.y >= left_top.y and p.y < left_top.y + square_size then
            local scale = entity.prototype.resource_category == 'basic-fluid' and 0.01 or 1
            value = value + Deposits.natural_amount(entity) * ore_modifier * scale
        end
    end

    return math.max(16, math.floor(value))
end

local function get_left_top(expanse, position, surface)
    local vectors = { { -1, 0 }, { 1, 0 }, { 0, 1 }, { 0, -1 } }
    table.shuffle_table(vectors)

    surface = surface or game.surfaces[expanse.active_surface_index]

    for _, v in pairs(vectors) do
        local tile = surface.get_tile(position.x + v[1], position.y + v[2])
        if tile.name == 'out-of-map' then
            local left_top = tile.position
            left_top.x = left_top.x - left_top.x % expanse.square_size
            left_top.y = left_top.y - left_top.y % expanse.square_size
            if not expanse.grid[tostring(left_top.x .. '_' .. left_top.y)] then
                return left_top
            end
        end
    end

    return false
end

local function is_container_position_valid(expanse, position)
    if game.tick == 0 then
        return true
    end

    local left_top = get_left_top(expanse, position)
    if not left_top then
        return false
    end

    local surface = game.surfaces[expanse.active_surface_index]
    local chests = surface.find_entities_filtered(
        {
            name = 'requester-chest',
            force = 'neutral',
            area = { { left_top.x - 1, left_top.y - 1 }, { left_top.x + expanse.square_size + 1, left_top.y + expanse.square_size + 1 } }
        }
    )
    for _, chest in pairs(chests) do
        local is_placeholder = expanse.pair_placeholders and expanse.pair_placeholders[chest.unit_number]
        local container = expanse.containers and expanse.containers[chest.unit_number]
        local is_copy = container and container.is_pair_copy
        if not is_placeholder and not is_copy then
            return false
        end
    end

    return true
end

local quality_layer = script.active_mods['quality'] and '192' or '189'

local function draw_price(entity, price)
    local surface = entity.surface
    local function sprite(name, x, y, scale, layer)
        return rendering.draw_sprite {
            sprite = name, surface = surface, target = {entity = entity, offset = {x, y}},
            x_scale = scale, y_scale = scale, render_layer = layer, only_in_alt_mode = true
        }
    end
    for i, item in ipairs(price) do
        local x = i - 4
        item.render = {
            sprite('virtual-signal/signal-grey', x, -1.5, 1.1, '190'),
            sprite('item/' .. item.name, x, -1.5, 0.75, '191'),
            sprite('quality/' .. item.quality, x - 0.25, -1.25, 0.25, quality_layer)
        }
    end
    return price
end

local function remove_render(item)
    if not item.render then return end
    for _, render in pairs(item.render) do
        if render.valid then render.destroy() end
    end
end

function Public.remove_old_renders(container)
    for _, item in pairs(container.price) do remove_render(item) end
end

local function spill_chest(entity)
    if not entity or not entity.valid then
        return
    end
    for _, inventory in pairs({
        entity.get_inventory(defines.inventory.chest),
        entity.get_inventory(defines.inventory.logistic_container_trash)
    }) do
        if inventory and not inventory.is_empty() then
            for index = 1, #inventory, 1 do
                local slot = inventory[index]
                if slot.valid_for_read then
                    entity.surface.spill_item_stack({
                        position = entity.position,
                        stack = slot,
                        enable_looted = true,
                        allow_belts = false
                    })
                end
            end
        end
    end
end

local function spawn_biter(surface, position, evolution)
    local name = BiterRaffle.roll('mixed', evolution)
    local target = { x = position.x + math.random(-8, 8), y = position.y + math.random(-8, 8) }
    local free_pos = surface.find_non_colliding_position(name, target, 12, 0.05)
    return surface.create_entity({ name = name, position = free_pos or position, force = 'enemy' })
end

function Public.spawn_units(spawner)
    local surface, position = spawner.surface, spawner.position
    local evolution = game.forces.enemy.get_evolution_factor(surface)
    for _ = 1, 4 + math.floor(8 * evolution) do
        spawn_biter(surface, position, evolution)
    end
end

function Public.get_item_tooltip(name, quality, include_value)
    local value = include_value and Price_raffle.get_item_worth(name, qualities[quality]) or ''
    local desc = include_value and 'expanse.stats_item_tooltip' or 'expanse.stats_item_tooltip_nv'
    if quality == 'normal' then
        return { desc, prototypes.item[name].localised_name, '', value }
    end
    return { desc, prototypes.item[name].localised_name, {'expanse.stats_quality', prototypes.quality[quality].localised_name or ''}, value }
end

function Public.invasion_numbers(expanse)
    local evo = game.forces.enemy.get_evolution_factor(game.surfaces[expanse.active_surface_index])
    return { candidates = 3 + math.floor(evo * 10), groups = 1 + math.floor(evo * 4) }
end

function Public.invasion_warn(event)
    local seconds = (120 * 60 - (event.delay or 0)) / 60
    game.print({ 'expanse.biters_invasion_warning', seconds, event.size }, { r = 0.88, g = 0.22, b = 0.22 })
end

function Public.invasion_detonate(event)
    local surface = event.surface
    if not surface or not surface.valid then return end
    local position = event.position
    local entities_close = surface.find_entities_filtered { position = position, radius = 8 }
    for _, entity in pairs(entities_close) do
        if entity.valid and entity.destructible and entity.is_entity_with_health and entity.type ~= 'market' then
            Safety.cool(entity)
            entity.die('enemy')
        end
    end
    local entities_nearby = surface.find_entities_filtered { position = position, radius = 16 }
    for _, entity in pairs(entities_nearby) do
        if entity.valid and entity.destructible and entity.is_entity_with_health then
            local fraction = entity.type == 'market' and 1 or 0.75
            entity.damage(entity.max_health * fraction, 'enemy')
        end
    end
    surface.create_entity({ name = 'nuke-explosion', position = position })
end

function Public.invasion_trigger(event)
    local surface = event.surface
    if not surface or not surface.valid then return end
    local position = event.position
    local round = event.round
    local evolution = game.forces.enemy.get_evolution_factor(surface)
    local biters = {}
    for i = 1, 5 + math.floor(30 * evolution) + round * 5, 1 do
        biters[#biters + 1] = spawn_biter(surface, position, evolution)
    end
    local group = surface.create_unit_group { position = position, force = 'enemy' }
    if not group or not group.valid then return end
    for _, biter in pairs(biters) do
        group.add_member(biter)
    end
    group.set_command({ type = defines.command.attack_area, destination = position, radius = 80, distraction = defines.distraction.by_anything })
    group.start_moving()
    local worm_roll = BiterRaffle.roll('worm', evolution)
    for i = 1, 3 + math.floor(7 * evolution), 1 do
        local worm_pos = surface.find_non_colliding_position(worm_roll, { x = position.x + math.random(-12, 12), y = position.y + math.random(-12, 12) }, 12, 0.1)
        if worm_pos then
            surface.create_entity({ name = worm_roll, position = worm_pos, force = 'enemy' })
        end
    end
    local nest = { 'biter-spawner', 'biter-spawner', 'biter-spawner', 'spitter-spawner' }
    local nest_roll = nest[math.random(1, 4)]
    local nest_pos = surface.find_non_colliding_position(nest_roll, position, 12, 0.1)
    if nest_pos then
        surface.create_entity({ name = nest_roll, position = nest_pos, force = 'enemy' })
    end
end

local function schedule_detonation(expanse, surface, position)
    table.insert(expanse.schedule, { tick = game.tick + 120 * 60, event = 'invasion_detonate', parameters = { surface = surface, position = position } })
end

local function schedule_warning(expanse, size, delay)
    table.insert(expanse.schedule, { tick = game.tick + delay, event = 'invasion_warn', parameters = { size = size, delay = delay } })
end

local function schedule_biters(expanse, surface, position, delay, round)
    table.insert(expanse.schedule, { tick = game.tick + delay + 120 * 60, event = 'invasion_trigger', parameters = { surface = surface, position = position, round = round } })
end

local function plan_invasion(expanse, invasion_numbers)
    local candidates = expanse.invasion_candidates
    table.shuffle_table(candidates)
    schedule_warning(expanse, invasion_numbers.groups, 0)
    schedule_warning(expanse, invasion_numbers.groups, 60 * 60)
    schedule_warning(expanse, invasion_numbers.groups, 90 * 60)
    local rounds = 4 + math.random(1, 8)
    for i = 1, invasion_numbers.groups, 1 do
        local surface_index = candidates[i].surface_index
        if not surface_index then break end
        local surface = game.get_surface(surface_index)
        local position = candidates[i].position
        schedule_detonation(expanse, surface, position)
        for ii = 1, rounds, 1 do
            schedule_biters(expanse, surface, position, 120 + (ii - 1) * 300, ii)
        end
        candidates[i].render.time_to_live = (122 * 60 + rounds * 300)
    end
    for j = invasion_numbers.groups + 1, #candidates, 1 do
        candidates[j].render.time_to_live = (122 * 60)
    end
    expanse.invasion_candidates = {}
end

function Public.check_invasion(expanse)
    local invasion_numbers = Public.invasion_numbers(expanse)
    if #expanse.invasion_candidates >= invasion_numbers.candidates then
        plan_invasion(expanse, invasion_numbers)
    end
end

-- 蓝箱仍沿用原象限、距离与科技包档位，实际地形独立计算。
local space_age = script.active_mods['space-age']
local tier_limits = {30, 60, 90, 150}
local tier_multi = {1, 1, 1.5, 1.5, 2, 1, 1, 1, 1, 3}
local tier_lockers = {
    [5] = 'space-science-pack',
    [6] = space_age and 'metallurgic-science-pack',
    [7] = space_age and 'electromagnetic-science-pack',
    [8] = space_age and 'agricultural-science-pack',
    [9] = space_age and 'cryogenic-science-pack',
    [10] = space_age and 'promethium-science-pack'
}

local function calculate_tier(expanse, left_top)
    local distance = math.sqrt(left_top.x ^ 2 + left_top.y ^ 2)
    for tier, limit in ipairs(tier_limits) do
        if distance < limit then return tier, distance end
    end
    if not space_age or distance <= 210 then return 5, distance end
    if distance >= 300 then
        return expanse.unlocked_biomes >= 3 and 10 or 5, distance
    end

    -- 中环按原象限顺序轮换三颗星球，未解锁的科技包仍退回第五档。
    local quadrant = 1 + (left_top.x < 0 and 2 or 0) + (left_top.y < 0 and 1 or 0)
    local tier = 6 + (expanse.biome_offset + quadrant) % 3
    return tier <= 5 + expanse.unlocked_biomes and tier or 5, distance
end

-- 封锁边界只登记位置，不挂报价。解锁时仅处理本方向已探索的边，不扫描地图。
local function add_edge(expanse, surface, position, created, retry)
    if not is_container_position_valid(expanse,position) then return end
    local target = get_left_top(expanse,position,surface)
    if not target then return end
    local region = Terrain.region(expanse,target)
    if region > 5+expanse.unlocked_biomes then
        local edges = expanse.locked_edges[region]
        edges[#edges+1] = position
        return
    end
    local spec = {name='requester-chest',position=position,force='neutral'}
    if retry and not surface.can_place_entity(spec) then
        -- 等待期间边缘可能已被玩家占用，沿同一条边寻找空位。
        local n=expanse.square_size
        local vertical = position.x % n == 0 or position.x % n == n-1
        for k=1,n-2 do
            local p = vertical and {x=position.x,y=target.y+k} or {x=target.x+k,y=position.y}
            spec.position = p
            if surface.can_place_entity(spec) then break end
        end
        if not surface.can_place_entity(spec) then return end
    end
    local e=surface.create_entity(spec)
    if e then
        e.destructible=false
        e.minable_flag=false
        created[#created+1]=e
        if calculate_tier(expanse,target)>=3 then Public.create_pair_placeholder(expanse,e,target) end
    end
end

-- 仅在首块重建时检查。以目标地块判定方向，副箱不计数，已有报价不重掷。
function Public.ensure_spawn_edges(expanse, surface)
    local n = expanse.square_size
    local mid = math.floor(n / 2)
    local edges = {
        {x=mid, y=0, dx=0, dy=-n}, {x=0, y=mid, dx=-n, dy=0},
        {x=mid, y=n-1, dx=0, dy=n}, {x=n-1, y=mid, dx=n, dy=0}
    }
    for _,edge in ipairs(edges) do
        local found = false
        for _,box in pairs(expanse.containers) do
            if not box.is_pair_copy and box.entity.valid and box.left_top.x == edge.dx and box.left_top.y == edge.dy then
                found = true
                break
            end
        end
        if not found then
            local created = {}
            add_edge(expanse, surface, {x=edge.x,y=edge.y}, created, true)
            local chest = created[1]
            if chest then Public.set_container(expanse,chest) end
            if not chest or not expanse.containers[chest.unit_number] then
                error('出生蓝箱补建失败，目标地块 '..edge.dx..','..edge.dy)
            end
        end
    end
end

function Public.expand(expanse, left_top)
    local key = left_top.x .. '_' .. left_top.y
    if expanse.grid[key] or not Terrain.accessible(expanse,left_top) then return false end
    local tier = calculate_tier(expanse, left_top)
    local region = Terrain.region(expanse,left_top)
    local custom_tier = region == 5 and math.min(5,tier) or region
    local square_size = expanse.square_size

    local source_surface = game.surfaces[expanse.source_surface]
    if not source_surface then
        return
    end
    expanse.grid[key] = true
    source_surface.request_to_generate_chunks(left_top, 2)
    source_surface.force_generate_chunk_requests()

    local area = { { left_top.x, left_top.y }, { left_top.x + square_size, left_top.y + square_size } }
    local surface = game.surfaces[expanse.active_surface_index]

    -- clone_area 会直接扩展目标表面，未生成的边界可能留下默认草地并导致下一排蓝箱消失。
    surface.request_to_generate_chunks(left_top, 1)
    surface.force_generate_chunk_requests()
    local spawn = left_top.x == 0 and left_top.y == 0
    source_surface.clone_area(
        {
            source_area = area,
            destination_area = area,
            destination_surface = surface,
            clone_tiles = true,
            clone_entities = not spawn,
            clone_decoratives = not spawn and region == 5,
            clear_destination_entities = false,
            clear_destination_decoratives = true,
            expand_map = true
        }
    )

    if spawn then
        -- 出生地固定为可步行的陆地，随后再放入右下角的水池。
        local ground = {}
        for x = 0, square_size - 1 do
            for y = 0, square_size - 1 do
                ground[#ground+1] = {name='grass-1', position={x,y}}
            end
        end
        surface.set_tiles(ground, true)
    end
    Deposits.prepare(area)
    local positions = {
        { x = left_top.x + math.random(1, square_size - 2), y = left_top.y },
        { x = left_top.x,                                   y = left_top.y + math.random(1, square_size - 2) },
        { x = left_top.x + math.random(1, square_size - 2), y = left_top.y + (square_size - 1) },
        { x = left_top.x + (square_size - 1),               y = left_top.y + math.random(1, square_size - 2) }
    }

    local created_chests = {}
    for _, position in ipairs(positions) do
        add_edge(expanse,surface,position,created_chests)
    end
    local before = expanse.unlocked_biomes
    Terrain.convert_tiles(surface, left_top, custom_tier, square_size)
    Terrain.convert_entities(surface, left_top, custom_tier, square_size)
    Terrain.convert_decoratives(surface, left_top, custom_tier, square_size)
    Terrain.place_special_tiered_object(expanse, tier == 10 and 10 or custom_tier, surface, left_top, custom_tier)
    if expanse.unlocked_biomes > before then
        local id=5+expanse.unlocked_biomes
        for _,position in ipairs(expanse.locked_edges[id]) do
            add_edge(expanse,surface,position,created_chests,true)
        end
        expanse.locked_edges[id]={}
    end
    Terrain.ensure_biome_resources(expanse, surface, left_top, custom_tier)
    local cleaned = Terrain.remove_forbidden_tiles(surface, left_top, square_size)
    if cleaned > 0 then
        log('[Expanse] replaced ' .. cleaned .. ' forbidden terrain tiles at ' .. left_top.x .. ', ' .. left_top.y)
    end

    if spawn then
        local a = math.floor((expanse.square_size-1) * 0.5)
        for x = 1, 3, 1 do
            for y = 1, 3, 1 do
                surface.set_tiles({ { name = 'water', position = { a + x + 2, a + y + 2 } } }, true)
            end
        end
        surface.create_entity({ name = 'crude-oil', position = { a - 4, a - 4 }, amount = 1500000 })
        local rock = surface.create_entity({ name = 'big-rock', position = { a + 4, a - 4 } })
        if rock then expanse.rock = script.register_on_object_destroyed(rock) end

        for x = 0, square_size - 1 do
            for y = 0, square_size - 1 do
                if surface.can_place_entity({ name = 'wooden-chest', position = { x, y } }) and surface.can_place_entity({ name = 'coal', position = { x, y }, amount = 1 }) then
                    surface.create_entity({ name = ores[(x + y) % 4 + 1], position = { x, y }, amount = 1500 })
                end
            end
        end
        Planets.double_resources(surface, area)
    else
        Deposits.generate(expanse,surface,left_top,custom_tier,source_surface.map_gen_settings.seed)
    end
    -- 发现时即生成报价，查看 UI 不再扫描全图或改变随机序列。
    for _, chest in ipairs(created_chests) do
        if chest.valid then Public.set_container(expanse, chest) end
    end
    return true
end

local quality_multipliers = {
    normal = 1, uncommon = 6, rare = 36, epic = 216, legendary = 1296
}

function Public.normalize_price(price)
    local merged = {}
    local order = {}
    for _, item in pairs(price) do
        local count = item.count * (quality_multipliers[item.quality] or 1)
        local entry = merged[item.name]
        if not entry then
            entry = { name = item.name, count = 0, quality = 'normal' }
            merged[item.name] = entry
            order[#order + 1] = entry
        end
        entry.count = entry.count + count
    end
    return order
end

local function apply_logistic_requests(entity, price)
    if not entity or not entity.valid then
        return
    end
    local logi = entity.get_logistic_point(0)
    if not logi then
        return
    end
    for i = logi.sections_count, 1, -1 do
        logi.remove_section(i)
    end
    logi.add_section()
    local section = logi.get_section(1)
    if not section then
        return
    end
    for slot = 1, #price, 1 do
        local item = price[slot]
        section.set_slot(slot, {
            value = { name = item.name, quality = item.quality, comparator = '=' },
            min = item.count,
            import_from = 'nauvis'
        })
    end
end

local pair_offsets = {
    { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 },
    { 2, 0 }, { -2, 0 }, { 0, 2 }, { 0, -2 },
    { 1, 1 }, { -1, 1 }, { 1, -1 }, { -1, -1 },
    { 3, 0 }, { -3, 0 }, { 0, 3 }, { 0, -3 }
}

local function find_pair_position(expanse, entity, left_top)
    local surface = entity.surface
    local base = entity.position
    for _, offset in ipairs(pair_offsets) do
        local position = { x = base.x + offset[1], y = base.y + offset[2] }
        if surface.can_place_entity({ name = 'requester-chest', position = position, force = 'neutral' }) then
            local target = get_left_top(expanse, position, surface)
            if target and target.x == left_top.x and target.y == left_top.y then
                return position
            end
        end
    end
    -- 贴边有水或建筑时，副箱也可放在已解锁的内侧，直接共享主箱目标。
    return surface.find_non_colliding_position('requester-chest', base, 5, 1)
end

local function draw_pair_text(original, copy)
    local a = original.entity.position
    local b = copy.entity.position
    return rendering.draw_text({
        text = '2选1',
        surface = original.entity.surface,
        target = { x = (a.x + b.x) * 0.5, y = (a.y + b.y) * 0.5 - 3 },
        color = { r = 1, g = 0.85, b = 0.15 },
        scale = 1.5,
        font = 'default-bold',
        alignment = 'center',
        scale_with_zoom = true
    })
end

local function remove_pair_copy(expanse, container)
    local copy_unit = container.pair_copy_unit
    if copy_unit then
        local copy = expanse.containers[copy_unit]
        if copy then
            if copy.entity and copy.entity.valid then
                spill_chest(copy.entity)
            end
            Public.remove_old_renders(copy)
            if copy.entity and copy.entity.valid then
                copy.entity.destroy()
            end
            expanse.containers[copy_unit] = nil
        end
        container.pair_copy_unit = nil
    end
    if container.pair_text_id and container.pair_text_id.valid then
        container.pair_text_id.destroy()
    end
    container.pair_text_id = nil
    container.pair_dirty = false
end

local function create_pair_entity(expanse, original, left_top)
    local position = find_pair_position(expanse, original, left_top)
    if not position then return end
    local entity = original.surface.create_entity{name = 'requester-chest', position = position, force = 'neutral'}
    if entity then
        entity.destructible = false
        entity.minable_flag = false
    end
    return entity
end

function Public.create_pair_placeholder(expanse, original_entity, left_top)
    if not original_entity or not original_entity.valid then return end
    expanse.pair_placeholders = expanse.pair_placeholders or {}
    expanse.pair_placeholder_by_original = expanse.pair_placeholder_by_original or {}
    if expanse.pair_placeholder_by_original[original_entity.unit_number] then return end
    local placeholder = create_pair_entity(expanse, original_entity, left_top)
    if not placeholder then return end
    expanse.pair_placeholders[placeholder.unit_number] = {
        entity = placeholder,
        original_unit = original_entity.unit_number,
        left_top = left_top
    }
    expanse.pair_placeholder_by_original[original_entity.unit_number] = placeholder.unit_number
    return placeholder
end

-- 转成副箱和取消占位都要同步清掉两份索引。转成副箱时保留原实体及箱内物品。
local function take_placeholder(expanse, original_unit)
    local index = expanse.pair_placeholder_by_original
    local unit = index and index[original_unit]
    if not unit then return end
    index[original_unit] = nil
    local pending = expanse.pair_placeholders
    local placeholder = pending and pending[unit]
    if pending then pending[unit] = nil end
    local entity = placeholder and placeholder.entity
    if entity and entity.valid then return entity end
end

function Public.clear_pair(expanse, container)
    if not container then return end
    remove_pair_copy(expanse, container)
    local unit = container.unit_number or (container.entity and container.entity.valid and container.entity.unit_number)
    local placeholder = take_placeholder(expanse, unit)
    if placeholder then
        spill_chest(placeholder)
        placeholder.destroy()
    end
end

local function has_quality(price)
    for _, item in pairs(price) do
        if item.quality ~= 'normal' then return true end
    end
    return false
end

function Public.ensure_pair(expanse, container)
    if not container or container.is_pair_copy then return end
    -- 分批交货后即使主箱只剩普通物品，也保留副箱的独立进度。
    local copy_unit = container.pair_copy_unit
    local copy = copy_unit and expanse.containers[copy_unit]
    if copy and copy.entity and copy.entity.valid and not container.pair_dirty then
        if not container.pair_text_id or not container.pair_text_id.valid then
            container.pair_text_id = draw_pair_text(container, copy)
        end
        return
    end
    if not copy_unit and not has_quality(container.price) then
        return Public.clear_pair(expanse, container)
    end

    remove_pair_copy(expanse, container)
    local original_unit = container.entity.unit_number
    local copy_entity = take_placeholder(expanse, original_unit)
        or create_pair_entity(expanse, container.entity, container.left_top)
    local normal = Public.normalize_price(container.price)
    if not copy_entity then
        -- 水面或建筑挤掉副箱时，主箱直接采用同一份普通替代价。
        Public.remove_old_renders(container)
        container.price = draw_price(container.entity, normal)
        return
    end
    local copy_price = draw_price(copy_entity, normal)
    local copy_container = {
        entity = copy_entity,
        left_top = container.left_top,
        price = copy_price,
        unit_number = copy_entity.unit_number,
        is_pair_copy = true,
        pair_original_unit = original_unit
    }
    expanse.containers[copy_entity.unit_number] = copy_container
    container.pair_copy_unit = copy_entity.unit_number
    container.pair_dirty = false
    container.pair_text_id = draw_pair_text(container, copy_container)

    apply_logistic_requests(copy_entity, copy_price)
end

local function init_container(expanse, entity, budget)
    local left_top = get_left_top(expanse, entity.position, entity.surface)
    if not left_top then
        return
    end
    local tier, distance = calculate_tier(expanse, left_top)
    local cell_value = budget or get_cell_value(expanse, left_top, distance) * tier_multi[tier]
    local item_stacks = {}
    local locker = tier_lockers[tier]
    if locker then
        item_stacks[locker] = {['normal'] = 10}
    end
    local roll_budget = math.floor(cell_value / 3)
    for _ = 1, 3 do
        for _, stack in pairs(Price_raffle.roll(roll_budget, 3, tier)) do
            local counts = item_stacks[stack.name] or {}
            counts[stack.quality] = (counts[stack.quality] or 0) + stack.count
            item_stacks[stack.name] = counts
        end
    end

    local price = {}
    for name, counts in pairs(item_stacks) do
        for quality, count in pairs(counts) do
            price[#price + 1] = {name = name, count = count, quality = quality}
        end
    end
    draw_price(entity, price)
    if _DEBUG then
        game.print('distance: ' .. distance .. ', tier: ' .. tier .. ', value: ' .. cell_value)
    end
    local containers = expanse.containers
    local container = {
        entity = entity,
        left_top = left_top,
        price = price,
        tier = tier,
        unit_number = entity.unit_number,
        pair_dirty = true
    }
    containers[entity.unit_number] = container
    return container
end

local function get_remaining_budget(container)
    local budget = 0
    for _, item_stack in pairs(container.price) do
        budget = budget + (item_stack.count * Price_raffle.get_item_worth(item_stack.name, qualities[item_stack.quality]))
    end
    return budget
end

function Public.make_key(name, quality)
    return name .. '|' .. quality
end

function Public.split_key(key)
    return string.match(key, '^(.-)|(.+)$')
end

local function record_cost(expanse, name, quality, count)
    local key = Public.make_key(name, quality)
    expanse.cost_stats[key] = (expanse.cost_stats[key] or 0) + count
end

function Public.finish_container(expanse, container)
    local original = container
    if container.is_pair_copy then
        original = expanse.containers[container.pair_original_unit] or container
    end

    local left_top = original.left_top or container.left_top
    if not left_top or expanse.grid[left_top.x .. '_' .. left_top.y] or not Terrain.accessible(expanse,left_top)
        or not game.surfaces[expanse.source_surface] then return end
    local expansion_position = {
        x = left_top.x + math.floor(expanse.square_size * 0.5),
        y = left_top.y + math.floor(expanse.square_size * 0.5)
    }

    if original.pair_text_id and original.pair_text_id.valid then
        original.pair_text_id.destroy()
    end
    original.pair_text_id = nil

    local to_destroy = {}
    local seen = {}
    local function add(c)
        if c and c.unit_number and not seen[c.unit_number] then
            seen[c.unit_number] = true
            to_destroy[#to_destroy + 1] = c
        end
    end
    add(original)
    if original.pair_copy_unit then
        add(expanse.containers[original.pair_copy_unit])
    end
    add(container)

    for _, c in pairs(to_destroy) do
        if c.entity and c.entity.valid then
            spill_chest(c.entity)
        end
    end
    for _, c in pairs(to_destroy) do
        Public.remove_old_renders(c)
        if c.entity and c.entity.valid then
            c.entity.destroy()
        end
        expanse.containers[c.unit_number] = nil
    end

    original.pair_copy_unit = nil
    original.pair_dirty = false

    if Public.expand(expanse, left_top) then return expansion_position end
end

-- 同一地块的主副箱只进入抽签一次，沿用正常交货的清箱及开地流程。
function Public.buy_land(expanse)
    if not game.surfaces[expanse.source_surface] then return end
    local choices, seen = {}, {}
    for _, c in pairs(expanse.containers) do
        local pos = c.left_top
        if pos and not c.is_pair_copy and c.entity and c.entity.valid
            and c.entity.surface.index == expanse.active_surface_index then
            local key = pos.x .. '_' .. pos.y
            if not seen[key] and not expanse.grid[key] and Terrain.accessible(expanse,pos) then
                seen[key] = true
                choices[#choices + 1] = c
            end
        end
    end
    if #choices > 0 then
        return Public.finish_container(expanse, choices[math.random(#choices)])
    end
end

-- 把箱子里多放的金币退还给玩家；背包满时散落在箱子位置，不会留在箱内触发重掷。
local function give_back_coins(inventory, player_index, surface, position)
    local count = inventory.get_item_count('coin')
    if count <= 0 then
        return 0
    end
    local removed = inventory.remove({ name = 'coin', count = count })
    if removed <= 0 then
        return 0
    end
    local player = player_index and game.get_player(player_index)
    local inserted = 0
    if player and player.valid then
        inserted = player.insert({ name = 'coin', count = removed })
    end
    if inserted < removed and surface and surface.valid and position then
        surface.spill_item_stack({
            position = position,
            stack = { name = 'coin', count = removed - inserted },
            enable_looted = true,
            allow_belts = false
        })
    end
    return removed
end

local function reroll_offer(expanse, container, inventory, cost, player_index)
    local original = container
    if container.is_pair_copy then
        original = expanse.containers[container.pair_original_unit]
    end
    if not original or not original.entity or not original.entity.valid then
        return nil, false
    end

    local count_removed = inventory.remove({ name = 'coin', count = cost })
    if count_removed < cost then
        if count_removed > 0 then
            inventory.insert({ name = 'coin', count = count_removed })
        end
        return nil, false
    end
    -- 每个蓝箱只重掷一次：只收本次费用，多放的金币立即退回。
    give_back_coins(inventory, player_index, container.entity.surface, container.entity.position)

    record_cost(expanse, 'coin', 'normal', count_removed)
    script.raise_event(expanse.events.gui_update, { item = 'coin', quality = 'normal' })

    Economy.spend(player_index, "reroll", cost)
    local was_copy = container.is_pair_copy
    local budget = get_remaining_budget(original)
    -- 科技包是每块土地的固定门槛，不能在每次重掷时再次叠进随机预算。
    local locker = tier_lockers[original.tier or calculate_tier(expanse, original.left_top)]
    if locker then
        for _, item in ipairs(original.price) do
            if item.name == locker and item.quality == 'normal' then
                budget = budget - math.min(10, item.count) * Price_raffle.get_item_worth(locker, 0)
            end
        end
    end
    budget = math.max(3, budget)
    remove_pair_copy(expanse, original)
    Public.remove_old_renders(original)
    init_container(expanse, original.entity, budget)
    local new_original = expanse.containers[original.entity.unit_number]
    if not new_original then
        return nil, was_copy
    end
    new_original.rerolled = true
    Public.ensure_pair(expanse, new_original)
    apply_logistic_requests(new_original.entity, new_original.price)
    game.print({ 'expanse.chest_reset', { 'expanse.gps', math.floor(original.entity.position.x), math.floor(original.entity.position.y), game.surfaces[expanse.active_surface_index].name } })
    return new_original, was_copy
end

function Public.set_container(expanse, entity, player_index)
    if entity.name ~= 'requester-chest' then
        return
    end
    local unit = entity.unit_number
    local container = expanse.containers[unit]
    if not container and expanse.pair_placeholders and expanse.pair_placeholders[unit] then
        game.print('[Expanse] 先打开旁边的原箱生成价格。')
        return
    end
    container = container or init_container(expanse, entity)
    if not container or not container.entity or not container.entity.valid then
        expanse.containers[unit] = nil
        return
    end
    container.unit_number = container.unit_number or unit
    Public.ensure_pair(expanse, container)

    local inventory = container.entity.get_inventory(defines.inventory.chest)
    if inventory.is_empty() then
        if #container.price == 0 then return Public.finish_container(expanse, container) end
        return apply_logistic_requests(container.entity, container.price)
    end
    local coin_count = inventory.get_item_count('coin')
    local cost = Public.reroll_cost(expanse)
    local original = container.is_pair_copy and expanse.containers[container.pair_original_unit] or container
    if coin_count > 0 and original and original.rerolled then
        local refunded = give_back_coins(inventory, player_index, entity.surface, entity.position)
        if refunded > 0 then
            game.print('[Expanse] 每个蓝箱只能重掷一次，金币已退回。')
        end
    elseif coin_count >= cost then
        local new_container, was_copy = reroll_offer(expanse, container, inventory, cost, player_index)
        if was_copy or not new_container then return end
        container = new_container
    elseif coin_count > 0 then
        game.print('[Expanse] 重掷需要 ' .. cost .. ' 金币。')
    end
    if _DEBUG and inventory.get_item_count('infinity-chest') > 0 then
        remove_pair_copy(expanse, container)
        Public.remove_old_renders(container)
        container.price = {}
    end

    -- 从尾向前删除已满足的需求，避免跳过紧随其后的物品。
    for key = #container.price, 1, -1 do
        local item = container.price[key]
        local removed = inventory.remove{name = item.name, count = item.count, quality = item.quality}
        if removed > 0 then
            item.count = item.count - removed
            record_cost(expanse, item.name, item.quality, removed)
        end
        if item.count <= 0 then
            remove_render(item)
            table.remove(container.price, key)
        end
    end

    if #container.price == 0 then
        return Public.finish_container(expanse, container)
    end

    apply_logistic_requests(container.entity, container.price)
end

function Public.chest_value(expanse, player)
    if not player or not player.valid then return end
    local position = player.position
    local chests = player.surface.find_entities_filtered({ name = 'requester-chest', force = 'neutral', position = position, radius = 10})
    for _, chest in pairs(chests) do
        local container = expanse.containers[chest.unit_number]
        local value = container and get_remaining_budget(container) or 0
        player.print({'expanse.chest_value', value, {'expanse.gps', chest.position.x, chest.position.y, chest.surface.name}})
    end
end

return Public
