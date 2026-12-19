# 第 4 路 · 联机测试（tests/net）

Godot **4.8.stable**，headless。测试只验证 `src/net/net_service.gd`（由第 1 路 `Game` 自动挂为 `Game/Net`）。
不启动 `scenes/main.tscn`，直接以测试场景为当前场景运行。

## 自动测试命令

```text
godot --headless --path . res://tests/net/run_net_tests.tscn
godot --headless --path . res://tests/net/run_net_smoke.tscn
```

成功后退出码 0；失败打印 `[NET TEST] FAIL` / `[NET SMOKE] FAILED` 并以 1 退出。

### 1) run_net_tests.tscn（单进程，约 15–20 秒；含一次连接超时/失败恢复用例）

覆盖：

- 房间码：IPv4/域名 encode/decode 往返、大小写/空格/连字符容错、非法端口/空地址/坏码/截断/篡改的中文错误、
  自动局域网 IPv4 选择。
- solo：`start_solo → roster 1 人（id=1, ready=true）→ request_start_mission → MISSION →
  Game.finish_mission → 约 0.3 秒后 RESULT → return_to_lobby → LOBBY → leave_game → MENU`。
- host 规则：主机 ready 恒 true；`set_ready(false)` 无效；`set_loadout` 更新并广播本地 roster；
  未到 LOBBY 不能开始；MISSION 中重复开始失败并给 `last_error`。
- 名称/loadout 校验：非字符串名字回退 `Pilot`；超长截断 16；控制字符移除；空/非法 loadout 回退
  `Game.DEFAULT_LOADOUT` 深拷贝；`get_players()` 返回深拷贝。
- 守卫与恢复：会话中重复 `start_solo/host_game/join_game` 被拒；空/非法地址、非法端口、坏房间码
  给出中文原因后仍可正常开始；非法端口/对外地址建房失败后不残留会话。
- 端口占用：用另一个 ENet server 占住 17803 再建房，必须失败且有中文原因。
  该用例会让 ENet 在 stderr 打印一行 `Couldn't create an ENet host.`——这是预期的负向测试输出，
  不影响退出码。
- 加入失败/超时恢复：向未监听的合法地址+端口（17804）加入，应在超时内发出 `connection_failed`
  中文原因、回到可操作的 MENU，并可立即重新开始单人（不会永远卡在“连接中…”）。

### 2) run_net_smoke.tscn（多进程，约 11 秒）

编排器用 `OS.create_process` / `OS.execute` 启动独立 Godot 进程（每个进程都重新加载 `Game/Net`）：

- 场景 1（端口 **17777**，三进程）：
  1. host 建房，client 用房间码（`encode_room_code` → `join_by_code`，地址 `127.0.0.1:17777`）加入；
  2. 校验客户端初始 ready=false、主机 ready=true、房间码编码的是 `127.0.0.1`、客户端收到的房间码与主机一致；
    客户端本地调用 `request_start_mission()` 必须失败且不改变阶段；
  3. client `set_ready(true)`，host 校验全部 ready 后 `request_start_mission`；
  4. client 在 MISSION 中启动第三个进程（`net_smoke_late_join.tscn`）尝试加入，必须收到
     “任务已开始，无法加入，请等待本局结束”并以 0 退出；
  5. host `Game.finish_mission` → 约 0.3 秒后 RESULT；client 校验 `Game.last_result`（victory、kills=21）；
  6. host `return_to_lobby`；client 校验 ready 重置为 false、主机仍 true；
  7. client `leave_game`；host 收到 `peer_left`、roster 剩 1 人；host `leave_game` 回 MENU。
- 场景 2（端口 **17778**，四进程）：
  1. host + client A 进 MISSION；A 主动 `leave_game`；
  2. host 校验：仍为 MISSION、收到 `peer_left`、roster 只剩自己（游戏继续）；
  3. host `finish_mission` → RESULT → `return_to_lobby` → LOBBY；
  4. client B 在 LOBBY 用“地址+端口”（`join_game("127.0.0.1", 17778)`）加入并准备；host 离开；
  5. B 校验收到 `disconnected`（原因含“房主”）、回到 MENU、`last_disconnect_reason` 可一次取走。

