-- 地图生成专用的只读数学工具，不修改全局 math。
local mathx = {}
for key, value in pairs(math) do
  mathx[key] = value
end
mathx.tau = 2 * math.pi
if not mathx.atan2 then
  mathx.atan2 = function(y, x)
    return math.atan(y, x)
  end
end
return mathx
