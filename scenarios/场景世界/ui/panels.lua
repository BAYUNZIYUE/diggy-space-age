-- UI routing: browsing lives on each player's HUD, not in the reset or leaderboard data.
local Config = require("config")
local Maps = require("maps.init")
local Stats = require("stats")
local LB = require("leaderboard")
local Reset = require("reset")
local Poll = require("poll_data")
local Util = require("ui.util")
local Panel = require("ui.components.panel")
local Layout = require("ui.layout")
local Banner = require("ui.banner")

local BaseScreens = {
  income = require("ui.screens.income"),
  raid = require("raid.ui"),
  scene = require("ui.screens.scene"),
  poll = require("ui.screens.poll"),
  online = require("ui.screens.online"),
  map_reset = require("ui.screens.map_reset"),
  leaderboard = require("ui.screens.leaderboard"),
}
local Panels = {}
local LB_TAB_PREFIX = "sf_lb_tab_"
local MAP_PREFIX = "sf_map_preset_"

local Milestones = require("milestones")
Milestones.on_stage_completed = function(title, subtitle)
  Banner.announce(title, subtitle)
end

function Panels.get_screen(id)
  if id == "raid" then return Maps.raid_enabled() and BaseScreens.raid or nil end
  if id == "income" and (Maps.active().economy or {}).panel == false then return nil end
  -- 地图同名面板优先。只查询需要的面板，不为每次刷新复制整张路由表。
  local screen = Maps.screens()[id]
  if screen == nil then return BaseScreens[id] end
  assert(type(screen) == "table", "maps/<地图>.lua 的 ui.screens 必须是已加载的 screen table")
  return screen
end

function Panels.has_screen(id)
  return Panels.get_screen(id) ~= nil
end

local function selected_reset_preset()
  local id = storage.ui.selected_preset
  return Config.preset_by_id[id] and id or Config.presets[1].id
end

local function browse(player)
  local tags = Panel.hud(player).tags
  local index = Config.presets[tags.preset_index] and tags.preset_index or 1
  local category = Config.category_by_id[tags.category] and tags.category or Config.categories[1].id
  return index, category
end

function Panels.get_open_panel(player)
  local frame = Panel.get(player)
  return frame and frame.tags.panel_id
end

local function props_for(player, id)
  local active_map = Maps.active()
  if id == "raid" or (id == "income" and not Maps.screens()[id]) then
    return nil -- 收益和突袭自行读取本局数据，无需计算在线玩家排名。
  elseif id == "scene" then
    return { map=active_map, map_name=active_map.name, version=Config.version }
  elseif id == "poll" then
    return {
      polls = Poll.list(),
      self_name = player.name,
      is_admin = player.admin == true,
    }
  elseif id == "online" then
    return {
      snapshots = Stats.all_snapshots(true),
      connected = #game.connected_players,
      run_ticks = game.tick - (storage.run and storage.run.start_tick or 0),
      self_name = player.name,
    }
  elseif id == "map_reset" then
    local state = Reset.get_state()
    local preset_id = state == "idle" and selected_reset_preset() or storage.reset.preset_id
    return {
      is_admin = Reset.is_admin(player),
      selected_preset = preset_id,
      selected_preset_name = Util.preset_name(preset_id),
      selected_preset_desc = Config.preset_by_id[preset_id].desc,
      presets = Config.presets,
      state = state,
      confirm_preset = storage.ui.confirm_reset,
      confirm_preset_name = storage.ui.confirm_reset and Util.preset_name(storage.ui.confirm_reset) or nil,
      ack = storage.ui.map_ack == true,
      progress = Reset.get_progress(),
      countdown_seconds = Reset.countdown_remaining(),
    }
  elseif id == "leaderboard" then
    local index, category = browse(player)
    local preset = Config.presets[index].id
    local counts = {}
    local records = LB.get_records(preset, category)
    for _, entry in ipairs(Config.categories) do
      counts[entry.id] = entry.id == category and #records or #LB.get_records(preset, entry.id)
    end
    return { category = category, categories = Config.categories, counts = counts,
      presets = Config.presets, preset_index = index, records = records,
      gate_label = Config.leaderboard.min_labels[category] or "—" }
  end

  -- 地图专属面板：传一份通用上下文，具体面板自己取用。
  return {
    map = active_map,
    run = storage.run,
    connected = #game.connected_players,
    snapshots = Stats.all_snapshots(true),
    self_name = player.name,
  }