**端口**：测试占 17777/17778/17801–17803，默认游戏端口是 7777。两个 smoke 场景的 host 由编排器
以独立进程启动；如果端口被占用或防火墙拦截，请先释放端口。子进程的 host 输出没有捕获到编排器
（只检查退出码）；client 输出仅在失败时打印。Windows 下捕获的客户端输出可能因代码页显示乱码，
以退出码和 `[NET SMOKE]` 汇总为准。

## 手动联机验证（两实例 / 两台电脑）

两台机器都使用**完全相同**的 Godot 4.8.stable 与同一份工程；主机防火墙放行 Godot 的 UDP 7777
（或在 `project.godot` 中设置的自定义端口）。公网联机需要在路由器把该 UDP 端口转发到主机，
或使用局域网/虚拟局域网；**房间码只编码地址+端口，不提供中继/穿透/匹配**。

1. 在主机上运行主场景（`godot --path .`），输入呼号，点“创建房间”，端口保持 7777，对外地址留空
   （自动取局域网 IPv4）或填公网 IP/域名，点“创建”。记下大厅里的房间码与“地址:端口”。
2. 在另一台机器运行主场景，点“加入房间”：
   - 用“地址 + 端口”加入；或
   - 把房间码粘贴到“房间码”输入框，点“用房间码加入”。
3. 双方应进入大厅：主机看到客户端出现在名单（未准备），客户端看到“准备”按钮。客户端点“准备”，
   主机看到“已准备”后“开始任务”按钮才可用；未全部准备时按钮禁用并提示“还有玩家未准备”。
4. 主机点“开始任务”：双方进入任务并加载 HUD；鼠标被捕获。按 Esc 出现本地暂停层（鼠标可见），
   点“继续”重新捕获。多人任务中暂停不会暂停世界或主机。
5. 任务结束：主机看结算界面可点“返回大厅”；客户端显示“等待主机返回大厅…”。主机点“返回大厅”后
   双方回到大厅，客户端 ready 重置为未准备，连接保留。
6. 离开：客户端点“离开房间”后主机名单移除该玩家；主机点“离开房间”后客户端回到主菜单并显示
   “房主已离开房间”之类的中文原因（新主菜单会显示一次 `last_disconnect_reason`）。
7. 任务中客户端断线（直接杀进程/关闭窗口）：主机收到 `peer_left`，其他玩家继续，主机仍可结算并
   返回大厅（对应 smoke 场景 2 的自动化覆盖）。
8. 任务中尝试加入：主机已开始任务后再用第三台机器/第二实例加入，应被拒绝并显示中文原因
   “任务已开始，无法加入，请等待本局结束”（对应 smoke 场景 1 的自动化覆盖）。
9. 异常输入：错误房间码（例如改一个字符）应提示“房间码校验失败”；空地址/非法端口应即时提示；
   主机未建房时加入应提示连接失败/超时（含“房间可能已满或任务已开始”的提示）；
   端口被占用时创建房间应给出中文原因。
10. 满员：主机 + 3 客户端已满时，第 4 个客户端会在 ENet 层被拒，客户端显示连接失败/超时的中文
    原因（提示可能房间已满）。该“满员”场景未自动化，属于手动验证项。

## 与其它路的接口要点

- `NetService` 始终是 `/root/Game/Net`；不新增 autoload，`Game` 仍是唯一 autoload。
- 额外子节点 `Game/Net/HudFeed` 是第 4 路内部 HUD 信号缓存（见 `src/ui/hud_feed.gd`），不做 RPC；
  目的是避免第 1 路“先挂 MechManager/EnemyManager、最后挂 HUD”时初始 `player_status_changed` /
  `wave_changed` / `enemy_count_changed` 丢失。第 2/3 路无需访问它。
- 任务中客户端掉线时，`NetService` 只负责移除 roster、发 `peer_left`、继续会话；机甲/敌人清理由第 2/3 路
  监听 `Game.net.peer_left` 完成。
- `mission_ended` 之后主机延迟约 0.3 秒切 RESULT；客户端 RESULT 阶段 `Game.last_result` 由第 3 路
  RPC 写入；若到达时仍为空，`NetService` 会用主机随阶段 RPC 带来的 result/stats 调
  `Game.finish_mission` 兜底一次（仅当客户端 `last_result` 为空时）。
