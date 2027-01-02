# 新增地图说明

新增地图按 [场景世界建图技能](../.agents/skills/world-new-map/SKILL.md) 执行。`maps/init.lua` 的 `list` 是唯一注册入口。序号按当前最大编号和 order 顺延。当前有 01_expanse、02_danger_ore 和 03_diggy，下一张用 04，之后顺延。完整的「当前地图」介绍接入方式见技能内的场景页模板。

## 已注册地图的图内差异（地图 3 Diggy）

- 出生洞：五颗星球各有 3×3 普通石墙柱矩阵（间距 9：原有四向 4 根 + 中心 1 根 + 四角 4 根；四角只清覆盖物并铺地板，不登记 opened、不扩大出生洞、不计首开统计，Gleba 外观一致且免应力）。出生/重生点避让到相邻 `(0.5, 1.5)`，市场保持 `(0.5, 4.5)`。布局 A 实测：四颗有应力星球出生洞最大应力均 **3.20**、>3.30=**0**、>3.57=**0**；附近建/拆支撑仍会触发重算，但新建普通石墙后新增塌方倒计时为 **0**。
- 应力/支撑：2×2 单元、9×9 开放度核不变，应力下限钳制为 0；支撑为「避雷针式硬圆」（单元中心到实体中心 ≤ 支撑半径即全额叠加，无距离衰减）。新支撑表（centi）：石墙半径 7/8/9/11/13、强度 80/95/110/140/180；小杆 80/85/90/100/110、中杆 80/90/100/115/130、大杆 80/100/120/150/180、变电站 80/90/100/115/140、门 80/85/90/95/100；市场 S150/R5、核反应堆 S100/R5；自然岩石 big 40/huge 60、树 20/同格上限 60（半径 4）；地板 60/80/120。保证规则：任何显示蓝圈的支撑物普通品质在完全敞开单元也 ≤3.20（强度 ≥80），蓝圈内即安全区；自然岩石与树不画蓝圈。标定：普通石墙围圈 7×7/9×9/11×11/13×13 与直走廊=0，15×15=3.999952（仍塌方），无支撑 9×9=3.828528，单根普通墙完全敞开=3.20。>3.30 警示、>3.57 150 tick 倒计时与 16 倍扩散保持。句芒星免应力/塌方，前沿树 1～2、层叠石 50%。支撑范围用 `rendering.draw_circle` 仿避雷针蓝圈（仅当前玩家，只对 SUPPORT 表实体/对应手持物品，选中/手持预览；岩石与树不画圈）。
- 出生市场：登记的出生市场（Nauvis）从开局起常驻普通品质 `stone-wall`，每单 1 个、11 金（框架基础价 10.7696 固定向上取整，不随刷新浮动、不参与折扣与随机轮换；`Rules.SPAWN_MARKET_WALL` 可调），无需石墙科技；开局/周期刷新/手动刷新/市场重建/存档重载/切星切回后仍在，其它星球市场与其它地图不出现。实现位于 `maps/diggy/market_pin.lua`，包装 `Market.configure`/`Market.sync_actions`；`maps/03_diggy.lua` 由同一规则派生 `map.market.disabled` 将 `stone-wall` 排除出随机轮换，不会出现重复行或空耗轮换位；关闭 `Rules.SPAWN_MARKET_WALL.enabled` 时两项同时失效。未改公共框架。
- 刷怪：Nauvis 普通虫/沙虫、Gleba 五足虫、Vulcanus 撼地虫；Fulgora/Aquilo 原版无原生虫族，不刷普通虫、不产生震动预警/噪音波，仅环境威胁。建设机器人可正常拆除并挖掘前沿覆盖物，塌方不埋飞行机器人。
- 星球特色补全（缺省密度异常不改）：① 静态液体取液池（`maps/diggy/liquid_pools.lua` + `Rules.LIQUID_POOLS`）：Nauvis 水湖（20 深，0.1%，间距 16；初值 0.0004 因矿格预检通过率低调至 0.001）、Gleba 湿地（20，0.05%，14）、Fulgora 油海 `oil-ocean-shallow`（20，0.05%，14）、Aquilo 氨海 `ammoniacal-ocean`（25，0.05%，14）、Vulcanus 静态熔岩取液池（30，0.08%，24，抽 `lava`）；池体 21 格永久不扩散/不冷却，腔室 85 格（29 圆腔+四向干岸码头）保证四个主方向 `(0,±3)/(±3,0)` 干岸可直接放 `offshore-pump`；动态熔岩泵禁令与退款保留，泵相邻熔岩全属 `state.liquids.pools` 静态池才豁免（`Lava.is_pump_banned` 两参保守禁）。液体集合统一 `Rules.LIQUID_TILES`（25 种）：应力不计开放负载、塌方不填、熔岩不流入/救援避让、撼地虫不计面积、绿洲不覆写。② Gleba 天然土 `Rules.GLEBA_SOIL`（噪声 scale 20、阈值 0.80 + 出生洞外 `(±15,0)` 保底土斑）：农业塔直接种。③ Aquilo `fluorine-vent`/`crude-oil` 走独立 `extra_chance` 流（0.0006/0.0008，深度≥30），不稀释锂盐水/冰山；`pumpjack` 抽取。旧存档：已生成区域不变，新规则只作用于之后挖开的首开格（保底土斑同理）；`state.liquids` 缺省由首个 tick `State.normalize` 补齐，`on_load` 零写入。旧存档的 `Lava.reject_pump` 对非 Diggy 表面也加了守卫。
- 测试：`diggy_check`、`diggy_perf_check`、`diggy_reload_check`（命令与向量/重载/性能工具见场景 `README.md` 与 `HANDOVER.md` 第 4 节；`proofs/diggy/vectors/vectors.jsonl` 已按新模型重新生成）；出生市场常驻石墙覆盖开局、周期/手动刷新、切星切回、市场重建、存档重载、非出生市场与切图隔离及购买记账。
- 性能：`Stress.compute_cell` 使用不写 storage 的运行时支撑索引（按 32×32 chunk 缓存支撑实体/树组，按偶数 2×2 单元缓存 `support_centi`）与 opened/cover 数缓存；失效覆盖实体建造/挖掘/死亡/脚本销毁/克隆/粘贴/旋转/翻转/传送及 Frontier 覆盖物增删、换周目与离场；熔岩清除实体前显式撤销支撑索引；带致命伤害后脚本销毁的路径由框架重置流程覆盖；几何批处理异常用 `xpcall`+`abort` 强制 flush。开格/前沿墙批量合并 `set_tiles`、覆盖物创建与 `Stress.invalidate_many`，事件路径 `dig_tile` 与 `Stress.entity_changed` 不再重复入队。蛇形洞/房间由 `Frontier.open_carved_tiles` 批量开凿并按原顺序模拟临时墙 cover_id，任务可存档于 `state.jobs.carves`，每 tick 最多 `Rules.CARVE_BUDGET=16` 格；首开钩子顺序不变，Vulcanus 后续 Lava/Demolishers 钩子延迟到开凿完成。塌方到期先重算当前应力，仍超阈值才确定格集合并吸收兄弟倒计时，再以 `phase="filling"` 任务每 tick 最多 `Rules.COLLAPSE_FILL_BUDGET=4` 格填墙；填格期间暂停应力脏单元/到期判定，几何失效在完成时合并；单次塌方结果不变，但多个塌方同时到期时，后判定的会按已填格后的几何重算，最终塌方格可能略少（验收稳态约 1956 vs HEAD 1960 格、held 295 vs 296）；填格期间（最长 14 tick）玩家在未填的格上建支撑，`fill_tile` 会跳过该格。倒计时提示保留到填格完成（仅时序延后），中途保存/重载继续。QA 基准复测：单块新 pad 岩石 whole 峰值 10.43→**5.65 ms**、既有岩石 10.71→**5.21 ms**、既有石墙 22.46→**3.14 ms**；32×32 岩石 50/100/200 机器人超 16.7 ms tick 67/153/498→**0/0/0**，32×32 石墙 200 机器人 226→**0**；`compute_cell` 稳态微基准（N=1000）新 pad/既有岩石/既有石墙/32×32 岩石 100 约 **0.063/0.072/0.111/0.089 ms**，较改前 0.393/0.845/1.253/3.293 ms 大幅下降；`diggy_perf_check` 总排空 724→**530 ms**。真实 autosave3 副本 6800 单元新旧 `compute_cell` 逐位相等，四场景快照与中途保存重载校验通过。

