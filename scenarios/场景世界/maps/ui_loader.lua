-- 在 control.lua 解析期、config/maps 都加载完之后，把地图 UI 的字符串路径解析成 screen 表。
-- 这样地图 UI 模块可以 require config / ui.util，而不会和 config -> maps.init 形成循环加载。
local Maps = require("maps.init")

local UILoader = {}

function UILoader.load()
  for _, map in ipairs(Maps.all) do
    local ui = map.ui
    if ui and ui.screens then
      for id, spec in pairs(ui.screens) do
        if type(spec) == "string" then
          ui.screens[id] = require(spec)
        end
      end
    end
  end
end

return UILoader
