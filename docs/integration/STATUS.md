# GMAE 集成状态（2026-12-20 16:45，第二轮三路修复已合入）

## 分支基线

- 集成分支：`integration/v0.2` @ `f80194f`（已推送；`origin/main` 同步指向 `f80194f`）
- 合并顺序（均无冲突）：
  1. 第 3 路 `work/part3-enemies-mission` @ `e504741`（无会话 host 回退 + 真实 host/client 任务同步测试）
  2. 第 2 路 `work/part2-mech-cockpit` @ `459c9e3`（出生点 Transform3D、契约 local id、输入动作、树保护）
  3. 第 1 路 `work/part1-world-core` @ `e6916ab`（真实 solo 流程测试、E2E 说明、文档、tag 事实更正）
- 第 4 路 `work/part4-net-ui` @ `5cc5341`：内容已在基线中，本轮无新提交。
- `v0.1.0` tag **未移动**：注释标签对象 `267ef5f`，指向提交 `d3e57f4`（本地与远端一致；
  `8fc80b5` 是其后提交，不是 tag 目标）。移动已推送 tag 需明确批准。

## 已验证（lead 本机，Godot 4.8.stable headless，合并后全量重跑，全部 exit 0）

| 套件/测试 | 结果 |
| --- | --- |
| `--import` | exit 0，无报错 |
| `tests/core/run_core_tests.tscn` | exit 0，全部通过 |
| `tests/world/run_world_tests.tscn` | exit 0，全部通过（构建约 2.3s） |
| `tests/integration/run_integration_smoke.tscn` | exit 0，通过 |
| `tests/integration/run_e2e_flow.tscn` | exit 0，116 项检查（**绕过 NetService**，职责见下） |
| `tests/integration/run_net_solo_flow.tscn` | exit 0，35 项检查全部通过（真实 NetService solo；含机甲位于世界出生点断言） |
| `tests/enemies/run_enemy_tests.tscn` | exit 0，177 passed / 0 failed |
| `tests/mission/run_mission_tests.tscn` | exit 0，115 passed / 0 failed（原 93） |
| `tests/mission/run_net_mission_sync.tscn` | exit 0，真实 NetService 双进程 host/client 任务同步 PASS（约 19.7s，端口 17791） |
| `tests/mech/run_mech_tests.tscn` | exit 0，81 checks（原 65） |
| `tests/net/run_net_tests.tscn` | exit 0，116 项检查（端口占用负向用例 1 行预期 ENet ERROR） |
| `tests/net/run_net_smoke.tscn` | exit 0，两个场景 PASS（端口 17777/17778，约 11s） |
| `tests/ui/run_ui_tests.tscn` | exit 0，235 项检查 |
| `docs/integration/solo_flow_probe.tscn` | 32/32 通过（原 31/32，出生点已修复） |

### 日志核查

- 全部套件日志：无 `SCRIPT ERROR`、无 InputMap 报错、无 RPC 报错。
- 仅两处预期内容：`net_unit` 端口占用负向用例 1 行 `Couldn't create an ENet host.`；
  `mission` 出生点重试用例 1 条故意触发的 `WARNING: EnemyManager: 暂无可用敌人出生点，稍后重试 (#1)`。
- 第 2 路 `set_process_physics` 报错也已修（`set_physics_process`）。

### 集成测试职责划分

- `run_e2e_flow.tscn` **绕过 NetService**：直接 `Game.set_phase(...)`，验证 Main 按阶段装卸、
  无孤儿/重复节点、无占位。该状态下无会话，第 3 路按 standalone host 处理。
- `run_net_solo_flow.tscn` **走真实会话**：`start_solo → request_start_mission → finish_mission
  → return_to_lobby → leave_game`，验证真实流程下的宿主判定、机甲出生点、HUD 初始状态、
  敌人刷新与结算释放。

## 本轮已修复问题

