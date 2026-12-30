# Diggy Lean 4 核心纯逻辑证明

本目录是设计文档 `docs/diggy-design.md` §6 的无 Mathlib 证明包。它只覆盖纯函数与简化状态机，不证明 Factorio 引擎、AI、生产统计内部实现、多人同步、UI 或性能。

**本轮范围变更：**「选星球发展、5h 重选」暂缓，因此不包含 `Focus.lean`，也不生成 focus/epoch 向量；后续恢复时需单独锁定周期、选择状态机及 `P-1/P/P+1` 对齐向量。

## 工具链与构建

具体 Lean 版本锁定在 `lean-toolchain`。elan 与工具链只安装在仓库 `.cache/diggy-lean/elan/`，该目录不进入版本控制。

```bash
ROOT=/workspace/projects/scene-world
export ELAN_HOME="$ROOT/.cache/diggy-lean/elan"
export PATH="$ELAN_HOME/bin:$PATH"
cd "$ROOT/proofs/diggy"
lake build
```

包定义没有 `require` 行；`Diggy.lean` 与 `diggy-vectors` 可执行文件都是 Lake 默认目标。证明不使用 `sorry` 或 `admit`。

## 当前验证证据

- 工具链：Lean `4.37.1`（`x86_64-unknown-linux-gnu`，commit `6be762c4573d467cf3159beda61a8e74cc269a36`），Lake `5.0.0-src+6be762c`。
- 在本目录执行 `lake build`：成功，`Build completed successfully (26 jobs).`，退出码 0。
- 执行 `lake exe diggy-vectors > vectors/vectors.jsonl`：退出码 0；共 1,187 行，SHA-256 为 `2df051fcc5875f2be430d45321a0c499d554ae3a95dcdaf1b865d2fe6aa1dcca`。
- 分类计数：`kernel_summary=6`、`kernel=1152`、`quality=5`、`stress=9`、`frontier=4`、`first_open=2`、`victory=9`。
- 重点核对：R4 非零核点 57、W4=140；六半径量化误差均满足定理界；3.57 恰等为 `collapse=false`、`357000001` 为 `collapse=true`；`order_ab/order_ba` 的 `covered` 相同；七项各缺 1 及 muted 均不 ready，完整达标一次/两次检测的 achieveCount 都是 1。

## 模块

- `Diggy/Kernel.lean`：六种半径、整数化环判定、4/3/2 权重、2×2 平均核、round-half-up 百万分比量化、R4=57 点/W4=140、核对称性、总量化误差界和品质范围。
- `Diggy/Stress.lean`：精确整数应力、严格 3.30/3.57 阈值、支撑增减单调性和到期重算取消。
- `Diggy/Frontier.lean`：首开登记与资源奖励标志、曼哈顿两层前沿、字典序规范排序、输入排列无关和距离 1 不留虚空。
- `Diggy/Victory.lean`：七项各 2000、未静音条件、缺失任一项不可记榜和完成位锁存。
- `Diggy/Jobs.lean`：`runId` 初始化、提交、取消、完成和重建状态机，旧 run 与同图重开隔离。

有限算术事实使用 Lean 的 `native_decide`，一般状态机与算术性质使用核心 tactic；没有第三方数学库或自定义公理。信任边界包含 Lean 核心逻辑以及 `native_decide` 自带的编译器求值机制（相关定理会依赖 `Lean.ofReduceBool`），不把这一点隐瞒为纯内核归约。

## 规范化测试向量

唯一向量文件是 `vectors/vectors.jsonl`，由同一份 Lean 定义生成，一行一个 JSON 对象；字段顺序固定，不包含时间戳或本机路径。零核点不输出，消费者应把缺失的窗口项当作 `kernel_micro = 0`。

### 重建

```bash
ROOT=/workspace/projects/scene-world
export ELAN_HOME="$ROOT/.cache/diggy-lean/elan"
export PATH="$ELAN_HOME/bin:$PATH"
cd "$ROOT/proofs/diggy"
mkdir -p vectors
lake exe diggy-vectors > vectors/vectors.jsonl
```

可用标准 JSON 解析器逐行校验；不要按普通多行 JSON 数组解析。

### 记录格式

所有数值均为整数，JSON 布尔值为 `true/false`，坐标编码为 `[x,y]`。

- `kernel_summary`：`R, nonzero_points, weight_sum, sum_cell_weight, sum_kernel_micro, quantization_error`。误差字段是 `4W*ΣK_micro - 1,000,000*Σcell_weight`，不是百分比。
- `kernel`：`R, ox, oy, cell_weight, weight_sum, kernel_micro`。公式为 `(1,000,000*cell_weight + 2*weight_sum) / (4*weight_sum)` 的自然数除法结果。
- `quality`：`level, R`，只含原版实际等级 0/1/2/3/5。
- `stress`：`id, open_micro, supports, floor_centi, stress, warning, collapse, expiry`；`supports` 是 `[strength_centi,support_micro]` 对的数组，`stress` 是未缩放整数，`expiry` 为 `cancel/collapse`。包含两个阈值两侧各 1 个整数微单位。
- `frontier`：`id, opened, newly_opened, covered`；`covered` 为过滤已开放格后按 x、再按 y 字典序排列的完整候选写入列表。`order_ab/order_ba` 应产生同一 `covered`。
- `first_open`：初始 opened/awarded、首开坐标、第一次/第二次 awarded 以及两次后的状态。
- `victory`：七项 output 快照、muted、ready、一次和两次检测后的 achieveCount；七项分别缺 1 的向量都必须 `ready=false`。


