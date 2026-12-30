-- 在死亡事件发生时分配金币，播报只读本轮汇总，不重新判断参与者。
local Economy = require('economy')
local Maps = require("maps.init")
local Rewards = {}
local quality_rates = {normal=1,uncommon=2,rare=4,epic=6,legendary=8}
local function enabled()
    local run = storage.run
    if not run or not run.active or storage.reset.state ~= "idle" then return end
    local cfg = Maps.active().economy
    if cfg and cfg.kill_income == true then return cfg end
end
-- 奖励表只含沙虫、虫巢、重踏五足虫；明确禁止给可移动的撕咬虫/喷吐虫
-- （small/medium/big/behemoth-biter/spitter）发金币，避免刷虫刷钱。
local targets = {
    ['small-worm-turret'] = {'小型沙虫', 2},
    ['medium-worm-turret'] = {'中型沙虫', 5},
    ['big-worm-turret'] = {'大型沙虫', 10},
    ['behemoth-worm-turret'] = {'巨兽型沙虫', 10},
    ['biter-spawner'] = {'撕咬虫巢', 10},
    ['spitter-spawner'] = {'喷吐虫巢', 10},
    ['small-stomper-pentapod'] = {'小型重踏', 500},
    ['medium-stomper-pentapod'] = {'中型重踏', 2500},
    ['big-stomper-pentapod'] = {'大型重踏', 5000},
}

local demolishers = {
    ["small-demolisher"] = {"小型撼地虫", 1000},
    ["medium-demolisher"] = {"中型撼地虫", 5000},
    ["big-demolisher"] = {"大型撼地虫", 10000},
}

local function recipients(cause)
    if not cause or not cause.valid or cause.force ~= game.forces.player then return end
    local kind = cause.type
    if kind:find('turret$') or kind == 'land-mine' or kind == 'artillery-wagon' then
        local players = {}
        for _, player in pairs(game.connected_players) do
            if player.force == cause.force and Economy.activity(player) == 1 then
                players[#players + 1] = player
            end
        end
        return players, true
    end
    local player
    if kind == 'character' then
        player = cause.player
    elseif kind == 'car' or kind == 'spider-vehicle' then
        local driver = cause.get_driver()
        if driver then player = driver.object_name == 'LuaPlayer' and driver or driver.player end
    elseif kind == 'combat-robot' then
        player = cause.last_user
    end
    if Economy.activity(player) == 1 then return {player} end
end

-- 余数轮流发，保证每次实际分配的总数恰好等于赏金。
function Rewards.split(amount, count, cursor, index)
    local extra = (index - 1 - cursor) % count < amount % count
    return math.floor(amount / count) + (extra and 1 or 0)
end

local function pay(event, victim, reward, quality, override)
    local cfg = override or enabled()
    if not cfg or not reward or victim.force ~= game.forces.enemy then return end
    local players, shared = recipients(event.cause)
    if not players or #players == 0 then return end

    local run = storage.run
    local multiplier = cfg.kill_quality and quality_rates[quality] or 1
    local amount = math.floor(reward[2] * (cfg.kill_multiplier or 1) * multiplier)
    if amount <= 0 then return end
    run.kill_income = run.kill_income or {total=0, direct={}, shared={}}
    local stats = run.kill_income
    stats.total = stats.total + amount
    local ledger = shared and stats.shared or stats.direct
    local batch = run.battle or {total=0, kills={}, shares={}}
    run.battle = batch
    batch.last_tick = game.tick
    local label = reward[1]
    batch.kills[label] = (batch.kills[label] or 0) + 1
    batch.total = batch.total + amount
    local cursor = run.reward_cursor or 0
    for index, player in ipairs(players) do
        local share = Rewards.split(amount, #players, cursor, index)
        if share > 0 then
            ledger[player.index] = (ledger[player.index] or 0) + share
            Economy.credit(player, share)
            batch.shares[player.name] = (batch.shares[player.name] or 0) + share
        end
    end
    if #players > 1 then run.reward_cursor = (cursor + amount) % #players end
    return amount
end

-- 仅允许已登记的突袭单位走此入口，奖励独立于自然敌人的开关和倍率。
local raid_size={small=1,medium=2,big=3,behemoth=4}
local raid_quality={normal=1,uncommon=2,rare=3,epic=4,legendary=6}
function Rewards.raid(event)
    local victim=event.entity
    local size,kind=victim.name:match("^(%a+)%-(%a+)$")
    if not raid_size[size] or (kind~="biter" and kind~="spitter") then return 0 end
    local base=kind=="biter" and 2 or 3
    local amount=base*raid_size[size]*raid_quality[victim.quality.name]
    return pay(event,victim,{kind=="biter" and "突袭撕咬虫" or "突袭喷吐虫",amount},nil,{}) or 0
end

function Rewards.on_death(event)
    local victim = event.entity
    local reward = victim and victim.valid and targets[victim.name]
    if reward then pay(event, victim, reward, victim.quality.name) end
end

-- 只按整虫结算，分节死亡不在普通赏金表中。
function Rewards.on_segmented_death(event)
    local cfg = enabled()
    local unit = event.segmented_unit
    if cfg and cfg.demolisher_income ~= false and unit and unit.valid then
        pay(event, unit, demolishers[unit.prototype.name], "normal")
    end
end

function Rewards.flush()
    if not storage.run or not storage.run.active or storage.reset.state~="idle" then return end
    local batch = storage.run.battle
    if not batch or game.tick - batch.last_tick < 600 then return end
    storage.run.battle = nil
    local kills, shares = {}, {}
    for label, count in pairs(batch.kills) do kills[#kills+1] = label .. '×' .. count end
    for name, amount in pairs(batch.shares) do shares[#shares+1] = name .. ' +' .. amount end
    game.print('[杀虫奖励] 击杀' .. table.concat(kills, '、') .. '，共收获金币 ' .. batch.total
        .. '。' .. table.concat(shares, '，'))
end

return Rewards
