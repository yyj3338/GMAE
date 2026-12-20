# GMAE 集成状态（2026-12-20，四路合一后）

## 分支基线

- 集成分支：`integration/v0.2`（本次由 lead 创建并推送）
- 代码集成提交：`074f77b`（`d3e57f4` 第 1 路 head + 合并第 2 路最新 `fa241fa`）
- 四路内容均已在集成中：
  - 第 1 路：`work/part1-world-core` @ `d3e57f4`（world/core/main/集成测试/交接文档）
  - 第 2 路：`work/part2-mech-cockpit` @ `fa241fa`（含 garage、HUD 事件、tests/mech）
  - 第 3 路：`work/part3-enemies-mission` @ `d192b72`（内容已由第 1 路合入，除测试 .uid）
  - 第 4 路：`work/part4-net-ui` @ `5cc5341`（内容已由第 1 路合入；第 1 路另修了 tests/ui 的 headless 1080p 断言）
- `origin/main` 当前指向集成基线 `609d7d1`。`v0.1.0` tag **未移动**；当前为注释标签，
  指向提交 `d3e57f4`（tag 对象 `267ef5f`，本地与远端一致）。早前交接文档记的 `8fc80b5`
  有误（`8fc80b5` 是其后的提交，并非 tag 目标）。移动已推送 tag 需明确批准。

## 已验证（本机，Godot 4.8.stable headless，全部 exit 0）

| 套件/测试 | 结果 |
| --- | --- |
| `--import` | exit 0 |
| `tests/core/run_core_tests.tscn` | exit 0 |
| `tests/world/run_world_tests.tscn` | exit 0 |
| `tests/integration/run_integration_smoke.tscn` | exit 0 |
| `tests/integration/run_e2e_flow.tscn` | exit 0，116 项检查；**绕过 NetService**（`Game.set_phase(MISSION)`），职责见下 |
| `tests/integration/run_net_solo_flow.tscn` | 真实 NetService 单人流程；35 项检查中 34 项通过，唯一失败是第 2 路出生点（见下） |
| `tests/enemies/run_enemy_tests.tscn` | exit 0，177 passed / 0 failed |
| `tests/mission/run_mission_tests.tscn` | exit 0，93 passed / 0 failed |
| `tests/mech/run_mech_tests.tscn` | exit 0（日志含 `move_up`/`move_down` InputMap 报错，见下） |
| `tests/net/run_net_tests.tscn` | exit 0，116 项检查（端口占用负向用例有 1 行预期 ENet ERROR） |
| `tests/net/run_net_smoke.tscn` | exit 0，两个场景 PASS（端口 17777/17778） |
| `tests/ui/run_ui_tests.tscn` | exit 0，235 项检查 |

### 集成测试职责划分

- `run_e2e_flow.tscn` **绕过 NetService**：直接 `Game.set_phase(...)`，验证 Main 按阶段装卸、
  无孤儿/重复节点、无占位。该状态下 `net_service._mode == Mode.NONE`，不是真实会话。
- `run_net_solo_flow.tscn` **走真实会话**：`start_solo → request_start_mission → finish_mission
  → return_to_lobby → leave_game`，验证真实流程下的宿主判定、机甲出生点、HUD 初始状态、
  敌人刷新与结算释放。两者职责互不替代。

### 真实 NetService solo 流程探针（参考实现：`docs/integration/solo_flow_probe.*`）

32 项检查，31 项通过，1 项失败：

- 通过：`start_solo` → LOBBY（LobbyRoot + GarageScreen，无缺模块占位）→ `request_start_mission` → MISSION；
  `EnemyManager.is_host() == true`、`get_state() != null`、roster 含主机 1；本地机甲生成；
  第一波敌人实际生成；`wave_changed` / `enemy_count_changed` / `mission_notice` 正常；
  HUD 通过 `HudFeed` 拿到初始状态（`ArmorValue=430 / 430`，`TeamName0=SoloFlow（你）`）；
  `finish_mission` 后约 0.3s 由 NetService 切 RESULT；ResultScreen 存在；任务节点被释放；
  `return_to_lobby` → LOBBY；`leave_game` → MENU。