## 按需声明本图差异

建图前先问用户尚未明确的玩法参数。普通地图可省略下列设置。

- 核安全默认开启，只有 `features.nuclear_safety = false` 才关闭。地图 1、2、3 已显式开启。保留原子弹科技和配方，框架负责退弹、拦截在飞核弹和反应堆受击降至 900℃。专属清场逻辑若用 `entity.die()`，在文件顶部加载 `local Safety = require("nuclear_safety")` 并在直接摧毁前调用 `Safety.cool(entity)`。无需专属 UI 或清理钩子。隔离验证用 `nuclear_check` 和 `tools/test_raid.ps1`。

- 框架自动向首次进入本图的玩家显示地图编号（`order`）、名称（`name`）和 QQ 群邀请。每位玩家在同一存档内每张图仅收到一次。首次欢迎语自动在聊天栏和屏幕上方显示。地图介绍可在文件顶部加载 `local EntryNotice = require("ui.entry_notice")`，在 `on_enter` 调用 `EntryNotice.introduce("你已进入山脊工厂。")`，按实际图名和玩法改写。框架保留聊天记录，屏幕提示显示 300 刻（正常速度 5 秒），重置时自动清理。不要另发相同消息。
- 可选 `initial_records = {victory = {ticks = 24368467, ids = {"示例甲", "示例乙"}}}` 为指定分类提供一条原档成绩。用时以 tick 保存，玩家按原贡献顺序排列。建档时导入一次，与新成绩按用时升序排列，占用正式名次，删除或清空后不再补回。没有旧成绩的地图省略此字段。
- 有完整个人统计时可用有序的 `players` 快照数组代替 `ids`，另用 `achieved_tick` 保存原达成刻。参见[危险矿场 Y](danger_ore/initial_records.lua)。相同用时、相同顺序的玩家名单视为重复。原档未记录的统计不要补零。
- 仅当原档确认按全员贡献截取且有保存上限时，才声明 `recorded_limit`。若明确指定用较早备份补录，按顺序追加到 `players`，保留原始上限供悬停说明来源，参见[以物换地](01_expanse.lua)的首项。
- 「在线」只显示当前连接的玩家。里程碑排名包含已下线且累计活跃满 30 分钟的玩家，按贡献分降序、同分按 ID 升序，悬停查看达成时离线名单。
- 新图自动继承[全局贡献计分](../contribution.lua)，无需配置。重置时清空本局统计，保留各图历史。新里程碑只记录本局活跃满 30 分钟的前 6 人。切图后检查在线面板的活跃时间从头累计，旧榜的名单和分数保持原样。
- 出生搜索使用 spawn.radius 与 spawn.allowed(x, y)。市场位置和行为由 market.spawn_offset、fixed_center、repairable、reset_delay_ticks 决定。
- 每次建图分别确认 `economy.time_income`（时间工资，默认开）和 `economy.research_income`（按科技进度提高每分钟工资，默认关）。两项可同时开启或关闭。时间每分钟 5 金起，每满一小时加 5，最高 200。科技含无限等级共用 700 上限。两项合计单人最高 900 金/分钟，地图专属收入另计。以物换地保留时间和土地收入，开局 8、最高 1100，科技收入关闭。
- 杀虫奖励由 `kill_rewards.lua` 统一结算。建图时确认是否开启、基础倍率及是否随品质提高。在 economy 表设置 `kill_income`（默认 false）、`kill_multiplier`（默认 1）、`kill_quality`（默认 false，开启后普通至传说依次乘 1、2、4、6、8）。小至巨兽沙虫基础 2/5/10/10 金，两类虫巢各 10，重踏五足虫 500/2500/5000。开启杀虫后默认含小、中、大撼地虫 1000/5000/10000 金，按整虫死亡结算一次，不乘品质。以物换地配置 `demolisher_income = false` 排除撼地虫。
- 个人击杀归本人，公共防御由在线活跃玩家均分，余数轮转。即时结算，10 秒无新奖励合并公告。面板显示个人与全场应得，背包满时按原规则补发。独立于工资和服务费。以物换地开 10 倍，不乘品质。新图不要另注册发奖事件。验证关闭不发、个人与炮塔分配、品质倍率、切图清空统计及未播公告。
- `time_multiplier`、`research_multiplier` 默认 1，各自受 200、700 硬上限限制。研究成本倍率与收入倍率独立。按本阵营当前已完成的可用科技累计，脚本直接点亮也计入，撤销后扣回，重置清零。无瓶触发不计，完成研究不再即时发币。
- `multiplayer`、`afk_penalty`、`panel` 默认都开。合计前 12 金每人全额，超出部分除以同阵营有效人数的平方根，合计向下取整。挂机满 10 分钟减半取整，满 15 分钟停发并退出分母。离线、旁观、无角色不参与。满包欠款本局补发。
- 顶栏与面板保留 ID `income`，不要重复注册。额外收入由 `economy.extra_income()` 返回分配前的增量，配合 `extra_title`、`extra_detail()` 展示。默认市场刷新按玩家阵营分配后、挂机前的分钟工资计价，原生市场最低 1 金。
- ui.draw_map(body, width, text_width, block) 只绘制当前地图正文。按钮的 update(player, button) 更新标题和提示。当图标为 `utility/side_menu_*` 时，框架单独绘制图标，地图的 `update(player, button)` 只更新文字和提示，不向标题重复写入图标。窄屏自动隐藏此类图标。参考 `maps/expanse/ui.lua`。
- reset_command 可声明本图管理员重开命令。tests 用测试名映射模块路径，仅在对应测试模式下加载。

