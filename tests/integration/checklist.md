# GMAE 集成验收清单（第 1 路）

本清单随集成进度更新。状态说明：`[x]` 已完成，`[ ]` 未完成。

## A. 公共基线（Day 0）

- [x] Godot 4.8.stable 全新 clone 无解析错误；`res://scenes/main.tscn` 可作为主场景启动。
- [x] 项目只有一个 autoload：`Game="*res://src/core/game.gd"`。
- [x] `Game._ready()` 自动加载本机存在的 `res://src/net/net_service.gd` 为 `Game.net`；
      缺失时 `Game.net = null` 且不崩溃。
- [x] 输入动作与契约一致：`move_forward/move_back/move_left/move_right/jump/sprint_boost/
      fly_toggle/descend/fire_right/fire_left/reload/interact/pause/scoreboard`。
- [x] 3D 物理层名：`world / player_mech / enemy / weakpoint`。
- [x] `DEFAULT_LOADOUT` 与契约完全一致（五槽位）。
- [x] `Game` 契约信号/变量/方法齐全（`phase_changed`、`mission_ended`、`player_status_changed`、
      `player_died`、`hit_confirmed`、`damage_taken`、`enemy_count_changed`、`wave_changed`、
      `mission_notice`、`set_phase`、`finish_mission` 等）。
- [x] `README.md`、`.gitignore` 就位。

## B. 体素世界

- [x] 96×48×96、1m 方块、16×16×16 区块，种子 20261219，确定性生成。
- [x] 中央平坦出生台地，四周有起伏、掩体与通道。
- [x] 至少 4 个玩家出生点；至少 8 个敌人出生点；敌人出生点能走到中央。
- [x] 边界墙覆盖可飞行高度，底层基岩不可破坏；无卡死/出界地形。
- [x] 区块网格面剔除；`ArrayMesh` + 程序化纯色材质（顶点色随高度变化）。
- [x] 地形碰撞体物理层 1、组 `voxel_terrain`；世界根节点组 `voxel_world`。
- [x] 破坏后仅重建受影响区块的网格与碰撞，不重建全图。
- [x] `apply_impact_damage` 仅主机生效，半径夹在 0.5–3.0m，客户端调用被忽略。
- [x] 主机破坏通过 RPC 同步客户端；不发送整张地图；单机/无 peer 本地应用。
- [x] `get_player_spawn_points` / `get_enemy_spawn_points` 满足契约。
- [x] `WorldEnvironment` + `DirectionalLight3D` + `OmniLight3D`，纯色天空 + 雾，无天空贴图。
- [x] 启动生成耗时可接受（headless 测试打印实测耗时）。

## C. 主流程编排

- [x] `Main` 监听 `Game.phase_changed`，按阶段装载场景。
- [x] MENU / LOBBY（左 420px + 右自适应）/ MISSION（世界→机甲→敌人→HUD）/ RESULT。
- [x] 缺模块时显示占位 Label，不崩溃，日志明确。
- [x] 单一 Main 场景，无 `change_scene_to_file`。
- [x] 连续两次进入/退出任务，无孤儿节点/重复节点（集成冒烟测试覆盖）。
- [x] 离开任务清理任务节点、HUD 与 `Game.world`，避免 `previously freed`。

## D. 第 2 路（机甲 / 驾驶舱）——已合入并验证

- [x] `src/mech/mech_manager.tscn` 在 MISSION 生成所有玩家机甲。
- [x] 机甲根节点实现 `get_peer_id` / `is_alive` / `get_aim_point` / `apply_damage`。
- [x] 机甲根节点组 `damageable`、`player_mech`，meta `peer_id`。
- [x] 默认配装五个 ID 存在且可装配；每槽至少 2 种可选。
- [x] 第一人称驾驶舱、WASD、跳跃/飞行、燃料、双武器、受击。
- [ ] 机甲可在世界行走、跳跃、飞行；射线能命中地形并挖坑（需真机窗口验证，headless 不覆盖渲染/射线）。

## E. 第 3 路（敌人 / 任务）——已合入并验证

- [x] 三类原创怪物（名称/造型原创、无眼、生物机械/甲壳感）。
- [x] 敌人根节点组 `damageable`、`enemy`，meta `enemy_id`；实现 `is_alive` / `apply_damage`。
- [x] 弱点 `Area3D` 组 `weakpoint`，meta `damage_multiplier`，实现 `get_damageable`。
- [x] 3 波刷新，敌人上限约 30，无重生；`wave_changed` / `enemy_count_changed` 正确。
- [x] 胜负判定与 `Game.finish_mission(result, stats)`；stats 字段完整。
- 证据：`tests/enemies/run_enemy_tests.tscn` 177 passed / 0 failed；`tests/mission/run_mission_tests.tscn` 93 passed / 0 failed。

## F. 第 4 路（联机 / UI）——已合入并验证

- [x] `src/net/net_service.gd` 实现契约接口；作为 `Game.net` 挂载。
- [x] ENet `create_server(port, 3)`，默认 UDP 7777，主机 + 最多 3 客户端。
- [x] 房间码可编码/解码/校验，错误中文提示；直连 IP 可用。
- [x] 大厅名单、ready 校验、开始任务、任务中拒绝加入。
- [x] 主菜单 / 大厅面板 / HUD / 结算界面路径与鼠标捕获符合契约。
- [x] 主机监听 `Game.mission_ended` 广播 RESULT；客户端收到后 `Game.set_phase`。
- [x] 主机离开客户端回主菜单；单客户端离开 `peer_left`，机甲销毁、减员处理。
- 证据：`tests/net/run_net_tests.tscn` 116 checks PASS。
- [x] `tests/ui/run_ui_tests.tscn`：headless **全绿**（235 项检查 / 0 失败，exit 0）。
      原 2 项 1080p 布局失败已修复：headless 的 DisplayServer 会把视口钳制到
      1280x720（`get_window().size=1920x1080` 不生效），断言由硬编码 1920x1080
      改为「UI 应铺满**当前实际视口**」（比较 `get_viewport().get_visible_rect().size`），
      验证意图不变、未削弱覆盖；真实窗口下仍会切到 1920x1080 并据此校验。

