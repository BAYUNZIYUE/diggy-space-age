# 场景世界 · 交接文档

> 更新时间：2026-12-31<br>
> 接手对象：GPT / 其他 AI / 后续维护者  
> 当前状态：可运行，自检通过；已并入地图 3「Diggy 地心掘进」及 Lean 证明（主分支 1.9.7 文件已并入）<br>
> 场景版本：`1.9.7`<br>
> 基础自检 `tick 121`，地图 1 扩展自检 `tick 11821`；地图 3 的 `diggy_check`/`diggy_perf_check`/`diggy_reload_check` 与向量对比命令见第 2、4 节

## 顶栏图标尺寸

- `ui/topbar.lua` 将宽屏的 `utility/side_menu_*` 图标单独绘制在 32×32 的画布上。原图四周有留白，可见图案约 16 像素。图标不接收交互，点击和提示仍由原按钮处理。用 `Topbar.button(group, id)` 获取实际按钮。切图和分辨率变更沿用顶栏重建流程。
- 危险矿场阈值只更新文字，避免图标重复。Factorio 2.1.28 隔离自检通过 selfcheck 121、danger_ore_check 214、raid_check 4468。模拟 1920、800、480、1600 四种宽度，在两张地图及临时新图核对图标属性、动态刷新、点击和切回，tick 158 通过。图形客户端启动时要求 Steam 重启，未取得实机截图。

## 在线人数、投票弹窗与突袭图标

- `ui/topbar.lua` 构建和每秒刷新时读取 `#game.connected_players`，沿用原按钮及窄屏图标规则。「在线」与人数、红虫图标与倒计时之间各留两个空格。突袭按钮与面板标题共用原版中型撕咬虫 `entity/medium-biter`，倒计时、预警和清理按钮保持原样。
- `control.lua` 将投票创建、投票成功、删除回调接到 `ui/poll_popup.lua`。仅创建时邀请所有在线玩家。个人窗口 `sf_poll_popup` 的标签保存待处理 ID，按发起顺序显示，关闭不投票，不占用 `player.opened`。投票仍以 `storage.polls` 为准，跨图保留。每秒和重连时检查过期，实际提交时由 `Poll.vote` 再次判断。
- Factorio 2.1.28 隔离验证通过 selfcheck 121、danger_ore_check 213、expanse_check 11821、world_check 151、raid_check 4468。临时新图切回验证通过 722，倒计时在每秒刷新后核对。未做真实多客户端测试。
- 顶栏精简后复测通过 selfcheck 121、danger_ore_check 214、raid_check 4468。expanse_check 首轮在第 11400 刻仍有待执行的入侵波次，原代码不变连续两轮通过 11821，波动原因未确认。

## 排行榜离线贡献与旧榜补录

- 排行榜只展示里程碑记录。`Stats.top_players` 对全员结算，按活跃门槛取前六，在上榜快照中保存 `offline`。悬停读取达成时的状态，旧记录没有此字段时不按当前连接状态猜测。后续里程碑沿用开局以来的累计贡献，不修改首榜。
- 「在线」面板使用 `Stats.all_snapshots(true)`，只显示当前连接的玩家。里程碑使用 `Stats.all_snapshots(false)`，不按连接状态分组。重连继续累计，重置清空本局统计。
- 以物换地第 2 代抵达外星用时 3546011 刻，达成刻 3547011。旧脚本只存前四。按用户指定，采用同局 Y 备份（约第 2830470 刻）补录 hijackerfr 和 aoifijspfjasfsffa 及当时的统计。保留 `recorded_limit=4` 供界面说明来源。新场景导入六人。重跑 `LB.seed` 时只为第 0 代、用时和前四名次序匹配的四人记录补缺，保留原有字段，不恢复已删成绩。
- [在线命令](tools/场景世界排行榜在线更新.txt)使用 `sf_lb_only4` 防止重复安装。按 `Stats.all_snapshots` 定义位置区分自动存档脚本和上版框架。已有补丁沿用原事件组，读档时顺序加载。只有安装过 `sf_lb_all3` 或内嵌上版框架时才恢复「在线」。前者仅阻止旧补丁向当次面板列表追加离线行，后者只取已连接玩家。记录匹配按地图、里程碑、局号、用时和 ID 判断，不依赖榜单行号。
- Factorio 2.1.28 隔离自检通过 121，建图技能示例重开、危险矿场和切回通过 151。玩家开着「在线」执行补丁，验证面板仅一人在列、离线玩家仍排榜首，通过 31。自动存档副本经本机 RCON 验证未装、分别装过前三版、三版连续安装、内嵌上版框架、旧成绩已删、重复执行及保存重载。全员离线时「在线」为空，模拟已达成的第一项和个人统计保持不变，第二项仍按全员累计贡献结算。未在正式服执行，未做多客户端实测。

## 三图共用动态贡献计分

- `config.lua` 的 `Config.score` 定义 100 万分及权重。建造、活跃、击杀分、手动挖掘、行走距离依次占 35%、35%、20%、5%、5%。`contribution.lua` 按各项全员总量计算，离线及未达标的玩家也参与。空项按剩余权重重分，全空为 0。最大余数法补齐整分，余数相同按玩家 ID 升序。
- `Stats.tick` 沿用每 60 刻和离线前的采样，按在线时长增量和引擎挂机时间估算活跃。连续无操作超过 5 分钟的部分计挂机，旁观和无角色不计活跃。每 3600 刻重算分数，`Stats.top_players` 在里程碑即时结算。无人活跃满 30 分钟时只记团队用时。金币发放和团队计时独立。
- 新快照的 `shares` 保存加权后的各项占比，每轮计算新建表，不能原地修改。在线面板和新榜悬停共用 `Util.contribution`。旧榜没有该字段，保留原显示和分数。旧榜升级工具仅扩展人数，已同步界面指纹。地图无需新增配置，`Stats.reset` 清空本局数据。
- Factorio 2.1.28 隔离验证通过 selfcheck 121、danger_ore_check 213、expanse_check 11821。连续挂机测试在 19205 刻通过，切换以物换地、危险矿场、临时新图再切回在 16038 刻通过。以物换地 X 副本保存重载后，既有两图旧成绩与新样例 43 万、37 万、20 万分保持原样。未做真实多人联机验证。

## 重置清图与断线补送

- 12 月 28 日事故报告中，客户端和服务器在清图阶段的脚本存储相同，新地星区块计数分别为 16 和 44。旧快照重置完成后仍有 3 名离线玩家身体在中转区，其中 2 人远程视角在新地星。尚未证实哪项操作最先触发同步差异。
- `reset.lua` 移出角色后退出远程视角、清除旧图表，按平台、其余表面、新地星的顺序清图。同类按名称排序，确认平台删除后再推进，超时中止。只在 apply 写入框架地图参数，保留原来的重建选种时机。地图仍负责自己的出生区和地图参数。
- 新周目的 `storage.run.spawn_surface` 记录实际重建表面，`pending_returns` 按玩家索引记录漏送，成功后清除。进服、收尾和非重置期间每 60 刻检查在线玩家。旧档无记录时按 `physical_surface` 识别中转区，不能用远程视角的 `surface`。初始物品仍走原有每局一次的逻辑。
- [旧服在线命令](tools/场景世界重置保护在线更新.txt)使用 utils.event 持久注册，安装与加载时核对旧版 Reset.on_tick 和 stage_join 的定义位置。只用于 Y 同版脚本，正常运行时执行，先备份再安装，成功后保存。正式版自带 recover_player 时补丁自动让位。旧服仍保留原有单人传送失败中止流程，新版改为记录待送回并重试。
- Factorio 2.1.28 隔离验证通过 selfcheck 121、world_check 151、expanse_check 11821。danger_ore_check 曾在祝融请求箱幽灵断言失败一次，未更改代码连续复测通过 214、216，未定位该波动。临时新图继承、重开、切回通过。危险矿场 Y 副本有 115 名离线玩家、9 个平台及共 16 个待清表面。正式脚本与旧服补丁分别在清图中途保存并用 benchmark-consistency 重载两轮，各自校验值一致。另测补丁重复安装、复载后顺序、模拟带角色重连及延迟救援。未完成真实多客户端联机复测。

## 危险矿场采矿产能

在线服若已执行旧撤回命令，通关检测或收益仍显示 1～4 级，先备份再执行[在线修复采矿产能残留](tools/危险矿场在线修复采矿产能残留.txt)。按在线服实时值核对，不依赖旧撤回标志。清除采矿等级、未完成的采矿进度与加成，刷新顶栏和收益，输出两处前后值。超过 4 级拒绝执行。仅用于纠正残留，重新研究后勿再执行。隔离测试复现旧标志阻止处理 3 级，验证 3 级及 4 级清零、5 级拒绝、重载后 0/222 和专项 +0 金/分钟。

旧局可先备份，由管理员整行执行[在线更新](tools/危险矿场采矿产能在线更新.txt)，默认保留已完成等级。仅在需要撤回已完成的 4 级时再执行[撤回 4 级](tools/危险矿场采矿产能撤回4级.txt)。后者仅接受两项前置已完成且无限段下一等级为 5 的状态，每局最多一次，清除采矿产能已完成等级及未完成进度，不退科技包，不追缴已发金币。执行后保存。补丁依赖 utils.event 动态事件，检测到正式版 sync_mining 后自动让位，旧档原有研究完成提示仍会出现。

危险矿场X 隔离服模拟 4 级，验证在线安装、撤回、复载、重新解锁与实验室重研 1～4 级，其他研究保留 43% 进度。重研 4 级后重复执行撤回命令无效。

仅地图 2 生效。所有可用、非隐藏的有限科技均须完成，包含触发式科技，排除无限科技及采矿产能本身。机器人运量独立。额外金币在 50 级达到 +500 金/分钟，采矿加成继续生效。

为保留玩家点击研究时的反馈，科技树按钮沿用原生状态。入队和开始研究时由 `maps/danger_ore/extra_income.lua` 核对条件，未满足则只移出采矿产能，保留已投入的进度，按入队事件的玩家索引发送聊天提醒。收益详情显示尚缺项数，全部完成后全服提示。旧局升级后首次同步按已完成等级补回原来被清零的采矿加成。

隔离自检 selfcheck 121、danger_ore_check 214 通过。专项测试使用实验室完成 1～4 级，覆盖入队拦截、模拟玩家提示、进度保留、撤回有限科技、技术效果重算、同图重开及切回。危险矿场X 副本升级和复载验证 1 级 +10%、每分钟 +10 金、还差 112 项，队列中的其他研究保留 36% 进度。

## 核安全与在线补丁

- `control.lua` 在解析期注册 `nuclear_safety.lua`。地图 1、2、3 显式开启，未设置时默认开启，只有 `features.nuclear_safety=false` 关闭。旧版以物换地曾禁科技、配方和受伤后降至 800℃，现已移除，旧局更新脚本后由 `API.ensure_loaded` 恢复科技及已研发配方。市场禁售不变。
- `Safety.cool(entity)` 在受伤时降至 900℃，直接清场必须在 `die()` 前调用。死亡事件来不及阻止引擎创建核弹。已接入 `maps/expanse/functions.lua` 入侵、`raid/sites.lua` 突袭。核反应堆平时不降温。
- 退弹只处理玩家、蜘蛛机甲和火箭炮塔的弹药槽。每局在 `storage.run.nuclear_safety` 记录发射设备、提示节流，切图随周目丢弃。引擎计数发现漏登记或在飞的 atomic-rocket 时才跨表面搜索。已结算的同刻爆炸无法回滚。切图重建顶栏前，旧突袭按钮仅在新图仍启用突袭时刷新。
- [在线更新](tools/危险矿场核安全在线更新.txt)和[撤销](tools/危险矿场核安全撤销补丁.txt)各为一条管理员命令。旧危险矿场借助 utils.event 的 add_removable_function 持久化三项处理器，只在本图生效。补丁在旧突袭时钟最后两刻按锁定点预降温。新版模块已加载时旧处理器直接返回。重复安装不叠加。勿用运行时替换模块函数的方式给多人服装补丁。
- Factorio 2.1.28 隔离测试通过 selfcheck 121、nuclear_check 63、danger_ore_check 209、world_check 151、expanse_check 11821、raid_check 4455。核安全测试覆盖两图和切回、跨表面、受伤/致命伤、两条清场路径、稀有弹药、满包掉落、普通弹药和飞行拦截。临时新图验证默认和关闭。危险矿场X 副本用本机 RCON 验证重复安装、模拟突袭锁点、保存复载、撤销及新版接管后再复载，未做多人联机压测。

## 可选模块 · 虫群突袭

以物换地的 [raids.lua](maps/expanse/raids.lua) 从已开地块最北一行左端沿四向连通的外轮廓走一圈，过滤内洞、仅对角接触和水面。16×16 地块取中心附近半格，红圈半径 7 格。预警期间继续开地时，`Combat.launch` 在清场前通过可选 `valid_site` 复核。该回调缺省时行为不变。开地入侵和危险矿场不使用此复核。

[旧服命令](tools/以物换地外围突袭在线更新.txt)只用于带框架突袭模块的以物换地。通过 utils.event 在安装、读档时绑定地图选址和出兵前检查。旧点正在寻路或预警时清掉旧标记，倒计时设为 61 秒以重新完整预警，已出兵的波次保留。正式版提供选址时不重复安装。更新地图规则后需同步检查命令内嵌代码。

隔离自检 selfcheck 121、expanse_check 11821、danger_ore_check 214、raid_check 4468 通过。覆盖内洞、对角、负坐标、开地后取消且不清建筑。以物换地 X 副本开到 129 块地，安装和复载后分别抽取 100 次均在外沿。正式代码和旧脚本加命令分别快进实测，首波 16 只均在锁定地块内，下一波 600 秒。未进行真实多人联机测试。