## 可选的虫群突袭

新建地图先确认是否启用，省略 `raid` 或设置 `raid.enabled=false` 均关闭。开启需要出生市场。玩法、收益及阶段规则见[突袭说明](../raid/README.md)。地图自行处理保护期、地块边界、其他入侵错峰等差异，公共模块不判断地图 ID。

在地图入口设置 `raid={enabled=true}` 即使用全部默认值。完整字段见 [_template.lua](_template.lua)。时间单位为秒，`protection=0` 关闭保护，`first` 默认跟随 `interval`，`warning` 必须为正且小于两者。`lifetime` 和 `worm_lifetime` 设 0 分别关闭对应清理。距离按格，`ranges` 为递增正数数组，`points` 为正整数。回调参数 `ctx` 包含出生市场 `market`、表面 `surface`、下一波 `number` 和已过在线秒数 `elapsed`。

- `before_warning(ctx)` 返回 `"defer"` 每秒重试，返回 `"skip"` 取消本次，其他返回值继续。
- `take_extra(ctx)` 是可选的额外波入口。定时间隔必须大于 `2 * warning + 1` 秒。保护结束且距下一次定时波超过两段预警时长时，每秒最多取一次。无事件或地图要暂缓时返回 nil，否则从本图队列取出一组坐标。额外波直接使用这组坐标，绕过定时波的 before_warning 和 positions，仍会验证落点、寻路并完整预警。排队数据放在本图本局状态内，保护期勿入队。两类突袭共用波次、出场频率与奖励，额外波不重置定时波。参考[危险矿场接入](danger_ore/raids.lua)。
- `allow_unit` 在预览时可能没有 `ctx.points`，锁定时可读取已选坐标数组及 `ctx.extra`（是否额外波）。
- `positions(ctx)` 返回坐标数组，长度决定生成点数。预警前只调用一次。任一无效、中心距市场小于 16 格、标记重叠或寻路失败均取消整波。省略此回调才使用框架随机选址。
- `valid_site(surface, point)` 是可选的清场前复核。仅做判断，所有点都返回真才清建筑并出兵，任一点失效取消整波。省略时不再检查。参见[以物换地外沿选址](expanse/raids.lua)。
- `allow_unit(ctx,name)` 是无副作用的布尔判定。禁止的特殊虫不生成，普通虫退为小型撕咬，连替代单位也被禁时取消。预警后不再查询。

