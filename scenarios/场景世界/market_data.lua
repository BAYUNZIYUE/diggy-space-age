-- value 仅保留给旧查询接口，不参与轮换。base_price 是每件普通物品的通用金币价值，包括禁售物品。
-- class 控制市场准入和品质。P 走常驻表，K 只卖普通，X 和未配置类别不售。
return {
  currency = "coin",
  -- 独立于常驻和轮换池，研究物流科技包后直接停售。
  starter_items = {"stone-furnace", "burner-mining-drill"},
  starter_until = "logistic-science-pack",
  refresh_ticks = 10 * 60 * 60, -- 10 分钟

  economy = {
    refresh_ticks = 10 * 60 * 60,
    income = {
      base = 5,       -- 初始金币/分钟/人
      per_hour = 5,   -- 每满 1 小时增加 5
      cap = 200,       -- 上限 200 金/分钟/人（所有地图统一）
    },
    price_fluctuation = 0.10, -- 每次刷新价格随机 ±10%（固定价格锚点不浮动）
    offer_limit = 40,        -- 含常驻、普通和追加的品质报价
    rotation_share = 0.55,   -- 按本星球已解锁普通轮换池计算
    min_rotation = 3,
    class_weights = { O = 0.5, Q = 0.75 }, -- 其余类别为 1，不设类别保底
    price_weights = { low = 0.8, middle = 1.15, high = 0.9 },
    repeat_factor = 0.8,
    repeat_floor = 0.4,
    absence_weights = { [0] = 0.15, 0.8, 1.2, 1.5, 1.8, unseen = 1.5 },
    quality_chance = 0.35,   -- 选中普通品后，独立抽取额外品质报价

    quality_weights = {
      uncommon = 10,
      rare = 6,
      epic = 3,
    },
  },

  -- 基础价已包含 L 类一次性 ×2 矫正，禁止在查询或交易中重复应用。
  -- 同一物品的普通报价保留，只有 A/L/O 可增加品质报价。
  class_rates = {
    A = {1, 2, 3, 6}, L = {1, 3, 4, 6}, O = {1, 2, 3, 4},
    B = {1}, C = {1}, D = {1}, E = {1}, F = {1}, G = {1}, H = {1},
    I = {1}, J = {1}, K = {1}, M = {1}, N = {1}, P = {1}, Q = {1},
  },

  -- 每笔购买的件数和总价。仅这张表中未指定 tech 的记录免科技。
  permanent = {
    { item = "wood", count = 100, price = 25 },
    { item = "iron-ore", count = 100, price = 5 },
    { item = "copper-ore", count = 100, price = 5 },
    { item = "stone", count = 100, price = 5 },
    { item = "coal", count = 100, price = 5 },
    { item = "uranium-ore", count = 100, price = 25 },
    { item = "raw-fish", count = 1, price = 10 },
    { item = "loader", count = 1, price = 100, tech = "logistics" },
    { item = "fast-loader", count = 1, price = 200, tech = "logistics-2" },
    { item = "express-loader", count = 1, price = 400, tech = "logistics-3" },
    { item = "turbo-loader", count = 1, price = 800, tech = "turbo-transport-belt" },
    { item = "calcite", count = 50, price = 50 },
    { item = "tungsten-ore", count = 50, price = 250 },
    { item = "scrap", count = 50, price = 100 },
    { item = "pentapod-egg", count = 20, price = 500 },
    { item = "yumako-seed", count = 1, price = 100 },
    { item = "jellynut-seed", count = 1, price = 100 },
    { item = "tree-seed", count = 1, price = 100 },
    { item = "ice-platform", count = 1, price = 50 },
  },

  items = {
    ["uranium-ore"] = { base_price = 1.6417, class = "P", value = 1, planet = "nauvis" }, -- 铀矿
    ["loader"] = { base_price = 118.3668, class = "P", value = 100, planet = "nauvis" }, -- 基础装卸机
    ["fast-loader"] = { base_price = 226.774, class = "P", value = 200, planet = "nauvis" }, -- 高速装卸机
    ["express-loader"] = { base_price = 540.7225, class = "P", value = 400, planet = "nauvis" }, -- 极速装卸机
    ["turbo-loader"] = { base_price = 3490.6997, class = "P", value = 800, planet = "nauvis" }, -- 超速装卸机
    ["tungsten-ore"] = { base_price = 24.6256, class = "P", value = 1, planet = "vulcanus" }, -- 钨矿
    ["scrap"] = { base_price = 8.2085, class = "P", value = 1, planet = "fulgora" }, -- 废料
    -- Nauvis / 基础
    ["coal"] = { base_price = 0.3283, class = "P", value = 1, planet = "nauvis" }, -- 煤矿
    ["copper-ore"] = { base_price = 0.3283, class = "P", value = 1, planet = "nauvis" }, -- 铜矿
    ["iron-ore"] = { base_price = 0.3283, class = "P", value = 1, planet = "nauvis" }, -- 铁矿
    ["raw-fish"] = { base_price = 3.2834, class = "P", value = 1, planet = "nauvis" }, -- 鲜鱼
    ["solid-fuel"] = { base_price = 2.1575, class = "N", value = 1, planet = "nauvis", tech = "oil-processing" }, -- 固体燃料
    ["stone"] = { base_price = 0.3283, class = "P", value = 1, planet = "nauvis" }, -- 石矿
    ["wood"] = { base_price = 0.8209, class = "P", value = 1, planet = "nauvis" }, -- 木材
    ["sulfur"] = { base_price = 2.2437, class = "X", value = 1, planet = "nauvis" }, -- 硫磺
    ["uranium-235"] = { base_price = 246.2555, class = "X", value = 1, planet = "nauvis", tech = "uranium-processing" }, -- 铀-235
    ["uranium-238"] = { base_price = 4.9251, class = "X", value = 1, planet = "nauvis", tech = "uranium-processing" }, -- 铀-238
    ["plastic-bar"] = { base_price = 1.7388, class = "X", value = 1.5, planet = "nauvis" }, -- 塑料
    ["wooden-chest"] = { base_price = 1.8606, class = "K", value = 2.5, planet = "nauvis" }, -- 木箱
    ["copper-cable"] = { base_price = 1.0228, class = "X", value = 2.6, planet = "nauvis" }, -- 铜缆
    ["iron-stick"] = { base_price = 0.9984, class = "X", value = 2.6, planet = "nauvis" }, -- 铁棒
    ["carbon"] = { base_price = 6.6561, class = "X", value = 3, planet = "nauvis" }, -- 碳
    ["small-electric-pole"] = { base_price = 1.5686, class = "D", value = 3.6, planet = "nauvis", tech = "electronics" }, -- 小型电线杆
    ["copper-plate"] = { base_price = 1.7293, class = "X", value = 4.2, planet = "nauvis" }, -- 铜板
    ["iron-plate"] = { base_price = 1.7293, class = "X", value = 4.2, planet = "nauvis" }, -- 铁板
    ["pipe"] = { base_price = 2.0456, class = "K", value = 4.7, planet = "nauvis", tech = "steam-power" }, -- 管道
    ["explosives"] = { base_price = 2.1876, class = "X", value = 5, planet = "nauvis" }, -- 炸药
    ["stone-brick"] = { base_price = 2.0576, class = "K", value = 5.2, planet = "nauvis" }, -- 石砖
    ["stone-furnace"] = { base_price = 1.8606, class = "K", value = 5.5, planet = "nauvis" }, -- 石炉
    ["transport-belt"] = { base_price = 2.8128, class = "K", value = 7.0, planet = "nauvis" }, -- 基础传送带
    ["iron-gear-wheel"] = { base_price = 3.6774, class = "X", value = 8.9, planet = "nauvis" }, -- 铁齿轮
    ["battery"] = { base_price = 10.7157, class = "X", value = 12.4, planet = "nauvis" }, -- 电池
    ["electronic-circuit"] = { base_price = 5.1139, class = "X", value = 12.5, planet = "nauvis" }, -- 电路板
    ["concrete"] = { base_price = 1.5369, class = "K", value = 12.7, planet = "nauvis", tech = "concrete" }, -- 标准混凝土
    ["hazard-concrete"] = { base_price = 1.5481, class = "K", value = 12.9, planet = "nauvis", tech = "concrete" }, -- 标准混凝土（标识）
    ["burner-inserter"] = { base_price = 5.6256, class = "K", value = 13.6, planet = "nauvis" }, -- 热能机械臂
    ["uranium-fuel-cell"] = { base_price = 37.506, class = "X", value = 16.2, planet = "nauvis" }, -- 铀燃料棒
    ["land-mine"] = { base_price = 5.7343, class = "H", value = 16.8, planet = "nauvis", tech = "land-mine" }, -- 地雷
    ["display-panel"] = { base_price = 6.989, class = "K", value = 17.2, planet = "nauvis", tech = "circuit-network" }, -- 显示器
    ["rocket"] = { base_price = 7.6193, class = "X", value = 17.4, planet = "nauvis" }, -- 火箭弹
    ["firearm-magazine"] = { base_price = 7.3548, class = "X", value = 17.8, planet = "nauvis" }, -- 标准弹匣
    ["automation-science-pack"] = { base_price = 7.9754, class = "X", value = 18.1, planet = "nauvis" }, -- 机自科技包（红瓶）
    ["shotgun-shell"] = { base_price = 8.4362, class = "X", value = 19.8, planet = "nauvis" }, -- 霰弹
    ["rail"] = { base_price = 8.8008, class = "K", value = 20.8, planet = "nauvis", tech = "railway" }, -- 铁轨
    ["boiler"] = { base_price = 10.3657, class = "D", value = 24.8, planet = "nauvis", tech = "steam-power" }, -- 锅炉
    ["rocket-fuel"] = { base_price = 30.0911, class = "N", value = 25, planet = "nauvis", tech = "rocket-fuel" }, -- 火箭燃料
    ["small-lamp"] = { base_price = 9.9843, class = "K", value = 25, planet = "nauvis", tech = "lamp" }, -- 照明灯
    ["inserter"] = { base_price = 11.0208, class = "K", value = 26.1, planet = "nauvis", tech = "electronics" }, -- 电力机械臂
    ["stone-wall"] = { base_price = 10.7696, class = "H", value = 26.5, planet = "nauvis", tech = "stone-wall" }, -- 墙壁
    ["offshore-pump"] = { base_price = 14.0891, class = "E", value = 32.4, planet = "nauvis", tech = "steam-power" }, -- 抽取泵
    ["rail-chain-signal"] = { base_price = 14.079, class = "K", value = 34, planet = "nauvis", tech = "automated-rail-transportation" }, -- 联锁铁路信号
    ["rail-signal"] = { base_price = 14.079, class = "K", value = 34, planet = "nauvis", tech = "automated-rail-transportation" }, -- 常规铁路信号
    ["iron-chest"] = { base_price = 14.053, class = "K", value = 34.1, planet = "nauvis" }, -- 铁箱
    ["pipe-to-ground"] = { base_price = 14.882, class = "K", value = 34.5, planet = "nauvis", tech = "steam-power" }, -- 地下管道
    ["explosive-rocket"] = { base_price = 15.6814, class = "X", value = 35.4, planet = "nauvis" }, -- 爆破火箭弹
    ["steel-plate"] = { base_price = 16.0422, class = "X", value = 37, planet = "nauvis" }, -- 钢材
    ["barrel"] = { base_price = 16.4909, class = "X", value = 38, planet = "nauvis" }, -- 空桶
    ["crude-oil-barrel"] = { base_price = 19.9462, class = "X", value = 38.2, planet = "nauvis" }, -- 原油桶
    ["heavy-oil-barrel"] = { base_price = 23.3116, class = "X", value = 38.2, planet = "nauvis" }, -- 重油桶
    ["light-oil-barrel"] = { base_price = 24.9944, class = "X", value = 38.2, planet = "nauvis" }, -- 轻油桶
    ["lubricant-barrel"] = { base_price = 25.5553, class = "X", value = 38.2, planet = "nauvis" }, -- 润滑油桶
    ["petroleum-gas-barrel"] = { base_price = 23.3116, class = "X", value = 38.2, planet = "nauvis" }, -- 石油气桶
    ["sulfuric-acid-barrel"] = { base_price = 30.0202, class = "X", value = 38.2, planet = "nauvis" }, -- 硫酸桶
    ["water-barrel"] = { base_price = 16.5807, class = "X", value = 38.2, planet = "nauvis" }, -- 水桶
    ["constant-combinator"] = { base_price = 15.2008, class = "K", value = 38.5, planet = "nauvis", tech = "circuit-network" }, -- 常量运算器
    ["grenade"] = { base_price = 15.8178, class = "X", value = 39, planet = "nauvis" }, -- 标准手雷
    ["logistic-science-pack"] = { base_price = 16.3339, class = "X", value = 39.1, planet = "nauvis" }, -- 物流科技包（绿瓶）
    ["underground-belt"] = { base_price = 16.2946, class = "K", value = 39.6, planet = "nauvis", tech = "logistics" }, -- 基础地下传送带
    ["long-handed-inserter"] = { base_price = 16.5246, class = "B", value = 39.7, planet = "nauvis", tech = "automation" }, -- 加长机械臂
    ["repair-pack"] = { base_price = 17.7474, class = "X", value = 43.3, planet = "nauvis" }, -- 修理包
    ["advanced-circuit"] = { base_price = 20.1481, class = "X", value = 44.4, planet = "nauvis" }, -- 集成电路
    ["refined-concrete"] = { base_price = 6.1499, class = "K", value = 46.2, planet = "nauvis", tech = "concrete" }, -- 钢筋混凝土
    ["refined-hazard-concrete"] = { base_price = 6.1611, class = "K", value = 46.4, planet = "nauvis", tech = "concrete" }, -- 钢筋混凝土（标识）
    ["piercing-rounds-magazine"] = { base_price = 18.6785, class = "X", value = 46.5, planet = "nauvis" }, -- 穿甲弹匣
    ["burner-mining-drill"] = { base_price = 18.9562, class = "K", value = 46.8, planet = "nauvis" }, -- 热能采矿机
    ["landfill"] = { base_price = 17.0518, class = "K", value = 50.5, planet = "nauvis", tech = "landfill" }, -- 填埋材料
    ["piercing-shotgun-shell"] = { base_price = 20.2689, class = "X", value = 50.5, planet = "nauvis" }, -- 穿甲霰弹
    ["fast-transport-belt"] = { base_price = 21.9542, class = "K", value = 52.0, planet = "nauvis", tech = "logistics-2" }, -- 高速传送带
    ["uranium-rounds-magazine"] = { base_price = 28.9022, class = "X", value = 57.5, planet = "nauvis" }, -- 贫铀弹匣
    ["fast-inserter"] = { base_price = 24.512, class = "B", value = 60, planet = "nauvis", tech = "fast-inserter" }, -- 高速机械臂
    ["power-switch"] = { base_price = 24.7364, class = "K", value = 61, planet = "nauvis", tech = "circuit-network" }, -- 电闸
    ["engine-unit"] = { base_price = 28.2926, class = "X", value = 65.3, planet = "nauvis" }, -- 内燃机
    ["arithmetic-combinator"] = { base_price = 30.1772, class = "K", value = 76, planet = "nauvis", tech = "circuit-network" }, -- 算术运算器
    ["decider-combinator"] = { base_price = 30.1772, class = "K", value = 76, planet = "nauvis", tech = "circuit-network" }, -- 判断运算器
    ["military-science-pack"] = { base_price = 30.2614, class = "X", value = 79.2, planet = "nauvis" }, -- 军备科技包（灰瓶）
    ["accumulator"] = { base_price = 61.6109, class = "D", value = 80.4, planet = "nauvis", tech = "electric-energy-accumulators" }, -- 蓄电器
    ["programmable-speaker"] = { base_price = 35.1694, class = "K", value = 88, planet = "nauvis", tech = "circuit-network" }, -- 程控扬声器
    ["cannon-shell"] = { base_price = 41.8436, class = "X", value = 90, planet = "nauvis" }, -- 标准炮弹
    ["medium-electric-pole"] = { base_price = 38.2993, class = "D", value = 90.1, planet = "nauvis", tech = "electric-energy-distribution-1" }, -- 中型电线杆
    ["explosive-cannon-shell"] = { base_price = 44.0579, class = "X", value = 95, planet = "nauvis" }, -- 爆破炮弹
    ["electric-engine-unit"] = { base_price = 46.0109, class = "X", value = 100.3, planet = "nauvis" }, -- 电动机
    ["uranium-cannon-shell"] = { base_price = 53.0352, class = "X", value = 103, planet = "nauvis" }, -- 贫铀炮弹
    ["explosive-uranium-cannon-shell"] = { base_price = 55.2762, class = "X", value = 108, planet = "nauvis" }, -- 爆破贫铀炮弹
    ["pump"] = { base_price = 47.2291, class = "E", value = 109, planet = "nauvis", tech = "fluid-handling" }, -- 管道泵
    ["slowdown-capsule"] = { base_price = 47.9186, class = "X", value = 112, planet = "nauvis" }, -- 减速胶囊
    ["splitter"] = { base_price = 45.8044, class = "K", value = 112.7, planet = "nauvis", tech = "logistics" }, -- 基础分流器
    ["nuclear-fuel"] = { base_price = 330.3929, class = "N", value = 116, planet = "nauvis", tech = "kovarex-enrichment-process" }, -- 核能燃料
    ["assembling-machine-1"] = { base_price = 50, class = "K", value = 120.3, planet = "nauvis", tech = "automation" }, -- 组装机1型
    ["electric-mining-drill"] = { base_price = 52.4456, class = "G", value = 126, planet = "nauvis", tech = "electric-mining-drill" }, -- 电力采矿机
    ["gate"] = { base_price = 53.0626, class = "H", value = 126, planet = "nauvis", tech = "gate" }, -- 闸门
    ["steam-engine"] = { base_price = 59.5052, class = "D", value = 137.2, planet = "nauvis", tech = "steam-power" }, -- 蒸汽机
    ["rocket-launcher"] = { base_price = 115.7086, class = "L", value = 138, planet = "nauvis", tech = "rocketry" }, -- 火箭筒
    ["express-transport-belt"] = { base_price = 65.0098, class = "K", value = 141.6, planet = "nauvis", tech = "logistics-3" }, -- 极速传送带
    ["radar"] = { base_price = 61.7568, class = "H", value = 149.5, planet = "nauvis", tech = "radar" }, -- 雷达
    ["chemical-science-pack"] = { base_price = 65.0213, class = "X", value = 156.4, planet = "nauvis" }, -- 化工科技包（蓝瓶）
    ["submachine-gun"] = { base_price = 137.5364, class = "L", value = 162, planet = "nauvis", tech = "military" }, -- 冲锋枪
    ["shotgun"] = { base_price = 143.7066, class = "L", value = 164.5, planet = "nauvis", tech = "military" }, -- 霰弹枪
    ["poison-capsule"] = { base_price = 70.9127, class = "X", value = 166.5, planet = "nauvis" }, -- 剧毒胶囊
    ["light-armor"] = { base_price = 70.4838, class = "K", value = 171, planet = "nauvis" }, -- 轻型装甲
    ["low-density-structure"] = { base_price = 83.9711, class = "X", value = 180.5, planet = "nauvis" }, -- 轻质框架
    ["flamethrower-ammo"] = { base_price = 90.7274, class = "X", value = 191, planet = "nauvis" }, -- 油料储罐
    ["defender-capsule"] = { base_price = 86.9575, class = "M", value = 211.7, planet = "nauvis", tech = "defender" }, -- 防御无人机胶囊
    ["train-stop"] = { base_price = 89.9372, class = "K", value = 214.8, planet = "nauvis", tech = "automated-rail-transportation" }, -- 车站
    ["big-electric-pole"] = { base_price = 92.4164, class = "D", value = 216.7, planet = "nauvis", tech = "electric-energy-distribution-1" }, -- 远程输电塔
    ["fast-underground-belt"] = { base_price = 92.1304, class = "K", value = 219.6, planet = "nauvis", tech = "logistics-2" }, -- 高速地下传送带
    ["flying-robot-frame"] = { base_price = 108.1847, class = "X", value = 219.6, planet = "nauvis" }, -- 机器人构架
    ["gun-turret"] = { base_price = 94.4582, class = "H", value = 223, planet = "nauvis", tech = "gun-turret" }, -- 机枪炮塔
    ["lab"] = { base_price = 102.485, class = "C", value = 244.2, planet = "nauvis", tech = "electronics" }, -- 研究中心
    ["construction-robot"] = { base_price = 118.5179, class = "I", value = 245.1, planet = "nauvis", tech = "construction-robotics" }, -- 建设机器人
    ["storage-tank"] = { base_price = 117.007, class = "E", value = 272, planet = "nauvis", tech = "fluid-handling" }, -- 储液罐
    ["assembling-machine-2"] = { base_price = 116.1319, class = "C", value = 276.8, planet = "nauvis", tech = "automation-2" }, -- 组装机2型
    ["steel-furnace"] = { base_price = 118.6897, class = "K", value = 277, planet = "nauvis", tech = "advanced-material-processing" }, -- 钢炉
    ["flamethrower"] = { base_price = 247.7686, class = "L", value = 284, planet = "nauvis", tech = "flamethrower" }, -- 火焰喷射器
    ["steel-chest"] = { base_price = 128.5618, class = "E", value = 296.5, planet = "nauvis", tech = "steel-processing" }, -- 钢箱
    ["efficiency-module"] = { base_price = 132.4321, class = "A", value = 299.5, planet = "nauvis", tech = "efficiency-module" }, -- 节能插件
    ["productivity-module"] = { base_price = 132.4321, class = "A", value = 299.5, planet = "nauvis", tech = "productivity-module" }, -- 产能插件
    ["quality-module"] = { base_price = 132.4321, class = "A", value = 299.5, planet = "nauvis", tech = "quality-module" }, -- 品质插件
    ["speed-module"] = { base_price = 132.4321, class = "A", value = 299.5, planet = "nauvis", tech = "speed-module" }, -- 速度插件
    ["logistic-robot"] = { base_price = 149.1994, class = "I", value = 308.9, planet = "nauvis", tech = "logistic-robotics" }, -- 物流机器人
    ["chemical-plant"] = { base_price = 139.5694, class = "C", value = 320.5, planet = "nauvis", tech = "oil-processing" }, -- 化工厂
    ["fast-splitter"] = { base_price = 134.3168, class = "K", value = 328.7, planet = "nauvis", tech = "logistics-2" }, -- 高速分流器
    ["processing-unit"] = { base_price = 147.7505, class = "X", value = 348.8, planet = "nauvis" }, -- 处理器
    ["active-provider-chest"] = { base_price = 167.9085, class = "E", value = 378.9, planet = "nauvis", tech = "logistic-system" }, -- 主动供货箱（紫箱）
    ["buffer-chest"] = { base_price = 167.9085, class = "E", value = 378.9, planet = "nauvis", tech = "logistic-system" }, -- 主动存货箱（绿箱）
    ["passive-provider-chest"] = { base_price = 165.9096, class = "E", value = 378.9, planet = "nauvis", tech = "logistic-robotics" }, -- 被动供货箱（红箱）
    ["requester-chest"] = { base_price = 167.9085, class = "E", value = 378.9, planet = "nauvis", tech = "logistic-system" }, -- 优先集货箱（蓝箱）
    ["storage-chest"] = { base_price = 165.9096, class = "E", value = 378.9, planet = "nauvis", tech = "logistic-robotics" }, -- 被动存货箱（黄箱）
    ["pumpjack"] = { base_price = 165.0774, class = "G", value = 388.5, planet = "nauvis", tech = "oil-gathering" }, -- 抽油机
    ["solar-panel"] = { base_price = 168.4429, class = "D", value = 403.5, planet = "nauvis", tech = "solar-energy" }, -- 太阳能板
    ["bulk-inserter"] = { base_price = 176.3069, class = "B", value = 425.9, planet = "nauvis", tech = "bulk-inserter" }, -- 集装机械臂
    ["battery-equipment"] = { base_price = 436.9756, class = "L", value = 442, planet = "nauvis", tech = "battery-equipment" }, -- 电池组模块
    ["heat-pipe"] = { base_price = 198.7145, class = "K", value = 455, planet = "nauvis", tech = "nuclear-power" }, -- 热管
    ["selector-combinator"] = { base_price = 193.741, class = "K", value = 469.3, planet = "nauvis", tech = "advanced-combinators" }, -- 选择运算器
    ["cluster-grenade"] = { base_price = 210.4746, class = "X", value = 491, planet = "nauvis" }, -- 集束手雷
    ["utility-science-pack"] = { base_price = 221.7124, class = "X", value = 507.2, planet = "nauvis" }, -- 效能科技包（黄瓶）
    ["production-science-pack"] = { base_price = 232.9313, class = "X", value = 545.2, planet = "nauvis" }, -- 生产科技包（紫瓶）
    ["rocket-part"] = { base_price = 263.1753, class = "X", value = 557.3, planet = "nauvis" }, -- 火箭组件
    ["express-underground-belt"] = { base_price = 252.966, class = "K", value = 577.6, planet = "nauvis", tech = "logistics-3" }, -- 极速地下传送带
    ["belt-immunity-equipment"] = { base_price = 531.299, class = "L", value = 602, planet = "nauvis", tech = "belt-immunity-equipment" }, -- 锚定模块
    ["energy-shield-equipment"] = { base_price = 537.7784, class = "L", value = 602, planet = "nauvis", tech = "energy-shield-equipment" }, -- 能量盾模块
    ["night-vision-equipment"] = { base_price = 531.299, class = "L", value = 602, planet = "nauvis", tech = "night-vision-equipment" }, -- 夜视模块
    ["substation"] = { base_price = 270.6379, class = "D", value = 608.1, planet = "nauvis", tech = "electric-energy-distribution-2" }, -- 广域配电站
    ["electric-furnace"] = { base_price = 287.9658, class = "C", value = 649, planet = "nauvis", tech = "advanced-material-processing-2" }, -- 电炉
    ["combat-shotgun"] = { base_price = 594.3624, class = "L", value = 661.5, planet = "nauvis", tech = "military-4" }, -- 冲锋霰弹枪
    ["solar-panel-equipment"] = { base_price = 586.8746, class = "L", value = 687.3, planet = "nauvis", tech = "solar-panel-equipment" }, -- 太阳能模块
    ["steam-turbine"] = { base_price = 322.2582, class = "D", value = 752, planet = "nauvis", tech = "nuclear-power" }, -- 汽轮机
    ["car"] = { base_price = 342.8988, class = "J", value = 793.4, planet = "nauvis", tech = "automobilism" }, -- 汽车
    ["heat-exchanger"] = { base_price = 363.3637, class = "D", value = 840, planet = "nauvis", tech = "nuclear-power" }, -- 换热器
    ["express-splitter"] = { base_price = 398.2297, class = "K", value = 863.7, planet = "nauvis", tech = "logistics-3" }, -- 极速分流器
    ["oil-refinery"] = { base_price = 381.9916, class = "C", value = 876, planet = "nauvis", tech = "oil-processing" }, -- 炼油厂
    ["cargo-wagon"] = { base_price = 394.4357, class = "F", value = 914, planet = "nauvis", tech = "railway" }, -- 货运车厢
    ["fluid-wagon"] = { base_price = 428.0233, class = "F", value = 992.1, planet = "nauvis", tech = "fluid-wagon" }, -- 液罐车厢
    ["distractor-capsule"] = { base_price = 415.8244, class = "M", value = 995, planet = "nauvis", tech = "distractor" }, -- 掩护无人机胶囊
    ["laser-turret"] = { base_price = 565.0579, class = "H", value = 1158.8, planet = "nauvis", tech = "laser-turret" }, -- 激光炮塔
    ["rail-support"] = { base_price = 290.5618, class = "K", value = 1294.1, planet = "nauvis", tech = "elevated-rail" }, -- 铁路支架
    ["beacon"] = { base_price = 696.5256, class = "A", value = 1549, planet = "nauvis", tech = "effect-transmission" }, -- 插件效果分享塔
    ["flamethrower-turret"] = { base_price = 716.8485, class = "H", value = 1637, planet = "nauvis", tech = "flamethrower" }, -- 火焰炮塔
    ["assembling-machine-3"] = { base_price = 780.8074, class = "C", value = 1752.1, planet = "nauvis", tech = "automation-3" }, -- 组装机3型
    ["personal-roboport-equipment"] = { base_price = 2347.8748, class = "L", value = 2108, planet = "nauvis", tech = "personal-roboport-equipment" }, -- 机器人指令模块
    ["heavy-armor"] = { base_price = 982.9482, class = "K", value = 2278, planet = "nauvis", tech = "heavy-armor" }, -- 重型装甲
    ["locomotive"] = { base_price = 1098.8333, class = "F", value = 2545, planet = "nauvis", tech = "railway" }, -- 内燃机车
    ["efficiency-module-2"] = { base_price = 1407.2897, class = "A", value = 3194, planet = "nauvis", tech = "efficiency-module-2" }, -- 节能插件 2
    ["productivity-module-2"] = { base_price = 1407.2897, class = "A", value = 3194, planet = "nauvis", tech = "productivity-module-2" }, -- 产能插件 2
    ["quality-module-2"] = { base_price = 1407.2897, class = "A", value = 3194, planet = "nauvis", tech = "quality-module-2" }, -- 品质插件 2
    ["speed-module-2"] = { base_price = 1407.2897, class = "A", value = 3194, planet = "nauvis", tech = "speed-module-2" }, -- 速度插件 2
    ["modular-armor"] = { base_price = 2826.565, class = "L", value = 3197, planet = "nauvis", tech = "modular-armor" }, -- 模块装甲
    ["atomic-bomb"] = { base_price = 27397.532, class = "X", value = 3688, planet = "nauvis" }, -- 原子弹
    ["roboport"] = { base_price = 1822.3827, class = "I", value = 4068.5, planet = "nauvis", tech = "logistic-robotics" }, -- 机器人指令平台
    ["destroyer-capsule"] = { base_price = 1905.4969, class = "M", value = 4491.8, planet = "nauvis", tech = "destroyer" }, -- 进攻无人机胶囊
    ["tank"] = { base_price = 1991.7329, class = "J", value = 4522.1, planet = "nauvis", tech = "tank" }, -- 坦克
    ["rail-ramp"] = { base_price = 866.6751, class = "K", value = 5154.9, planet = "nauvis", tech = "elevated-rail" }, -- 铁路斜坡
    ["cargo-landing-pad"] = { base_price = 2208.2069, class = "C", value = 6983, planet = "nauvis", tech = "rocket-silo" }, -- 物流接驳站
    ["exoskeleton-equipment"] = { base_price = 6374.263, class = "L", value = 7247, planet = "nauvis", tech = "exoskeleton-equipment" }, -- 外骨骼模块
    ["centrifuge"] = { base_price = 3431.0293, class = "C", value = 8454, planet = "nauvis", tech = "uranium-processing" }, -- 离心机
    ["battery-mk2-equipment"] = { base_price = 9821.2754, class = "L", value = 10564.5, planet = "nauvis", tech = "battery-mk2-equipment" }, -- 电池组模块 MK2
    ["personal-laser-defense-equipment"] = { base_price = 12409.3942, class = "L", value = 13682.5, planet = "nauvis", tech = "personal-laser-defense-equipment" }, -- 激光防御模块
    ["discharge-defense-equipment"] = { base_price = 13437.2592, class = "L", value = 14082, planet = "nauvis", tech = "discharge-defense-equipment" }, -- 放电防御模块
    ["power-armor"] = { base_price = 14977.6718, class = "L", value = 17458, planet = "nauvis", tech = "power-armor" }, -- 能量装甲
    ["nuclear-reactor"] = { base_price = 19994.317, class = "Q", value = 49158, planet = "nauvis", tech = "nuclear-power" }, -- 核反应堆
    ["fission-reactor-equipment"] = { base_price = 68623.3898, class = "L", value = 78859.8, planet = "nauvis", tech = "fission-reactor-equipment" }, -- 裂变反应堆模块
    ["power-armor-mk2"] = { base_price = 40527.8614, class = "O", value = 90280, planet = "nauvis", tech = "power-armor-mk2" }, -- 能量装甲 MK2
    ["rocket-silo"] = { base_price = 56761.5042, class = "Q", value = 140020, planet = "nauvis", tech = "rocket-silo" }, -- 火箭发射井

    -- Vulcanus / 火地
    ["calcite"] = { base_price = 8.2085, class = "P", value = 1, planet = "vulcanus" }, -- 方解石
    ["tungsten-carbide"] = { base_price = 61.5829, class = "X", value = 6, planet = "vulcanus" }, -- 碳化钨
    ["tungsten-plate"] = { base_price = 109.7479, class = "X", value = 14, planet = "vulcanus" }, -- 钨板
    ["metallurgic-science-pack"] = { base_price = 443.3171, class = "X", value = 56, planet = "vulcanus" }, -- 冶金科技包（橙瓶）
    ["cliff-explosives"] = { base_price = 145.3729, class = "X", value = 145, planet = "vulcanus" }, -- 悬崖炸药
    ["turbo-transport-belt"] = { base_price = 617.6565, class = "K", value = 212.1, planet = "vulcanus", tech = "turbo-transport-belt" }, -- 超速传送带
    ["artillery-shell"] = { base_price = 535.6961, class = "X", value = 261.5, planet = "vulcanus" }, -- 重炮炮弹
    ["turbo-underground-belt"] = { base_price = 2452.0609, class = "K", value = 859.6, planet = "vulcanus", tech = "turbo-transport-belt" }, -- 超速地下传送带
    ["big-mining-drill"] = { base_price = 2005.6973, class = "G", value = 1723, planet = "vulcanus", tech = "big-mining-drill" }, -- 大型采矿机
    ["turbo-splitter"] = { base_price = 2359.1383, class = "K", value = 1773.3, planet = "vulcanus", tech = "turbo-transport-belt" }, -- 超速分流器
    ["foundry"] = { base_price = 4188.5081, class = "C", value = 3458.6, planet = "vulcanus", tech = "foundry" }, -- 铸造厂
    ["artillery-turret"] = { base_price = 8631.0107, class = "H", value = 7494.8, planet = "vulcanus", tech = "artillery" }, -- 重炮炮塔
    ["artillery-wagon"] = { base_price = 10353.4205, class = "F", value = 11376.8, planet = "vulcanus", tech = "artillery" }, -- 重炮车厢
    ["speed-module-3"] = { base_price = 6569.1731, class = "A", value = 14808, planet = "vulcanus", tech = "speed-module-3" }, -- 速度插件 3

    -- Gleba / 草星
    ["jelly"] = { base_price = 0.2586, class = "X", value = 1, planet = "gleba", tech = "jellynut" }, -- 果冻
    ["jellynut-seed"] = { base_price = 5.746, class = "P", value = 1, planet = "gleba" }, -- 果冻果种子
    ["nutrients"] = { base_price = 0.4485, class = "X", value = 1, planet = "gleba", tech = "agriculture" }, -- 营养素
    ["spoilage"] = { base_price = 0.8209, class = "X", value = 1, planet = "gleba", tech = "agriculture" }, -- 变质物
    ["yumako-mash"] = { base_price = 0.5171, class = "X", value = 1, planet = "gleba", tech = "yumako" }, -- 玉玛果泥
    ["yumako-seed"] = { base_price = 5.746, class = "P", value = 1, planet = "gleba" }, -- 玉玛果种子
    ["copper-bacteria"] = { base_price = 20.1109, class = "X", value = 4, planet = "gleba" }, -- 铜细菌
    ["tree-seed"] = { base_price = 2.6431, class = "P", value = 4, planet = "gleba" }, -- 树种子
    ["iron-bacteria"] = { base_price = 20.1109, class = "X", value = 7, planet = "gleba" }, -- 铁细菌
    ["biter-egg"] = { base_price = 0.9194, class = "X", value = 10, planet = "gleba" }, -- 异虫卵
    ["bioflux"] = { base_price = 3.4045, class = "X", value = 12.8, planet = "gleba" }, -- 生物结晶
    ["carbon-fiber"] = { base_price = 14.1259, class = "X", value = 18, planet = "gleba" }, -- 碳纤维
    ["artificial-jellynut-soil"] = { base_price = 12.2177, class = "K", value = 32.5, planet = "gleba", tech = "artificial-soil" }, -- 果冻果人造土
    ["artificial-yumako-soil"] = { base_price = 12.2177, class = "K", value = 32.5, planet = "gleba", tech = "artificial-soil" }, -- 玉玛果人造土
    ["pentapod-egg"] = { base_price = 20.3515, class = "P", value = 60, planet = "gleba" }, -- 五足虫卵
    ["agricultural-science-pack"] = { base_price = 25.5947, class = "X", value = 76.8, planet = "gleba" }, -- 农业科技包（草瓶）
    ["overgrowth-jellynut-soil"] = { base_price = 110.0503, class = "K", value = 229.9, planet = "gleba", tech = "overgrowth-soil" }, -- 果冻果沃土
    ["overgrowth-yumako-soil"] = { base_price = 110.0503, class = "K", value = 229.9, planet = "gleba", tech = "overgrowth-soil" }, -- 玉玛果沃土
    ["biochamber"] = { base_price = 111.1395, class = "C", value = 282, planet = "gleba", tech = "biochamber" }, -- 生物室
    ["toolbelt-equipment"] = { base_price = 415.548, class = "L", value = 323.2, planet = "gleba", tech = "toolbelt-equipment" }, -- 工具腰带模块
    ["agricultural-tower"] = { base_price = 218.9786, class = "K", value = 488, planet = "gleba", tech = "agriculture" }, -- 农业塔
    ["stack-inserter"] = { base_price = 361.205, class = "I", value = 821.2, planet = "gleba", tech = "stack-inserter" }, -- 堆叠机械臂
    ["capture-robot-rocket"] = { base_price = 514.1028, class = "X", value = 1256.2, planet = "gleba" }, -- 捕获者火箭弹
    ["captive-biter-spawner"] = { base_price = 4528.6477, class = "C", value = 1381.2, planet = "gleba", tech = "captive-biter-spawner" }, -- 虫巢孵化器
    ["rocket-turret"] = { base_price = 1525.3371, class = "H", value = 3235.2, planet = "gleba", tech = "rocket-turret" }, -- 火箭炮塔
    ["biolab"] = { base_price = 2077.6827, class = "C", value = 4024.1, planet = "gleba", tech = "biolab" }, -- 生物研究中心
    ["efficiency-module-3"] = { base_price = 6511.8996, class = "A", value = 14807, planet = "gleba", tech = "efficiency-module-3" }, -- 节能插件 3
    ["productivity-module-3"] = { base_price = 6508.5095, class = "A", value = 14812, planet = "gleba", tech = "productivity-module-3" }, -- 产能插件 3
    ["spidertron"] = { base_price = 83185.4201, class = "O", value = 190252.8, planet = "gleba", tech = "spidertron" }, -- 蜘蛛机甲

    -- Fulgora / 雷星
    ["holmium-ore"] = { base_price = 410.4259, class = "X", value = 1, planet = "fulgora" }, -- 钬矿
    ["holmium-plate"] = { base_price = 173.8269, class = "X", value = 1, planet = "fulgora" }, -- 钬板
    ["superconductor"] = { base_price = 90.2921, class = "X", value = 8.3, planet = "fulgora" }, -- 超导体
    ["supercapacitor"] = { base_price = 654.9731, class = "X", value = 91.1, planet = "fulgora" }, -- 超级电容器
    ["tesla-ammo"] = { base_price = 761.2504, class = "X", value = 122.6, planet = "fulgora" }, -- 特斯拉弹药
    ["teslagun"] = { base_price = 7230.9494, class = "L", value = 168.5, planet = "fulgora", tech = "tesla-weapons" }, -- 特斯拉枪
    ["electromagnetic-science-pack"] = { base_price = 1166.1569, class = "X", value = 181.5, planet = "fulgora" }, -- 电磁科技包（粉瓶）
    ["lightning-rod"] = { base_price = 154.6813, class = "C", value = 353, planet = "fulgora", tech = "planet-discovery-fulgora" }, -- 避雷针
    ["lightning-collector"] = { base_price = 6185.5243, class = "C", value = 1167.2, planet = "fulgora", tech = "lightning-collector" }, -- 闪电捕捉器
    ["recycler"] = { base_price = 1413.1713, class = "C", value = 3445.8, planet = "fulgora", tech = "recycling" }, -- 回收机
    ["tesla-turret"] = { base_price = 20724.1938, class = "H", value = 5015, planet = "fulgora", tech = "tesla-weapons" }, -- 特斯拉炮塔
    ["energy-shield-mk2-equipment"] = { base_price = 7796.9038, class = "L", value = 8676.5, planet = "fulgora", tech = "energy-shield-mk2-equipment" }, -- 能量盾模块 MK2
    ["quality-module-3"] = { base_price = 6597.8822, class = "A", value = 14810.4, planet = "fulgora", tech = "quality-module-3" }, -- 品质插件 3
    ["electromagnetic-plant"] = { base_price = 34691.8249, class = "C", value = 21759, planet = "fulgora", tech = "electromagnetic-plant" }, -- 电磁工厂
    ["personal-roboport-mk2-equipment"] = { base_price = 35881.469, class = "L", value = 28417.5, planet = "fulgora", tech = "personal-roboport-mk2-equipment" }, -- 机器人指令模块 MK2
    ["battery-mk3-equipment"] = { base_price = 62215.0326, class = "L", value = 53743.5, planet = "fulgora", tech = "battery-mk3-equipment" }, -- 电池组模块 MK3
    ["mech-armor"] = { base_price = 127537.137, class = "O", value = 130392.5, planet = "fulgora", tech = "mech-armor" }, -- 机械装甲

    -- Aquilo / 冰星
    ["ice"] = { base_price = 3.2834, class = "X", value = 1, planet = "aquilo" }, -- 冰
    ["lithium"] = { base_price = 40.1796, class = "X", value = 20.2, planet = "aquilo" }, -- 锂
    ["lithium-plate"] = { base_price = 43.1566, class = "X", value = 26.6, planet = "aquilo" }, -- 锂板
    ["fluoroketone-cold-barrel"] = { base_price = 50.2356, class = "X", value = 38.2, planet = "aquilo" }, -- 冷氟酮桶
    ["fluoroketone-hot-barrel"] = { base_price = 33.4081, class = "X", value = 38.2, planet = "aquilo" }, -- 热氟酮桶
    ["cryogenic-science-pack"] = { base_price = 65.2879, class = "X", value = 49.6, planet = "aquilo" }, -- 低温科技包（靛瓶）
    ["ice-platform"] = { base_price = 227.5401, class = "P", value = 80, planet = "aquilo" }, -- 浮冰平台
    ["fusion-power-cell"] = { base_price = 406.7964, class = "X", value = 144, planet = "aquilo" }, -- 聚变燃料棒
    ["railgun-ammo"] = { base_price = 109.659, class = "X", value = 246, planet = "aquilo" }, -- 磁轨炮弹
    ["foundation"] = { base_price = 708.9062, class = "K", value = 284.4, planet = "aquilo", tech = "foundation" }, -- 工程基座
    ["quantum-processor"] = { base_price = 424.7884, class = "X", value = 464.4, planet = "aquilo" }, -- 量子处理器
    ["heating-tower"] = { base_price = 1062.3596, class = "C", value = 2588.6, planet = "aquilo", tech = "heating-tower" }, -- 供热塔
    ["railgun"] = { base_price = 21063.2192, class = "L", value = 9520.5, planet = "aquilo", tech = "railgun" }, -- 磁轨炮
    ["cryogenic-plant"] = { base_price = 5976.3321, class = "C", value = 9532.2, planet = "aquilo", tech = "cryogenic-plant" }, -- 低温工厂
    ["fusion-generator"] = { base_price = 41495.5099, class = "Q", value = 25482.5, planet = "aquilo", tech = "fusion-reactor" }, -- 聚变发电机
    ["railgun-turret"] = { base_price = 50739.121, class = "H", value = 47642.5, planet = "aquilo", tech = "railgun" }, -- 磁轨炮塔
    ["fusion-reactor"] = { base_price = 146709.2734, class = "Q", value = 120617.5, planet = "aquilo", tech = "fusion-reactor" }, -- 聚变反应堆
    ["fusion-reactor-equipment"] = { base_price = 190761.442, class = "O", value = 203994.8, planet = "aquilo", tech = "fusion-reactor-equipment" }, -- 聚变反应堆模块

    -- 太空没有独立市场；太空建筑改在地球市场售卖，非建筑太空物品仅保留价格数据。
    ["carbonic-asteroid-chunk"] = { base_price = 32.8341, class = "X", value = 1, planet = "space" }, -- 碳质星块
    ["metallic-asteroid-chunk"] = { base_price = 32.8341, class = "X", value = 1, planet = "space" }, -- 金属星块
    ["oxide-asteroid-chunk"] = { base_price = 32.8341, class = "X", value = 1, planet = "space" }, -- 氧化星块
    ["promethium-asteroid-chunk"] = { base_price = 820.8518, class = "X", value = 1, planet = "space" }, -- 钷素星块
    ["space-science-pack"] = { base_price = 4.1261, class = "X", value = 17.5, planet = "space" }, -- 太空科技包（白瓶）
    ["promethium-science-pack"] = { base_price = 2224.0294, class = "X", value = 63.9, planet = "space" }, -- 钷素科技包（黑瓶）
    ["space-platform-foundation"] = { base_price = 349.5105, class = "K", value = 802, planet = "nauvis", tech = "rocket-silo" }, -- 太空平台基座
    ["thruster"] = { base_price = 1897.0641, class = "C", value = 4369.5, planet = "nauvis", tech = "space-platform-thruster" }, -- 推进器
    ["crusher"] = { base_price = 2334.2399, class = "C", value = 4993, planet = "nauvis", tech = "space-platform" }, -- 破碎机
    ["cargo-bay"] = { base_price = 2780.5748, class = "C", value = 6104, planet = "nauvis", tech = "space-platform" }, -- 接驳扩展仓
    ["asteroid-collector"] = { base_price = 2824.428, class = "C", value = 6166.4, planet = "nauvis", tech = "space-platform" }, -- 星岩抓取臂
    ["landing-pad-unloading-bay"] = { base_price = 5206.6858, class = "C", value = 11594.9, planet = "nauvis", tech = "landing-pad-unloading-bay" }, -- 接驳卸货仓
    ["space-platform-starter-pack"] = { base_price = 24277.6488, class = "X", value = 55896, planet = "nauvis" }, -- 太空平台启动包
  },
}
