-- 在线时间头像：与 danger-ore-space-age 的 player_sprites 同一套图标。
-- 每 15 分钟（54000 tick）换一个，最后停在核反应堆。
local PlayerIcons = {}

local sprites = {
  "item/burner-mining-drill",
  "item/burner-inserter",
  "item/stone-furnace",
  "item/light-armor",
  "item/steam-engine",
  "item/inserter",
  "item/transport-belt",
  "item/underground-belt",
  "item/splitter",
  "item/assembling-machine-1",
  "item/long-handed-inserter",
  "item/electronic-circuit",
  "item/electric-mining-drill",
  "item/heavy-armor",
  "item/steel-furnace",
  "item/gun-turret",
  "item/fast-transport-belt",
  "item/fast-underground-belt",
  "item/fast-splitter",
  "item/assembling-machine-2",
  "item/fast-inserter",
  "item/radar",
  "item/selector-combinator",
  "item/defender-capsule",
  "item/pumpjack",
  "item/chemical-plant",
  "item/solar-panel",
  "item/advanced-circuit",
  "item/modular-armor",
  "item/accumulator",
  "item/construction-robot",
  "item/distractor-capsule",
  "item/bulk-inserter",
  "item/electric-furnace",
  "item/express-transport-belt",
  "item/express-underground-belt",
  "item/express-splitter",
  "item/assembling-machine-3",
  "item/processing-unit",
  "item/power-armor",
  "item/logistic-robot",
  "item/display-panel",
  "item/laser-turret",
  "item/destroyer-capsule",
  "item/power-armor-mk2",
  "item/flamethrower-turret",
  "item/beacon",
  "item/steam-turbine",
  "item/centrifuge",
  "item/nuclear-reactor",
}

local tick_step = 54000

function PlayerIcons.for_ticks(ticks)
  local level = math.floor((ticks or 0) / tick_step) + 1
  level = math.max(1, math.min(level, #sprites))
  return sprites[level]
end

return PlayerIcons