开启后，框架自动在金币收益旁显示红色中型撕咬虫图标和「分:秒」，点击进入独立的[虫群突袭面板](../raid/ui.lua)。顶栏显示距最近一波的时间，首波计入保护期，预警仍由聊天栏播报。关闭时按钮和面板都隐藏。框架保留 `raid` 按钮和面板 ID。地图无需注册按钮、加载界面或嵌入倒计时。

重开、切图由框架清理 `storage.run.raid`、实体、图标和未结算波次。图内额外状态仍由本图负责。

## 最小地图文件

```lua
return {
  id = "my_map",
  name = "我的地图",
  desc = "地图重置页显示的地图说明。",
  intro = "场景面板「场景世界」里的一句话简介；不写则显示 desc。",
  order = 3,
  map_gen_preset = "default",
  -- 通关检测是基础 UI，默认显示；只有明确不想显示时才写：
  -- features = { victory_check = false },
}
```

然后把 `require("maps.03_my_map")` 加进 `maps/init.lua` 的 `list`。

## 通关条件

每张地图可以不同，满足任意一项即可通关：

```lua
return {
  -- 其他字段...
  victory = {
    conditions = {
      { technology = "research-productivity", name = "科研产能", level = 44 },
      { technology = "mining-productivity-3", name = "采矿产能", level = 222 },
    },
  },
}
```

