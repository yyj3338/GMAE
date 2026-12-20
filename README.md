# GMAE（3D 体素第一人称机甲合作 PvE 垂直切片）

GMAE 是一款 3D 体素第一人称机甲合作 PvE 射击游戏：2–4 名玩家在可破坏的体素战场上，
驾驶可装配的原创人形机甲，以步行 + 简易喷气飞行，对抗 3 波原创“类 BETA”巨兽。

本仓库按四路并行开发组织，所有路径与接口以共享契约为准。

## 技术栈与版本

- Godot **4.8.stable**，GDScript，**Forward+** 渲染器。
- 目标平台：Windows 10/11 x64。
- 所有四台电脑必须使用完全相同的 Godot 4.8.stable，禁止混用大版本。
- 不新增 autoload、插件、GDExtension、C#、第三方库。
- 场景/资源以 Godot 文本格式提交；不提交二进制模型、贴图、字体、音频。

## 运行方式

1. 用 Godot 4.8.stable 打开本目录（`project.godot`）。
2. 主场景为 `res://scenes/main.tscn`，直接运行即可。
3. 窗口基准 1280×720，可放大到 1080p。
4. **Windows 快捷启动**：直接双击本目录的 `run_game.bat`。脚本会自动寻找
   `..\Godot48\Godot_v4.8-stable_win64_console.exe`、本目录下的同款 exe，或 PATH 里的 `godot`。
5. **独立 exe 导出**：安装 Godot 4.8.stable 导出模板后，可用仓库内的 `export_presets.cfg`
   （Windows Desktop、内嵌 PCK）导出单文件游戏，脱离 Godot 与源码即可运行：

   ```powershell
   Godot_v4.8-stable_win64_console.exe --headless --path . --export-release "Windows Desktop" ..\AIGAME\GMAE.exe
   ```

   当前 `AIGAME\GMAE.exe` 即由此导出。

命令行运行（示例）：

```powershell
godot --path . res://scenes/main.tscn
```

### 无头测试

```powershell
godot --headless --path . res://tests/core/run_core_tests.tscn
godot --headless --path . res://tests/world/run_world_tests.tscn
godot --headless --path . res://tests/integration/run_integration_smoke.tscn
godot --headless --path . res://tests/integration/run_e2e_flow.tscn
godot --headless --path . res://tests/integration/run_net_solo_flow.tscn
godot --headless --path . res://tests/enemies/run_enemy_tests.tscn
godot --headless --path . res://tests/mission/run_mission_tests.tscn
godot --headless --path . res://tests/mech/run_mech_tests.tscn
godot --headless --path . res://tests/net/run_net_tests.tscn
godot --headless --path . res://tests/net/run_net_smoke.tscn
godot --headless --path . res://tests/ui/run_ui_tests.tscn
```

成功退出码 0；失败会打印原因并 `get_tree().quit(1)`。

两套集成测试职责不同：`run_e2e_flow` 直接 `Game.set_phase(...)` 驱动阶段，验证 Main 的
装卸/无孤儿/无重复，**刻意绕过 NetService**；`run_net_solo_flow` 走真实会话
（`Game.net.start_solo → request_start_mission → finish_mission → return_to_lobby → leave_game`），
验证真实流程下的宿主判定、机甲出生点、HUD 初始状态、敌人刷新与结算释放。

### 当前测试状态（分支 `work/part1-world-core`，四路已合入）

| 套件 | 结果 |
| --- | --- |
| `tests/core` | 全部通过 |
| `tests/world` | 全部通过（构建约 1.3 s，108 区块） |
| `tests/integration/run_integration_smoke` | 全部通过 |
| `tests/integration/run_e2e_flow` | 116 项检查通过 / 0 失败 |
| `tests/integration/run_net_solo_flow` | 真实 NetService 单人流程；35 项检查中 34 项通过，**1 项待第 2 路出生点修复**（见下） |
| `tests/enemies` | 177 passed / 0 failed |
| `tests/mission` | 93 passed / 0 failed |
| `tests/mech` | 全部通过（日志含第 2 路 `move_up`/`move_down` InputMap 报错，见“已知限制”） |
| `tests/net` | 116 checks PASS |
| `tests/net/run_net_smoke` | 两个场景 PASS（端口 17777/17778） |
| `tests/ui` | 235 项检查通过 / 0 失败（headless） |

> 首次运行新代码前先执行 `godot --headless --path . --import` 注册 class_name。
> 输出请重定向到文件再读（管道缓冲会吞输出）；编译失败时 Godot 不自动退出，需加超时/杀进程。
> `tests/net` 的端口占用负向用例会打印 1 行 `Couldn't create an ENet host.`，属预期。

## 四路分工

| 路 | 分支 | 目录 | 负责 |
| --- | --- | --- | --- |
| 第 1 路 | `work/part1-world-core` | `src/core/`、`src/world/`、`scenes/`、`tests/core`、`tests/world`、`tests/integration` | 公共工程骨架、共享契约、体素世界、主流程编排、集成 |
| 第 2 路 | `work/part2-mech-cockpit` | `src/mech/` | 机甲装配、驾驶舱、第一人称控制、简易飞行、双武器、机甲生命与受击 |
| 第 3 路 | `work/part3-enemies-mission` | `src/enemies/` | 三类原创怪物、敌人 AI/攻击、三波任务、胜负与结算数据 |
| 第 4 路 | `work/part4-net-ui` | `src/net/`、`src/ui/` | ENet 联机、房间码、大厅名单、主菜单/大厅面板/HUD/结算界面 |

第 1 路拥有“公共层”与集成权，但只按契约调用其他三路，不替其实现玩法。