## Lua 对齐（M7）

Lua 侧 `maps/diggy/vectors.lua` 直接调用生产纯函数（`Stress` 核/品质/应力、`Frontier.canonical_frontier`、
`Frontier.first_open_pure`、`Victory.evaluate`/`simulate_check`），在 `diggy_check` 中按 Lean `Main.lean` 的相同顺序输出
`[diggy-vector] {...}` 行（每行 JSON 与 `vectors/vectors.jsonl` 字段顺序、格式完全一致）。Lean 向量是权威，不修改
`vectors.jsonl`；Lua 核掩码/量化已改为与 `Kernel.lean` 相同的整数比较和整数除法公式。

```bash
ROOT=/workspace/projects/scene-world
QA=/tmp/opencode/diggy-qa
F=/workspace/desktop/game/factorio-server/2.1.25/factorio/bin/x64/factorio
python3 "$ROOT/proofs/diggy/tools/compare_vectors.py" "$QA/diggy-check.log"
# 实测：exit 0；[diggy-vector-compare] OK: 1187 lines match .../vectors.jsonl
```

覆盖全部 1187 行：`kernel_summary` 6、`kernel` 1152（R4/5/6/7/8/10）、`quality` 5（0/1/2/3/5→R5/6/7/8/10）、
`stress` 9（3.30/3.57 两侧各 1 微单位及 4.0/墙地/双支撑）、`frontier` 4（含 order_ab/order_ba）、`first_open` 2、
`victory` 9（七项各缺 1、全满、muted、一次/两次检测）。无跳过或无法对应的向量行。

## 存档重载验证（M7）

`diggy_check` 的 `--test-scenario` 是单人测试路径，2.1.25 中 `game.server_save()` 在该路径为 no-op，因此使用两步脚本：
无头服务器（`--start-server-load-scenario`）经 stdin 控制台调用 `maps.diggy.reload_check.start_prepare()` 构造有状态局面并
`game.server_save("diggy-m7-reload")`，再用 `--test-save <save> --test-arg diggy_reload_check` 重载。加载瞬间在首个
主循环 tick 前核对 `opened/covers/rooms/jobs/stress/victory/lava/demolisher home` 语义快照与真实实体有效性，随后继续 tick
验证待挖任务、塌方倒计时、熔岩波次、victory 只记榜一次及 home 不重复唤醒。

```bash
ROOT=/workspace/projects/scene-world
QA=/tmp/opencode/diggy-qa
F=/workspace/desktop/game/factorio-server/2.1.25/factorio/bin/x64/factorio
python3 "$ROOT/proofs/diggy/tools/reload_verify.py" \
  --factorio "$F" --config "$QA/config.ini" --scenario world151clean \
  --runtime "$QA/runtime" --logs "$QA"
# 实测：exit 0；load-snapshot ok ... / victory reload ready/achieved + once-record ok /
#       dig reload queued-once ok / tasks reload ok ... home_chunks=9 / 全部通过 / Test passed
```

同时修复了 `State.rebind` 在 `on_load` 对已规范化状态做多余写入导致 Factorio 拒绝重载的问题（现为零写入，仅保留缺失字段补齐）。

## 压力与性能验证（M7）

```bash
"$F" --test-scenario world151clean --test-arg diggy_perf_check --test-ticks 7200 \
  -c "$QA/config.ini" > "$QA/diggy-perf.log" 2>&1
python3 "$ROOT/proofs/diggy/tools/summarize_perf.py" "$QA/diggy-perf.log"
# 实测：exit 0；[diggy-perf] 全部通过 tiles=1024 chunks=4 queue_initial=1024 processed=1024 ticks=8 budget=128
```

该专项从 y=700 沿 x=500..520、2035..2055 连续开凿跨过 512/2048 无硬边界；随后在 2512..2543 平方区域构造 1024 格
跨 4 个 chunk 的待挖队列，由主循环每 tick 128 格预算排空，日志逐 tick 记录 `queue_before/processed/queue_after/stress_queue`。
Factorio Lua 沙盒无墙上时钟，`summarize_perf.py` 从 Factorio 日志时间戳换算每 tick 与构造/边界阶段的实际耗时。

## 对齐边界

这些向量供 Lua `diggy_check` 逐行 diff。Lua 侧仍需另行验证实体事件覆盖、缓存与全量重算、真实生产统计语义以及引擎行为；本证明包不把这些外部事项伪装成已证明事实。