科技可以写单个 `technology`，也可以写 `technologies = { ... }` 按顺序找第一个存在的科技。

## 自定义表面 / 特殊重置

普通新图默认在 Nauvis 重建。以物换地使用 Nauvis，另建隐藏地形源 expanse_source 提供克隆地块。地图可以接管出生区的重建流程。

```lua
surface_name = "nauvis",
market = { spawn_offset = { x = 0, y = 3 } },

on_reset_rebuild = function(r)
  local surface = Expanse.init()
  local spawn = game.forces.player.get_spawn_position(surface)
  r.spawn = { x = spawn.x, y = spawn.y }
  r.surface = surface.name
  return surface
end,

on_leave = function()
  Expanse.restore_map_settings()
end,
```

- `surface_name`：这张地图使用的表面名；市场也会按这个表面放置。
- `on_reset_rebuild`：重置重建阶段调用，返回地图表面；必须自己设置 `r.spawn` 和 `r.surface`。
- `on_leave`：切换到其他地图前调用，用来恢复全局设置。

## 市场与收益

默认继承框架统一市场和时间收益，不要复制旧版价格与品质倍率配置。需要本图特有的服务时，参考 `01_expanse.lua` 的 `market.extra_action`，在本图模块实现。对照 `market.lua` 的 `Market.action_terms` 和 `ui/shop.lua` 的确认、退款、记账流程验证。

## 挂地图专属 UI

```lua
return {
  -- 其他字段...
  ui = {
    top_buttons = {
      {
        id = "my_map_panel",
        caption = "地图功能",
        icon = "utility/side_menu_map_icon",
        tooltip = "我的地图专属面板",
        -- 可选：insert_before = "leaderboard"
      },
    },
    screens = {
      my_map_panel = "maps.03_my_map_ui",
    },
  },
}
```

`ui.screens` 的值写模块路径字符串即可。`maps/ui_loader.lua` 会在 `control.lua` 解析期、config 加载完之后统一 `require`，所以地图 UI 模块可以正常 require config / ui.util，不会形成循环加载。

`Panels.get_screen(id)` 对保留的 `raid` 使用框架独立面板，其他 ID 优先查当前地图的同名面板，再查基础面板。`economy.panel = false` 会隐藏收益按钮并禁用对应面板。动态行可以用 `H.info_row(panel.content, "进度", "0", {name="sf_ridge_progress"})` 创建，刷新时直接更新 `panel.content.sf_ridge_progress_row.sf_ridge_progress.caption`。

面板 screen 至少提供：

```lua
local Screen = {
  title = "[img=utility/side_menu_map_icon] 地图功能",
  title_color = T.color.header_kills,
  width = 648,
  content_height = 320,
}
function Screen.build(player, panel, props) ... end
function Screen.resize(player, panel, props) ... end -- 可选
return Screen
```

面板外壳由 `ui/components/panel.lua` 统一创建：左上角弹出、可拖动、实际宽度固定为排行榜宽度。`width` 保留为声明，不决定实际宽度。

`props` 是通用上下文：`map`、`run`、`connected`、`snapshots`、`self_name`。

地图专属按钮的 `id` 需要有同名的 `ui.screens` 项；Topbar 会把它当成面板开关。`detect_victory` 已经移到场景世界基础顶栏，不要在地图 `ui.top_buttons` 里重复添加。面板还可以提供 `on_click(player, event)` 和 `refresh(player, panel, props)`。`on_click` 返回 `true` 表示已处理；第二个返回值返回 `true` 时，路由会在点击后自动刷新该面板。

## 功能开关

- 「通关检测」是场景世界基础顶栏按钮，默认所有地图都显示，不需要放进 `ui.top_buttons`。
- 只有明确不想显示时才写 `features = { victory_check = false }`。
- 通关检测只统计**已研发等级**，未研发时按 0 计算。
- 没有配置 `victory.conditions` 的地图会使用 `Config.victory_defaults`（默认 222 级采矿产能或 44 级科研产能）。

## 状态

地图文件不要保存运行时状态；统一放 `storage`，否则重载/多人同步会出问题。
