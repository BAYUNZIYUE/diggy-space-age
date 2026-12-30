-- 收益按百分之一金累计。分类只看研究配料，不看科技名称或当前阶段。
local Research = { cap = 700 }
Research.tiers = {
  {"红瓶",60}, {"绿瓶",100}, {"军事瓶",125}, {"蓝瓶",175},
  {"紫瓶",250}, {"黄瓶",250}, {"紫黄双瓶",300}, {"太空瓶",400},
  {"冶金瓶",650}, {"电磁瓶",650}, {"农业瓶",650},
  {"双外星瓶",900}, {"三外星瓶",1200}, {"低温瓶",1500}, {"钷素瓶",2000},
  {"无限科技",50},
}

local packs = {}
for i,name in ipairs({"automation","logistic","military","chemical","production","utility",
    false,"space","metallurgic","electromagnetic","agricultural",false,false,"cryogenic","promethium"}) do
  if name then packs[name.."-science-pack"] = i end
end

function Research.tier(tech)
  if tech.prototype.max_level == 4294967295 then return 16 end
  local highest, outer, purple = 0, 0, false
  for _,ingredient in pairs(tech.research_unit_ingredients) do
    local id = packs[ingredient.name] or 0
    highest = math.max(highest,id)
    if id == 5 then purple = true end
    if id >= 9 and id <= 11 then outer = outer + 1 end
  end
  if highest == 6 and purple then return 7 end
  if highest <= 11 and outer >= 2 then return 10 + outer end
  return highest
end

function Research.scan(force)
  local result = { cents=0, counts={}, totals={} }
  for _,tech in pairs(force.technologies) do
    if tech.enabled and not tech.prototype.hidden then
      local id = Research.tier(tech)
      if id > 0 then
        -- 独立前置等级已有自己的科技，不能重复计入无限段。
        local n = math.max(0,tech.level - tech.prototype.level + (tech.researched and 1 or 0))
        result.counts[id] = (result.counts[id] or 0) + n
        result.cents = result.cents + n * Research.tiers[id][2]
        if id ~= 16 then
          result.totals[id] = (result.totals[id] or 0) + tech.prototype.max_level - tech.prototype.level + 1
        end
      end
    end
  end
  return result
end

-- 同一刻多个玩家共享计算结果，防止脚本改等级、合并阵营后残留旧值。
local run, tick, cache
function Research.invalidate()
  run, tick, cache = storage.run, game.tick, {}
end

function Research.get(force)
  if run ~= storage.run or tick ~= game.tick then Research.invalidate() end
  if not cache[force.index] then cache[force.index] = Research.scan(force) end
  return cache[force.index]
end

return Research