## G. 最终联调（四机 / 多实例）

- [ ] 单人完整流程可玩：主菜单 → 大厅/装配 → 任务 → 结算 → 返回大厅 → 再开一局。
- [ ] 2–4 人联机可完成大厅 → 任务 → 结算 → 返回大厅。
- [ ] 客户端开火由主机判定；客户端不能自行删地形/刷怪/改护甲。
- [ ] 任务中客户端掉线，其他玩家可继续，不崩溃。
- [ ] 全程日志无 RPC/解析/孤儿节点错误。
- [x] `tests/core`、`tests/world`、`tests/integration` headless 测试退出码 0。
- [x] 追加：`tests/enemies`、`tests/mission`、`tests/net`（含双进程冒烟）、`tests/ui`、
      E2E（`tests/integration/run_e2e_flow.tscn`）headless 全部退出码 0。
      （2026 复核：9 个套件 import + 全部 `--headless` 运行 exit=0，无超时。）
- [x] tag `v0.1.0` 已打并推送，当前指向 `8fc80b5`。
- [ ] 集成结果合入 `main`（不 force-push，待协调）。
- [ ] 是否将已推送的 tag `v0.1.0` 前移到最新提交 `a82ab2a`：需 force 更新已推送 tag，待确认。

## H. 需要协调者处理

- [ ] 确认四台电脑均使用 Godot 4.8.stable（本机因网络受限通过镜像下载 4.8.stable）。
- [x] 第 2/3/4 路分支已依次合入 `work/part1-world-core`（无共享文件冲突）。
- [x] `project.godot`、`scenes/main.tscn`、`src/core/` 保持第 1 路为主，未被其他路覆盖。
- [x] `tests/ui` 的 2 项 headless 1080p 布局失败已修复：断言改为比较当前实际视口，
      headless 下 235 项检查全绿（见 F）。
- [ ] 单机主机判定缺陷（第 3/4 路接口）：MISSION 下 `net_service._mode == Mode.NONE`，
      第 3 路 `_determine_host()` 调用 `net.is_host()` 返回 false，导致 `MissionState` 为 null、不刷怪。
      第 1 路不越界修改，待第 3/4 路确认解法（启动置 `Mode.SOLO` / `is_host()` 将 NONE 视为单机主机，
      或第 3 路把 `net.is_solo()`/`is_host()` 视为主机并在进 MISSION 前显式 `start_solo()`）。
- [ ] E2E 期间的 `SCRIPT ERROR`（`MechManager.spawn_all`，第 2 路）需第 2 路修复后，
      第 1 路复跑 E2E 确认日志无 `SCRIPT ERROR`（见 I）。

## I. 端到端单机流程复核（第 1 路收尾新增）

新增用例 `tests/integration/run_e2e_flow.tscn`（headless），依次走
MENU → LOBBY → MISSION → RESULT → LOBBY → MISSION → RESULT，两轮循环验证
装卸与累积。

- [x] MENU：恰好 1 个 `MainMenu`、1 个 `UILayer`；无 `VoxelWorld/MechManager/EnemyManager/HUD/LobbyRoot/ResultScreen` 残留。
- [x] LOBBY：恰好 1 个 `LobbyRoot`(HBoxContainer) + 1 个 `LobbyPanel`；无任务节点/`MainMenu/ResultScreen` 残留。
- [x] MISSION：恰好 1 个 `VoxelWorld`（挂在 `Main` 下、`is_built()` 为真）+ 1 个 `MechManager` + 1 个 `EnemyManager` + 1 个 `HUD`；
      世界构建 96x48x96、108 区块；**无任何缺模块占位**（四路模块均已合入）。
- [x] RESULT：恰好 1 个 `ResultScreen`；`Game.world` 清空，世界/机甲/敌人/HUD 全部释放。
- [x] 无孤儿节点：离开 MISSION 后任务节点计数归 0；无重复节点：各阶段模块计数恒为 1。
- [x] 两轮循环节点总数稳定（MENU 52 / LOBBY 52 / MISSION 510 / RESULT 35），无累积。
- [ ] 已知缺口（非第 1 路职责）：`src/mech/garage/garage_screen.tscn` 属第 2 路未合入资源，
      LOBBY 仍输出 1 个对应占位。已确认不影响已合入模块，待第 2 路补齐该资源后占位消失。
- [x] 证据：`tests/integration/run_e2e_flow.tscn` 111 项检查通过 / 0 失败，exit 0。
- [ ] 已知缺口（第 2 路，需协调）：E2E 运行期间出现 1 处 `SCRIPT ERROR`：
      `MechManager.spawn_all()`（`src/mech/mech_manager.gd:78`）在 `_ready` 阶段调用
      `get_tree().create_timer(...)` 时 `get_tree()` 为 null。E2E 断言本身仍全过（111 项，exit 0），
      但该日志错误属第 2 路内部实现，第 1 路按边界不越界修改，已交协调者转第 2 路修复后复跑确认。