框架默认关闭，地图 1、2 均开启，地图 3「Diggy 地心掘进」默认关闭（`raid={enabled=false}`，可把 `enabled` 改为 `true` 开启）。以物换地在 `maps/01_expanse.lua` 只覆盖保护时间 14400 秒，沿用 600 秒间隔和 60 秒预警，顶栏从 250:00 开始。蓝箱入侵独立。新图见[地图接入](maps/README.md#可选的虫群突袭)、[规则说明](raid/README.md)和建图技能。

隔离验证 selfcheck 121、danger_ore_check 214、world_check 151、expanse_check 11821、raid_check 4467 通过。突袭专项使用临时关闭图验证隐藏入口。另在以物换地开至 129 块地并快进至首波预警，验证实际选址、出兵、下一波 600 秒。

危险矿场 Y 的两条[历史成绩](maps/danger_ore/initial_records.lua)按用时 4975978、13342620 刻导入，原达成刻与 12 份个人统计均保留。局号沿用历史记录的 0，避免占用新局的第 2 代。以物换地三条名单已相同，危险矿场通关榜为空。隔离副本验证重复导入、逐字段比对、同局号新成绩、删除后不回填和临时图重开切回。

突袭由框架独立接入。地图设 `raid.enabled=true` 后，`Maps.raid_enabled()` 同时控制金币收益旁的 `sf_top_raid` 按钮和 `raid` 面板。未启用时两者均不可用。顶栏保留红色中型撕咬虫图标，每秒刷新「分:秒」，按 `protection + left` 计算最近一波，保护和预警不切换按钮文案。额外波的定时计划另在面板显示。开地阈值面板只显示开地信息。窄屏换行与面板偏移共用 `Layout.topbar`。

顶栏图标回归通过 selfcheck 121、danger_ore_check 209、raid_check 4455。金额和倒计时刷新均沿用 `Config.top_buttons` 的图标，窄屏仍保留这两个图标。

独立面板回归通过 selfcheck 121、danger_ore_check 209、world_check 151、expanse_check 11821、raid_check 4455。临时新图仅配置突袭规则，实测自动显示、计时跨保护期、寻路和预警、同图重开及切回隐藏。危险矿场另测额外波定位、缩放和开地面板独立。

危险矿场配置在 `maps/danger_ore/raids.lua`。保护 3600 秒，定时波间隔 1200 秒。按 terra.queue 的四邻去重后比较已开且已铺好的区块，使用实时未取整污染，并列等概率。terraforming.lua 在污染开地时独立抽 5%，保护期内不抽，命中后存区块左上角到 terra.extra_raids。生成完成后由 take_extra 取出，预警冲突时排队。regular_due 使用局内在线时钟，成功和取消都恢复原定时计划。开地阈值面板通过字符串路径延迟加载，避免从地图注册表循环加载公共 UI。

接入后 Factorio 2.1.28 复测通过 selfcheck 121、danger_ore_check 209、expanse_check 11821、world_check 151、raid_check 4455。危险矿场自检覆盖保护期不入队、5/6 边界、内外地块排除、同值随机、锁点、预警排队、出兵和定位。另在隔离服模拟在线并固定一次抽中，预警和出兵时分别保存，各两轮一致性复载通过，tick 3840 出兵 16 只，定时波剩 1138 秒。未做真实多人联机和长期平衡测试。

事件由 control.lua 路由，raid/main.lua 推进在线时钟，sites.lua 做异步寻路，rules.lua 计算科技快照和配额，combat.lua 登记实体并追踪多波，raid/ui.lua 由框架顶栏和面板路由加载。reset.lua 开始重置时清理。只有突袭登记的撕咬虫和喷吐虫走专属赏金，特殊虫不回落到地图赏金表。函数留在入口模块，局内数据和共享波次记录放 storage.run.raid。

Factorio 2.1.28 隔离回归通过 selfcheck 121、danger_ore_check 160、expanse_check 11821、world_check 151。用 PowerShell 7 运行 `./tools/test_raid.ps1`，脚本只在独立副本注入临时地图。验证保护及首波时钟、锁定、多点分配、建筑清除、水环不可达、特殊虫及赏金、撼地虫移动和超时、重开与切回。另用本地无客户端 QA 服模拟在线推进，保存预警及出兵状态，各做两轮 benchmark 一致性复载。未做真实多客户端或自然整局平衡测试。

## 1.9.7 更新

- 以物换地新地星的天然废料、保底废料和混矿废料的单格储量系数提高至原来的 1.5 倍。距出生点 300 格时，天然废料由 13600 增至 20400，混矿废料由 1400 增至 2100。矿区面积、出现概率、保底格数、无限石掉落和雷神本地固定废料均保持不变。

- 代码 `f27ae61`。Factorio 2.1.28 隔离验证通过 selfcheck 121、world_check 151、expanse_check 11821。校验 36 格废料保底、距原点 300 格两类单格矿量及雷神本地两片各 5000 万废料。

## 1.9.6 更新

- 以物换地按每局随机分配的四个方向找井。5～8 号井各自独立，找到外星井的当块就能看到对应地形。224 格起按目标地块所在大陆报价，无需累计开地。
- 9 号井开放含玄冥物品的混合需求，10 号井开放终局需求。两座井均保留原大陆地形。
- 三星各扩至 80×80，句芒出生市场南侧增加 1 亿石矿。旧存档未更新。

- 2.1.28 隔离测试通过。world_check 三局各开 257 块，验证单向先开到 1024 格、按 8/6/5/7 找井、208 与 224 格报价、混合池、三星边界、固定矿和重置。selfcheck、expanse_check、danger_ore_check、land_check、rock_check 均通过。代码提交 `8f0d792`。
- 井状态在 `Terrain.reset_regions` 初始化，`state.silos` 按井号记录地块坐标，`state.inner_nauvis` 保留找井前开过的新地。旧档没有这些字段，本次只用于新局，未做旧档热迁移。

## 1.9.5 更新

- 以物换地的蓝箱交货、市场买地、无限科技赠地和管理员 `/expanse-unlock` 都在成功后结算一次。每块有 25% 概率标记红叹号，中心半径 6 格内水格超过 40 则豁免。蓝箱和市场原有概率不变。
- 红叹号累计到 `3 + floor(10 × 进化因子)` 时，随机选出 `1 + floor(4 × 进化因子)` 个入侵点，计数归零。120 秒预警结束后引爆，再过约 2 秒出第一波虫，之后每 5 秒一波，共 5～12 波。调度按秒执行。
- 实验室完成无限段研究时，每级自动随机开一块地，不消耗金币，无需确认。脚本解锁、普通科技和有限前置等级不触发。暂无可开地块时会提示，奖励留在本局并每秒重试一块。出生市场买地仍需 5 秒内再次点击确认。
- 出生首块固定草地，周围从新地星原版地形模板按坐标复制，连续沙漠取决于种子。此版未调整地形。

`land_check` 使用实际实验室和科技包加速完成 24 级采矿与钢材产能，首级模拟无可用箱并恢复。随后模拟市场扣款与二次确认 24 次，检查红叹号、阈值和出虫。另用 `expanse_check` 复测蓝箱、市场及重置。

## 1.9.4 更新

- 顶栏游戏时间右侧固定显示带 **1px 纯白描边**的 32×32 清理按钮（外圈白色像素材质包围 30×30 的 frame_button 虫尸按钮，1.9.4 原为 24×24），紧靠顶栏右缘仅留 4px 缝隙，移除原浮窗和拖动区，清理范围与对象不变；状态栏「进化因子」「游戏时间」文字行占满 32px 高度并垂直居中，与左侧按钮文字对齐。
- 以物换地三类原档成绩进入正式榜单。原档用时按 tick 保存，同新纪录一起由快到慢排序，保留原玩家顺序。原档只导入用时和 ID，悬停不显示缺失的个人统计。原档局号保留为 0，首局从 1 开始。管理员可正常删除，重置与切图不会重复添加。

## 1.9.3 更新

- 以物换地天然固体矿以 1.9.1 同矿心、同基础直径的小矿实际格数为基准，每片目标面积翻倍，单格倍率维持两倍。天然矿距离系数从 3 提高到 4，所以相同距离下总量约为原来的 `4 × (500 + 4 × 距离) / (500 + 3 × 距离)`。实际落矿受地形边界、建筑和相邻矿脉影响。混矿、油井、硫酸泉、固定资源和蓝箱估价沿用原规则。
- 该版的独立名单在 1.9.4 中已合并至正式榜单。

隔离测试覆盖 120 片完整连通矿区，合计 9,598 格变为 19,196 格。三种开地顺序逐格一致。

## 1.9.2 更新

- 以物换地新局网格为 16×16。无限科技赠地自 1.9.5 起参与威胁抽签，暂无可达地块时在本局保留奖励。
- 蓝箱新报价剔除铜细菌、铁细菌、营养素、树种、玉玛果种子、果冻果种子、玉玛果泥、果冻和五足虫卵。
- 仅以物换地将枪械、弹药、胶囊、炮塔候选权重乘 3，降权旧品配额减半并转给通用货。品质追加概率从 35% 提到上限 100%，仍需已解锁、有空位且允许品质。金币火箭载量保持原版。
- 重置时清空角色的库存、武器、弹药、装甲及内装设备，重置游戏已玩时间。缺少角色的玩家首次取得角色后再清一次并补初始物资。游戏逻辑 tick 连续。
- 每次打开排行榜默认显示重置页所选地图，仍可切换浏览。存档内按地图和里程碑保存榜单。迁移历史榜单时要让新局编号高于历史编号，避免重复判定。跨图请在同一个存档内执行地图重置。


---

## 给接手 AI 的开场提示

你正在接手一个 **Factorio 2.1.25** 场景「场景世界」。请先完整阅读本文件，再改代码。

最重要的几条：

1. **只修改这个目录：**
   `D:\Codex\Projects\场景世界`
2. **不要修改其他场景**，尤其是：
   - `以物换地`（地图 1 的来源）
   - `坦克保卫战`（地图重置优化参考）
   - `太空竞速`（场景世界框架来源）
3. **不要恢复太空任务 UI/流程**。地图 1 已经明确删除太空任务按钮、面板和任务模式。
4. **不要删除 `utils/`**。它是从 Comfy 场景复制过来的兼容库，地图 1 的原始代码依赖它。
5. **场景制作署名必须保留在场景面板「场景世界」页末尾的「加入我们」区块：**
   `场景制作：CJS工厂群：747687387`
6. **不要重新加回**「再次点击……收起本面板」这类底部提示文字。
7. 改完必须跑自检，并确认日志出现：
   `Test passed at tick ...`
8. 修改行为后同步更新 `README.md` 和本文件。

---

## 1. 项目概览

`场景世界` 是一个多地图 Factorio 场景框架，基于「太空竞速」的 UI / 重置 / 排行榜框架整理而来，并移植了「以物换地」的 Expanse 地图。

已注册 01「以物换地」、02「危险矿场」与 03「Diggy 地心掘进」。下一张从 04 开始。

| 地图 ID | 名称 | 表面 | 专属 UI | 通关条件 |
|---|---|---|---|---|
| `expanse` | 以物换地 | Nauvis（隐藏地形源 `expanse_source`） | 蓝箱 | 使用框架默认通关条件（暂未单独配置） |
| `danger_ore` | 危险矿场 | Nauvis + 四颗真实行星 | 开地阈值面板 + 场景介绍 | 框架默认 |
| `diggy` | Diggy 地心掘进 | Nauvis + 四颗真实行星（五张脚本洞穴） | 场景介绍 + 顶栏科技包进度按钮与面板 | 七类科技包各实际消耗 2000（合计 14000），隐藏通用科技等级按钮 |

框架基础功能：

- 首次进图欢迎语由 `control.lua` 在玩家加入和 `Reset.on_closed` 送回在线玩家后调用 `ui/screens/scene.lua` 的 `Screen.welcome`。按 `Maps.active()` 的 `order` 和 `name` 显示地图，群号与场景页署名共用。记录 `storage.ui.welcomed[地图 ID][玩家索引]` 随存档保留，切图不清空。地图的 `on_enter` 可另发玩法提示。
- 左上角顶栏：场景、投票、在线、地图重置、通关检测、排行榜
- 地图专属按钮和面板随地图切换自动重建
- 投票：发起 / 改票 / 删除 / 倒计时
- 在线统计：在线（统一用小时 h）、建筑、行走、挖掘、击杀、死亡、金币
- 排行榜：每图每类保留用时最短的 66 条记录，新纪录取本局活跃满 30 分钟的得分前 6 名，跨周目保留
- 里程碑：抵达外星 / 抵达边缘 / 通关达成
- 市场：每颗行星出生点旁一个市场，按科技解锁商品
- 地图重置：中转区 → 清理 → 应用地图参数 → 重建 → 送回玩家
- 多人分散重生
- 场景面板「场景世界」页末尾「加入我们」区块的署名

---

## 2. 环境与自检

### Factorio

```text
D:\Steam\steamapps\common\Factorio\bin\x64\Factorio.exe
```

版本：`2.1.25`（带 Space Age）

### 场景目录

```text
D:\Codex\Projects\场景世界
```

### 自检临时环境

自检不要直接跑正式目录，先复制到临时测试目录：

```text
D:\Codex\Tests\场景世界\factorio-qa\scenarios\world151clean
```

配置：

```text
D:\Codex\Tests\场景世界\factorio-qa\config\config.ini
```

### 自检命令（PowerShell）

```powershell
$src = "D:\Codex\Projects\场景世界"
$dst = "D:\Codex\Tests\场景世界\factorio-qa\scenarios\world151clean"
New-Item -ItemType Directory -Path $dst -Force | Out-Null
Get-ChildItem -LiteralPath $src | Copy-Item -Destination $dst -Recurse -Force

& "D:\Steam\steamapps\common\Factorio\bin\x64\Factorio.exe" `
  --test-scenario "world151clean" `
  --test-arg selfcheck `
  --test-ticks 7200 `
  -c "D:\Codex\Tests\场景世界\factorio-qa\config\config.ini"
```

地图 3 专项（隔离副本，验收参数见设计文档）：

```powershell
& "<Factorio.exe>" `
  --test-scenario "world151clean" `
  --test-arg diggy_check `
  --test-ticks 180000 `
  -c "<QA配置目录>\config.ini"

& "<Factorio.exe>" `
  --test-scenario "world151clean" `
  --test-arg diggy_perf_check `
  --test-ticks 7200 `
  -c "<QA配置目录>\config.ini"
```

M7 的向量对齐、存档重载与性能摘要工具（以仓库根和 QA 目录为例，实际路径替换为本机隔离副本）：

```bash
# 1187 条 [diggy-vector] 与 Lean vectors.jsonl 逐行对齐
python3 proofs/diggy/tools/compare_vectors.py /tmp/opencode/diggy-qa/m7/diggy-check-1.log

# 无头服务器准备存档 + --test-save 重载一致性（两步自动执行）
python3 proofs/diggy/tools/reload_verify.py \
  --factorio /workspace/desktop/game/factorio-server/2.1.25/factorio/bin/x64/factorio \
  --config /tmp/opencode/diggy-qa/config.ini --scenario world151clean \
  --runtime /tmp/opencode/diggy-qa/runtime --logs /tmp/opencode/diggy-qa/m7

# 可选：从性能日志时间戳汇总每 tick 墙上耗时
python3 proofs/diggy/tools/summarize_perf.py /tmp/opencode/diggy-qa/m7/diggy-perf.log
```

期望结果：

```text
[selfcheck] 全部通过
Test passed at tick 121
[diggy-check] 全部通过
[diggy-perf] 全部通过
[diggy-reload] 全部通过
[diggy-vector-compare] OK: 1187 lines match
```

说明：

- 控制台中文可能乱码，这是 PowerShell / Factorio 输出编码问题，不影响结果。
- 可以查看 `factorio-current.log` 中的 `[selfcheck]` 和 `[reset]` 行。
- 自检会切换地图、重置地图、创建市场、打开/关闭面板，属于有状态测试；每次都从新复制的临时目录跑最稳。
- **Factorio 场景存档会嵌入脚本**：修改 `scenarios/场景世界` 只影响新开的局；已有存档仍运行它保存时的旧代码。验证修复请新开一局，或用 `--test-save` 加载“用新代码生成的存档”。

### 备份

没有 git 仓库。改大功能前建议直接压缩整个场景目录备份。

本次修改前的备份保存在 D:\Codex\Backups\场景世界\world-1.5.0.zip。

---

## 3. 硬性产品规则

这些是用户明确要求过的，不要改回去：

1. **只改场景世界**
   - 不修改 `以物换地` 原场景。
   - 不修改 `坦克保卫战`、`太空竞速`。

2. **署名位置**
   - 场景面板只有「当前地图」「场景世界」两个固定标签；「加入我们」已并入「场景世界」页末尾（加深暖色副标题 + 欢迎语），大号金色署名只显示在这里。
   - 署名保留 `场景制作：CJS工厂群：747687387`，不要删除。

3. **面板底部与关闭方式**
   - 所有弹出框底部不再显示「再次点击……收起本面板」。
   - 所有弹出框**不要右上角「×」关闭按钮**；统一通过再次点击顶部对应按钮（或 ESC）关闭。远程视图下靠 `Layout.top_offset` 下移让顶部 UI 保持可点击。
   - 框架规则：`panel.action` 没有内容时自动隐藏，不留空白底边。
   - 有实际内容的底部（地图重置提示、排行榜摘要）才显示。

4. **地图 1 UI**
   - 顶栏蓝箱按钮只显示蓝箱图标 + `当前候选/阈值`，例如 `[蓝箱图标] 0/3`。
   - 蓝箱面板显示「下一次虫群入侵 X / Y 可能的位置 · Z 组」。
   - 顶栏收益显示金币图标、金额和单位，地图 1 显示土地收益与场景世界收益的合计，例如 `20/m`。
   - 蓝箱和公共收益面板内部标题要有区分色，不能全是黄色。
   - 面板内部图标路径要正确：`item/...` 和 `utility/...` 都可以。

5. **出生点 / 市场**
   - 人物仍出生在初始地块中央。
   - 市场居中并避开油井与水池。
   - 市场放置时主动避开 `crude-oil`。
   - 保留无限资源石头。出生地永久巨石（`big-rock`）被挖时只给算法洒落的 53～107 个随机矿物，不再额外掉落原版巨石的 20 石头。
   - 无限树已删除，不要恢复。
   - 出生市场第一格常驻木材，每 100 个 25 金。

6. **太空任务**
   - 地图 1 的太空任务 UI / 流程保持删除。
   - 旧任务模块已移除，地块转换函数已独立到 terrain.lua。

7. **通关检测**
   - 通关检测是**场景世界框架基础 UI**，默认所有地图都显示。
   - 只有地图明确写 `features.victory_check = false` 才隐藏。
   - 地图没有写 `victory.conditions` 时使用 `Config.victory_defaults`。
   - 不要在地图文件里重复添加 `detect_victory` 按钮。

---

## 4. 地图系统

### 注册表

`maps/init.lua` 负责注册地图：

```lua
local list = {
  require("maps.01_expanse"),
  require("maps.02_danger_ore"),
  require("maps.03_diggy"),
}
```

新增地图先读 [项目技能 $world-new-map](.agents/skills/world-new-map/SKILL.md)。按当前最大编号和 order 顺延，保留已有 ID 和顺序。除 list 追加注册外，所有新增运行逻辑放在新地图入口与本图目录，不改公共框架。

- 「场景世界」按注册表展示 intro，后续新图的「当前地图」默认展示 desc。需要分段介绍时，用技能附带的模板在本图 ui.screens.scene 中复用框架双标签，仅替换本图正文。
- 将新 ID 追加到 `ui/selfcheck.lua` 的 expected_ids。用临时副本验证首局以物换地 → 新图 → 同图重开 → 以物换地。
- 首局在 control.lua 的 on_init 调用 Reset.begin(map.id, true)，沿用开图种子，不调用旧图离场钩子，不增加额外周目。原生区块清空后由本图重建，避免直接在原生地形上生成蓝箱。读档和玩家加入不触发首局重建。

### 地图字段

```lua
return {
  id = "expanse",
  name = "以物换地",
  desc = "...",
  order = 1,
  map_gen_preset = "default",
  surface_name = "nauvis",
  market = { spawn_offset = { x = 0, y = 3 } },

  -- 可选：只有明确不想显示通关检测时才写
  -- features = { victory_check = false },

  victory = {
    conditions = {
      -- 不写则使用 Config.victory_defaults
    },
  },

  on_reset_rebuild = function(r)
    -- 必须返回有效表面，并设置 r.spawn / r.surface
  end,

  on_leave = function() end,
  on_enter = function() end,

  ui = {
    top_buttons = {},
    screens = {},
  },
}
```

### 地图 1：以物换地

`maps/01_expanse.lua`：

- 表面：Nauvis（隐藏地形源 `expanse_source`）
- 重置重建时调用 `Expanse.init()`
- `Expanse.init()` 内部调用 `maps/expanse/main.lua` 的 `on_init()`
- 返回表面后设置 `r.spawn` / `r.surface`
- 专属按钮：
  - `expanse_chests` → `maps/01_expanse_ui.lua`
  - 公共 `income` 面板通过地图声明显示土地和消费明细。

注意：

- 重置由框架统一清图。`Expanse.init()` 读取 Nauvis 的原始生成参数给隐藏地形源，再在原生 Nauvis 上生成 16×16 出生地块。重建阶段再次清图会导致刚建好的出生区在下一 tick 消失。
- 地形源与母星不能互换。原生行星关联用于 DLC 平台和物流，详见 [LuaPlanet](https://lua-api.factorio.com/latest/classes/LuaPlanet.html#associate_surface)。地图 ID 仍为 `expanse`，排行榜和指令不变。
- 地图 1 使用真实新地星（Nauvis），隐藏表面 expanse_source 只负责生成地形模板。出生市场在首块地正中心 (7.5, 7.5)，人物从 (7.5, 4.5) 向外分散，避开左上油井、右下 3×3 水池和障碍。
- 祝融、雷神、句芒各限 80×80。祝融北侧有方解石和火山岩石，雷神有遗迹宝库，句芒有铁、铜叠石和两类成熟果树。句芒北侧另有休眠虫巢供获取首批五足虫卵。离开本图时恢复原尺寸。
- 以出生地块中心为原点，按目标地块中心的直线距离计算。半径小于 150 格全是新地。每局随机分配东南西北四个方向，场景页显示分区。外圈新地占 144°（40%），祝融、雷神、句芒各占 72°（20%），向远处连续延伸。
- 150～192 格内，5、6、7、8 号井分别在新地、祝融、雷神、句芒方向独立出现，顺序不限。每个方向第一个候选地块概率 25%，第二个 50%，第三个必出。超过 176 格时提前保底。发现井的当块及之后新开的同方向地块使用对应地形，已开地块不变。
- 新地方向始终开放。超过 192 格的外星地块须先发现对应井，边界暂不挂蓝箱，买地和赠地也不能越界。发现井后沿已探索边界补箱。新地星不生成玄冥地形、岩浆、油海或氨海。
- 首块句芒主题地同时铺设天然玉玛果土和果冻果土。新地星的矿产包括铜矿、铁矿、石矿、煤矿、钨矿、废料、原油、方解石、硫酸喷口和铀矿。完成方解石加工后，新开的祝融地块可以生成方解石矿点。无限石头在方解石加工、铸造厂、回收科技解锁后分别加入方解石、钨矿和废料掉落。
- 第 4 档特殊地块**只生成传奇 4 号发射井**：`expanse.tiered_specials[4] = { unlocks = 1, tiles = 0 }`，`terrain.lua` 的 `tier4_object` 第一次成功就直接生成传奇 `rocket-silo`（不可挖、不可破坏）并把 `unlocks` 清零；不再在地图上生成传奇物流接驳站。玩家自己制造和放置物流接驳站不受限制。
- 每块 16×16 按地形独立抽天然矿中心。普通地形铁、铜、石各 3.52%，煤 2.70%，油田 1.25%，铀 0.93%。祝融钨 11.96%，方解石 4.84%，硫酸泉 10%。雷神废料 27.90%。句芒只生成基础混矿。未研究方解石加工前其额度转给钨。原生隐藏矿层只用于蓝箱估价。
- 固体储量向下取整，天然矿基数为 500 + 4 × 距离，混矿基数为 500 + 3 × 距离。下列倍率再按天然矿 ×2、混矿 ×0.5 结算。天然矿按基础直径 × 0.6 计算旧半径，按旧边缘规则计格后翻倍。随机长轴和两层噪声决定四邻格生长顺序。基础直径、天然倍率、混矿倍率分别为铁铜石 6～12 / 4 / 1.5，煤 6～10 / 3.5 / 1.5，铀 5～9 / 2.5 / 无，钨 6～11 / 2 / 1.25，方解石 4～8 / 2 / 1，废料 7～13 / 6 / 3。开地时按种子和坐标推算九宫格同地形矿心，只写当前地块。井和建筑优先，同矿合并不叠量，异矿按距离除以半径判归属，平局按矿心地块坐标排序。跨界方解石候选沿用首次露出时的矿种。出生区固定资源不变。无限石头每次随机掉落一种矿物，铁、铜、煤、石、废料、钨、方解石权重为 15/8/4/6/2/1/0.5，未解锁的矿物不参与抽取。
- 混矿每块抽 15～30 份，所有地形的混矿均不含铀。仅新地地形产原油，铁、铜、石、煤、油权重为 13/13/13/9/12。其他地形基础份额为 17/17/17/9/0。祝融另加钨 25 和方解石 5，雷神另加废料 30。每累计 100 份油尝试放一口小井，受阻顺延。天然原油 2～4 口，硫酸泉 1～3 口，单口储量为 200 万 + 1600 × 距离，封顶 1600 万，混矿油井为该值的八分之一。允许填海开采。
- 铀矿开采研究后，按新开的新地普通地块计数。天然矿、混矿生成后能放下电力采矿机和完整 3×3 空矿区才计入。第 1、3 块检查实际地表，已有陆地铀矿且采矿范围内可放电力采矿机，或已点亮铀处理，就取消保底。第 3 块仍缺铀则补 9 格，每格 2500，公告 GPS。每局最多一次，矿区耗尽不再补。
- 首批祝融保底 36 格钨，前三块补足两口酸泉，研究后补足 18 格方解石。雷神保底 36 格废料。取消额外撒矿奖励与大片单矿。地形、建筑和空间限制会影响实得储量。
- 地图 1 的固定科技样本在相应科技点亮前免伤，仍可正常采集。祝融保护方解石和大型火山岩，雷神保护遗迹保险库，句芒保护铁质叠层石、铜质叠层石、玉玛果树和果冻果树。研究完成后，剩余样本恢复原有的受伤规则。
- 新地允许玩家和机器人放置从玄冥运来的低温工厂、聚变反应堆、聚变发电机。三种制造配方仍受限，太空建筑限制不变。
- 找齐 5～8 号井后，任意方向新开的 300～350 格地块可出 9 号井。发现后，300 格起的新报价混合第 1～9 档物品，可抽到玄冥物品，无固定低温瓶。9 号井发现后，任意方向 400 格起可出 10 号井，此后 400 格起的新报价合并第 1～10 档物品，固定追加 10 个普通钷素科技包。已挂出的蓝箱保留原报价。
- 三星 80×80。祝融 5×5 钨、方解石、煤各 100M，煤矿中心位于市场正南 12 格，硫酸泉 10000%。雷神两片废料各 50M，只保留 5×6 油池。句芒保留 5×6 水池，市场正南 12 格处新增 5×5 石矿，每格 400 万，合计 1 亿。
- 出生地永久巨石只掉落算法随机矿物（53～107 个），`on_player_mined_entity` / `on_robot_mined_entity` 会清空原版巨石自带的 20 石头掉落。无限石头的单次掉落量按原值的 2/3 四舍五入，原生生成预设保持原值。

#### 以物换地的报价、地形与面板维护

- `price_raffle.lua` 加载时一次构建十档物品池。每次抽签只打乱副本，仍抽五轮。抽取数量与扣减预算使用不同的品质系数。修改时对比物品、品质、数量及下一次随机数。
- `functions.lua` 统一绘制主副箱报价并管理占位箱。主箱分批交货后可能只剩普通物品，此时仍须保留已生成的副箱和独立进度。科技包档位和地形分区独立计算。
- `terrain.lua` 的转换表每行先写目标，再写来源。无转换规则的地块跳过扫描。发射井先找空位再抽签，第十档沿用外圈判定。入侵队列按入队顺序派发，派发前先移出本批到期任务。
- `Expanse.get_chests()` 保留完整列表。`Expanse.get_chests(page, 8)` 返回当前页、主箱总数、修正后的页码和总页数。每次刷新仍排序有效主箱编号，仅为可见行读取坐标。用 `expanse_check` 核对每页与完整列表、越界回退、交货和重掷。
- Factorio 2.1.25 隔离回归通过 `selfcheck`、`expanse_check`、`world_check`、`rock_check`、`cleanup_check`。临时副本与 `ad13fad` 对照时固定引擎和地形种子 938105、脚本随机种子 389512。四向扩张后 257 块地、701 个主副箱、222 条入侵任务及交货记录一致。本机三轮计时取中位数，1,000 次报价约 429 → 248 毫秒，蓝箱首页刷新 200 次约 259 → 64 毫秒。计时仅覆盖上述操作。

### 地图 2：危险矿场

已移除 `gameplay.lua` 中的 `dump_container` 和 `remove_dump_ghost`，不再记录 `died_entities`。旧局可用[关闭炸箱变煤在线命令](tools/危险矿场关闭炸箱变煤在线更新.txt)。利用 utils.event 的持久化函数注册，在安装与读档时按游戏脚本来源、死亡事件种类及两个函数的定义范围成对核对，只停用这两个旧处理器。无匹配则不动其他事件，无需扫描地图或删除矿物。

基础自检 121、危险矿场专项 214 通过，测试包含玩家炸毁木箱、突袭清除物流箱、祝融箱子被敌方摧毁及原地重建。旧版隔离测试服验证安装前后、重复安装、保存复载及虫巢掉鱼。原有 800 铁矿和 800 煤矿均未改动，有煤时仍拦截重建。

- 建议在雷神、地球地形建厂。进图提示、地图列表和当前地图页均有说明，当前地图页按本局 `theme_order` 显示各地形方向。
- `main.lua` 保留全局 10 倍科技，每局只为祝融、句芒、雷神、玄冥的 `planet-discovery-*` 预置 80% 的 `saved_progress`。总价显示 10 倍，实际研究单位为 2000、2000、2000、6000。切换研究由引擎保留投入。
- `enemies.lua` 把已铺图的合格锚点、开放状态和截止刻保存在本局 `waves`。祝融和句芒分别在发现时立即提醒，之后按剩余 540、480 直至 60 秒各提醒一次。到期按坐标排序补刷，开放后新锚点即时生成。雷神、玄冥不触发。重建时重新初始化。
- 区块生成使用种子和区块坐标建立的独立随机序列。重建前已经生成的区块不会再触发生成回调，必须先用 `prepare_early_chunks` 处理。初始污染前沿按坐标排序。重置日志记录 tick、周目、种子、地形顺序、提前生成数和前沿数。离场按单位编号与领地锚点清理。
- 实际星球由 `planets.lua` 调整原版生成参数，框架负责市场。祝融四种矿物和雷神废料的频率、大小、富裕度均为 `0.17`。雷神 `fulgora_islands` 频率为 6、大小为 1/6，句芒 `gleba_enemy_base` 频率和大小均为 6。三颗星不再裁边、铺地或放置固定科技样本。只保存并在离场时还原修改过的参数。新地星的地形和倒计时独立于这些设置。
- Factorio 2.1.28 的隔离自检通过，基础测试 tick 121、危险矿场 tick 162。另在隔离副本按半径 14 个区块展开三颗星，实测祝融四种天然资源、雷神废料和遗迹保险库、句芒两种活跃虫巢，每颗星各有一个市场。
- 此前隔离服在 tick 60、180 分别点亮祝融、句芒，tick 1200 存档。连续运行与重载后均在 tick 36060、36180 补刷，固定测试图分别生成 3 条撼地虫、10 只五足虫。另测开放后两个新锚点、同图重开。两次运行的实体摘要和出虫时刻一致。
- 本机客户端日志在危险矿场重置完成后记录 6 个客户端同时于 tick 553756 不同步。隔离服没有复现实际掉线，尚无该次不同步报告，不能确定事故根因。若再次出现，保留掉线客户端的 `desync-report-*.zip` 及服务器相同时间的日志。

入口 `maps/02_danger_ore.lua`，地图模块在 `maps/danger_ore/`。移植自本地 RedMew `danger-ore-space-age`，按场景世界规则重写，全部状态放 `storage.run.danger_ore`。`main.lua` 负责重建/离场与全局设置恢复；`shape.lua` 用 `lib/builders.lua`、`lib/perlin_noise.lua` 生成四主题地形、煤矿分段、专属矿（铀富裕 ×5、废料分布范围约 2 倍、废料富裕 ×8；钨与方解石分布概率各约 2 倍：阈值 0.64→0.602、0.66→0.627，初始 512×512 的祝融扇区各内嵌一块 5×5 保底矿且优先于混矿/煤矿）、纯石 300% / 石油富裕 400% 的过滤与祝融硫酸泉泉群（size=1/3、分布频率 200%）；四地形共用地球虫巢和沙虫分布，固定候选巢与噪声散点概率各减半，扩张不限制地形；`generator.lua` 同步或逐 tick 生成区块；`terraforming.lua` 管理 512×512 起始可开发范围、400 起每块 +4 至 15000 的污染阈值（解锁 3650 块后封顶）；圈外只把与已开发区 4 邻接的黑暗区块生成成虚空、异步 chart 并显示污染/阈值文字，远处雷达/命令生成的暗区块不标记、不入队、不解锁，解锁后自动扩展一圈新前沿；`enemies.lua` 在祝融地形按 4×4 区块格建立原生 `LuaTerritory`（可见性 always、自动巡逻路径）并放置小/中/大撼地虫 `LuaSegmentedUnit`，在句芒地形按格生成不带虫巢的五足虫群落（wriggler/strafer/stomper），其中重踏虫出生最小距离从 160 翻倍到 320。两类外星敌人分别在对应发现科技完成 600 秒后开放；每个 4×4 区块格只由固定锚点区块（格内偏移 2,2）触发，候选位置由坐标与种子决定，实际落点还受地形、建筑和碰撞影响；`planets.lua` 调整祝融、雷神和句芒的自然生成，玄冥保留原版地形并把天然矿全部设为 300%（锂盐水富裕 500%）；`restrictions.lua` 复现以物换地的地球表面条件覆盖与太空/玄冥配方建筑限制；`gameplay.lua` 仅在建筑占地内有煤矿时检查建造白名单（`overlaps_coal` 按 `bounding_box` 查询 `coal`，混合矿区只需采尽占地内的煤。玩家炮塔放行，允许建筑、蓝图幽灵与退款均不限品质）、填埋/精炼混凝土、虫巢掉鱼；`extra_income.lua` 负责采矿产能每级 +10（封顶 +500）与科技 5 倍上限 1400（框架 700 的 2 倍）的补足，保留每级 +10% 的原版采矿加成，需先完成其余可研究的有限科技；`ui.lua` 提供场景页正文与开地阈值面板（只统计相邻黑暗区块，前 8 个污染最高者，点击发 GPS 并切远程视角）。出生市场固定在主图中央 (0.5, 0.5)，出生点周围保留固定 1000% 原油井。`main.lua` 在重建开局时把 `military`（军工学 1）设为已研究（保存原状态并在离场恢复），解锁冲锋枪/霰弹枪/霰弹并计入 3 金/分钟科技工资（科技 5 倍，上限 1400）；同时把 `game.map_settings.enemy_evolution.pollution_factor` 从原版默认 `0.0000009` 降为原来的 1/5 即 `0.00000018`（保存原值并在离场恢复），不改污染排放及 `game.map_settings.pollution` 的扩散/吸收设置；新开局已自动生效；旧存档（内嵌旧脚本）可在控制台执行一次性补丁 `/c local P=package.loaded; local m=P["__level__/maps/init.lua"].by_id.danger_ore; local o=m.on_reset_rebuild; m.on_reset_rebuild=function(r) local s=o(r); game.forces.player.technologies.military.researched=true; return s end`（控制台运行时 `require` 被禁用，故通过 `package.loaded` 取模块；已用 RCON 实测：执行后重置 `military=true`）。仅当前游戏进程有效（重置后仍生效，退出读档后失效）；当前立刻研究可用 `/c game.forces.player.technologies.military.researched=true`。`maps/02_danger_ore.lua` 开启全部框架击杀奖励（含撼地虫）：基础倍率 1、不随品质；重踏五足虫 500/2500/5000、撼地虫 1000/5000/10000 金；框架明确不奖励可移动的撕咬虫/喷吐虫，具体表见 README 的框架杀虫奖励说明。进入地图时框架根据 `entry_tip` 打印选址、敌人、煤矿建造限制及科技成本提示。

隔离运行 `--test-arg danger_ore_check --test-ticks 7200`，仅煤矿限制建造后 tick 213 通过。覆盖设置（含开局军工学已研究及配方解锁、污染进化系数 0.0000009→0.00000018（1/5）且扩散/吸收保持原版默认）/中央市场/出生/油井（石油富裕 400%）/收益公式（时间 5 + 军工学科技工资 3，实发 8；科技 5 倍、上限 1400）、实际星球尺寸、远处区块、市场、矿物、岛屿与虫巢生成参数、玄冥 300% 与盐水 500%、四主题贴图与专属矿归属和富裕倍率（废料 ×8）/分布、钨与方解石分布提升及初始 512×512 的 5×5 保底矿、煤矿分段、天然石油石矿、硫酸泉（分布 200%）、四项发现科技实付与中断续研、四地形建巢、发现前无外星敌人、祝融和句芒独立预警与到期补刷、重复回调去重、提前生成区块修复、满包及机器人退款与重踏虫 320 最小距离、煤矿禁建与炮塔、其他矿物放行、边角压煤拦截及采煤后原地放置幽灵和机器人建造、全部品质与幽灵/退款、建筑/配方限制、炸箱无煤与原地重建、虫巢掉落、重踏五足虫/撼地虫/沙虫/虫巢发奖与可移动撕咬虫/喷吐虫不发奖、初始 512×512 与 64 块相邻暗区标记/地图可见、远处暗区不标记不解锁、前沿扩张、开地面板与污染解锁、第 3650 块封顶及第 3651 块继续开地、同图重开及切回以物换地后的恢复。此前在测试中调用 `game.server_save` 验证完整运行状态可保存。另用隔离无头多人服务器模式（临时副本以危险矿场为首图、`auto_pause=false`）验证重置、区块生成、污染解锁、`game.server_save` 存档与 `--benchmark --benchmark-consistency` 重载均通过；本机已运行图形客户端占用 Steam，未启动第二个图形客户端，未完成真实双端联机与完整自然通关验证。

### 地图 3：Diggy 地心掘进

入口 `maps/03_diggy.lua`，模块在 `maps/diggy/`，注册表仅追加 `require("maps.03_diggy")`，`ui/selfcheck.lua` 的 `expected_ids` 已为 `{ "expanse", "danger_ore", "diggy" }`。入口字段：`id="diggy"`、`name="Diggy 地心掘进"`、`order=3`、`surface_name="nauvis"`、`map_gen_preset="default"`、`reset_command="diggy-reset"`、`tests={ diggy_check = "maps.diggy.check", diggy_perf_check = "maps.diggy.perf_check", diggy_reload_check = "maps.diggy.reload_check" }`；`spawn.radius=12` 且 `allowed` 走 `Main.spawn_allowed`；`market={ spawn_offset={x=0,y=4}, fixed_center=true, repairable=true, reset_delay_ticks=5*60 }`；`economy` 开时间工资、关科技工资、开击杀（倍率 1、不乘品质、含撼地虫）；`features={ nuclear_safety=true, victory_check=false }`；`raid={ enabled=false }`（入口注释说明把 `enabled` 改为 `true` 即可开启框架突袭，本图自身威胁不依赖它）；`ui` 提供 `draw_map`、顶栏按钮 `diggy_status`（进度 `n/14000`，`insert_before="leaderboard"`）和同名面板 `maps.diggy.ui`。首局仍为以物换地，可在重置面板选择地图 3 或管理员执行 `/diggy-reset`。

核心玩法与当前实现：

- **五星真实洞穴**：使用 Nauvis、Vulcanus、Gleba、Fulgora、Aquilo 五颗真实行星表面，五张均为无限延伸的脚本洞穴。所有新生成、提前生成和 charted/halo 区块经 `ensure_chunk` 统一清空原生实体并铺成 `out-of-map`；重建时生成出生洞（Nauvis 半径 12、其余半径 10）、前沿覆盖物、保底矿、支撑柱与市场。五颗星球出生点都生成同一套 **3×3 普通石墙柱矩阵**（间距 9：原有四向 4 根 + 中心 1 根 + 四角 4 根；四角只清覆盖物并铺柱下地板，**不登记 opened、不扩大出生洞、不计首开统计**，Gleba 外观一致且免应力）。出生/重生点避让到相邻安全格 `(0.5, 1.5)`，市场仍在原点南侧 4 格 `(0.5, 4.5)`。布局 A 实测：Nauvis/Vulcanus/Fulgora/Aquilo 四星出生洞最大应力均 **3.20**、>3.30=**0**、>3.57=**0**；在中心附近建普通石墙触发重算后新增塌方倒计时 **0**。附近建/拆支撑物仍会把受影响单元入队重算，离开默认矩阵覆盖区后需按蓝圈继续布置支撑。昼夜冻结在 `daytime=0.5`，离场恢复表面地图参数、昼夜冻结、和平模式与敌人扩张状态。地图不设固定宽高边界。
- **首开与前沿**：`Frontier` 负责原生覆盖物登记、每格只首开一次、曼哈顿距离 1/2 两层前沿、同 tick 稳定排序。玩家可用拆除规划器正常标记前沿覆盖物，机器人接单挖掘时不清空产出、不还原覆盖物，统一走 `dig_tile` 正常首开并结算资源与随机事件；Gleba 一格多件覆盖物由机器人逐件挖掘，最后一件才首开。Gleba 前沿每格 1～2 棵树，层叠石 50% 概率出现（`Hash.unit(...,"stromatolite-present") < 0.5`）。挖掘只在首开时实体化资源与触发洞穴/威胁/熔岩/撼地虫钩子。
- **9×9 应力与塌方**：`Stress` 使用 2×2 单元，开放度负荷沿用基础半径 4 的 9×9 加权核、定点整数与旋转对称修正；应力返回值下限钳制为 **0**（支撑/地板叠加超出负荷不再记为负值）；支撑判定为「避雷针式硬圆」：单元中心 `(cx+1,cy+1)` 与实体中心按半格整数 `floor(p*2+0.5)` 比较，距离 ≤ 支撑半径即贡献全额强度（centi），无距离衰减，多支撑直接相加。新支撑表（centi，除以 100 为实际减免）：石墙半径 **7/8/9/11/13**、强度 **80/95/110/140/180**；小型电线杆 R4～8 / S80～110（80/85/90/100/110）；中型电线杆 R5～9 / S80～130（80/90/100/115/130）；大型电线杆 R6～11 / S80～180（80/100/120/150/180）；变电站 R5～10 / S80～140（80/90/100/115/140）；门 R4～8 / S80～100（80/85/90/95/100）；市场固定 S150/R5、核反应堆 S100/R5；自然岩石 big 类 S40、huge 类 S60（半径 4）；树每棵 S20、同格封顶 60（半径 4）；石砖/石路/冰冻石路 60、混凝土/危险混凝土及冰冻变体 80、精炼混凝土及变体 120。**保证规则：任何会显示蓝圈的支撑物，普通品质在完全敞开的单元里也能把应力压到 ≤3.20（强度 ≥80），蓝圈内即安全区**；自然岩石与树仅作弱自然支撑且不画蓝圈。标定：普通石墙围圈 7×7/9×9/11×11/13×13 与 2 格宽直走廊中心应力均为 **0**（钳制后），15×15 普通墙圈中心 **3.999952**（距墙 8 格超出 R7，仍塌方），无支撑 9×9 **3.828528**，单根普通石墙完全敞开 **3.20**、单根核反应堆 **3.00**。`>3.30` 警示、`>3.57` 进入 150 tick（2.5 秒）倒计时，到期重算可取消，否则按 16 倍扩散回填覆盖物；资源、支撑物、大型 SA 敌人与所有飞行机器人保留，普通建筑/角色/小虫仍会被埋，清场前调用 `nuclear_safety.cool()`。**句芒星免应力**：不计算应力、不显示提示、不进入倒计时/塌方/热区与房间塌方流程。绿洲房由 `Caverns.room_is_stable` 永久稳定。`SupportRange` 用 `rendering.draw_circle` 仿制雷神星避雷针蓝圈（颜色取 `lightning_attractor_protection_range_color`，仅当前玩家可见），只对 `SUPPORT` 表里的实体与对应手持物品画圈（自然岩石/树不画圈，无额外固定圈）；选中支撑实体或手持支撑物品时显示对应品质半径的圈，离开/切图/重置清理。
- **矿脉与无限矿**：`Resources` 按种子和坐标哈希生成 48×48 单元普通矿脉，首开时显影；Nauvis 为基准，其余四星普通矿的出现频率、脉宽（size）与储量均乘 **0.17**；出生保底矿、特殊发现与无限矿点豁免；特殊发现为 Nauvis 原油（深度≥120）、Vulcanus 硫酸泉（≥30）、Gleba 铁/铜层叠石与玉玛果/果冻茎、Fulgora 遗迹宝库（≥25）、Aquilo 冰山（无单独深度门槛）与锂盐水（≥80），**Nauvis 铀矿属普通矿池（深度≥250、权重 5）而非特殊发现**。每星各有一处距离出生点 80～112 格的无限矿：Nauvis 原油与 Vulcanus 硫酸泉为原生 infinite；Gleba 5×5 石、Fulgora 5×5 废料、Aquilo 锂盐水初始 300000；三者及 Aquilo 在 `on_resource_depleted` 事件中直接把 `event.entity.amount` 回填为 300000，不做延迟重建，在位采矿机无需重新找目标。原生原油/硫酸泉不走回填。
- **洞穴事件与威胁**：`Caverns` 实现深度 25 后 0.5% 宝箱（木/铁/钢分档）、深度 30 后 2% 蛇形洞（长 12～40、宽 3、末端 40% 出半径 6～14 房间）、房间类型（空房 50、虫巢 30 深度 40、宝库 15 深度 50、绿洲 8 深度 60）、虫巢/宝库房 1～3 只沙虫守卫，最后守卫死亡 15 秒后按真实应力稀疏塌方（句芒星跳过，Fulgora/Aquilo 房间不生成 Nauvis 虫巢或守卫）。`Threats` 实现 Nauvis/Gleba 深度 40 后 2% 挖掘刷怪（5 秒「地面震动」预警，按深度与进化因子分档，挖掘不增进化；Nauvis 普通虫/沙虫，Gleba 五足虫）、48×48 机器噪音（每 300 tick 扫描、阈值 24、每表面攻击间隔至少 90 秒、最近裸露岩面 40 格内出兵，效率模块降噪/速度模块增噪，高噪音增强波次规模）；Vulcanus 的挖掘震动与噪音波均不刷普通虫，只走撼地虫条件；**Fulgora/Aquilo 原版无原生虫族，直接跳过普通挖掘刷怪、震动预警与噪音波，仅环境威胁，不复用 Nauvis 虫**。
- **Vulcanus 熔岩与撼地虫**：`Lava` 在祝融深度 30 后 0.6% 生成熔岩池（初始 **3×3、9 格**，中心 `lava-hot`，受阻格跳过），预警 3 秒后每 30 tick 扩散一圈、目标 8～12 格（按种子抽取；候选空间不足时按实际格数截断，无候选格或单圈不足 8 格时停止扩散进入冷却）；石墙/电线杆/门/市场/自然岩石/树/水体阻挡，角色传安全干地，建筑清除且热反应堆先降温，相邻熔岩的 offshore-pump 拒绝放置或移除并退款；停止扩散 10 分钟后逆序恢复原地板与 50% 原矿。`Demolishers` 在祝融深度 ≥64、256 格开放面积、最窄通道 ≥12（当前实现为中心点沿水平/垂直正交方向连续开放长度的较小值，属局部近似）、距其他撼地虫 ≥128、空闲 3×3 区块且过 90 秒唤醒冷却时按 0.4% 概率 5 秒预警，深度 64/300/800 分小/中/大；唤醒时开半径 8 腔室、`create_territory` 固定 3×3 home、`create_segmented_unit` 生成真实单位，**不扩张领地**；speaker 在 home 内虫头 96 格内选震源、震源 32 格内选前沿岩石，用 `enraged_at_target` AI 引导，岩石毁坏或震源被毁后换目标/巡逻；死亡清理领地和状态，击杀奖励由框架结算。
- **七类科技包通关与 UI**：`Victory` 每 60 tick 汇总所有表面（含太空平台）的 `get_output_count`，目标红/绿/蓝/冶金/电磁/农业/低温瓶各 2000（合计 14000）；快照倒退只计异常不累加；`get_output_count` 统计所有机器消耗而非限定实验室，M8 已用真实回收机实测：启用隐藏 recycling 配方后回收消耗科技包会计入 get_output_count（回收返还计入 input_count），当前接受引擎任意机器消耗口径，属已知边界；七项同时达标且 `Stats.is_muted()==false` 时调用 `Milestones.achieve("victory", tick)` 一次。`features.victory_check=false` 隐藏通用科技检测按钮；顶栏 `diggy_status` 与面板显示进度、采样与异常；`ui.draw_map` 分段介绍当前地图，不覆盖公共双标签页。
- **出生市场常驻石墙**：`Rules.SPAWN_MARKET_WALL = { enabled=true, item="stone-wall", quality="normal", count=1, price=11 }`；`maps/diggy/market_pin.lua` 包装 `Market.configure` 与 `Market.sync_actions`（以及 `Market.ensure_surface` 内部调用的 configure），在框架每次重写货架后仅给「当前地图为 Diggy 且 `storage.spawn_markets` 登记的出生市场」补加普通品质石墙。`maps/03_diggy.lua` 由同一规则派生 `map.market.disabled = { stone-wall = true }`，框架 `build_offers` 候选过滤直接把 stone-wall 排除出随机轮换，不重建货架、不会出现重复行或空耗轮换位；关闭 `enabled` 时常驻项与排除同时失效。每单 1 个、11 金（框架可放置物 1 件/组、基础价 10.7696 固定向上取整；不波动、不参与折扣与随机轮换），无需石墙科技；开局收入 5 金/分钟/人，约 2.2 分钟一单，未额外打折。其它星球市场与其它地图不出现。
- **重置与切图**：重建入口 `Main.rebuild` 写 `storage.run.diggy`，生成五星出生洞并设 force spawn；`Main.leave` 恢复表面参数、昼夜冻结、敌人扩张并清理各模块渲染/任务（含 `SupportRange.clear()`）；`Main.ensure_loaded`/`State.rebind` 只重绑缓存；同图重开清空 `opened`、任务队列、熔岩池、撼地虫与通关快照，保留历史榜单。

测试与自检（隔离副本命令沿用第 2 节）：

- 入口 `tests` 注册三个测试名（由 `maps/init.lua` 收集、`control.lua` 按 `--test-arg` 分发）：`diggy_check = "maps.diggy.check"`、`diggy_perf_check = "maps.diggy.perf_check"`、`diggy_reload_check = "maps.diggy.reload_check"`。
- `diggy_check`：命令 `--test-scenario world151clean --test-arg diggy_check --test-ticks 180000`，期望 `[diggy-check] 全部通过` 与 `Test passed at tick 972`。覆盖注册与入口配置、五星出生洞/市场/昼夜冻结、17% 与豁免、首开幂等/玩家与机器人正常首开（保留产出/不还原/不取消拆除标记）/Gleba 逐件/两层前沿、硬圆支撑精确边界与叠加/应力下限 0 钳制/石墙房间标定（7×7、9×9、11×11、13×13 与直走廊=0；15×15=3.999952；无支撑 9×9=3.828528）/新支撑表（四类电线杆与门×五品质、自然岩石 big 40/huge 60、树 20 封顶 60、单根普通墙 3.20/反应堆 3.00）/塌方/核安全/保留对象（含飞行机器人）、句芒星免应力与前沿 1～2 树+50% 层叠石、支撑范围蓝圈选中/手持/品质/清理及自然岩石不画圈、五星出生支柱 3×3 普通石墙矩阵与四角不登记 opened、落点/死亡重生避让与出生洞 ≤3.20 断言、出生点市场常驻石墙（无需科技，开局/周期刷新/手动刷新/切星切回/市场重建/重载均在，非出生市场与切图后无，购买记账；石墙科技后 12 次刷新仅 1 行常驻且无空耗位、disabled 排除生效、旧存档 sync_actions 补回）、无限矿点及 Gleba 真实采矿机采空后同实体回填 300000 并继续工作、宝箱/蛇形洞/房间/守卫/绿洲、Nauvis/Gleba 刷怪与噪音、Fulgora/Aquilo 无普通虫（无震动/噪音/房间守卫）、熔岩扩散/阻挡/转移/泵拒绝/10 分钟恢复 50% 原矿、撼地虫空间门槛/固定 home/speaker 引导/死亡清理、七类科技包通关与真实实验室 output 验证、面板/顶栏/`draw_map`、同图重开、切回 Expanse 的参数恢复、`storage.run.diggy` schema 与可序列化检查。
- **向量对齐**：`diggy_check` 开头还会输出 1187 行 `[diggy-vector] {...}`（`maps/diggy/vectors.lua`，直接调用生产纯函数），本轮已由新 `diggy_check` 日志重新生成 `proofs/diggy/vectors/vectors.jsonl`（1187 行，SHA-256 `29edacd60a5f2a4c69931a282d4962834880bb52daf60938da89ec675366c239`）；开放度核与半径不变，stress 向量按新支撑强度 80/150/20 等与地板 60、钳制下限 0 更新，Lean 侧已同步并逐字节一致。用法：`python3 proofs/diggy/tools/compare_vectors.py <diggy-check.log>`（可选第二参数指定向量文件）。本轮实测 exit 0：`[diggy-vector-compare] OK: 1187 lines match .../vectors.jsonl`；分类计数 `kernel_summary` 6、`kernel` 1152、`quality` 5、`stress` 9、`frontier` 4、`first_open` 2、`victory` 9。
- **性能/边界**：`diggy_perf_check` 命令 `--test-scenario world151clean --test-arg diggy_perf_check --test-ticks 7200`。本轮挖墙卡顿优化后复测 exit 0：从 y=700 沿 x=500..520、x=2035..2055 连续开凿，两段均 `opened=21`（跨 512/2048 无硬边界）；随后在 2512..2543 构造 1024 格、4 个 chunk、初始队列 1024 的挖掘任务，按每 tick 128 格预算在 8 tick 排空（tick 45..52，processed=1024），日志 `[diggy-perf] 全部通过 tiles=1024 chunks=4 queue_initial=1024 processed=1024 ticks=8 budget=128`、`Test passed at tick 53`。`proofs/diggy/tools/summarize_perf.py <diggy-perf.log>` 从日志时间戳换算：总排空 **530 ms**、构造阶段 216 ms、边界阶段 36 ms、每 tick 墙钟 60～79 ms、stress_queue 约 1876～1900；较优化前 724 ms 继续下降（仅日志时间，不代表自然游玩 UPS）。
- **挖墙卡顿优化（2026-01-02）**：只改 `maps/diggy/*`，不改 `Rules.STRESS` 数值、阈值、核公式与硬圆判定，也不改 storage 持久化格式。`Stress.compute_cell` 使用运行时支撑索引：按 32×32 chunk 缓存支撑记录（`unit_number` 或「名称+精确位置」为键；树按格分组并按 `TREE_CAP_PER_TILE` 封顶），并为每个偶数 2×2 单元缓存 `support_centi`；`State.is_opened`/`cover_count` 使用模块级 opened 位图与覆盖数缓存。缓存不写 storage，读档/换周目自动重建；失效覆盖建造/机器人建造/脚本建造/复活、玩家/机器人挖掘、死亡、脚本销毁、克隆、设置粘贴、旋转/翻转/传送事件，以及 Frontier 覆盖物创建/移除/修剪/恢复与 `State.new`/`Stress.leave`；熔岩清除实体前显式撤销支撑索引；带致命伤害后脚本销毁的路径由框架重置流程覆盖；几何批处理用 `xpcall`+`abort` 保证异常后 flush；奇数坐标单元保留旧全量扫描回退。`Frontier.make_walls` 合并 `set_tiles`、覆盖物创建、修剪与几何失效；`open_job` 合并本 tick 几何变更；`Stress.invalidate_many` 按并集只构造一次脏单元键；事件路径 `dig_tile` 不再与 `Stress.entity_changed` 重复入队。蛇形洞/房间由 `Frontier.open_carved_tiles` 批量开凿（合并 set_tiles、资源显影、边界 advance_frontier、批量 make_wall、合并失效），并按原顺序模拟临时前沿墙的 cover_id/next_cover_id，最终 tiles/covers/资源/统计逐字节一致；开凿任务可存档于 `state.jobs.carves`（旧存档无此字段时按需创建，`on_load` 零写入），每 tick 最多 `Rules.CARVE_BUDGET=16` 格，首开钩子触发顺序不变，Vulcanus 后续 Lava/Demolishers 钩子延迟到开凿完成后按原顺序触发。塌方到期后先重算当前应力，仍超阈值才按原扩散规则确定格集合并吸收兄弟倒计时，再以 `state.jobs.collapses` 中的 `phase="filling"` 任务每 tick 最多 `Rules.COLLAPSE_FILL_BUDGET=4` 格填墙；填格期间暂停应力脏单元/到期判定，几何失效在完成时合并提交；单次塌方结果不变，但多个塌方同时到期时，后判定的会按已填格后的几何重算，最终塌方格可能略少（验收稳态约 1956 vs HEAD 1960 格、held 295 vs 296）；填格期间（最长 14 tick）玩家在未填的格上建支撑，`fill_tile` 会跳过该格。倒计时提示保留到填格完成（仅时序延后），中途保存/重载继续执行。QA 基准前后对照（wholeUpdate 均值/最大/超过 16.7 ms 的 tick 数）：单块新 pad 岩石 0.587/10.43/0 → **0.384/5.65/0**；既有岩石 0.479/10.71/0 → **0.350/5.21/0**；既有石墙 0.644/22.46/1 → **0.361/3.14/0**；32×32 岩石 50/100/200 机器人 2.809/126.90/67、5.391/160.50/153、21.181/298.54/498 → **0.520/6.47/0、0.683/8.33/0、1.304/15.09/0**；32×32 石墙 200 机器人 8.355/55.61/226 → **1.115/12.51/0**。`compute_cell` 微基准（QA 同口径 N=200/100，含首次 chunk 索引构建）：新 pad 0.393→**0.056 ms**、既有岩石 0.845→**0.079 ms**、既有石墙 1.253→**0.124 ms**、32×32 岩石 100 的 787 实体单元 3.293→**0.882 ms**；预热后稳态（N=1000）约 **0.063/0.072/0.111/0.089 ms**。复测全部场景超过一帧的 tick 数为 0，未加自适应预算。差分：真实 autosave3 副本 6800 个 2×2 单元新旧 `compute_cell` 的 score/terms 逐位相等；单块首开、非首开、强制蛇形洞、强制塌方四场景优化前后实体/地皮/cover/资源/统计快照逐字节一致；塌方与蛇形洞中途保存/重载校验通过。
- **星球缺失特色补全（液体池 / 天然土 / 氟泉与原油 / 静态熔岩取液池）**：只改 `maps/diggy/*`（新增 `liquid_pools.lua`，另改 `ui.lua` 文案）与三份文档，未改公共框架与 Lean/`vectors.jsonl`，未改 `Rules.STRESS` 数值与既有 `SPECIAL_CHANCE`/矿脉密度，未加 Vulcanus 石矿。① `Rules.LIQUID_POOLS` 五星静态池：Nauvis `water`（min_depth 20、chance **0.001**、spacing 16；设计初值 0.0004 因 Nauvis 矿格使 21 格池体预检通过率仅约一成而实测过稀，调至 0.001）、Gleba `wetland-green-slime`（20、0.0005、14，抽 `water`）、Fulgora `oil-ocean-shallow`（20、0.0005、14，抽 `heavy-oil`）、Aquilo `ammoniacal-ocean`（25、0.0005、14，抽 `ammoniacal-solution`）、Vulcanus `lava`（30、0.0008、24，抽 `lava`）。21 格池体（`dx²+dy²≤5`）永久、不扩散/不冷却/无任务；腔室 = 29 格圆腔 + 四向干岸码头（宽 5、长 3，共 85 格；`PIER_LENGTH=3`），四个主方向 `(0,±3)/(±3,0)` 放 `offshore-pump`。偏离设计的两点理由（无头实测）：(a) 原设计 29 格腔室放不下泵——`can_place_entity`/`create_entity` 不校验 `tile_buildability_rules`，真实放置要求泵前 3 宽×2 深为流体且仅四个主方向可放（对角干岸不可放），而 `offshore-pump` 碰撞箱宽 1.2 格、两侧前沿覆盖物（big-rock 半宽 1、huge 类 1.5、`lithium-iceberg-huge` 1.85）会挡住；加码头并清非覆盖物中立 `simple-entity` 碎石（Fulgora `fulgurite` 墙 `created_effect` 的 `fulgurite-small` 会散到泵位）后五池均 4/4 可放、且玩家 `can_build_from_cursor` 实测为 true。(b) `state.liquids`/新统计不在 `rebind` 补默认：2.1.28 在 `on_load` 写 `storage` 会报 `Detected modifications to the 'storage' table` 不可恢复错误（已实测），改为首个主循环 tick 在 `state.liquids==nil` 时 `State.normalize` 幂等补齐，`rebind`/`on_load` 零写入；`assert_valid` 允许规范化前缺省。② `Rules.LIQUID_TILES`（25 种原型流体地皮）统一应力 `is_open_tile`/`pool_tiles`、`lava` 的 `LIQUID_TILES`、`demolishers` 的 `LIQUID`；液体不计开放负载、塌方不填、动态熔岩不流入、救援不落、撼地虫不计面积；绿洲写水跳过液体格。③ `Lava.is_pump_banned(surface, entity, state)`：相邻 3×3 内有任一非静态 `lava/lava-hot` 即禁（混合邻接仍禁），全属 `state.liquids.pools` 静态池才豁免；两参调用保守禁；`reject_pump`/`forbid_pumps`/`entity_built` 与周期扫描都传 `state`；`reject_pump` 对非 Diggy 表面加守卫。`Lava.pool_plan` 拒绝静态池 12 格内，`LiquidPools.plan` 拒绝 active 动态池 12 格内，钩子在 `Lava` 后注册。`Lava.flowable`/`find_safe_dry_tile` 为局部函数加导出引用供测试断言。④ `Resources.special_plan` 拆 base/extra，Aquilo 加 `fluorine-vent`（min_depth 30、amount 100000、extra_chance 0.0006）与 `crude-oil`（30、300000、0.0008）走 `special-extra-<name>` 独立流，base 结果逐格不变；`reveal` special 加 `spawn_decorations=false`；`crude-oil` 原型亦为 `infinite=true`（normal 300000/min 60000）。新增纯函数 `Resources.resource_planned`。⑤ Gleba `floor_tile` 用 `soil-yumako`/`soil-jellynut` 两流（scale 20、阈值 0.80，离线 24 种子标定均值各 ~8.5%）+ 保底土斑 `(±15,0)` 半径 3。`Frontier.open_carved_tile(s)` 加可选跳过资源显影参数（缺省行为不变）。旧存档：`VERSION` 仍为 1，已生成区域不变，新规则作用于之后挖开的首开格（草星保底土斑也只在之后挖开的格出现）；`State.new` 重开清空 `liquids`。`diggy_check` 新增同步断言（配置/25 液体集合/天然土占比连通块与开荒保留/真实钩子建池/四泵位可放与抽液/预检六类安全与中心归属/碎石清理/资源计划不埋/应力不计液体与入队/塌方不填/撼地虫/动态泵拒退款与静态豁免/混合邻接/扩散与恢复隔离/绿洲守卫/base 逐格不变与 extra 深度/确定性/`resource_planned` 对照/`State` 兼容）与异步断言（5 池泵抽液、Aquilo 两泵机抽氟与原油、天然土两塔实测种出而现有 floor 0 植株种子不耗）；`reload_check` 增加静态池快照与重载后泵豁免断言。
  - 同种子（1199579152）采样（隔离副本 `planet_sample` 测试模块，不进仓库；13 窗口口径同资源检查 11,008 格/星，逐格 `open_carved_tile` 后立即调 `LiquidPools.on_first_open`）：静态池数（按中心落在窗内计）Nauvis 3、Gleba 6、Fulgora 6、Aquilo 4、Vulcanus 静态熔岩 5；Aquilo `special_plan` 命中氟泉 6、原油 6（实体各 6）；Gleba 13 窗玉玛果土 660 格（6.00%）/果冻茎土 1,367 格（12.42%），512×512 纯函数玉玛果土 21,385（8.16%）/果冻茎土 25,062（9.56%），最大连通块 1,493 / 1,807 格。
- **存档重载**：`diggy_reload_check` 需两步：无头服务器 `--start-server-load-scenario world151clean` 经 stdin 控制台调用 `maps.diggy.reload_check.start_prepare()` 构造有状态局面并 `game.server_save("diggy-m7-reload")`，再用 `--test-save <save> --test-arg diggy_reload_check --test-ticks 3600` 重载。自动脚本：`python3 proofs/diggy/tools/reload_verify.py --factorio <Factorio.exe> --config <config.ini> --scenario world151clean --runtime <写数据目录> --logs <日志目录>`。本轮实测 exit 0：准备存档 tick=62（opened_nauvis=745、covers_nauvis=313、rooms=2、digs=1、collapses=30、lava_jobs=1）；重载瞬时 `load-snapshot ok opened_nauvis=745 covers=967 rooms=2 guards=1 lava_pools=1 homes=1`，随后 `victory reload ready/achieved + once-record ok`、`dig reload queued-once ok`、`tasks reload ok collapse_tiles=1 lava_waves=1 pool_tiles=21 home_chunks=9`、`[diggy-reload] 全部通过`、`Test passed at tick 243`。
- 基础自检命令仍为 `--test-scenario world151clean --test-arg selfcheck --test-ticks 7200`，期望 `[selfcheck] 全部通过` 与 `Test passed at tick 121`；其 `expected_ids` 已含三张地图，但只做注册/枚举回归，Diggy 玩法与切图由 `diggy_check` 覆盖。本轮同时复跑 `world_check`（tick 151）、`nuclear_check`（tick 63）、`danger_ore_check`（tick 213）均通过。

已知近似与限制：

- **无 data 阶段、不能新增原型**：只使用 base/Space Age/Quality 现有原型；没有 Diggy mod 的专属岩石/墙体/滑道口/科技/动画，也没有 demolisher 自定义 `trigger_target_mask`。
- **生态近似**：Gleba 用原生密树（同格多覆盖物）加层叠石近似；Aquilo 用冰山、雪地与局部 `ice-platform` 视觉近似冰砖，不铺不可建冰面；Vulcanus 无独立「黑石」原型，用火山岩加喷口近似；Fulgora 保留原版雷暴作为近似，不做 mod 天窗系统。
- **熔岩不持续烧伤**：原生站立在 lava 上不会自动持续掉血，当前脚本也不额外做持续烧伤；熔岩伤害仍主要通过覆盖/清除建筑与角色转移体现。熔岩泵被禁止，因此只有 10 分钟冷却恢复路径（按设计阶段 A 结论，不依赖抽取量）。
- **撼地虫为近似引导**：通过脚本周期设置原生 `enraged_at_target` AI 引导到指定岩石，不是新增寻路系统；固定 3×3 home、不扩领地，不能精细限定只啃某类墙，也没有新增动画/攻击原型。
- **5h 主星选择未做**：用户已确认「选星球发展、5h 重选」暂缓，`focus.lua` 不存在，`state.focus` 仅为预留空表；没有主星普通矿 ×1.25，也没有 30 秒无限矿重生（无限矿直接回填）。
- **外星 17% 口径**：只作用于 Vulcanus/Gleba/Fulgora/Aquilo 四星普通矿脉的频率、脉宽与储量；出生保底、特殊发现与无限矿豁免；Nauvis 基准为 1.0，不套用主星倍率。
- **回收机口径**：`get_output_count` 统计所有机器消耗而非限定实验室；M8 已用真实回收机实测：启用隐藏 recycling 配方后回收消耗科技包会计入 get_output_count（回收返还计入 input_count），当前接受引擎任意机器消耗口径，属已知边界。
- **公共通关文案**：「场景世界」公共页仍固定展示框架默认的科研产能 44 级 / 采矿产能 222 级；Diggy 用自绘当前地图页、面板与 `desc` 说明本图以七类科技包实际消耗 14000 为准，并隐藏通用科技检测按钮。
- **突袭默认关闭**：为避免与挖掘刷怪、噪音、撼地虫叠加，入口暂设 `raid={enabled=false}`；需要框架定时突袭时把 `enabled` 改为 `true`，未在真实多人长局中验证该组合的平衡。
- **支撑范围预览位置**：Factorio 2.1.28 的 `LuaPlayer` 未暴露光标世界坐标；`SupportRange` 优先尝试 `player.cursor_position`（未来版本如提供），当前回退到角色/物理控制器位置作为手持预览圆心，选中支撑实体仍准确显示实体位置与半径。
- **未验证项**：测试为无头隔离验证，未做真实多客户端联机、逐像素 UI 截图与长期自然游玩平衡/性能验收；本轮已通过 `diggy_perf_check` 验证 x=500..520 与 x=2035..2055 连续开凿及 1024 格分帧排空（530 ms），通过 `diggy_reload_check`/`reload_verify.py` 验证存档重载 tick 243、`compare_vectors.py` 验证 1187 条向量逐行一致，并用真实 autosave3 副本 6800 个 2×2 单元完成新旧 `compute_cell` 逐位差分、四场景快照与塌方/蛇形洞中途保存重载校验；Lean 侧已按新支撑表与钳制同步，`vectors.jsonl` 逐字节一致。

版本与更新记录：主分支场景版本已为 `1.9.7`（`config.lua` 的 `Config.version = "1.9.7"`，场景面板右下角显示 `版本 1.9.7`），地图 3 Diggy 已合入该版本；文档补充与主分支合并不再调整主分支版本号。

## 5. 目录与关键文件

```text
场景世界/
  config.lua                 基础常量、顶栏按钮、默认通关条件、重置配置
  control.lua                事件入口、存储初始化、玩家 UI 重建
  economy.lua                工资、多人分配、挂机与收支
  research_income.lua        科技分档与等级统计
  ui/screens/income.lua      公共金币收益面板
  reset.lua                  地图重置状态机
  market.lua                 市场运行时：放置、商品、科技门槛、刷新
  market_data.lua            物品价值表 / 星球归属 / 市场偏移 / 常驻商品
  MARKET_PRICES.md / MARKET_PRICES.csv  统一市场价格快照（含禁售品估值及 1–4 品基准单价）
  所有物品价格表.docx        283 项物品的 Word 价格表
  stats.lua                  在线统计 + 分数
  leaderboard.lua            排行榜数据
  milestones.lua             里程碑、通关检测、阶段公告
  poll_data.lua              投票数据与逻辑
  README.md                  项目说明（与代码同步维护）
  HANDOVER.md                本交接文档

  maps/
    init.lua                 地图注册表
    _template.lua            新地图模板
    01_expanse.lua           地图 1
    01_expanse_ui.lua        地图 1 蓝箱面板
    03_diggy.lua             地图 3：Diggy 地心掘进静态入口（经济/市场/features/按钮/tests）
    diggy/
      rules.lua              常量、五星主题、支撑/应力/房间/威胁/熔岩/撼地虫/通关规则
      main.lua               rebuild/leave/ensure_loaded、当前图与周目守卫、分帧主流程
      state.lua              storage.run.diggy 初始化、rebind、schema 与可序列化校验
      hash.lua               种子哈希、稳定排序、量化整数工具
      generator.lua          表面参数、统一区块虚空化、出生洞与安全落点
      market_pin.lua         出生市场常驻石墙（包装 Market.configure/sync_actions）
      frontier.lua           覆盖物登记、首开事务、两层前沿、机器人正常挖掘与 Gleba 密度
      stress.lua             纯几何定点应力（硬圆支撑/品质表）、句芒免应力、预警、扩散塌方与核安全降温
      support_range.lua      支撑范围显示（仿避雷针蓝圈，仅 SUPPORT 表实体/物品，选中/手持预览与清理）
      resources.lua          普通矿脉/特殊发现/出生保底/每星无限矿与 event 内直接回填
      caverns.lua            宝箱、蛇形洞、房间、沙虫守卫、绿洲稳定与房间稀疏塌方
      threats.lua            挖掘刷怪/5 秒震动预警、48×48 机器噪音与攻击导演（Fulgora/Aquilo 跳过）
      lava.lua               祝融有限熔岩池、预警扩散、冷却逆序恢复与熔岩泵禁令
      demolishers.lua        撼地虫唤醒门槛、固定 3×3 home、speaker 引导与死亡清理
      victory.lua            七类科技包 output 采样、异常记录与自动 Milestones.achieve
      ui.lua                 draw_map、顶栏 n/14000 进度按钮与科技包状态面板
      check.lua              diggy_check 专项、跨图切换、同图重开与开局向量输出
      perf_check.lua         diggy_perf_check：512/2048 边界连续开凿与 1024 格分帧队列性能
      reload_check.lua       diggy_reload_check：无头服务器准备存档 + 重载语义/任务一致性
      vectors.lua            向 logs 输出 1187 条 [diggy-vector] 供 Lean 向量对齐
  proofs/diggy/tools/        compare_vectors.py / reload_verify.py / summarize_perf.py（仓库根 proofs 下，非场景代码）
    common.lua               多地图共用 UI 定义（目前基本为空）
    ui_loader.lua            在 control.lua 解析期加载地图 UI 模块
    README.md                新增地图说明

    expanse/
      main.lua               Expanse 主逻辑、重置、入侵、收益、UI 状态
      functions.lua          地块生成、克隆、宝箱、资源
      planets.lua            行星样本与矿物丰富度
      price_raffle.lua       宝箱报价
      terrain.lua            地块转换和特殊地物

      ui.lua                 场景介绍与动态按钮
      backpack_research.lua  采矿研究增加背包容量

  utils/                     Comfy 兼容库（161 文件，约 1.84 MB，不要删）
  locale/                    Expanse 本地化文本

  ui/
    topbar.lua               基础按钮 + 当前地图专属按钮
    panels.lua               面板路由 + action 自动隐藏规则
    banner.lua               阶段公告
    helpers.lua              原子控件（label/button/section/info_row/...）
    tokens.lua               颜色 / 字体 / 间距 / 尺寸
    style.lua                样式名与样式工具
    layout.lua               面板宽高/位置计算
    util.lua                 UI 工具（按名字找控件等）
    selfcheck.lua            自检
    player_icons.lua         玩家图标
    components/
      panel.lua              面板外壳
      buttons.lua            按钮组件
      data_table.lua         数据表
      preset_row.lua         地图预设行
    screens/
      scene.lua              场景面板（固定双标签 + 地图重置与切换/里程碑通关排行榜/加入我们）
      poll.lua               投票
      online.lua             在线
      map_reset.lua          地图重置
      leaderboard.lua        排行榜
```

---

## 6. UI 框架规则

### 顶栏

基础按钮顺序（`config.lua` 的 `Config.top_buttons`）：

```text
场景 → 投票 → 在线 → 地图重置 → 通关检测 → 金币收益 → 排行榜
```

地图专属按钮由 `maps/<地图>.lua` 的 `ui.top_buttons` 提供，`ui/topbar.lua` 会插到指定位置。

当前地图 1 顶栏顺序：

```text
场景 / 投票 / 在线 / 地图重置 / 通关检测 / 蓝箱 / 金币收益 / 排行榜
```

### 面板

- 所有面板在左上角弹出，初始位置在顶栏下方。
- **远程视图定位**：`ui/layout.lua` 的 `Layout.top_offset(player, controller_type)` 在远程视图下额外下移 64 像素（`REMOTE_VIEW_TOP_EXTRA`），避免弹出框盖住被原版远程视图栏下推的场景顶栏；`Layout.panel` 同步扣减可用内容高度。进入/离开远程视图时，`Panels.on_controller_changed(player, old_type)` 只移动仍在默认位置（x=0 且 y 等于旧偏移）的面板，用户拖过的面板保持不动。
- **不要标题栏关闭按钮**：`Panel.create` 不再生成 `sf_panel_close`；关闭统一为再次点击顶部对应按钮（`Topbar.on_click` → `Panels.toggle`）或 ESC/`player.opened`。
- 拖动标题栏可移动。
- 切换或重新打开面板时回到左上角。
- 统一使用排行榜宽度；窗口过窄时等比缩小。
- 场景 / 投票 / 在线 / 地图重置 / 金币收益 / 虫群突袭 / 地图专属面板支持 ESC 关闭。
- 排行榜保持非模态。
- **固定控件区**：`Panel.create` 的 `controls = true`（或排行榜 docked）会在滚动区外创建 `sf_panel_controls` 纵向区域，滚动内容时其内容固定不动；`panel.controls` 始终返回该控件区（没有时为 nil）。目前仅排行榜与场景面板使用。

### 底部 action 自动隐藏

`ui/panels.lua` 里有框架函数：

```lua
local function apply_action_visibility(panel)
  local action = panel and panel.action
  if not action or not action.valid then return end
  action.visible = #action.children > 0
end
```

它会在面板 **打开 / 缩放 / 刷新** 后执行。

规则：

- `panel.action` 没有子元素 → 自动隐藏，不留空白底边。
- 有子元素 → 自动显示。
- 新增面板不需要自己写 `action.visible = false`。
- 不要往 `action` 里塞不可见的占位控件，否则会误判为“有内容”。

### 场景面板与署名

- `ui/screens/scene.lua` 声明 `controls = true`，在 `panel.controls` 中放两个固定标签按钮：`sf_scene_tab_map`（当前地图，默认）与 `sf_scene_tab_world`（场景世界）。标签栏在滚动区 `sf_panel_scroll` 外，不随右侧滚动条滚动；`sf_scene_tabs` 与两个按钮都设置 `horizontally_stretchable = true` 且 `minimal_width = 0`，横向占满整行、各占一半宽度。选中状态存在 `frame.tags.scene_tab`（`LuaGuiElement.tags` 必须整体赋值，封装在局部 `set_tab` 中）。
- 居中主标题（`sf_map_intro_title` / `sf_world_intro_title`）`top_margin=2`、`bottom_margin=0`；其下 `H.separator` 边距压到 `top=0, bottom=0`；页面第一个副标题（`block(..., first=true)` 或 `sf_world_maps`）`top_margin=0`、`bottom_margin=2`，让主标题与第一个副标题紧贴。后续副标题保持 `H.section` 默认上边距。
- **布局（1.6.7 修正）**：`panel.content` 不再设置 `horizontal_align = "center"`；标题、分隔线、副标题区块、加入我们区块和版本号都保持原布局：区块宽度 `width = panel.width - 100`，大标题居中、副标题左对齐。**只有副标题下的正文段落** width 传 `text_width = math.floor(panel.width * 3 / 4)`（`block()` 的正文 label、`sf_world_maps_group` 的说明和每张地图简介 label）；正文文字仍为左对齐，不整体居中。不要再把整个 `panel.content` 缩到 3/4 或整体居中。
- 「地图重置与切换」里每张地图的简介必须各自一个独立 `label`（独占一行），宽度为 `text_width`，不要合并成一段。
- 版本号 `sf_world_version` 仍用 `math.max(width, panel_width - 80)` 右对齐放最底部右下角、亮色 `T.color.text_primary`。
- 世界页正文在 `ui/screens/scene.lua`，地图 1 正文在 `maps/expanse/ui.lua`，均用 `\n` 显式断成宽度均衡的短行：避免 `10 分钟`、`44 级`、`222 级`、`16×16`、`3 分钟`、`80×80`、`3 金/分钟`、`300 块`、`5 秒` 等数字+单位被自动换行拆开，也避免行尾只剩几个字留下大片空白。当前断行：
  - 以物换地：交货开地 3 行；探索三星 2 行；土地与收益 2 行；保护出生市场 2 行。
  - 场景世界：里程碑、通关与排行榜 3 行（含“222 级即可通关”完整）。
  修改正文时请同步调整 `\n`，保持每行宽度均衡且不拆开数字与单位。
- 通关检测（`milestones.lua` 的 `on_detect_click`）改为调用两次 `player.print`：第一条 `[通关检测] ...`，第二条 `[color=#7fc8f8][当前进度]：X/Y 里程碑[/color]`；两条独立消息都从最左侧开始，避免同一消息内换行导致 `[当前进度]` 不左对齐。
- 「场景世界」页按顺序只有三个副标题区块：
  1. `sf_world_maps_group`：「地图重置与切换」（`sf_world_maps`），标题**不带**「（当前 N 张）」后缀；下方仍由 `maps/init.lua` 的 `Maps.all` 动态生成已加入地图数量、每张地图的 `intro`（缺省回退 `desc`）说明，新增地图后自动更新。
  2. `sf_world_milestones`：「里程碑、通关与排行榜」，说明包含里程碑、通关条件与各地图历史排名。原「联机与排行」区块已删除，不要恢复。
  3. `sf_join_group`：「加入我们」（`T.color.join_title` 加深暖色）、加深暖色欢迎语 `sf_join_welcome`（「欢迎加入 QQ 群，一起联机建厂、交流蓝图或反馈场景问题。」）和大号金色署名 `sf_scene_credit`。欢迎语和署名均 `align = "left"` 左对齐、宽度 `text_width`（对话框 3/4）。删除「联机与排行」后它自然上移为第三个副标题。
- 版本号标签 `sf_world_version` 放在「场景世界」页**最底部**，`align = "right"`（右下角），颜色用亮色 `T.color.text_primary`，不要用 `text_secondary` 压暗；显示文字为 `"—CJS群制作   版本 " .. props.version`（`—CJS群制作` 与“版本”之间空 3 格；当前 `—CJS群制作   版本 1.9.7`）。位置和样式不要改动。
- 以物换地的「当前地图」页在居中大标题和分隔线之后的第一行显示来源致谢 label `sf_map_expanse_credit`：`地图：以物换地改自comfy的expanse，在此感谢！`，宽度 `text_width`（对话框 3/4）左对齐；其后的「交货开地」不再按 first 区块紧贴，改用默认上边距。

### 分组标题图标

`ui/helpers.lua` 的 `H.section` 支持两种图标写法：

```lua
H.section(parent, "search", "标题", nil, T.color.header_online)
H.section(parent, "item/coin", "标题", nil, T.color.gold)
```

- 不带 `/` 的短名会自动补 `utility/`。
- 带 `/` 的完整路径原样使用。
- 不要再手动写 `utility/item/coin` 这种重复前缀。

### 颜色

所有颜色在 `ui/tokens.lua` 的 `T.color` 里，不要写死 RGB。

常用：

```lua
T.color.header_player     -- 暖黄
T.color.header_online     -- 浅蓝
T.color.header_built      -- 绿色
T.color.header_kills      -- 橙红
T.color.header_coins      -- 亮黄
T.color.gold              -- 金色
T.color.success           -- 绿色
T.color.danger            -- 红色
T.color.info              -- 蓝色
T.color.text_primary      -- 主文字
T.color.text_secondary    -- 次要文字
```

---

## 7. 地图 1（Expanse）细节

### 来源

```text
C:\Users\87524\AppData\Roaming\Factorio\scenarios\以物换地\maps\expanse
```

只移植了这一张图，没有移植原场景的其他地图。

### 核心玩法

- 喂饱蓝箱 → 解锁新地块 → 发现新宝箱。
- 地块扩张、宝箱报价/重 roll、虫群入侵、行星主题地块、无限资源等原始内容保留。
- 太空任务模式已删除。
- 无限树已删除。
- 出生市场永久售卖木材。
- **存档安全**：`expanse` 表通过 `Global.register` 写入 `storage.tokens`，只能放数字/字符串/表/实体引用等可序列化数据。对外函数统一放在模块返回的 `API` 表；不要把 `init` / `get_ui_state` 等函数挂到 `expanse` 上，否则自动保存会报 `Cannot serialise lua functions`。
- 读档回调只重新绑定持久表，状态初始化在运行时执行。入侵任务按秒取出到期项，保持未执行任务数组连续。重置时丢弃旧任务。
- 地块扩张先生成目标区块，再克隆并生成报价。曾复现东侧第 11 块外侧变成草地，导致下一排蓝箱断掉。禁止恢复由面板定期扫描全图创建报价的逻辑。

### 顶栏蓝箱按钮

`maps/expanse/ui.lua` 提供动态标题：

```text
[img=item/requester-chest] 当前候选/阈值
```

例如：

```text
[蓝箱图标] 0/3
```

达到阈值后按原 Expanse 逻辑触发虫群入侵。

### 蓝箱面板

`maps/01_expanse_ui.lua`：

- 每页 8 组，最新发现优先。显示剩余需求、双箱坐标、重掷价或「已重掷」、入侵倒计时、待执行波次与市场耐久。仅有多页时显示底部分页控件。
- 重掷价为每人 3 分钟的总收益，包含土地和时间收益，开局 24 金，向任一箱投币只重掷当前地块的整组报价，其他地块的报价和交货进度不变。**每个蓝箱（地块）限重掷一次**：`functions.lua` 在重掷后的主箱 `container.rerolled = true`，`reroll_offer` 只扣一次费用并把多放的金币退回触发玩家（`give_back_coins`，背包满散落在箱子位置）；`set_container` 对已重掷的地块再次投币时退回金币并提示，不重掷也不扣费。`API.get_chests()` 返回 `rerolled` 供面板显示。已有蓝箱也按结算时的收益更新。普通替代量按普通/精良/稀有/史诗/传说分别为 1、6、36、216、1296（`functions.lua` 的 `quality_multipliers`：uncommon=6、rare=36、epic=216、legendary=1296）。水面或建筑挤掉副箱时直接使用普通替代价。

### 金币收益面板

`ui/screens/income.lua`：

- 标题：`[img=item/coin] 金币收益`
- 标题色：金色
- 场景世界收益从每分钟 5 金起，每满一小时加 5 金，39 小时达到 200 金上限。地图 1 另加土地收益，每块每分钟 3 金，含出生区，最多计 300 块，共 900 金。单人开局合计每分钟 8 金，最高 1,100 金；多人分配后 1 人封顶 1100，每多 1 名有效玩家上限减 60，6 人及以上封顶 800。
- 地图 1 的 6、7、8 号井分别显示祝融、雷神、句芒的科研包图标和井号，小地图同步标记。
- 地图 1 击杀小、中、大、巨兽型沙虫分别奖励 20、50、100、100 金，撕咬和喷吐虫巢每个 100 金，小、中、大重踏五足虫分别奖励 100、200、500 金。个人击杀归本人，炮塔、地雷、重炮车厢击杀由活跃玩家均分，余数轮流分配。离线、无角色或挂机满 10 分钟者不参与。即时结算，连续 10 秒无新奖励后合并公告。
- 有效人数 N 包含在线有角色且挂机不足 15 分钟的玩家。以物换地前 12 金每人全额，超出部分按人数封顶目标等比缩放：`C = 1100 - 60 × (min(N, 6) - 1)`，`P = floor(min(C, 12 + (B - 12) × (C - 12) / 1088))`；封顶时 1～6 人每人 1100/1040/980/920/860/800，6 人及以上封顶 800。其他地图仍为分配前收益不超过 12 金时每人全额，超出部分 `floor(12 + (B - 12) / √N)`。挂机满 10 分钟减半取整，满 15 分钟暂停且退出分母，恢复操作后正常参与。离线不产生收入。满包欠款仅在本局实际到账时计入发行。
- 收益面板显示活跃时和实际收益、有效人数、个人市场消费、刷新、重掷和买地、全场发行和回收。回收率为累计回收除以累计到账。蓝箱按触发结算的玩家记录，转移金币不计新收入。

### 出生点与市场

- 人物出生在初始地块中央。
- 市场位于首块地中心，偏移为 `market.spawn_offset = { x = 0, y = 3 }`。
- 市场放置时避开 `crude-oil`。
- 市场放置失败时会把目标附近铺成草地再重试。
- 木材在 market_data.lua 的 permanent 表首位。

---

## 8. 市场经济

每次建图分别确认 `economy.time_income`（时间工资，默认开）和 `economy.research_income`（按科技进度提高每分钟工资，默认关）。两项可同时开启或关闭。时间每分钟 5 金起，每满一小时加 5，最高 200。科技含无限等级共用 700 上限。两项合计单人最高 900 金/分钟，地图专属收入另计。以物换地保留时间和土地收入，开局 8、最高 1100，科技收入关闭。

- 杀虫奖励由 `kill_rewards.lua` 统一结算。建图时确认是否开启、基础倍率及是否随品质提高。在 economy 表设置 `kill_income`（默认 false）、`kill_multiplier`（默认 1）、`kill_quality`（默认 false，开启后普通至传说依次乘 1、2、4、6、8）。小至巨兽沙虫基础 2/5/10/10 金，两类虫巢各 10，重踏五足虫 500/2500/5000。开启杀虫后默认含小、中、大撼地虫 1000/5000/10000 金，按整虫死亡结算一次，不乘品质。以物换地配置 `demolisher_income = false` 排除撼地虫。自然敌人奖励不向可移动的撕咬虫/喷吐虫（小/中/大/巨兽 biter/spitter）发击杀金币，也不奖励未列入赏金表的 wriggler/strafer 五足虫。
- 个人击杀归本人，公共防御由在线活跃玩家均分，余数轮转。即时结算，10 秒无新奖励合并公告。面板显示个人与全场应得，背包满时按原规则补发。独立于工资和服务费。以物换地开 10 倍，不乘品质。新图不要另注册发奖事件。验证关闭不发、个人与炮塔分配、品质倍率、切图清空统计及未播公告。
- `time_multiplier`、`research_multiplier` 默认 1，各自受 200、700 硬上限限制。研究成本倍率与收入倍率独立。按本阵营当前已完成的可用科技累计，脚本直接点亮也计入，撤销后扣回，重置清零。无瓶触发不计，完成研究不再即时发币。
- `multiplayer`、`afk_penalty`、`panel` 默认都开。默认合计前 12 金每人全额，超出部分除以同阵营有效人数的平方根，合计向下取整；地图可用 `economy.rate(standard, count)` 覆盖分配公式，`economy.share_rule` 覆盖收益面板规则文字，以物换地使用专属人数封顶 1100→800 的公式。挂机满 10 分钟减半取整，满 15 分钟停发并退出分母。离线、旁观、无角色不参与。满包欠款本局补发。
- 顶栏与面板保留 ID `income`，不要重复注册。额外收入由 `economy.extra_income()` 返回分配前的增量，配合 `extra_title`、`extra_detail()` 展示，收益面板规则文字可用 `economy.share_rule` 覆盖。默认市场刷新按玩家阵营分配后、挂机前的分钟工资计价，原生市场最低 1 金。

市场是场景世界主框架的一部分，所有地图统一使用这一套定价与品质规则（地图 1「以物换地」已删除全部市场覆盖，走纯框架）。地图文件声明出生市场位置、维修、重置延迟与额外服务。

### 出生市场（框架规则）

- 每张地图只有一个出生市场：以物换地在 Nauvis 使用自己的常驻商品配置。
- 出生市场可以被玩家、虫子或武器打爆。
- 出生市场有效血量 = 原型最大血量 ×100；原版 `max_health` 只读，用 `storage.spawn_markets` 伤害池实现。
- 以物换地的出生市场受损时显示原生血条，可用维修包修复。摧毁后，全员屏幕中央显示 5 秒倒计时，随后重置本图。
- 原版出生市场有效耐久为 15,000。首击报位置及耐久，连续受击每 30 秒提醒一次。进入 25% 危险线时，距离上次报警至少 5 秒可提前提醒。
- 出生市场使用玩家势力，虫群会攻击它。
- 实现入口：`market.lua` 的 `register_spawn_market`、`Market.on_entity_died`、`Market.trigger_spawn_reset`；`control.lua` 设置 `Market.on_spawn_destroyed` 回调。

### 其他市场（框架规则）

- 除出生市场外，其他行星市场无敌：不可打爆、不可拆除、不可开采、不可旋转/调整。
- 其他市场仍然可以正常打开购买。
- 非出生市场使用中立势力，`destructible=false`、`minable_flag=false`、`rotatable=false`。
- 这些规则在 `market.lua` 框架层，新地图自动生效。

### 刷新与价格

- 每 10 分钟自动换货。提前 10 秒预告下一轮折扣，所有市场共用同一档。无折扣占 50%，4 至 9 折各占 1/12。开局无折扣，研究变更和手动刷新沿用本轮折扣。
- 除固定价外，原有 ±10% 随机浮动保留。A 类全品质不参与折扣。P 类固定价不浮动、不打折。
- 同一轮同一物品与品质的价格固定，进服、换星不重新抽货。同一 tick 的科技变更合并更新。
- 每星球单独计算。排除常驻品、禁售品和科技未解锁的物品后，抽取候选数的 55%（四舍五入），至少 3 件，候选不足就全部展示。常驻品、普通品和追加品质合计最多 40 格。
- 按英文 ID 排序后加权抽取，每种普通品每轮最多出现一次。没有类别保底，O 类没有额外冷却。抽取权重不会改变成交价。
- 原生市场第一格加号用于刷新本星球共享货架，收取个人活跃时 1 分钟收益，公共冷却 60 秒。仅地图 1 注册第二格加号用于买地。两项操作首次点击退回金币，5 秒内再点同一项确认。批量购买操作或费用变化时退费。操作独立于 40 个商品位。
- 以物换地仅新地出生市场提供随机买地，外星市场保留换货和商品。买地收取购买者个人 30 分钟收益，从现有蓝箱地块中等概率选一块，主副箱合计一次，走正常开地和入侵流程。货架无变化或无地可买即退费。

### 基础价与交易

- 组装机 1 型基础价 50 金。L 类在写入基础价前已矫正 ×2，只计算一次。P 为固定常驻，Q 为高昂类，X 保留估值并禁售。
- 仅 A、L、O 三类同时支持普通与品质。普通、精良、稀有、史诗倍率依次为 A 1/2/3/6，L 1/3/4/6，O 1/2/3/4。传说不上架。
- 普通商品先上架。科技已解锁且还有位置时，每件支持品质的商品有 35% 概率追加一档，精良、稀有、史诗权重 10、6、3，无最低配额。
- 原生市场按 lot_count 和 lot_price 交易。记录商品消费时先减去 state.action_count 个操作位，固定多件商品始终整笔交易。
- 283 项中有 19 项固定常驻、2 项开荒限售、129 项仅普通轮换、41 项可追加品质、92 项禁售。快照见 [物品价格表](MARKET_PRICES.md)、MARKET_PRICES.csv 和所有物品价格表.docx。
- 太空平台枢纽无法建造且不在价值表中，不进入市场售卖。

### 商品轮换

- 价位按本星已解锁轮换品的普通基础价中位数 M 计算。低于 M/5 的权重为 0.8，高于 5M 为 0.9，其余为 1.15。使用已矫正的基础价，不计品质、浮动和折扣。
- 分类权重为 O 类 0.5、Q 类 0.75，其余轮换类别为 1。同轮每选中一件普通品，剩余同类权重乘 0.8，累计倍率最低 0.4。追加品质不重复计数。
- 科技阶段按已研究的最高科技包判定。T0 开局，T1 绿瓶，T2 蓝瓶，T3 紫瓶或黄瓶，T4 白瓶，T5 三星任意科技包，T6 低温，T7 钷素。军事科技包不推进阶段。星球、配方和科技准入始终有效。
- T0、T1 自由抽取。T2 至 T7 的高级、通用、旧品目标占比分别为 30/50/20、35/50/15、40/45/15、45/45/10、50/40/10、50/45/5。按本星最高可售代际及重点商品计算高级池，缺货时优先高级和通用互补。淘汰、降权、四系插件分级和重点设备加权见 market_rotation.lua。
- 上轮出现倍率 0.15，缺席 1 至 4 轮及以上依次为 0.8、1.2、1.5、1.8。未见过为 1.5，新解锁前两轮为 2，降权商品的补偿上限为 1。连续出现两轮后避让一轮，缺货时允许补位。手动和自动共享本星轮换记录，同轮重算不消耗优先期。
- 以物换地的主副蓝箱仍需某种停售品时，下次选品可临时加入普通报价。每满 10 个普通随机位最多回流 1 件，不计常驻与品质追加，不绕过禁售或科技限制。最后一份需求结清或被重掷掉后，下一次同步撤回，不重抽其他商品。地图可选 market.demand() 返回仍需物品名到 true 的集合。
- 自动换货和成功付费换货只更新对应市场的历史。手动换货后本轮折扣不变。货架未变化时退费，不记录间隔或冷却。研究变化、重新登录和打开市场不推进轮换历史。
- market_data.lua 的 economy 表保存抽取参数。market.lua 按星球在 storage.market_seen 记录缺席轮数（0 至 4），以退出货架的普通轮换品为准。新局清空。Market.get_category 返回字母分类。
- maps/expanse/planets.lua 只登记本局固定样本，由 maps/expanse/main.lua 监听研究完成和撤销事件，不做周期扫描。

### 科技与品质

- 轮换商品要求对应科技和配方启用。原版初始启用的同名配方只检查当前阵营是否启用。新地的石炉和热能采矿机从开局到研究物流科技包前必售，研究后移除常驻，仅可因蓝箱需求临时回流。固定常驻品中四种装卸机需要对应传送带科技，其余免科技。
- `quality-module` 研究后允许精良、稀有。
- `epic-quality` 研究后允许史诗。
- **永不卖传说**：`available_qualities` 与 `quality_multiplier` 都不接受 `legendary`，即使研究 `legendary-quality`。

- 科技研究完成会在下一 tick 刷新已生成区块里的市场；价格仍保持当前 10 分钟周期。

### 商品数据

market_data.lua 共 283 项。base_price 是矫正后的普通单件价值，class 控制准入和品质，value 仅保留给旧查询接口。Market.get_base_price(name) 可查禁售品，Market.get_unit_price(name, quality) 仅返回允许售卖的基准价。
- `planet`：该物品只出现在哪颗星球的市场；可选 `nauvis` / `vulcanus` / `gleba` / `fulgora` / `aquilo` / `space`。
- `tech`：可选，强制要求某科技已研发；不写时按产物配方是否解锁判断（固定价格锚点豁免）。
- `space` 非建筑物品不进入任何市场；太空没有独立市场。太空建筑（推进器、破碎机、接驳仓、星岩抓取臂、太空基座等）放在地球/Nauvis 市场售卖。
- 太空平台枢纽无法建造，不进入市场。
- `Market.get_item_info(name)` 返回 `sellable / quality_capable / fixed / pinned / stack_size / prices.{normal,uncommon,rare,epic}`（无品质物品非普通项为 nil）；`Market.get_unit_price(name, quality)` 对无品质/传说/不售物品返回 nil；`Market.get_price_breakdown` 返回锚点比例与基准/堆叠价。

### 非行星表面与出生点

本图可在 market.extra_surfaces 中按表面名指定对应行星商品表。以物换地使用真实 Nauvis，无需额外表面映射。其 market.spawn_offset 为 { x = 0, y = 3 }，fixed_center 保留预留区域，repairable 启用维修，reset_delay_ticks 为 300。

### 常驻商品

- 新地铜矿、铁矿、煤矿、石矿每 100 个 5 金，铀矿、木材每 100 个 25 金。矿石按两组一笔结算，木材按一组。固定价整笔交易，余额或空间不足不拆单。
- 本局首名角色抵达句芒后，出生市场额外常驻普通虫巢孵化器，免科技，按轮换单价浮动并参与折扣。句芒本地仍需研究。重置后重新判断。
- 其余单笔件数、价格和装卸机科技以 market_data.lua 的 permanent 为准。

### 市场刷新

- 自动刷新提前 600 tick 播报。研究变动合并在下一 tick 处理。
- 地图重置重建出生点时会补放。
- 玩家落地、新行星表面创建时也会补放。
- 所有地图共用框架定价与品质规则；地图再声明出生位置与专属服务，不再支持定价覆盖：

```lua
market = {
  spawn_offset = { x = 0, y = 3 }, -- 选择出生市场配置
  -- disabled = { ["raw-fish"] = true },
},
economy = {
  base = 5,
  per_hour = 5,
  cap = 200,
}
```

---

## 9. 通关检测

通关检测已经上移到**场景世界框架基础 UI**：

- `config.lua` 的 `Config.top_buttons` 直接包含 `detect_victory`。
- `ui/topbar.lua` 根据 `Maps.victory_enabled()` 决定是否显示。
- 地图只有明确写 `features.victory_check = false` 才隐藏。
- 地图没有写 `victory.conditions` 时使用 `Config.victory_defaults`。

默认条件：

```lua
Config.victory_defaults = {
  conditions = {
    {
      technologies = { "mining-productivity-3", "mining-productivity-4", "mining-productivity" },
      name = "采矿产能",
      level = 222,
    },
    {
      technology = "research-productivity",
      name = "科研产能",
      level = 44,
    },
  },
}
```

- 只统计**已研发等级**，未研发按 0 计算。
- 满足任意一项即可通关。
- 通关后记入排行榜的「通关达成」分类。
- 地图 1 目前没有单独配置 `victory.conditions`，使用默认条件。

---

## 10. 地图重置

### 状态机

`reset.lua`：

```text
move_out → wipe → apply → reset_global → rebuild → move_in → close
```

- 倒计时默认 10 秒（`Config.reset.countdown_ticks = 10 * 60`）。
- 玩家先搬到 `dlc_lobby` 中转区。
- 清理所有表面（除中转区）。
- 给 `nauvis` 套用新一局地图参数。
- 重置势力、进化、统计、图表、里程碑。
- 重建出生点、市场。
- 送回玩家，发放初始物品。

### 最新性能优化

参考「坦克保卫战」的 `surface.clear(true)` 做法。

以前：

- `build_wipe_list()` 枚举每个表面的每个区块。
- `do_wipe()` 每 tick 调 `surface.delete_chunk` 40 次。
- 已探索区块越多，重置越慢。
- 地图 1 的 `soft_reset_surface()` 也循环删除每个区块。

现在：

- 清理列表只记录**表面**，不再枚举区块。
- 每个表面调用一次 `surface.clear(true)`，一次性删掉该表面的全部区块和实体。
- 每 tick 清理 `Config.reset.batch_surfaces` 个表面，默认 1 个。
- `surface.clear(true)` 的 `true` 表示忽略玩家角色（不销毁），不是“清地形”参数。
- `nauvis` 在清空前先套用新地图参数。
- 地图 1 在重建阶段不再重复清图。
- 重置完成会写日志：

```text
[reset] 待清理表面=6 个
[reset] 完成 preset=expanse 用时=13 tick
```

### 压力测试结果

测试副本先铺了 **3691 个区块**，再执行重置：

```text
以物换地重置：11 tick
旧版默认地图重置：12 tick
```

旧逻辑仅按 `batch_chunks = 40` 计算，3691 个区块至少需要 93 tick 才能删完，而且每次 `delete_chunk` 还有额外开销。

现在清理耗时基本只跟表面数量有关，不再随已探索区块数线性增长。

### 倒计时

倒计时仍然是 10 秒。如果还想更快，可以改：

```lua
Config.reset.countdown_ticks = 5 * 60
```

同时要改 `reset.lua` 里“10 秒后执行”的提示文字，以及地图重置面板的相关文案。

### 重置相关文件

- `reset.lua`：状态机、清理、应用参数、重建、送回玩家
- `config.lua`：`Config.reset`
- `maps/01_expanse.lua`：`on_reset_rebuild`
- `maps/expanse/main.lua`：`Expanse.init`
- `control.lua`：`Reset.on_closed` 里重建顶栏 + `Market.ensure_all(true)`

---

## 11. 自检覆盖

在隔离测试目录中把基础自检参数替换为 `--test-arg expanse_check --test-ticks 12500` 可运行 `ui/expanse_check.lua`。该测试注入物资和科技，使用关箱事件处理器连续拓地 36 次，检查双箱、重掷、翻页、首次结算、满包补发、平台枢纽、两项通关等级、入侵和重置。命令行通过后还需检查日志中的 `stack traceback`、`失败` 和 `Error`，因为事件总线会捕获部分异常。

2026-12-15 的额外隔离测试包括四方向各 64 块连续交货、带未执行入侵重置、30 轮货架抽样、10 分钟实际收入与自动刷新、无头服务器自动保存并读档。未做多人掉线重连、逐像素客户端和完整自然生产通关验证。旧存档不直接替换脚本。


`ui/selfcheck.lua` 当前覆盖：

- 首图注册、ID、顺序、生成预设
- 开局通关等级为 0
- 所有行星出生点市场
- 市场星球隔离、科技准入、283 项估值、16 轮报价、折扣预告和品质双报价
- `storage` 可序列化检查（不允许函数，避免存档失败）
- 地图 1 顶栏顺序、蓝箱/金币收益按钮、框架通关按钮
- 蓝箱顶部预警、蓝箱面板内容、入侵预警
- 金币收益顶部直显、面板内容、土地收益 + 场景世界收益叠加、时间金币公式（3 小时 1 分 = 20）、以物换地人数封顶 1100→800（expanse_check）
- 固定价整笔交易、普通及品质报价、手动刷新和买地、个人与建筑击杀奖励、发射井标记、出生市场报警和抵达句芒后的孵化器
- 原生市场加号、确认、批量退款、冷却、买地及商品消费记账（expanse_check）
- 地图 1 出生点市场在人物下方、避开石油、永久木材第一格
- 第 4 档 `tiered_specials[4].unlocks == 1`（只保留传奇发射井，不再生成传奇接驳站）
- 出生地永久巨石被挖后不掉原版 20 石头、只掉算法矿物
- 面板没有标题栏关闭按钮（`sf_panel_close == nil`）、再次点击顶部按钮关闭、远程视图偏移计算与进出远程视图时的默认位置跟随
- 场景面板两个固定标签（位于 `sf_panel_controls`、不随滚动区滚动、拉伸各占一半）、「地图重置与切换」「里程碑、通关与排行榜」「加入我们」三个副标题（已删除联机与排行）、页末右下角亮色版本号、主标题与副标题间距收紧
- 在线表头为在线/建筑/金币，在线时长统一为 `h`（`selfcheck`）
- 通关检测第二行 `[当前进度]：0/3 里程碑` 左对齐（`selfcheck`）
- 蓝箱每块地限重掷一次、多放金币退回、重复投币拒绝并退款（`expanse_check`）
- 天然矿与混矿权重、固定资源、取水及取油（`world_check`）
- 地图 1 不再出现太空任务按钮/面板
- 场景面板居中标题、加入我们区块署名、通关检测第二行里程碑进度
- 基础面板左上角、可拖动标题栏、统一宽度、在线八列
- 投票发起/改票/删除
- 同图连续重开
- 通关按钮、地图专属按钮/面板、里程碑公告关闭按钮
- 初始物品、多人重生落点不重复
- 地图 3 注册与枚举：`expected_ids` 为 `expanse/danger_ore/diggy`，注册顺序、`order=3`、`default` 预设、三项测试注册（`diggy_check`/`diggy_perf_check`/`diggy_reload_check`）由基础 selfcheck 与专项测试核对；Diggy 玩法、五星洞穴、应力塌方、无限矿、洞穴事件、威胁噪音、熔岩/撼地虫、七类科技包通关、面板/顶栏与切图恢复由 `diggy_check` 覆盖，512/2048 边界与 1024 格分帧队列由 `diggy_perf_check` 覆盖，存档重载一致性由 `diggy_reload_check` + `reload_verify.py` 覆盖，1187 条生产纯函数向量由 `compare_vectors.py` 与 Lean `vectors.jsonl` 对齐（见第 4 节地图 3）

新增功能时，建议在 `ui/selfcheck.lua` 对应 `check_*` 函数里加断言；Diggy 相关改动优先补 `maps/diggy/check.lua`。

---

## 12. 已知风险 / 待验证

**已修复：自动保存报 `Cannot serialise lua functions`**

- 原因：`maps/expanse/main.lua` 把 `init` / `get_ui_state` 等函数直接挂到了 `expanse` 表上，而该表通过 `Global.register` 写入 `storage.tokens`，Factorio 无法序列化函数。
- 修复：对外函数移到独立 `API` 表，`expanse` 只保留状态；读档只重新绑定状态表。
- 验证：旧版无头服务器在默认地图和 `expanse` 地图各自动保存一次均成功；`--test-save` 重新加载 300 tick 无报错；自检会遍历 `storage` 检查函数。
- 注意：如果以后在 `expanse` 上新增函数，必须放到 `API`，不能放到 `expanse`。

1. **UI 视觉效果未在真实客户端逐项截图验证**
   - 自检只验证结构、文字、颜色存在性，不验证实际像素布局。
   - 地图 1 两个面板的新配色建议实机打开看一眼。

2. **大地图真实存档的重置速度**
   - 压力测试是测试副本铺 3691 个区块。
   - 真实服务器如果有几万区块、很多平台/标记，建议再实测一次。
   - 日志会输出实际用时，方便判断。

3. **离线玩家角色**
   - `surface.clear(true)` 会保留玩家角色，但会删除角色脚下的区块。
   - 离线玩家重新进服时的落点行为需要在真实多人环境验证。
   - 重置时已统一转移在线和离线角色。

4. **`force.clear_chart()` 仍保留**
   - 这是为了确保图表数据清空。
   - 如果未来发现清图表很慢，可以考虑移除，因为 `surface.clear` 已经删除区块；但要先验证不会留下旧地图。
   - 每张表面的 `find_chart_tags` 清理也保留。

5. **地图 1 通关条件**
   - 目前使用框架默认条件。
   - 如果产品上需要地图 1 独立条件，在 `maps/01_expanse.lua` 加 `victory.conditions`。

6. **高价值物品价格**
   - 统一维护 market_data.lua 的 base_price、class_rates 和 permanent。改价后同步三份价格快照与测试预期，注意避免重复矫正 L 类。

7. **`H.section` 图标路径**
   - 已支持 `item/...` 和 `utility/...`。
   - 新代码不要写 `utility/item/...`。

8. **`panel.action` 自动隐藏**
   - 依赖 `#action.children > 0`。
   - 不要在 action 里放不可见占位控件，否则会出现空白底边。

9. **重置入口**
   - 旧的局部重置函数已移除。`/expanse-reset` 仅管理员可用，走与框架相同的倒计时和清理逻辑。

10. **`utils/` 兼容库**
    - 不要为了“清理目录”删除它。
    - 地图 1 的原始事件、任务、地块生成依赖其中的 `utils.event`、`utils.global`、`utils.task` 等。

---

## 13. 建议的下一步

按优先级：

1. **实机视觉检查**
   - 打开场景面板看署名位置。
   - 打开蓝箱 / 金币收益面板看配色、图标、滚动高度。
   - 检查底部 action 是否没有空白。

2. **真实存档重置测试**
   - 用一张已经探索较多、放过建筑和平台的存档执行重置。
   - 看日志 `[reset] 完成 ... 用时=... tick`。
   - 确认市场、石油、木材、出生点都正常。

3. **多人离线玩家测试**
   - 让一个玩家离线，执行重置，再让他重新进服。
   - 确认落点不会卡在未生成区块/水里。

4. **决定地图 1 通关条件**
   - 如果继续用默认条件，可以不动。
   - 如果要独立条件，在 `maps/01_expanse.lua` 写 `victory.conditions`。

5. **决定是否缩短 10 秒倒计时**
   - 改 `Config.reset.countdown_ticks` 和提示文字。

6. **市场实机调价**
   - 各地图共用市场基准价，观察折扣、买地与击杀收益对实战节奏的影响。
   - 如果后期商品池仍偏基础，调 `progress_hours`、`basic_offer_share` 或 `basic_value_limit`（只影响选品权重，不影响价格）。

7. **补充 README**
   - 每次改 UI 规则、重置流程、地图注册方式，都同步更新 `README.md`。

---

## 14. 交接检查清单

接手后先做：

- [ ] 读 `README.md`
- [ ] 读本文件
- [ ] 确认只改 `scenarios\场景世界`
- [ ] 复制到临时测试目录
- [ ] 跑一次自检，确认 `Test passed`
- [ ] 再开始改代码

改完后：

- [ ] 自检通过
- [ ] 日志无 `[ui] 面板失败` / `error`
- [ ] 重置日志显示合理 tick 数
- [ ] 更新 `README.md` / `HANDOVER.md`
- [ ] 需要时备份场景目录

---

## 15. 署名

```text
场景制作：CJS工厂群：747687387
```

请保留在场景面板「场景世界」页末尾的「加入我们」区块。

---

## 附录 A：最近改动记录

### 2026-12-31 · Diggy 文档 QA 修订（M7 测试与代码口径）

- 修正 README 的 Nauvis 特殊发现：`Rules.SPECIALS.nauvis` 只有 `crude-oil`（深度≥120），`uranium-ore` 属于普通矿池（`min_depth=250`、`weight=5`）。
- HANDOVER 入口 `tests` 补齐 `diggy_perf_check = "maps.diggy.perf_check"`、`diggy_reload_check = "maps.diggy.reload_check"`；目录补充 `perf_check.lua`/`reload_check.lua`/`vectors.lua` 与 `proofs/diggy/tools/`。
- README/HANDOVER 增补 M7 验证用法与实测摘要（引用 `/tmp/opencode/diggy-qa/m7/` 与 QA 日志）：`diggy_perf_check`（x=500..520、2035..2055 y=700 各 opened=21；1024 格 4 chunk 队列 8 tick 排空，每 tick 预算 128，排空日志耗时 1923 ms（M8 优化后复测 674 ms），`Test passed at tick 53`）；`diggy_reload_check` / `proofs/diggy/tools/reload_verify.py`（准备存档 tick=62，重载 `load-snapshot ok`、待挖/塌方/熔岩/通关/home 单次结算，`Test passed at tick 243`）；`proofs/diggy/tools/compare_vectors.py`（1187 条 `[diggy-vector]` 对齐 Lean `vectors.jsonl`，exit 0）。
- 澄清 Vulcanus 的挖掘震动与噪音波均不刷普通虫、只走撼地虫条件；熔岩池初始为 3×3（9 格）且空间不足会截断/提前停止；撼地虫「最窄通道 ≥12」注明为中心点正交方向局部近似；补充回收机统计口径为已知边界。
- 当时版本仍保持 `1.9.5`（该轮只改 `README.md`、`HANDOVER.md`，未改 Lua、未升版本；合入 main 的 1.9.7 后场景版本已为 `1.9.7`）；未做项仍为真实多客户端联机、逐像素 UI 截图与长期自然游玩平衡验收。

### 2026-12-30 · 地图 3「Diggy 地心掘进」文档同步

- 将已注册并通过 `maps/init.lua` 接入的地图 3（`id="diggy"`、`order=3`、入口 `maps/03_diggy.lua`、模块 `maps/diggy/`、测试 `diggy_check → maps.diggy.check`）同步进 `README.md`、`HANDOVER.md`，并小改 `maps/README.md` 的已注册图列表与核安全显式开启名单。
- 文档按真实代码记录：五星真实行星洞穴、9×9 应力与品质石墙 5/6/7/8/10、宝箱/蛇形洞/房间/守卫/绿洲、挖掘刷怪与 48×48 噪音、祝融熔岩与撼地虫 speaker 引导（固定 3×3 home 不扩领地）、每星无限矿 `on_resource_depleted` 直接回填 `amount`、外星普通矿 17% 口径、七类科技包各 2000 合计 14000 通关、Diggy 顶栏按钮/面板/`draw_map`、`/diggy-reset`、`raid={enabled=false}` 可改 `true` 开启。
- 明确未实现/近似项：Focus/5h 主星选择未做（`focus.lua` 不存在，`state.focus` 为预留空表），无 data 阶段不能新增原型，树/冰砖/黑石与雷暴为近似，熔岩不持续烧伤，公共场景页 44/222 文案保留但 Diggy 隐藏通用科技按钮并在本图说明，真实多人/长局平衡未验证。
- 版本决定（当时）：该轮仅文档同步、未改任何 Lua，`config.lua` 的 `Config.version` 仍为 `1.9.5`，未升 `1.9.6`；合入 main 的 1.9.7 后当前版本已为 `1.9.7`。该轮未执行 Factorio 隔离测试。

### 2026-12-25 · 首次进图欢迎语

- 首次欢迎语自动在聊天栏和屏幕上方显示。地图介绍可在文件顶部加载 `local EntryNotice = require("ui.entry_notice")`，在 `on_enter` 调用 `EntryNotice.introduce("你已进入山脊工厂。")`，按实际图名和玩法改写。框架保留聊天记录，屏幕提示显示 300 刻（正常速度 5 秒），重置时自动清理。不要另发相同消息。 隔离自检 tick 121、危险矿场 tick 160、含技能示例的逐刻测试 tick 1259 通过。未实测多客户端及不同分辨率下的布局。

- 邀请语用薄荷绿 `T.color.header_walk`，群号用亮金色 `T.color.header_coins` 和 18 号 `default-large-bold`。原先的 `default-bold` 只有 14 号，比 18 号聊天正文小。隔离自检在 tick 121 通过，核对文案、颜色、字体标签和去重，未复核客户端实际字形高度。
- 两图的 `on_enter` 用 `T.color.header_online` 显示玩法介绍。隔离自检和危险矿场专项分别在 tick 121、160 通过。另在隔离副本记录首图、切入危险矿场、同图重开、切回首图的 `game.print` 参数，四次介绍均为浅蓝色 `#7fc8f8`。
- Factorio 2.1.28 隔离自检在 tick 121 通过，覆盖首图、另一名模拟玩家、群号及重复调用。隔离副本临时注册建图技能示例，按以物换地 → 危险矿场 → 山脊工厂 → 同图重开 → 以物换地切换，模拟重连并核对消息内容和次数，tick 151 通过。独立测试服保存模拟玩家记录后用 `--test-save` 重载，tick 61 通过。未做真实多客户端联机或聊天栏截图检查。

### 2026-12-23 · 里程碑前六名与旧榜单升级

- `Milestones.achieve` 达到入榜门槛时按 `Config.leaderboard.top_players` 截取 6 人。在线时长门槛、计分、同分排序和历史条数不变。`ui/screens/leaderboard.lua` 对快照副本排序，按 `T.color.leaderboard_ids` 为正文和提示中的玩家 ID 着色。玩家列支持换行，旧表头在刷新时重排。不要用当前统计补历史名次。
- [升级工具](tools/upgrade_leaderboard.py) 仅更新副本中的 `config.lua`、`ui/tokens.lua`、`ui/components/data_table.lua` 和 `ui/screens/leaderboard.lua`。可运行 `python tools/upgrade_leaderboard.py --check 存档.zip` 只读检查。整份界面按 SHA-256 校验，旧版击杀分提示保留。后续改动榜单时先核对兼容性和工具引用的配色、换行代码，再更新指纹并复测。用法见 [README](README.md#排行榜与旧存档升级)。
- Factorio 2.1.25 隔离 selfcheck 在 tick 121 通过，覆盖七取六、六色、旧榜乱序和同分、换行、即时增删。技能示例仅在测试副本注册，以物换地 → ridge → 同图重开 → 以物换地三类榜单隔离及保留测试在 tick 121 通过。1.5.0、1.9.2 测试存档升级后分别在 tick 241、141 通过读档，逐项比对只有上述四个脚本变化。未做多人联机或客户端像素检查。

### 2026-12-20 · 面板刷新和市场查询优化

- 排行榜只保留 `ui/screens/leaderboard.lua` 这一套界面，选项跟随玩家 HUD。写入、删除、清空和清理记录时通过 `LB.on_record_changed` 通知正在查看该图的玩家，重连补刷新。修改历史成绩时请用 `leaderboard.lua` 的接口。
- `Panels.get_screen(id)` 按当前地图查找面板。收益和蓝箱面板按行名访问数值。顶栏按阵营复用本轮工资，个人比例单独计算，切图无需清缓存。市场只在出现待回流候选时查询蓝箱需求。
- 在 Factorio 2.1.25 单人隔离副本中，用 `helpers.create_profiler()` 比较 `be17b1a` 与 `340a452`。首图第 90 刻预热一次后连续测三轮，每轮调用 200 次。下表是每轮总耗时的中位数，不能直接推算整局 UPS。

| 测试内容 | 优化前（毫秒） | 优化后（毫秒） |
|---|---:|---:|
| 收益面板周期刷新 | 662.79 | 12.20 |
| 蓝箱面板周期刷新，开局 4 组 | 40.58 | 12.39 |
| 排行榜周期检查，66 条记录无变化，每条 4 人 | 276.62 | 0.68 |
| 每次查完 283 项 `Market.get_item_info` | 444.56 | 167.96 |

- 自检按地面掉落加背包增量核对巨石矿量，仍检查 80～160 范围和原版石头清除。新增榜单即时增删、投票结束及草稿保留检查。隔离 selfcheck、expanse_check、world_check、rock_check、cleanup_check 分别通过于 tick 121、11821、151、4915、91。
- 与原版逐项对比 283 件物品的详情、组数和分品质价格，以及开局和全科技两种状态下五颗星各 16 轮货架、轮换与历史，结果一致。建图技能示例仅在临时副本注册，首图 → ridge → 同图重开 → 首图于 tick 241 通过。未测多客户端联机、逐像素布局和长局 UPS。

### 1.9.2 · 框架杀虫奖励

五组回归通过，expanse_check 个人 320 金、公共 950 金。隔离副本验证关闭、品质、整虫死亡与切回，tick 211 通过。

### 1.9.0 · 科技工资与公共收益面板

- research_income.lua 按配料分档，按 tech.level 与 prototype.level 的差值和 researched 统计已完成等级。同刻缓存按局和阵营区分，研究完成或撤销时失效。详见 README 的科技工资表。只由 control.lua 每分钟统一发放一次。
- 隔离 selfcheck、expanse_check、world_check、rock_check、cleanup_check 分别通过于 tick 121、11821、151、4915、91。完整科技树测试使用独立阵营，因为以物换地禁用了原子弹。
- 临时图测试 tick 281 通过。以物换地 → 科技图 → 同图重开 → 仅科技双倍图 → 以物换地。脚本设置科技和局时，核对撤销、有限 679.5、无限 41 级封顶、实际到账 900、面板开关与切回 8 金。另在隔离副本加载建图技能示例和地图模板，核对默认 5 金、公共面板和切回，tick 341 通过。未做多客户端实战。

### 1.8.6 · 蓝箱普通替代报价
- 每级六倍，副箱和无法放置副箱时的主箱共用。混合品质同名物品折算后合并。selfcheck 和 expanse_check 分别通过于 tick 121、11821。

### 1.8.5 · 买地仅限新地出生市场

- 以物换地启用 extra_action.spawn_only，建货架、同步与购买均核对出生市场编号。旧外星报价全额退款。基础刷新规则不变。selfcheck 和 expanse_check 在 tick 121 和 11821 通过。

### 1.8.4 · 无限石即时重生

- 机器人成功采集后共享 180 刻冷却。石头即时恢复，冷却期间取消红图并拦截在途机器人的额外结算。手动采矿不改变冷却。重置清空计时。
- selfcheck 和 rock_check 分别通过于 tick 121 和 4915。覆盖百机模拟、连续红图、手挖穿插、双罐切换和 50 台机器人同点拆除。
- 已应用 cjs183 的 1.8.2 存档可使用单独的在线升级命令。新开 1.8.4 场景无需命令。

### 1.8.3 · 无限石扣酸与机器人冷却

- Factorio 2.1.25 普通储液罐使用 remove_fluid(1,4)，重新选择 8 格内硫酸超过 5 的罐，扣足 4 才给 4 铀矿。保留铀处理门槛。
- 机器人成功采矿记下 game.tick + 180，销毁时结算，届时再补石。手挖即时补石。重置清空计时。selfcheck 通过于 tick 121，rock_check 两轮均通过于 tick 4915，含双罐切换及逐次扣酸、铀矿、冷却检查。

### 1.8.2 · 无限石结算和地面清理

- 以物换地仅由当前巨石的 on_object_destroyed 结算、补石、清理同点多余巨石。手挖和机器人完成事件只清空原版产物。不要恢复预采矿补石。保留红图、矿物权重、80～160 个随机矿物及硫酸换铀。
- 公共 ui/cleanup.lua 从 1.9.4 起固定在游戏时间右侧。按当前位置上下左右各 128 格搜索，限定 corpse 类型和残骸名称，排除玩家遗体。绝不删除 entity-ghost、掉落物或活虫。
- 隔离测试 rock_check 通过于 tick 1253。单块真实派机 10 轮，同一刻模拟 100 台采矿回调，另用 50 块同点石实测 34 台机器人拆除，最终 1 块石、114 个矿。cleanup_check 通过于 tick 91，验证虫尸和建筑残骸清除、玩家遗体及重建保护和重置后位置保留。selfcheck、world_check、expanse_check 分别通过于 tick 121、151、11821。

### 1.8.1 · 以物换地重置虚空修复

- 清图后至重建前，旧周目的 active 为 false。maps/expanse/main.lua 按重置目标和新地星名称处理提前生成的区块，首局也不依赖旧表面索引。仅在重建首块前检查遗留区块，避免二次清图。
- maps/expanse/functions.lua 按目标地块检查首块四个主箱，只补缺失方向。ui/expanse_check.lua 在首局、市场摧毁和手动重置中提前生成区块，模拟残留地砖、缺失蓝箱，核对外围 3871 格虚空与原有报价。三组原生测试通过。


### 2026-12-19 · 1.7.8

- 地图 1 的专属经济、背包研究、介绍、动态顶栏和出生规则由地图模块提供。公共运行代码通过当前地图声明调用。测试用例仍可直接引用被测地图。
- 建图技能在动工前只询问缺少的关键玩法参数。隔离测试 selfcheck、world_check、expanse_check 分别通过于 tick 121、151、11821。示例第二图往返重开通过于 tick 181，不包含地图 1 模块的示例图独立加载和重开通过于 tick 61。

### 2026-12-19 · 1.7.7

- 移除旧版默认地图，原地图 2 以物换地改为唯一的地图 1，ID 仍为 expanse。此前记录中的地图编号为当时的编号。
- 隔离 selfcheck、world_check、expanse_check 分别通过于 tick 121、151、11821。技能示例 02_ridge 仅在独立测试副本注册，切图、重开、界面和切回测试通过于 tick 181。

### 2026-12-19 · 1.7.6

- 地图 2 天然固体矿脉直径改为原来的 1.2 倍，降低矿心概率。Deposits.solid_patch 只按开地事件执行。ore_centers 仅保留可能跨界的方解石候选矿种，混矿、油井、保底和蓝箱仍沿用原规则。
- world_check 在新地、祝融、雷神各比对 400 块地的顺序、逆序和置换顺序，检查交界归属、合并、建筑避让和实际落矿。隔离测试 selfcheck、world_check、expanse_check 通过于 tick 121、151、11821。
- 对比 1.7.5 与 1.7.6 的平地模拟，4 万新地、5 万祝融（5 个种子）、1 万雷神，关闭保底，方解石已解锁。天然固体储量 +0.10%，含混矿 +0.04%。不含真实建筑、大陆边界及液体储量。

### 2026-12-19 · 1.7.5

- 地图 2 新增一次性铀矿保底，计数保存在 ore_guarantees.uranium_left，随地图重置。不改变天然矿概率、蓝箱估价、市场或其他资源规则。
- 隔离自检 selfcheck、world_check、expanse_check 分别通过于 tick 121、151、11821。验证 22500 铀矿、已有矿取消、耗尽不补和重置。

### 2026-12-19 · 1.7.4

- 地图 2 移除混矿铀，原三个抽签位置分别改出铁、铜和石。天然铀矿、石矿耗尽转铀、市场和蓝箱不变，未恢复第三档铀矿保底。
- 调整无限石头权重，仍不固定掉落 20 石头。隔离自检 selfcheck、world_check、expanse_check 分别通过于 tick 121、151、11821。

### 2026-12-19 · 1.7.3

- market.lua 生成原生服务交易，ui/shop.lua 处理确认、记账和退款。新地图默认拥有刷新，可在地图 market 配置中提供 minute_rate 和 extra_action。仅 maps/02_expanse.lua 注册随机买地。
- market_data.lua 的 starter_items 在 starter_until 研究完成后停止出售。初始配方不再绑定自动化科技。
- 隔离自检 selfcheck、expanse_check、world_check 分别通过于 tick 121、11821、151。服务测试按原生价格模拟扣款并派发购买事件。

### 2026-12-18 · 1.7.2

- 地图 2 的方向由 Terrain.reset_regions 在重置时抽取并写入本局状态。Terrain.region 按坐标决定大陆，calculate_tier 保留蓝箱原象限。第十档特殊发射井沿用所在大陆地皮。
- locked_edges 按待解锁星球记录边界，发现井时一次处理。整条边都没有可放位置时跳过该边，可从其他邻地开入。保留原发射井递增概率、矿物生成和蓝箱估价。
- 隔离测试 selfcheck、expanse_check、world_check 分别通过于 tick 121、11821、151。覆盖全部 24 种分配和 225、300、1500、15000 格的方向连续性。

### 2026-12-18 · 1.7.1

- 使用本星基础价、字母分类、缺席轮数和同类衰减轮换市场。移除旧价值权重和类别保底，O 类没有单独冷却。
- 为三颗外星的七组科技样本增加免伤保护。蓝箱需求和矿物生成保持不变。
- 隔离测试 selfcheck、expanse_check、world_check 分别通过于 tick 121、11821、151。补测固定货架退款、手动换货记录隔离、样本防爆与实际采集。

### 2026-12-18 · 1.7.0

- 采用组装机 1 型 50 金草案和新分类，增加折扣预告、受击报警及句芒抵达奖励。调整场景世界收益、地图 2 土地收益、刷新、随机买地和副箱倍率。
- 地图 2 增加发射井地图标记和杀虫奖励。隔离测试 selfcheck、expanse_check、world_check 分别通过于 tick 121、11821、151。

### 2026-12-17 · 1.6.9

- 祝融煤矿移至市场南侧，预留采矿空间。三组原生测试通过，重置后复核位置及储量。

### 2026-12-17 · 1.6.8

- 更新地图 2 矿层、三星固定资源和液体池。出生市场有效耐久提高为原型的 100 倍，版本署名改为 —CJS群制作。三项游戏自检通过。

### 2026-12-17 · 统一市场经济规则重构

- 框架时间收益上限改为 200 金/分钟（初始 10、每满 1 小时 +10，所有地图统一）；移除地图 2 的 120 上限特例与收益面板文案上限。
- 定价统一为 `market_data.value / 42 × 品质倍率`（铁片锚点 `anchor_scale = 10/(4.2×100)`）；删除科技系数、全部类别/机械臂/武器建筑/品质插件/装备/插件塔/太空建筑倍率、装备基准、premium 最低价/工时/平方根压缩等代码；删除 `maps/02_expanse.lua` 的全部市场覆盖（仅留 `spawn_profile`）。
- 品质倍率统一为 1 / 3 / 9 / 36；市场只生成普通/精良/稀有/史诗，`legendary` 永不出现且 `Market.get_quality_multiplier("legendary")` 返回 nil。
- 固定价格锚点：原矿 4 金/50 个（置顶）、铁片 10 金/100 个（不置顶）、木材 1 金/个、五足虫卵 100 金/个；全部无品质、无科技门槛、不浮动。报价新增 `raw_unit_price` / `pin_rank` / `fixed`，`unit_price = ceil(raw)`、`stack_price = ceil(raw × stack_size)`；`ui/shop.lua` 按 `raw_unit_price` 计算左/右键扣费并去掉特殊货架计时/提示。
- 不卖物品收敛为 4 种星岩 + 12 种科技包；其余 260 项现有物品全部可售（原矿/钬矿/方解石/冰/废料等按数据表处理，其中废料/铀矿/钨矿/锂矿不在数据表也不新增）。
- 有品质范围收敛为可放置建筑（`place_result`）+ 护甲/装备/武器/插件（148 种）；机器人、食物、悬崖炸药、材料/板材/电路、桶/传送带/管道/地板/信号/铁轨/填海土壤/太空基座启动包及固定锚点无品质。
- 新增统一价格表：`所有物品价格表.docx`（全部 260 种在售物品，按星球分节、分按个/按组表：可放置建筑与插件塔/插件/护甲/装备/武器按个 176 种，非建筑物品按组 = 完整堆叠数 84 种；列出 1–4 品基准价，无品质标“—”，固定锚点淡黄高亮）、重新生成 `MARKET_PRICES.md` 与 `MARKET_PRICES.csv`；旧版 `EXPANSE_PRICES.csv`、`EXPANSE_PRICES_1.6.0.csv` 标注为已失效的 1.6 历史快照。
- `selfcheck` / `expanse_check` / `world_check` 全部按新规则更新并通过；`selfcheck` 增加固定锚点价格、无任何额外系数、有品质范围、不卖清单、无传说（含研究传说科技后）等断言。

### 2026-12-16 · 1.6.7

- 场景面板布局修正：不再把整个内容区缩到 3/4 并整体居中；标题、副标题、区块恢复原左对齐布局，只有副标题下的正文段落宽度为对话框的 3/4（仍左对齐）。「地图重置与切换」每张地图简介继续各自独占一行。
- 「里程碑、通关与排行榜」文案手动断成三行短句，避免“222 级”被自动换行拆开（文案微调为“抵达外星、抵达边缘和通关……重置后榜单保留。”等）。
- 以物换地蓝箱副箱品质物品普通替代倍率由 普通1/精良2/稀有4/史诗10/传说30 改为 **1、6、36、200、1000**（`maps/expanse/functions.lua` 的 `quality_multipliers`），自检增加逐品质倍率断言；因普通替代数量变大，`world_check` 的交货模拟循环上限从 100 提高到 50000（分批交付直到完成）。
- 场景面板所有副标题下的正文统一手动断成均衡短行：星球市场、通关目标、交货开地、探索三星、土地与收益、保护出生市场、富饶资源、里程碑等段落不再在数字/单位处断行或留下大片行尾空白。
- 以物换地「当前地图」页第一行新增来源致谢：`地图：以物换地改自comfy的expanse，在此感谢！`。
- 「加入我们」下的欢迎语与署名改为左对齐、宽度为对话框 3/4；右下角版本号文字改为 `@LymBAOBEI   版本 1.6.7`（与“版本”之间再空 2 格，共 3 格；位置和样式不变）。
- 同步更新 README / HANDOVER；selfcheck、expanse_check、world_check 全部通过。

### 2026-12-16 · 1.6.6

- 场景面板：居中大标题与第一副标题间距再收紧（边距、分隔线全部压到 0/2）；内容文字统一占对话框宽度 3/4 并居中，地图重置与切换的每张地图简介仍各自独占一行；当前地图「通关目标」补充“同时可以看到里程碑进程”。
- 通关检测输出拆成两条独立 `player.print`：`[通关检测] ...` 与 `[当前进度]：X/Y 里程碑`，两条都靠最左对齐。
- 市场购买明细：右键不足一整组时在聊天栏明确提示已买最大可买数量与花费，避免把“金币只够买几个”误认为右键固定买 5 个；右键一组仍等于物品堆叠数（铁板 100、钢炉 50），金币足够时买完整一组。
- 同步更新 README / HANDOVER 和自检；selfcheck、expanse_check、world_check 全部通过。

### 2026-12-16 · 1.6.5

- 以物换地第 4 档改为只保留传奇火箭发射井：`tiered_specials[4].unlocks = 1`，`tier4_object` 第一次成功直接生成传奇 `rocket-silo`，不再生成传奇物流接驳站；玩家自行制造/放置物流接驳站不受限制。
- 场景世界页：第一副标题改为「地图重置与切换」（去掉标题右侧的当前张数）；第二副标题改为「里程碑、通关与排行榜」；删除「联机与排行」区块，使「加入我们」上移为第三个副标题；版本号移到页面最底部右下角并改为亮色。
- 市场明细栏：移除第二行整组小字；单价小于 1 金的商品单行显示为 `N个/M金`（如 `100个/10金`），其余仍显示 `X金/个`；取消旧的按组出售设定，右键对任何物品都买一组 = 原型堆叠数（铁板 100、钢炉 50 等），金币不足则买最大可买数量；永久固定售卖商品置顶市场第一格。
- 在线面板：表头「在线时间/建筑数/累计金」改为「在线/建筑/金币」，在线时长统一用小时 `h`。
- 同步更新 README / HANDOVER 和自检；selfcheck、expanse_check、world_check 全部通过。

### 2026-12-16 · 1.6.4

- 市场左侧购买明细改为黑底白字、两列纯图标（不显示物品名）、行间距 2 像素；图标旁白字显示「X金/个」和整组「N个·P金」，底部保留「左键买一个，右键买一组」。
- 场景面板两个标签横向拉伸占满整行、各占一半；收紧居中主标题与第一个副标题的间距。
- 所有弹出框移除右上角「×」关闭按钮，统一再次点击顶部对应图标（或 ESC）关闭；远程视图下仍靠面板下移保持顶部图标可点。
- 通关检测聊天提示第二行改为 `[当前进度]：X/Y 里程碑`，方框号与 `[通关检测]` 一致并左对齐。
- 同步更新 README / HANDOVER；selfcheck、expanse_check、world_check 全部通过。

### 2026-12-16 · 1.6.3

- 市场自动刷新前 5 秒在聊天栏公告「5s后所有市场刷新！」。
- 蓝箱每块地限重掷一次：只收一次费用，多放的金币退回玩家；重复投币不重掷并退款；蓝箱面板显示「已重掷」。
- 大片单矿大小改为 100%、出现概率减半至 1.5%；世界自检 21 个样本仍通过。
- 出生地永久巨石不再掉落原版 20 石头，只保留算法洒落的随机矿物。
- 面板标题栏关闭按钮（1.6.4 已按用户要求移除）；远程视图下面板默认位置下移 64 像素避开顶部 UI，进出远程视图时默认位置跟随顶栏移动。
- 场景面板改为两个固定标签「当前地图」「场景世界」，标签栏移出滚动区；「加入我们」并入场景世界页末尾，使用加深暖色欢迎语并保留署名；「两种开局」改为动态「多副地图（当前 N 张）」，数量与各图简介来自 `maps/` 注册表。
- 市场全部按个标价：原生市场每次买 1 个；左侧「购买明细」列出全部商品，整组数量标在图标上，左键买一个、右键买一组，底部文字提醒。
- 同步更新 README / HANDOVER；selfcheck、expanse_check、world_check 全部通过。

### 2026-12-16 · 1.6.2

- 当前地图和场景介绍使用居中标题，移除当前状态区。通关检测保留两项产能等级，并在结算后第二行显示里程碑进度。
- Factorio 原生 selfcheck、expanse_check、world_check 全部通过。代码提交 dcfc355。

### 2026-12-16 · 1.6.1

- 恢复同一地块主副箱联动，按主箱剩余预算重建，普通报价无品质需求时沿用单箱规则。分别向主副箱投币验证其他地块完全不变。

### 2026-12-16 · 1.6.0

- 收益与回收统计见 economy.lua，蓝箱独立重掷。市场 UI 和消费记录见 ui/shop.lua。在线面板八列，旧击杀分保留用于综合评分。场景页使用三标签。
- expanse_check 覆盖挂机阈值、双箱、重掷、特殊商品、刷新确认和冷却。selfcheck 覆盖市场锚点与场景标签。

### 2026-12-15 · 1.5.5

- expanse_source 提供地形，expanse_minerals 提供同种子高频天然矿和估价依据。按中心坐标复制矿点，避免跨界油井重复结算。水域可生成矿物。普通矿翻倍后再放 1.5 倍噪声混矿和大片单矿。
- 蓝箱重掷按个人 3 分钟收益结算。在线面板只显示已连接玩家，历史排名继续按全员记录。storage.run.received 按实际发放数量累计，玩家转移不计，补发不重复记账。
- world_check 覆盖水下混矿、填海前后储量、矿机放置和 21 个原生样本。expanse_check 覆盖重掷计价、欠款补发与累计清零。

### 2026-12-15 · 1.5.4

- 新地星加入跨格单矿，保留出生混矿。原有发射井顺序和通关规则保持不变。
- selfcheck、expanse_check、world_check 和另三个固定种子通过。world_check 验证 21 个样本的原生储量、抽取门槛、跨格展开、旧地保护、发射井进度和重置清理。

### 2026-12-15 · 1.5.3

- 地图 2 通过发射井开放三星地形，首块句芒地形保证双土壤，方解石矿受科技限制。通关按钮使用钷素科技包图标。
- 出生市场的原生血量与有效耐久按 1 比 10 同步。市场摧毁倒计时持续 300 tick，期间禁止补建与取消。扩展自检验证了维修包、倒计时、市场重建和切换地图。
- 测试命令沿用 selfcheck、expanse_check、world_check，后两项分别需要至少 11821 和 121 tick。

### 2026-12-15 · 1.5.2

- 两张地图的句芒市场永久出售普通品质五足虫卵，每个固定 1000 金币。自检覆盖换货、切图与价格表。

### 2026-12-15 · 1.5.1

- 框架通关条件统一为科研产能 44 级或采矿产能 222 级。重掷花费随每人总收益更新。
- 固定三星边界和科技挖掘点，移除旧任务脚本。调整首块地布局、多人落点和重置中途加入流程。
- 新增 world_check，覆盖 128 个额外角色、四向 256 次交货、七项科技挖掘、重置后复测。
- 本机隔离服务器在第 90 tick 自动存档，第 180 tick 增加 18 块地。重启服务器加载同一存档后，58 箱的坐标、需求和重掷价校验值一致。单人 test-save 模式的后续报价校验值有差异。未做多客户端实机验证。

### 2026-12-15 · 1.5.0

- 修复出生点、行星关联、跨区块蓝箱中断、交货跳项、倒计时、采矿产能等级与敌人进化读数。清图时包含离线角色及平台，重置中暂停旧图事件。
- 按本局计时合并收益，满包余额本局保留。按地图区分装备和稀有材料定价，补充旧版地图 2 价格表（该快照已在统一市场经济规则重构中移除）。
- 蓝箱分页、普通替代报价、入侵与市场耐久、结算和换货倒计时。保留署名、无限石头、树种子和框架通关条件。

### 2026-12-14

- `ui/screens/scene.lua`
  - 场景制作署名移入场景面板右下角。
  - 署名宽度改为 `panel.width - 48`，避免贴右边。
  - 场景面板保持紧凑里程碑行。
- `ui/panels.lua` / `ui/components/panel.lua`
  - 框架规则：`panel.action` 无内容时自动隐藏，不留空白底边。
- `ui/helpers.lua`
  - `H.section` 支持 `item/...` 和 `utility/...` 完整图标路径。
  - `H.info_row` 支持 `label_color`。
- `config.lua` / `maps/init.lua` / `ui/topbar.lua` / `milestones.lua` / `ui/panels.lua`
  - 通关检测上移为框架基础 UI。
  - 新增 `Maps.victory_enabled()`。
  - 新增 `Config.victory_defaults`。
  - 地图可用 `features.victory_check = false` 显式隐藏。
- `maps/01_default.lua` / `maps/02_expanse.lua` / `maps/_template.lua`
  - 不再在地图文件里重复声明通关按钮。
  - 地图 2 使用框架默认通关条件。
- `maps/02_expanse_ui.lua`
  - 蓝箱面板配色：浅蓝 / 橙红 / 绿色。
  - 新增「虫群预警」分区和状态说明。
  - 宝箱行名称使用柔和蓝色。
- `maps/02_expanse_income_ui.lua`
  - 金币收益面板配色：土地收益橙色 / 框架收益浅蓝 / 合计金色。
  - 新增游戏时间、下一档、金币分区。
  - 面板高度 400。
- `economy.lua`
  - 新增场景世界框架时间金币：初始 10 金币/分钟/人，每满 1 小时 +10。
  - 地图 2 的土地收益保留，并与框架时间收益叠加发放。
  - 所有地图共用，按在线玩家每分钟发放。
- `control.lua`
  - 每分钟发放时间金币。
  - 科技研究完成后立即刷新已生成区块里的市场。
- `market_data.lua` / `market.lua`
  - 市场经济框架化：10 分钟刷新、价格 ±10%、商品数量上限与随机波动。
  - 铁矿 50 个 / 5 金币锚定；建筑按个、基础物品按组。
  - 价格 = 基础造价 × 科技系数 × 类别系数 × 品质倍率；类别系数按插件塔/插件/装备/生产/物流/太空分层。
  - 品质科技门槛与 1/1.3/1.6/3/9 价格倍数；不做品质清单；液体桶不带品质。
  - 商品轮换记录上次出现序号，按类别保底，品质至少 1/3；小星球最多展示可售池的 80%。
  - 地球市场永久木材 50/50 固定；太空没有市场。
  - 品质商品至少占 1/3；游戏时间 + 科技进度调整物品权重。
  - 地图 2 市场放在人物下方，避开石油；常驻售卖 `tree-seed`。
  - 非行星表面只给当前地图生成市场。
- `reset.lua` / `maps/expanse/main.lua`
  - 重置清理从逐区块 `delete_chunk` 改为逐表面 `surface.clear(true)`。
  - `Config.reset.batch_surfaces = 1`。
  - 重置完成日志记录实际 tick 数。
- `ui/selfcheck.lua`
  - 新增蓝箱预警、金币收益直显、市场避油、树种子、场景署名位置、底部 action 隐藏等断言。
  - 新增 `check_storage_serializable()`：遍历 `storage`，提前发现无法保存的 Lua 函数。
- `maps/expanse/main.lua`
  - 修复自动保存报 `Cannot serialise lua functions`：对外函数从 `expanse` 迁移到独立 `API` 表。
  - `expanse` 只保留可序列化状态。
  - 读档只重新绑定状态表。
  - 读档时把 `expanse.events` 换回当前这局重新生成的自定义事件 ID。
- `README.md`
  - 同步更新地图 2 / UI / 市场 / 地图重置说明。

### 更早

- 从本地 `以物换地` 移植 `expanse` 地图。
- 蓝箱面板、金币收益面板、出生市场。
- 删除无限树；出生市场永久售卖 `tree-seed`。
- 删除太空任务 UI / 流程。
- 场景面板紧凑化。
- 市场商品表、科技门槛、星球隔离、排行榜、投票、在线统计等框架功能。
