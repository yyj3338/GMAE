# 第 4 路 · 界面测试（tests/ui）

Godot **4.8.stable**。UI 全部由代码生成（`src/ui/*.gd`），`.tscn` 只有 Control 根节点与脚本挂载。

## 自动测试命令

```text
godot --headless --path . res://tests/ui/run_ui_tests.tscn
```

成功退出码 0。

测试用 `tests/ui/fake_net.gd` 模拟 `Game.net`（solo / host / client、roster、信号），**不建立真实网络**；
覆盖内容不依赖 `src/net/net_service.gd` 的内部实现。测试会把窗口设为 1280×720（headless 默认窗口
是 64×64，不代表运行时尺寸），并额外做一次 1920×1080 的布局检查。

覆盖：

- 四个场景存在、可 instantiate、根为 `Control`；进入场景树不崩溃。
- MainMenu：
  - `Game.net == null`：不崩溃、显示“网络服务未就绪”、单人/创建/加入按钮禁用；
  - 呼号去空白、16 字符上限；单人提交 profile；创建房间端口校验/对外地址；地址+端口加入；
    房间码加入；空地址/空房间码/非法端口即时中文提示；
  - 点击后“连接中…”状态、按钮禁用、`connection_failed` 后恢复；失败原因显示；
  - 720p 默认/创建面板/加入面板+错误三种状态的内容不溢出视口。
- LobbyPanel：
  - 宽约 420、最小宽 420、不在 HBox 中被拉伸、不铺满全屏；
  - 单人：模式/房主状态/开始可用/无准备按钮/无房间码/复制禁用；
  - 主机：房间码、地址:端口、名单（房主、客户端、已准备/未准备）、本地高亮、复制提示、开始按钮在
    未全部 ready 时禁用、全部 ready 后启用、开始失败显示原因、`peer_left` 后名单更新并提示离开玩家；
  - 客户端：不显示开始、准备/取消准备按钮、`set_ready` 调用、等待主机名单后按钮状态切换；
  - 1080p 下宽度仍为 420。
- ResultScreen：
  - 主机/胜利：标题、总击杀、用时（分/秒）、完成波数、每名玩家击杀、返回大厅/离开按钮；
  - 主机/失败；空 `last_result` 显示“结算数据不可用”；
  - 主机返回大厅调用 `return_to_lobby`、失败显示原因；离开调用 `leave_game`；
  - 客户端显示“等待主机返回大厅…”且不显示返回大厅；离开调用 `leave_game`；
  - 结果晚到（`mission_ended`）后刷新；`Game.net == null` 时提示并禁用离开；
  - 720p/1080p 内容不溢出。
- HUD：
  - 根 `mouse_filter=IGNORE`；操作提示、计时、波次/敌人数初始值；
  - `player_status_changed`：装甲/燃料文本与进度条、左右武器名/弹药/装填中/空仓；
    队友列表名字/装甲/本地高亮/阵亡；
  - `wave_changed`（准备中/进行中/已清空）、`enemy_count_changed`、`mission_notice` 显示与自动淡出；
  - `hit_confirmed` 只处理本机：普通/弱点/击杀切换、其他 peer 忽略；
  - `damage_taken` 只处理本机并产生方向标记；
  - `player_died` 本地显示“机体损毁，无法重生，等待任务结束”，队伍行显示阵亡；
  - `mission_ended` 显示任务完成/任务失败横幅；
  - 通知面板/横幅高度收敛（autowrap 首帧不被撑高）；
  - 720p 与 1080p 下面板都在视口内、互不压住底部面板；
  - 暂停层：`set_pause_open(true)` 显示、`继续` 关闭、Esc（`pause` 动作）输入路径开关、暂停不设
    `get_tree().paused`、离开 MISSION 关闭并恢复鼠标、暂停层“离开房间”调用 `leave_game`、销毁后鼠标可见；
  - `Game.net == null` 时回退本地玩家 id=1（Pilot）且仍响应状态信号。

## 鼠标捕获的特殊说明

headless DisplayServer **不支持鼠标捕获**（`Input.mouse_mode` 始终为 `VISIBLE`）。测试中与捕获/释放
相关的 6 项断言只在非 headless 下执行（`_captures_mouse()`）；其余暂停层/状态断言在 headless 下照常执行。

在有桌面环境的机器上可再跑一次非 headless：

```text
godot --path . res://tests/ui/run_ui_tests.tscn
```

此时会打开 Godot 窗口，额外验证：进入 HUD 捕获、暂停释放、继续/再次 Esc 重新捕获、离开 MISSION 恢复可见。
本机实测非 headless 全部通过（Vulkan / Forward+）。

## 未自动化 / 手测项

- 真实鼠标/键盘的完整驾驶与暂停手感：需接入第 2 路 MechManager 后手测。
- 4 人真实联机的 UI 表现：由 `tests/net/run_net_smoke.tscn` 覆盖联机协议，界面层可用真实大厅手测。
- 可选音效、Tab 计分板未实现（第 4 路 P2/可选范围）。