## 分支与版本基线

- 四路开发分支：第 1 路 `work/part1-world-core`、第 2 路 `work/part2-mech-cockpit`、
  第 3 路 `work/part3-enemies-mission`、第 4 路 `work/part4-net-ui`。
- 集成基线：`origin/main` 已包含四路内容；第 1 路 `work/part1-world-core` 负责把各分支内容
  合并并跑全量回归。各分支只推自己的分支，**不 push main、不 force-push、不移动已推送的 tag**，
  由 lead 统一汇总。
- tag `v0.1.0` 已打并推送，**未移动**；当前是注释标签，指向提交 `d3e57f4`（tag 对象
  `267ef5f`，本地与远端一致）。注意：早前交接文档记的 `8fc80b5` 有误，`8fc80b5` 是其后的
  一次提交，并非 tag 目标；是否前移由 lead 决定。

## 唯一自动加载

`project.godot` 只注册一个 autoload：

```
Game="*res://src/core/game.gd"
```

`Game` 由第 1 路拥有，其他三路只读、只调用。`Game._ready()` 会自动加载本机存在的
`res://src/net/net_service.gd` 为子节点 `Net` 并赋给 `Game.net`；文件缺失或加载失败时
`Game.net = null`，游戏照常以离线单人模式运行，不会崩溃。

## 阶段（Phase）

`Game.Phase`：`MENU=0`、`LOBBY=1`、`MISSION=2`、`RESULT=3`。

- `MENU`：主菜单。
- `LOBBY`：左侧大厅面板（约 420px）+ 右侧装配界面。
- `MISSION`：体素世界 + 机甲管理器 + 敌人管理器 + HUD。
- `RESULT`：卸载任务节点，显示结算界面。

阶段切换由第 4 路 `NetService` 调用 `Game.set_phase(...)` 触发；`Main` 监听
`Game.phase_changed` 按阶段装卸场景。单人模式使用离线 peer，走同一套流程。

## 如何主机 / 加入

> 第 4 路联机骨架已合入，以下为当前实现的流程。

1. **主机**：主菜单选择“创建房间”，填写对外地址（公网 IP/域名，留空自动取局域网 IPv4），
   默认端口 `7777`，生成房间码。
2. **客户端**：主菜单选择“加入房间”，输入房间码或直连“主机 IP:端口”。
3. 大厅内所有玩家选择装配并点“准备”；主机校验全员就绪后开始任务。
4. 任务中拒绝新玩家加入。任务结束后显示结算，主机点击“返回大厅”重置准备状态。
5. 主机离开即会话结束，客户端收到说明并回到主菜单。

**公网联机注意**：需要用户在路由器上开放 UDP 7777 端口，或使用局域网/虚拟局域网。
本切片不含中继、NAT 穿透、匹配与主机迁移。

## 体素世界

- 96（X）× 48（Y）× 96（Z）个方块，边长 1m，区块 16×16×16，种子 `20261219`。
- 所有端用同一确定性算法生成基础地形，主机只同步“改动”，不发送整张地图。
- 中央有容纳 4 台机甲的平坦出生台地；四周有起伏、掩体与通道。
- 至少 4 个玩家出生点、8 个敌人出生点。
- 边界墙与底层基岩不可破坏；`apply_impact_damage(global_pos, radius)` 仅主机生效，
  `radius` 夹在 0.5–3.0m，客户端调用被忽略。
- 地形碰撞体在物理层 1，加入组 `voxel_terrain`；世界根节点加入组 `voxel_world`。

## 已知限制（当前分支状态）

- 第 2/3/4 路模块已合入 `work/part1-world-core`；`Main` 在对应阶段装载真实模块，
  缺失时显示占位提示，不崩溃。
- `src/net/net_service.gd` 已实现，`Game._ready()` 自动挂载为 `Game.net`；离线单机走同一套流程。
- **待第 2 路修复**：机甲出生点。世界契约 `get_player_spawn_points()` 返回 `Transform3D`，
  但 `MechManager._fetch_spawn_points` 只接受 `Vector3`，过滤后为空 → 重试后回退默认出生点。
  `tests/integration/run_net_solo_flow.tscn` 保留该断言（当前失败：机甲在 `(-2.5,0,0)`，
  世界出生点 `(33.5,18,40.5)`，约 57m 偏差），待第 2 路合入出生点修复后转绿，**不删断言换绿灯**。
- **待第 2 路修复**：每物理帧打印 `InputMap action "move_up"/"move_down" doesn't exist`
  （`MechManager._move_wish`），W/S 不生效；`tests/mech` 与 `run_net_solo_flow` 日志同样出现。
  契约输入动作为 `move_forward/move_back/move_left/move_right`，`move_up/move_down` 并非契约项。
- **未做（诚实说明）**：4 机真实联机与真实战斗联调尚未进行。真实 NetService 的单人流程已由
  `run_net_solo_flow.tscn` 覆盖，但多进程 2–4 人大厅 → 任务 → 战斗 → 结算的端到端联机验收
  仍待人工/集成阶段完成。
- 本切片不做 PvP、剧情战役、多张地图、长期养成、自由建造/挖掘、逐方块拼机甲、载具、
  步行出舱、第三人称、手柄/移动平台、Steam、外部美术/音频素材。
- 无中途加入、无重生、无专用服务器、无匹配/中继/NAT 穿透/主机迁移。
- 音效为 P2 可选，当前不引入外部文件，也不阻塞验收。

## 提交规范

- 每个提交做一件事；提交信息说明改了什么、为什么、怎么验证。
- 不提交 `.godot/`、导出物、用户数据、临时文件（见 `.gitignore`）。
