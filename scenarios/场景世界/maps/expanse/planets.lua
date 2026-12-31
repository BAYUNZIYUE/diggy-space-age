-- 以物换地 专用。只在重建新局时布置样本，登录、切换视角和读档均不补刷。
local Planets = {
    size = 80,
    order = {'vulcanus', 'fulgora', 'gleba'},
    limited = {vulcanus=true, fulgora=true, gleba=true},
}

-- find_entities_filtered 会命中跨边界的碰撞箱。按矿点中心判断归属，避免邻格重复加成。
function Planets.double_resources(surface, area)
    local a, b = area.left_top or area[1], area.right_bottom or area[2]
    local x, y, right, bottom = a.x or a[1], a.y or a[2], b.x or b[1], b.y or b[2]
    for _, ore in ipairs(surface.find_entities_filtered{type='resource', area=area}) do
        local p = ore.position
        if p.x >= x and p.y >= y and p.x < right and p.y < bottom then
            ore.amount = math.min(4294967295, 2 * ore.amount)
        end
    end
end

local ground = {
    vulcanus='volcanic-smooth-stone',
    fulgora='fulgoran-paving',
    gleba='highland-dark-rock',
}

-- 仅登记本局脚本放置的科研样本，不扫描或修改天然资源和玩家种植的作物。
local sample_tech = {
    calcite = 'calcite-processing',
    ['big-volcanic-rock'] = 'tungsten-carbide',
    ['fulgoran-ruin-vault'] = 'recycling',
    ['iron-stromatolite'] = 'agriculture',
    ['copper-stromatolite'] = 'heating-tower',
    ['yumako-tree'] = 'yumako',
    jellystem = 'jellynut',
}

function Planets.sync_samples(event)
    local tech = event.research
    if tech.force ~= game.forces.player then return end
    local samples = storage.run.tech_samples
    local group = samples and samples[tech.name]
    if not group then return end
    for _, sample in ipairs(group) do
        if sample.entity.valid then
            sample.entity.destructible = tech.researched and sample.destructible
        end
    end
end

local function place(surface, name, x, y, amount, plant)
    local spec = {name=name, position={x+0.5, y+0.5}, force='neutral'}
    if amount then spec.amount = amount * 2 end
    if plant then spec.tick_grown = game.tick end
    local entity = surface.create_entity(spec)
    if not entity then error('无法生成行星样本 '..surface.name..'/'..name) end
    entity.minable_flag = true
    local tech = sample_tech[name]
    if tech then
        local run = storage.run
        run.tech_samples = run.tech_samples or {}
        local group = run.tech_samples[tech] or {}
        run.tech_samples[tech] = group
        group[#group+1] = {entity=entity, destructible=entity.destructible}
        if not game.forces.player.technologies[tech].researched then entity.destructible = false end
    end
end

-- 每片固定 25 格，place 内部仍会乘二。
local function patch(surface, name, x, y, total)
    for dx = -2, 2 do
        for dy = -2, 2 do
            place(surface, name, x + dx, y + dy, total / 50)
        end
    end
end

function Planets.prepare(surface)
    surface.request_to_generate_chunks({0, 0}, 2)
    surface.force_generate_chunk_requests()
    local planet = surface.name
    -- 北侧留出步行通道和科技样本区，避开南侧市场的清障范围。
    local area = {{-12, -20}, {13, 8}}
    for _, e in ipairs(surface.find_entities_filtered{area=area}) do
        if e.valid and (e.force.name == 'neutral' or e.force.name == 'enemy')
            and (e.type ~= 'resource' or e.position.y < -3) then
            e.destroy()
        end
    end
    local tiles = {}
    if planet == 'fulgora' then
        for _, t in ipairs(surface.find_tiles_filtered{area={{-40,-40},{40,40}},name={'oil-ocean-shallow','oil-ocean-deep','oil-ocean-shallow-2','oil-ocean-deep-2'}}) do
            tiles[#tiles+1] = {name=ground.fulgora,position=t.position}
        end
        surface.set_tiles(tiles, false, false)
        tiles = {}
    end
    for x = -12, 12 do
        for y = -20, 7 do
            local tile = ground[planet]
            if planet == 'gleba' and y <= -11 then
                tile = x < 0 and 'natural-yumako-soil' or 'natural-jellynut-soil'
            end
            tiles[#tiles+1] = {name=tile, position={x,y}}
        end
    end
    -- 限界后原生液体与虫巢可能全部落在边界外，预留一段岸线和取卵点。
    local liquid = {vulcanus='lava', fulgora='oil-ocean-shallow', gleba='water'}
    local strip = {{13,-12},{22,-2}}
    for _, e in ipairs(surface.find_entities_filtered{area=strip}) do
        if e.valid and (e.force.name == 'neutral' or e.force.name == 'enemy') then e.destroy() end
    end
    for x = 13, 21 do
        for y = -12, -3 do
            local pool = x >= 15 and x <= 19 and y >= -10 and y <= -5
            tiles[#tiles+1] = {name=pool and liquid[planet] or ground[planet], position={x,y}}
        end
    end
    surface.set_tiles(tiles, true, false)
    if planet == 'vulcanus' or planet == 'gleba' then
        -- 市场南侧留出通路和采矿设备空间，避免原生岩浆、悬崖或矿点占位。
        local south = {{-5,8},{6,22}}
        for _, e in ipairs(surface.find_entities_filtered{area=south}) do
            if e.valid and (e.force.name == 'neutral' or e.force.name == 'enemy') then e.destroy() end
        end
        local pad = {}
        for x=-5,5 do
            for y=8,21 do
                pad[#pad+1] = {name=ground[planet],position={x,y}}
            end
        end
        surface.set_tiles(pad, true, false)
        patch(surface, planet == 'gleba' and 'stone' or 'coal', 0, 16, 100000000)
    end
    if planet == 'vulcanus' then
        patch(surface, 'calcite', -7, -15, 100000000)
        patch(surface, 'tungsten-ore', 7, -15, 100000000)
        place(surface, 'sulfuric-acid-geyser', 0, -16, 15000000)
        for x = -8, 8, 4 do place(surface, 'big-volcanic-rock', x, -7) end
    elseif planet == 'fulgora' then
        place(surface, 'fulgoran-ruin-vault', 0, -13)
        patch(surface, 'scrap', -9, -6, 50000000)
        patch(surface, 'scrap', 9, -6, 50000000)
    elseif planet == 'gleba' then
        -- 农业科技包和生物加工厂都需要虫卵。休眠巢不会在玩家到达前产生进攻。
        local nest = surface.create_entity{name='gleba-spawner',position={0,-14.5},force='enemy'}
        if nest then nest.disabled_by_script = true end
        for _, x in ipairs({4, 7, 10}) do
            place(surface, 'iron-stromatolite', -x, -7)
            place(surface, 'copper-stromatolite', x, -7)
            for y = -17, -13, 4 do
                place(surface, 'yumako-tree', -x, y, nil, true)
                place(surface, 'jellystem', x, y, nil, true)
            end
        end
    end
end

return Planets