| # | 问题 | 修复 |
| --- | --- | --- |
| 1 | 出生点类型不匹配（只接受 Vector3）→ 机甲回退默认出生点，偏差约 57m | 第 2 路 `459c9e3`：`_fetch_spawn_points` 同时接受 `Transform3D`（origin + 朝向）与 `Vector3` |
| 2 | 用非契约 `get_unique_id()`；客户端 local id 错为 1，主机机甲被当本地拥有、`is_authority` 错为 true | 第 2 路 `459c9e3`：改用契约 `get_local_id()`（`<=0` 回退 1） |
| 3 | Garage `_is_local_player` 把 `id==1` 一律当本地 | 第 2 路 `459c9e3`：改用 `get_local_id()` 比较，删除短路 |
| 4 | `move_up`/`move_down` 不存在 → W/S 失效 + 日志刷 InputMap 错误 | 第 2 路 `459c9e3`：改用 `move_forward`/`move_back`，统一到契约动作（jump/fly_toggle/descend/sprint_boost/fire_right/fire_left/reload），带 `has_action()` 保护 |
| 5 | `spawn_all` 重试循环 await 后 `get_tree()` 可能为 null | 第 2 路 `459c9e3`：前后 `is_inside_tree()` 保护；另修 `set_process_physics` → `set_physics_process` |
| 6 | 无会话直接 `Game.set_phase(MISSION)` 时 EnemyManager 判为 client（不刷怪、`MissionState=null`） | 第 3 路 `55e6bac`：net 为 null 或 `get_mode()==""` 按 standalone host；`_read_roster` 空时回退 `[1]` |

## 未决问题

| # | 问题 | 归属 | 说明 |
| --- | --- | --- | --- |
| 9 | 真实双进程下的“可操控战斗”联调（客户端开火/受击/移动可见性，带真实 MechManager 输入） | 集成/手动 | 已有：EnemyManager 真实双进程任务同步（`run_net_mission_sync`）、NetService 双进程 smoke、solo 真实流程。未做：双窗口人工操作验收 |
| 10 | 4 人真实联机 / 4 机手动验收 | 手动 | 未做 |
| 11 | 第 2 路完整套件回归确认 | 第 2 路 | lead 已在集成上全量跑绿（上表）；请第 2 路拉 `origin/main` 后自行复跑确认 |

## 下一任 AI 提示词

- 第 1 路：`docs/integration/NEXT_ROUTE1.md`
- 第 2 路：`docs/integration/NEXT_ROUTE2.md`
- 第 3 路：`docs/integration/NEXT_ROUTE3.md`

## 协作约定

- 每路先 `git fetch origin`；把 `origin/main` 合入自己的分支（当前四路 head 都是 main 的祖先或已合入）。
- 每路只推自己的分支；**不要 push main、不要 force-push、不要移动已推送的 tag**。由 lead 汇总合入 main。
- 不提交 `.godot/`、`*.log`、`*.exe`、构建产物、临时探针；脚本 `.uid` 随脚本一起提交。
- 输出重定向到文件并加超时（编译失败时 Godot 可能挂起而非退出）；以退出码 + 日志（不得有 SCRIPT ERROR / InputMap 错误 / RPC 错误）为准。
- 现有测试的期望：`tests/net` 的端口占用负向用例会打印 1 行 `Couldn't create an ENet host.`；
  `tests/mission` 出生点重试用例会打印 1 条预期 WARNING；其余不应有 ERROR/SCRIPT ERROR。
- 多进程测试端口：net smoke 17777/17778、mission sync 17791、net unit 17801–17804，不要并发占同一端口。

## 本地开发注意事项

- 本机 git 之前 `remote.origin.fetch` 只配置了 `main`，导致 `git fetch` 拿不到其他分支；
  已改为 `+refs/heads/*:refs/remotes/origin/*`。其他机器若出现同样情况，请执行：
  `git config remote.origin.fetch "+refs/heads/*:refs/remotes/origin/*" && git fetch origin`
