local Config = require("config")

local Layout = {}

-- 远程视图会把原版顶部栏和场景顶栏一起往下推，面板必须再让出这段高度，避免盖住顶部 UI。
local REMOTE_VIEW_TOP_EXTRA = 64

function Layout.viewport(player)
  local resolution = player.display_resolution
  local scale = player.display_scale
  return math.floor(resolution.width / scale), math.floor(resolution.height / scale)
end

-- 顶栏和面板共用换行条件，倒计时出现后仍让面板紧贴顶栏下方。
function Layout.topbar(player)
  local width = Layout.viewport(player)
  local raid = Config.maps.raid_enabled()
  local income = (Config.maps.active().economy or {}).panel ~= false
  local available = width - (income and 20 or 0) - (raid and 120 or 0)
  if width < 350 then return true, true, 2, raid and 240 or 204 end
  if available < 570 then return true, true, 4, raid and 202 or 166 end
  if available < 840 then return true, true, nil, 130 end
  if available < 1160 then return true, false, nil, 90 end
  return false, false, nil, 52
end

--- 所有面板共用排行榜的宽度预算。
local function panel_width(player)
  local width = Layout.viewport(player)
  local budget = math.min(width - 20, math.max(300, math.floor(width * 0.65)))
  return math.max(1, math.min(Config.ui.panel_width or 648, budget))
end

local function is_remote(controller_type)
  return defines ~= nil and defines.controllers ~= nil
    and controller_type == defines.controllers.remote
end

--- 面板首次弹出时贴在左上角，位置在顶栏下方；远程视图下再下移。
function Layout.top_offset(player, controller_type)
  local _, height = Layout.viewport(player)
  local _, _, _, offset = Layout.topbar(player)
  local controller = controller_type or (player and player.controller_type)
  if is_remote(controller) then
    offset = offset + REMOTE_VIEW_TOP_EXTRA
  end
  return math.max(0, math.min(offset, height - 160))
end

function Layout.panel(player, opts)
  local width, height = Layout.viewport(player)
  local reserved = opts.id == "leaderboard" and 234 or 160
  if player and is_remote(player.controller_type) then
    reserved = reserved + REMOTE_VIEW_TOP_EXTRA
  end
  return panel_width(player),
    math.max(70, math.min(opts.content_height, height - reserved))
end

return Layout
