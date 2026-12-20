# 第 1 路下一任 AI 任务提示词（可直接粘贴）

你是 GMAE 四路并行开发的**第 1 路（世界与核心 + 集成）**下一任 AI。

- 仓库：`https://github.com/yyj3338/GMAE`
- 你的分支：`work/part1-world-core`
- 引擎：Godot 4.8.stable（Windows，与你现有环境一致）
- 先读：`docs/integration/STATUS.md`

## 开始前

```text
git fetch origin
git checkout work/part1-world-core
git merge --ff-only origin/main     # 你的分支 head 是 main 的祖先；若失败改为 git merge origin/main
git log --oneline -3
```

## 当前集成状态

- `origin/main` 已包含四路：第 4 路 net/ui（内容同 `5cc5341`；保留你此前对 `tests/ui` 的 headless 1080p 适配）、
  第 3 路 enemies/mission（`d192b72` 内容）、第 2 路最新 `fa241fa`（garage、HUD 事件、`tests/mech`，由 lead 合并）。
- 现有套件全部 exit 0：`core`、`world`、`integration smoke`、`e2e_flow`（111 项）、`enemies`（177/0）、
  `mission`（93/0）、`mech`、`net`（116 项）、`net smoke`（两场景）、`ui`（235 项）。
- 真实 NetService solo 探针（参考脚本 `docs/integration/solo_flow_probe.gd`）32 项检查中 31 项通过：
  通过项包括 start_solo → LOBBY（含 GarageScreen、无占位）→ request_start_mission → MISSION、
  `EnemyManager.is_host()==true`/`get_state()!=null`/第一波敌人实际生成、wave/enemy/notice 信号、
  HUD 初始状态、finish_mission → RESULT（0.3s）、return_to_lobby、leave_game。
  **唯一失败是第 2 路机甲出生点（见第 2 路提示词）**。
- 你的 `e2e_flow` 直接 `Game.set_phase(MISSION)`，绕开了 NetService；在真实 NetService 合并后该状态下
  `_mode == Mode.NONE`、`is_host() == false`，第 3 路 EnemyManager 会按 client 处理，不刷怪、`MissionState=null`。
  真实游戏流程（start_solo/request_start_mission）是正常的。需要把真实流程纳入测试，并明确区分两种测试的职责。

## 你的任务（按顺序）

### 1. 新增真实流程集成测试（最重要）

新增 `tests/integration/run_net_solo_flow.tscn`（headless）。可以复制
`docs/integration/solo_flow_probe.gd` 的检查项整理命名/超时/断言。必须覆盖：

1. `Game.net.start_solo({"name":"SoloFlow"}) == OK`；进入 LOBBY；`LobbyRoot`、`GarageScreen` 存在；无“缺少模块”占位。
2. `Game.net.request_start_mission() == true` → MISSION；`EnemyManager.is_host() == true`、
   `get_state() != null`、`get_roster_ids()` 含 1。
3. `player_mech` 组中的本机机甲位置贴近 `Game.world.get_player_spawn_points(1)[0]` 的 `origin`
   （世界按契约返回 `Transform3D`；容差约 2m）。**该断言依赖第 2 路修复**：若第 2 路修复尚未合入
   `origin/main`，先保留断言，等第 2 路推送后合入其分支再跑绿；不要为了绿灯删除该断言。
4. 等待（最多约 15s）`enemy` 组 ≥ 1；断言/记录 `wave_changed`、`enemy_count_changed`、`mission_notice` 已发出。
5. HUD 的 `ArmorValue` 不再是 `— / —`、`TeamName0` 含本地呼号（验证 `HudFeed` 让晚挂载的 HUD 拿到初始状态）。
6. `Game.finish_mission("victory", stats)` → 约 0.3s 内进入 RESULT（由 NetService 的 `mission_ended` 延迟触发）；
   `ResultScreen` 存在；EnemyManager/MechManager 被释放。
7. `Game.net.return_to_lobby()` → LOBBY（LobbyPanel + GarageScreen 重新挂载、无占位）；
   `Game.net.leave_game()` → MENU；`Game.net.get_mode() == ""`。
8. 日志不得出现 `SCRIPT ERROR`、InputMap 错误、RPC 错误；不要只看退出码。

注意：
- 测试里不要直接调用 `Game.set_phase(MISSION)` 来走这个流程。
- 超时/清理要可靠（测试进程必须在失败时也退出；参考现有 E2E 的写法）。
- 若第 2 路修复尚未到位，可先提交测试，并在最终报告中说明等待第 2 路合入；不要静默跳过检查。

### 2. 整理现有 E2E / 测试

- `tests/integration/run_e2e_flow.gd` 保留为“Main 按阶段装卸 + 无孤儿/重复节点”的测试可以，但：
  - GarageScreen 已合入：去掉/更新“garage_screen.tscn 占位（已知缺口）”的说明与 `MERGED_PATHS`；
  - 在文件头注释中明确它**绕过 NetService**，真实流程由新的 `run_net_solo_flow` 覆盖；
  - 若第 3 路加了“无会话时按 standalone host”的回退，此测试中 MISSION 也可刷怪，可顺手断言，但不要依赖它。
- 更新 `README.md`、`tests/integration/checklist.md`：
  - 测试清单加入 `tests/mech`、真实流程测试；删除过期的“UI 2 项失败”“garage 未合入”“9 套件”等描述；
  - 更新四路分支/集成分支说明、`v0.1.0` tag 现状（未移动；实为注释标签 `267ef5f`，指向提交
    `d3e57f4`，早前文档记的 `8fc80b5` 有误，应更正）；
  - 把已修复/新发现的问题状态写清楚；保留“4 机真实联机/真实战斗联调未做”的诚实说明。
- 不移动已推送的 `v0.1.0` tag；新 tag、最终 main 合并由 lead 决定。

### 3. 回归验证并报告

- 跑全部: `tests/core`、`tests/world`、`tests/integration/run_integration_smoke`、`run_e2e_flow`、
  `run_net_solo_flow`、`tests/enemies`、`tests/mission`、`tests/mech`、`tests/net/run_net_tests`、
  `tests/net/run_net_smoke`、`tests/ui`。
- 输出重定向到文件并加超时（编译失败时 Godot 可能挂起）。成功退出码 0；日志不得有 SCRIPT ERROR/InputMap 错误/RPC 错误。
  `tests/net` 的端口占用负向用例会打印 1 行 `Couldn't create an ENet host.`，属预期。
- 完成后在最终报告列出：分支、最后提交哈希、改动文件、每条命令的结果、未决问题。

## 边界

- 你拥有：`project.godot`、`scenes/main.tscn`、`src/core/`、`src/world/`、`tests/core/`、`tests/world/`、
  `tests/integration/`、`README.md`、`tests/integration/checklist.md` 及根级交接文档。
- 不改 `src/mech`、`src/enemies`、`src/mission`、`src/net`、`src/ui` 的内部实现；发现的问题写进报告，
  或只做最小接口对齐并在提交信息里说明。第 2 路正在修 `get_unique_id`→`get_local_id`、出生点、输入动作；
  第 3 路正在加无会话 host 回退并验证客户端任务同步。
- 不 push main、不 force-push、不移动 tag；不提交 `.godot/`、`*.log`、`*.exe`、临时探针。
- 每完成一小步就提交（消息说明改了什么/为什么/怎么验证），然后 `git push origin work/part1-world-core`。