- **失败**：机甲出生点。`world.get_player_spawn_points(count)` 按契约返回 `Transform3D`，
  但 `MechManager._fetch_spawn_points` 只接受 `Vector3`，过滤后为空 → 重试 1 秒 → 回退默认出生点。
  实测机甲在 `(-2.5, 0, 0)`，世界出生点应为 `(33.5, 18, 40.5)`（约 57m 偏差，机甲在场地外/地下）。
- **日志噪音**：每物理帧 `InputMap action "move_up"/"move_down" doesn't exist`（`mech_manager._move_wish`）。
  W/S 永远不生效；`tests/mech`、`run_net_solo_flow` 日志同样出现该错误。

## 已知问题与归属

| # | 问题 | 位置 | 归属 | 状态 |
| --- | --- | --- | --- | --- |
| 1 | 出生点类型不匹配（缺 `Transform3D` 支持）→ 机甲不在世界出生点 | `src/mech/mech_manager.gd` | 第 2 路 | 探针确认，**阻塞真实玩法** |
| 2 | 用 `Game.net.get_unique_id()`（非契约，NetService 没有）；客户端 local id 错为 1 → 主机机甲被当本地拥有、`is_authority` 错为 true | `src/mech/mech_manager.gd`、`src/mech/garage/garage_screen.gd` | 第 2 路 | 代码确认，**阻塞联机** |
| 3 | Garage `_is_local_player` 把 `id==1` 一律当本地 → 客户端加载/上报主机的配装 | `src/mech/garage/garage_screen.gd` | 第 2 路 | 代码确认，**阻塞联机大厅** |
| 4 | `move_up`/`move_down` 动作不存在 → W/S 失效 + 日志刷错 | `src/mech/mech_manager.gd::_move_wish` | 第 2 路 | 探针确认 |
| 5 | `spawn_all` 重试循环 `await get_tree().create_timer()` 缺 `is_inside_tree()` 保护 | `src/mech/mech_manager.gd` | 第 2 路 | 隐患；此前 E2E 报过 SCRIPT ERROR，本次未复现 |
| 6 | 无会话直接 `Game.set_phase(MISSION)` 时 `EnemyManager._determine_host` 判为 client（不刷怪、`MissionState=null`） | `src/mission/enemy_manager.gd` | 第 3 路（与第 1 路协调） | 真实流程正常；仅影响绕开 NetService 的 E2E |
| 7 | 真实 NetService 流程未被集成测试覆盖 | `tests/integration` | 第 1 路 | **已新增** `run_net_solo_flow.tscn`（35 项检查）；唯一失败为第 2 路出生点，断言保留 |
| 8 | README/checklist 过期（UI 2 项失败、garage 未合入、9 套件、v0.1.0 等） | `README.md`、`tests/integration/checklist.md` | 第 1 路 | **已更新** |
| 9 | 主机/客户端真实战斗联调（双进程 + Main + EnemyManager/MechManager/NetService） | 集成/手动 | 第 1/3 路 | 未做 |
| 10 | 4 人真实联机 / 4 机手动验收 | 手动 | 全员 | 未做 |

## 下一任 AI 提示词

- 第 1 路：`docs/integration/NEXT_ROUTE1.md`
- 第 2 路：`docs/integration/NEXT_ROUTE2.md`
- 第 3 路：`docs/integration/NEXT_ROUTE3.md`

## 协作约定

- 每路先 `git fetch origin`；把 `origin/main` 合入自己的分支（当前四路 head 都是 main 的祖先，应可干净快进/合并）。
- 每路只推自己的分支；**不要 push main、不要 force-push、不要移动已推送的 tag**。由 lead 汇总合入 main。
- 不提交 `.godot/`、`*.log`、`*.exe`、构建产物、临时探针；脚本 `.uid` 随脚本一起提交。
- 输出重定向到文件并加超时（编译失败时 Godot 可能挂起而非退出）；以退出码 + 日志（不得有 SCRIPT ERROR / InputMap 错误 / RPC 错误）为准。
- 现有测试的期望：`tests/net` 的端口占用负向用例会打印 1 行 `Couldn't create an ENet host.`，属预期；其余不应有 ERROR/SCRIPT ERROR。