end

local function render_error(err)
  log("[ui] 面板失败：" .. tostring(err))
  game.print("[UI] 面板失败：" .. tostring(err))
end

--- 框架约定：面板底部 action 区没有内容时自动隐藏，避免所有弹窗留一条空白底边。
--- 有内容的 action 才参与布局；投票/在线/金币收益/蓝箱等无底部操作的面板都遵循同一规则。
local function apply_action_visibility(panel)
  local action = panel and panel.action
  if not action or not action.valid then
    return
  end
  action.visible = #action.children > 0
end

function Panels.close(player)
  Panel.close(player)
  if Panels.on_panel_changed then Panels.on_panel_changed(player) end
end

function Panels.open(player, id)
  local screen = Panels.get_screen(id)
  if not screen then return end
  local ok, err = pcall(function()
    local panel = Panel.create(player, {
      id = id,
      title = screen.title or ("[img=utility/bookmark] " .. id),
      title_color = screen.title_color,
      width = screen.width or 620,
      content_height = screen.content_height or 400,
      controls = screen.controls == true,
    })
    if id == "leaderboard" then
      local _, category = browse(player)
      for index, preset in ipairs(Config.presets) do
        if preset.id == selected_reset_preset() then
          Panel.hud(player).tags = { preset_index = index, category = category }
          break
        end
      end
    end
    screen.build(player, panel, props_for(player, id))
    apply_action_visibility(panel)
  end)
  if not ok then
    Panels.close(player)
    render_error(err)
  elseif Panels.on_panel_changed then
    Panels.on_panel_changed(player)
  end
end

function Panels.toggle(player, id)
  if Panels.get_open_panel(player) == id then
    Panels.close(player)
  else
    Panels.open(player, id)
  end
end

function Panels.resize(player)
  local id = Panels.get_open_panel(player)
  local screen = Panels.get_screen(id)
  if not screen then return end
  local ok, err = pcall(function()
    local panel = Panel.resize(player, {
      id = id,
      width = screen.width or 620,
      content_height = screen.content_height or 400,
      controls = screen.controls == true,
    })
    local resize = screen.resize or screen.build
    if resize then
      resize(player, panel, props_for(player, id))
    end
    apply_action_visibility(panel)
  end)
  if not ok then render_error(err) end
end

local function refresh_view(player, id, reset_scroll)
  local screen = Panels.get_screen(id)
  if not screen or not screen.refresh then return end
  local panel = Panel.parts(Panel.get(player))
  screen.refresh(player, panel, props_for(player, id))
  apply_action_visibility(panel)
  if reset_scroll then panel.scroll.scroll_to_top() end
end

local function refresh_panel(player, id, reset_scroll)
  local ok, err = pcall(refresh_view, player, id, reset_scroll)
  if not ok then render_error(err) end
end

function Panels.refresh(player, catch_up)
  local id = Panels.get_open_panel(player)
  if not id then return end
  if Reset.get_state() ~= "idle" and id ~= "map_reset" then
    Panels.close(player)
  elseif id ~= "leaderboard" or catch_up or Panels.get_screen(id) ~= BaseScreens.leaderboard then
    -- 内置榜单在记录变动和切换选项时更新，离线期间的变化在重连时补齐。
    refresh_panel(player, id)
  end
end

-- The record is already in its final sorted bucket. Update only open views of that map.
local function refresh_rank_if_viewing(player, preset_id)
  if Panels.get_open_panel(player) == "leaderboard" then
    local index = browse(player)
    if Config.presets[index].id == preset_id then refresh_view(player, "leaderboard") end
  end
end

LB.on_record_changed = function(preset_id)
  for _, player in pairs(game.connected_players) do
    local ok, err = pcall(refresh_rank_if_viewing, player, preset_id)
    if not ok then render_error(err) end
  end
end

