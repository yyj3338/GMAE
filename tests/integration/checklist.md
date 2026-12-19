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
- [ ] `tests/ui/run_ui_tests.tscn`：233 checks 中 2 项失败，均为 headless 下 1080p
      布局断言（`get_window().size=1920x1080` 在 headless 不生效，UI 实际 1280x720）。
      属第 4 路测试的 headless 假设问题，已转交第二台电脑 AI 适配（见 H）。

## G. 最终联调（四机 / 多实例）

- [ ] 单人完整流程可玩：主菜单 → 大厅/装配 → 任务 → 结算 → 返回大厅 → 再开一局。
- [ ] 2–4 人联机可完成大厅 → 任务 → 结算 → 返回大厅。
- [ ] 客户端开火由主机判定；客户端不能自行删地形/刷怪/改护甲。
- [ ] 任务中客户端掉线，其他玩家可继续，不崩溃。
- [ ] 全程日志无 RPC/解析/孤儿节点错误。
- [x] `tests/core`、`tests/world`、`tests/integration` headless 测试退出码 0。
- [x] 追加：`tests/enemies`、`tests/mission`、`tests/net` headless 全部通过。
- [ ] 打 tag `v0.1.0`，集成结果合入 main（不 force-push）。

## H. 需要协调者处理

- [ ] 确认四台电脑均使用 Godot 4.8.stable（本机因网络受限通过镜像下载 4.8.stable）。
- [x] 第 2/3/4 路分支已依次合入 `work/part1-world-core`（无共享文件冲突）。
- [x] `project.godot`、`scenes/main.tscn`、`src/core/` 保持第 1 路为主，未被其他路覆盖。
- [ ] `tests/ui` 的 2 项 headless 1080p 布局失败需第 4 路负责人确认是否改测试断言
      （当前为环境限制，非功能缺陷）。
