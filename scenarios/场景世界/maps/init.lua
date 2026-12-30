--[[
地图注册表。

新增地图：
1. 按建图技能新增 maps/NN_id.lua，编号和 order 从已注册地图顺延。
2. 在下面 require 列表里加一行。
3. 需要专属 UI 时，在 map.ui.top_buttons / map.ui.screens 里挂按钮和面板。
   screens 的值可以写模块路径字符串；maps/ui_loader.lua 会在 control.lua 解析期统一 require。
   因为 loader 在 config 加载完之后执行，地图 UI 模块可以正常 require config / ui.util。

地图文件只放数据和 UI 声明，不放游戏状态；游戏状态仍统一放 storage。
]]--

local list = {
  require("maps.01_expanse"),
  require("maps.02_danger_ore"),
  require("maps.03_diggy"),
}

local Maps = {
  all = {},
  by_id = {},
  ids = {},
  tests = {},
}

for index, map in ipairs(list) do
  if type(map) ~= "table" then
    error("maps/init: 地图文件必须返回 table")
  end
  if type(map.id) ~= "string" or map.id == "" then
    error("maps/init: 第 " .. index .. " 张地图缺少 id")
  end
  if type(map.name) ~= "string" or map.name == "" then
    error("maps/init: 地图 " .. map.id .. " 缺少 name")
  end
  if type(map.desc) ~= "string" then
    error("maps/init: 地图 " .. map.id .. " 缺少 desc")
  end
  if type(map.map_gen_preset) ~= "string" or map.map_gen_preset == "" then
    error("maps/init: 地图 " .. map.id .. " 缺少 map_gen_preset")
  end
  if Maps.by_id[map.id] then
    error("maps/init: 地图 id 重复：" .. map.id)
  end

  for name, path in pairs(map.tests or {}) do
    assert(name ~= "selfcheck" and not Maps.tests[name], "测试名重复：" .. name)
    Maps.tests[name] = path
  end
  map.order = map.order or index
  Maps.all[#Maps.all + 1] = map
  Maps.by_id[map.id] = map
end

table.sort(Maps.all, function(a, b)
  if a.order ~= b.order then
    return a.order < b.order
  end
  return a.id < b.id
end)

for _, map in ipairs(Maps.all) do
  Maps.ids[#Maps.ids + 1] = map.id
end

function Maps.active_id()
  local id
  if storage and storage.run then
    id = storage.run.preset_id
  end
  if not id and storage and storage.ui then
    id = storage.ui.selected_preset
  end
  if id and Maps.by_id[id] then
    return id
  end
  return Maps.all[1].id
end

function Maps.active()
  return Maps.by_id[Maps.active_id()] or Maps.all[1]
end

function Maps.title(map)
  return string.format("地图 %d「%s」", map.order, map.name)
end

function Maps.entry_message(map)
  return "你已进入" .. Maps.title(map) .. "。" .. (map.entry_tip or "")
end

function Maps.feature(name)
  local map = Maps.active()
  return map and map.features and map.features[name] == true or false
end

--- 通关检测是框架级 UI：默认所有地图都显示；
--- 地图只有在 features.victory_check = false 时才显式隐藏。
function Maps.victory_enabled()
  local map = Maps.active()
  return not (map and map.features and map.features.victory_check == false)
end

function Maps.raid_enabled()
  local raid = Maps.active().raid
  return raid and raid.enabled == true or false
end

function Maps.ui_buttons()
  local map = Maps.active()
  return map and map.ui and map.ui.top_buttons or {}
end

function Maps.screens()
  local map = Maps.active()
  return map and map.ui and map.ui.screens or {}
end

function Maps.map_gen_preset_for(map_id)
  local map = Maps.by_id[map_id]
  return map and map.map_gen_preset or map_id
end

function Maps.active_surface_name()
  local map = Maps.active()
  return map and map.surface_name or "nauvis"
end

return Maps