--- 进入/离开远程视图时，若面板还在默认左上角位置，就跟着顶栏下移/上移；用户拖过的位置不动。
function Panels.on_controller_changed(player, old_type)
  local frame = Panel.get(player)
  if not frame or not frame.valid or not frame.location then return end
  local old_y = Layout.top_offset(player, old_type)
  if frame.location.x == 0 and math.abs((frame.location.y or 0) - old_y) <= 1 then
    frame.location = { x = 0, y = Layout.top_offset(player) }
  end
end

function Panels.on_click(player, event)
  local element = event.element
  if not element or not element.valid then return false end
  local name = element.name
  local open = Panels.get_open_panel(player)
  local open_screen = open and Panels.get_screen(open) or nil
  if open_screen and open_screen.on_click then
    local handled, changed = open_screen.on_click(player, event)
    if handled then
      if changed then refresh_panel(player, open) end
      return true
    end
  end
  if open == "leaderboard" and name:sub(1, #LB_TAB_PREFIX) == LB_TAB_PREFIX then
    local index, current = browse(player)
    local category = name:sub(#LB_TAB_PREFIX + 1)
    if Config.category_by_id[category] and current ~= category then
      Panel.hud(player).tags = { preset_index = index, category = category }
      refresh_panel(player, "leaderboard", true)
    end
    return true
  end
  if open ~= "map_reset" then return false end
  if name:sub(1, #MAP_PREFIX) == MAP_PREFIX then
    if not Reset.is_admin(player) then
      player.print("[地图重置] 仅管理员可选择地图。")
      return true
    end
    local preset_id = name:sub(#MAP_PREFIX + 1)
    if Config.preset_by_id[preset_id] then
      storage.ui.selected_preset = preset_id
      storage.ui.confirm_reset = nil
      storage.ui.map_ack = false
      refresh_panel(player, open)
    end
    return true
  end
  if name == "sf_map_reset" then
    if not Reset.is_admin(player) then
      player.print("[地图重置] 仅管理员可重置。")
      return true
    end
    if not storage.ui.map_ack then
      player.print("[地图重置] 请先勾选「我确认」。")
      return true
    end
    storage.ui.confirm_reset = selected_reset_preset()
  elseif name == "sf_map_abort" then
    if not Reset.is_admin(player) then return true end
    storage.ui.confirm_reset = nil
  elseif name == "sf_map_confirm" then
    if not Reset.is_admin(player) then
      player.print("[地图重置] 仅管理员可重置。")
      return true
    end
    if not storage.ui.confirm_reset then return true end
    local preset_id = storage.ui.confirm_reset
    storage.ui.confirm_reset = nil
    local ok, message = Reset.start_countdown(player, preset_id)
    if not ok then player.print("[地图重置] " .. tostring(message)) end
  elseif name == "sf_map_cancel_countdown" then
    if not Reset.is_admin(player) then
      player.print("[地图重置] 仅管理员可取消。")
      return true
    end
    local ok, message = Reset.cancel(player)
    if not ok then player.print("[地图重置] " .. tostring(message)) end
  else
    return false
  end
  refresh_panel(player, open)
  if Panels.on_panel_changed then Panels.on_panel_changed(player) end
  return true
end

function Panels.on_gui_selection_state_changed(player, event)
  local element = event.element
  if not element or not element.valid or element.name ~= "sf_lb_preset"
    or Panels.get_open_panel(player) ~= "leaderboard" then return false end
  local index, category = browse(player)
  local selected = element.selected_index
  if Config.presets[selected] and index ~= selected then
    Panel.hud(player).tags = { preset_index = selected, category = category }
    refresh_panel(player, "leaderboard", true)
  end
  return true
end

function Panels.on_gui_checked_state_changed(player, event)
  local element = event.element
  if not element or not element.valid or element.name ~= "sf_map_ack"
    or Panels.get_open_panel(player) ~= "map_reset" then return false end
  if Reset.is_admin(player) then
    storage.ui.map_ack = element.state == true
    refresh_panel(player, "map_reset")
  end
  return true
end

function Panels.on_gui_closed(player, event)
  local element = event.element
  if element and element.valid and element == player.gui.screen.sf_panel then
    Panels.close(player)
  end
end

return Panels
