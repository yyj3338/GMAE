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
- [x] 追加：`tests/enemies`（177/0）、`tests/mission`（93/0）、`tests/mech`、`tests/net`
       （含双进程冒烟）、`tests/ui`（235 项）、`tests/integration/run_e2e_flow`（116 项）
       全部退出码 0。
- [x] 新增：`tests/integration/run_net_solo_flow.tscn` 覆盖**真实 NetService** 单人流程
       （start_solo → LOBBY → request_start_mission → MISSION → finish_mission → RESULT
       → return_to_lobby → leave_game）。35 项检查中 34 项通过，唯一失败是第 2 路机甲出生点，
       断言保留待第 2 路修复，未删断言换绿灯。
- [x] tag `v0.1.0` 已打并推送，**未移动**；当前为注释标签，指向提交 `d3e57f4`（tag 对象
      `267ef5f`，本地与远端一致）。早前交接文档记的 `8fc80b5` 有误（`8fc80b5` 是其后的提交，
      并非 tag 目标），此处按实际值更正。
- [ ] 集成结果合入 `main`（不 force-push，由 lead 决定）。
- [ ] 是否将已推送的 tag `v0.1.0` 前移到最新提交：需 force 更新已推送 tag，待 lead 批准。

## H. 需要协调者处理

- [ ] 确认四台电脑均使用 Godot 4.8.stable（本机因网络受限通过镜像下载 4.8.stable）。
- [x] 第 2/3/4 路分支已依次合入 `work/part1-world-core`（无共享文件冲突）。
- [x] `project.godot`、`scenes/main.tscn`、`src/core/` 保持第 1 路为主，未被其他路覆盖。
- [x] `tests/ui` 的 2 项 headless 1080p 布局失败已修复：断言改为比较当前实际视口，
      headless 下 235 项检查全绿（见 F）。
- [x] 真实流程集成测试已补齐：`tests/integration/run_net_solo_flow.tscn`（第 1 路）已覆盖
      真实 NetService 单人流程，真实流程下 `EnemyManager.is_host()==true`、`MissionState` 非空、
      第一波敌人实际生成（见 I）。
- [ ] 单机主机判定缺陷（第 3 路接口）：无会话直接 `Game.set_phase(MISSION)` 时
      `net_service._mode == Mode.NONE`，第 3 路 `_determine_host()` 判为 client（不刷怪、
      `MissionState=null`）。**仅影响绕过 NetService 的 `run_e2e_flow`，真实流程正常**；
      第 1 路不越界修改，待第 3/4 路确认是否加“无会话按 standalone host”回退。
- [ ] 第 2 路机甲出生点：世界 `get_player_spawn_points()` 返回 `Transform3D`，
      `MechManager._fetch_spawn_points` 只收 `Vector3` → 回退默认出生点（实测约 57m 偏差）。
      `run_net_solo_flow` 保留断言等待修复。
- [ ] 第 2 路 `move_up`/`move_down` InputMap 报错（W/S 失效），见 I。

## I. 端到端单机流程复核（第 1 路）

两套集成测试职责明确：

- `run_e2e_flow.tscn`：**绕过 NetService**，直接 `Game.set_phase(...)` 驱动阶段，聚焦 Main
  按阶段装卸与无孤儿/重复节点。依次走 MENU → LOBBY → MISSION → RESULT → LOBBY → MISSION → RESULT。
- `run_net_solo_flow.tscn`：**走真实 NetService 会话**，见下方清单。

### I.1 run_e2e_flow（绕过 NetService）

- [x] MENU：恰好 1 个 `MainMenu`、1 个 `UILayer`；无 `VoxelWorld/MechManager/EnemyManager/HUD/LobbyRoot/ResultScreen` 残留。
- [x] LOBBY：恰好 1 个 `LobbyRoot`(HBoxContainer) + 1 个 `LobbyPanel`；无任务节点/`MainMenu/ResultScreen` 残留。
- [x] MISSION：恰好 1 个 `VoxelWorld`（挂在 `Main` 下、`is_built()` 为真）+ 1 个 `MechManager` + 1 个 `EnemyManager` + 1 个 `HUD`；
      世界构建 96x48x96、108 区块；**无任何缺模块占位**（四路模块均已合入）。
- [x] RESULT：恰好 1 个 `ResultScreen`；`Game.world` 清空，世界/机甲/敌人/HUD 全部释放。
- [x] 无孤儿节点：离开 MISSION 后任务节点计数归 0；无重复节点：各阶段模块计数恒为 1。
- [x] 两轮循环节点总数稳定（MENU 52 / LOBBY 96 / MISSION 510 / RESULT 35），无累积。
- [x] 证据：`tests/integration/run_e2e_flow.tscn` 116 项检查通过 / 0 失败，exit 0。
- [ ] 已知限制：本测试绕过 NetService，MISSION 阶段 `net_service._mode == Mode.NONE`，
      第 3 路按 client 处理（不刷怪、`MissionState=null`）。真实流程由 I.2 覆盖，此处不依赖、不断言。

### I.2 run_net_solo_flow（真实 NetService 单人流程）

- [x] `Game.net.start_solo({"name":"SoloFlow"}) == OK`；进入 LOBBY；`LobbyRoot`、`GarageScreen`
      存在；无“缺少模块”占位。
- [x] `request_start_mission() == true` → MISSION；`EnemyManager.is_host() == true`、
      `get_state() != null`、`get_roster_ids()` 含主机 1。
- [ ] 机甲出生点贴近 `Game.world.get_player_spawn_points(1)[0].origin`（容差约 2m）。
      **依赖第 2 路修复**，当前失败（机甲 `(-2.5,0,0)` vs 世界 `(33.5,18,40.5)`，约 57m）；
      断言保留，不删。
- [x] 等待（≤15s）`enemy` 组 ≥ 1；`wave_changed`、`enemy_count_changed`、`mission_notice` 均已发出。
- [x] HUD `ArmorValue` 不再是 `— / —`（实测 `430 / 430`）、`TeamName0` 含本地呼号（`SoloFlow（你）`），
      验证 `HudFeed` 让晚挂载的 HUD 拿到初始状态。
- [x] `Game.finish_mission("victory", stats)` → 约 0.3s 内由 NetService 切 RESULT；
      `ResultScreen` 存在；`EnemyManager`/`MechManager` 被释放、`Game.world` 清空。
- [x] `return_to_lobby()` → LOBBY（`LobbyRoot` + `GarageScreen` 重新挂载、无占位）；
      `leave_game()` → MENU；`get_mode() == ""`。
- [x] 日志无 `SCRIPT ERROR`、无 RPC 错误；唯一噪音是第 2 路 `move_up`/`move_down` InputMap 报错。
- [x] 证据：35 项检查 / 1 项失败（仅第 2 路出生点），进程在失败时正常退出。

### I.3 已知的日志噪音（第 2 路，待修复）

- [ ] `move_up`/`move_down` 动作不存在 → W/S 失效 + 每物理帧 `InputMap action ... doesn't exist`；
      `tests/mech`、`run_net_solo_flow` 日志同样出现。属第 2 路内部实现，第 1 路按边界不越界修改。
