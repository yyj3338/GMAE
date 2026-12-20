# 第 3 路下一任 AI 任务提示词（可直接粘贴）

你是 GMAE 四路并行开发的**第 3 路（敌人 / 波次 / 任务）**下一任 AI。

- 仓库：`https://github.com/yyj3338/GMAE`
- 你的分支：`work/part3-enemies-mission`
- 引擎：Godot 4.8.stable（Windows，与你现有环境一致）
- 先读：`docs/integration/STATUS.md`

## 开始前

```text
git fetch origin
git checkout work/part3-enemies-mission
git merge --ff-only origin/main     # 你的 head d192b72 已合入 main，应可快进；失败改用 git merge origin/main
git log --oneline -3
```

## 当前集成状态

- `origin/main` 四路合一；`EnemyManager` 被你写入了真实流程测试：`tests/enemies` 177 passed / 0 failed，
  `tests/mission` 93 passed / 0 failed；集成 E2E 111 项；真实 NetService solo 探针 31/32 通过
  （唯一失败是第 2 路机甲出生点，不在你的范围）。
- 探针已验证（真实 NetService solo）：`start_solo` → `request_start_mission` → MISSION 后
  `EnemyManager.is_host() == true`、`get_state() != null`、`get_roster_ids()` 含主机 1、第一波敌人实际生成、
  `wave_changed`/`enemy_count_changed`/`mission_notice` 正常；`finish_mission` 后 0.3s NetService 切 RESULT；
  任务节点被释放。
- 但第 1 路的 `tests/integration/run_e2e_flow.gd` **绕过 NetService** 直接 `Game.set_phase(MISSION)`。
  那时 `NetService.get_mode() == ""`（无会话），`net.is_host() == false`、`get_players()` 为空。
  你的 `enemy_manager._determine_host()` 当前是“`net` 存在 → 用 `net.is_host()`”，因此判为 client：
  不刷怪、`MissionState` 为 null。这是第 1 路交接文档里的 open issue A（当时单机主机确实没被识别，
  现在根因已确认是 E2E 绕开了 NetService + `_determine_host` 没有无会话回退）。

## 你的任务（按顺序）

### 1. 增加“无会话/单机”回退（仅限你的文件）

目标：`EnemyManager` 在没有 NetService 会话时也按 **standalone host** 工作，使
`Game.set_phase(MISSION)` 直连测试与真实 solo 都成立；真实 host/client 行为不变。

- 在 `src/mission/enemy_manager.gd::_determine_host()`（以及所有用到“是否主机/是否权威”的地方，例如
  `_finish`、结算/统计归属、RPC 分支）建立统一判定：
  - net 为 null → host；
  - net 存在且 `get_mode() == ""`（Mode.NONE，无会话）→ 视为 standalone host（兼容旧行为/直连测试）；
  - net 存在且有会话 → 仍用 `net.is_host()`（ENet 主机 true，客户端 false）。
- `_roster_ids()` / 玩家列表：无会话时回退为 `[1]`（或在 `get_players()` 为空时回退），
  保证 `MissionState` 能建立、`get_roster_ids()` 不因空数组导致逻辑异常；有会话时严格用 `net.get_players()`。
- 不要修改 `NetService` 本身（`Mode.NONE` 的契约是 `is_host()==false`、`get_local_id()==0`，
  `tests/net` 有断言，不能改）。
- 加单元测试：
  - 无 net、无会话模式（`get_mode()==""`）→ `is_host()==true`，spawn 正常，MissionState 非空；
  - 有会话 host（`is_host()==true`）→ host；
  - 有会话 client（`is_host()==false`，local_id>1）→ client，不本地刷怪/不本地结算。
  - 加一条用“仅实现契约方法的假 net”（有 `get_mode/is_host/get_local_id/get_players/...`，没有 `get_unique_id`）的用例，
    防止再依赖非契约方法。

### 2. 主机/客户端任务同步与结算验证（真实 NetService 层面）

第 1 路新增 `tests/integration/run_net_solo_flow`（solo）与本路/lead 之前的多进程 `net smoke`（host/client+EnemyManager）
之外，补一条“host 创建会话、client 加入后请求开局”的敌人/任务同步测试（放 `tests/mission` 新文件或现有文件内，
进程内模拟也可；多进程若更稳可以独立脚本加 `.tscn`）：

1. client 就绪并 `ready`，host `request_start_mission()` → 两端都进入 MISSION，MissionState 建立；
2. 敌人只在 host 侧权威生成，client 侧通过 RPC 看到敌人/波次计数（或按你现有 RPC 机制断言一致）；
3. 击杀/波次推进由 host 判定，client 收到同步；`mission_notice`/`wave_changed` 到达；
4. 任务完成：host 调 `finish_mission`/`_finish` → 两端都收到结束事件、MissionState 结果正确、**只结算一次**
   （重复调用/重复 RPC 不产生双份结果或双次信号）；
5. `peer_left`：中途客户端断开 → 敌人/任务状态不被破坏、roster 更新（若 NetService `peer_left` 延迟发出，按延迟等待），
   不崩溃、不继续向已断开 peer 发 RPC 报错；
6. 失败条件 / 全灭时结算正确（如果当前实现有失败路径）。

### 3. 复核与联调

- 与第 1 路的真实 solo 测试对齐：`EnemyManager.is_host()==true`、`get_state()!=null`、`get_roster_ids()` 含 1、
  第一波 spawn、`wave_changed`/`enemy_count_changed`/`mission_notice`；任务结束后节点释放。
- 检查 `enemy_manager.gd` 的重试/定时器在节点被移除时是否有 `is_inside_tree()` 之类的保护（第 1 路在别的模块看到过类似隐患）。
- 检查日志：`tests/enemies`、`tests/mission`、真实流程测试均无 SCRIPT ERROR / RPC 错误。
  注意第 2 路正在修 `mech_manager` 的 `move_up`/`move_down` InputMap 错误，日志里暂时出现第 2 路的错误不算你的；
  修复合入后应全部消失。

## 验证与交付

- 先跑 `tests/enemies`、`tests/mission`；再跑全套：
  `core`、`world`、`integration smoke`、`e2e_flow`、`enemies`、`mission`、`mech`、`net/run_net_tests`、
  `net/run_net_smoke`、`ui`（以及自增的测试）。全部 exit 0，日志干净
  （`tests/net` 端口占用负向用例有 1 行预期 ENet ERROR；`net smoke` 端口 17777/17778 不要与其他测试并发占）。
- 输出重定向到文件并加超时。
- 完成后 `git push origin work/part3-enemies-mission`，报告：最后提交哈希、改动文件、测试命令与结果、未决问题。

## 边界

- 只改 `src/enemies/`、`src/mission/`（含 `enemy_manager.gd`）、`tests/enemies/`、`tests/mission/`。
  不改 `src/net`、`src/ui`、`src/mech`、`src/core`、`src/world`、`project.godot`、`scenes/main.tscn`、`tests/integration`、
  `tests/mech`、`tests/net`、`tests/ui`。
- 不 push main、不 force-push、不移动 tag、不提交 `.godot/`、`*.log`、`*.exe`、临时探针。
- 每完成一小步就提交（消息说明改了什么/为什么/怎么验证）。
