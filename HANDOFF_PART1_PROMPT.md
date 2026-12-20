# GMAE 第 1 路交接提示词（复制给下一个 AI）

```
你在 GMAE 四路并行开发中接手第 1 路（世界与核心 + 集成）。
仓库：D:\user\Desktop\DEMO\GMAE（Windows）
分支：work/part1-world-core
引擎：D:\user\Desktop\DEMO\tools\godot-4.8\Godot_v4.8-stable_win64_console.exe
代理：$env:HTTPS_PROXY="http://127.0.0.1:7897"
先读 HANDOFF_PART1_NEXT.md、TASKS_PART1.md、tests/integration/checklist.md。

【已完成】
- P0-1 公共基线：src/core/game.gd（唯一 autoload Game）、src/core/main.gd、scenes/main.tscn。
- P0-2 体素世界：src/world/voxel_world.gd、voxel_chunk.gd，已适配 Godot 4.8 API。
- 四路已全部合入本分支：第 4 路 src/net+src/ui、第 2 路 src/mech、第 3 路 src/enemies+src/mission。
- UI headless 2 项失败已由另一 AI 修复（提交 9efd8bf：1080p 断言改为铺满实际视口）。
- 新增端到端用例：tests/integration/run_e2e_flow.tscn（提交 97c8695）。
- tag v0.1.0 已打并推送（注意：tag 为注释标签 `267ef5f`，指向提交 `d3e57f4`，后续提交未移动 tag；早前文档记的 `8fc80b5` 有误）。

【测试命令（必须重定向输出，管道会吞输出；编译失败会挂起，须加超时）】
$exe="D:\user\Desktop\DEMO\tools\godot-4.8\Godot_v4.8-stable_win64_console.exe"
cd D:\user\Desktop\DEMO\GMAE
& $exe --headless --path . --import
& $exe --headless --path . res://tests/core/run_core_tests.tscn
& $exe --headless --path . res://tests/world/run_world_tests.tscn
& $exe --headless --path . res://tests/integration/run_integration_smoke.tscn
& $exe --headless --path . res://tests/integration/run_e2e_flow.tscn
& $exe --headless --path . res://tests/enemies/run_enemy_tests.tscn
& $exe --headless --path . res://tests/mission/run_mission_tests.tscn
& $exe --headless --path . res://tests/net/run_net_tests.tscn
& $exe --headless --path . res://tests/ui/run_ui_tests.tscn

超时模板：
$p = Start-Process -FilePath $exe -ArgumentList "--headless","--path",".","res://tests/world/run_world_tests.tscn" -RedirectStandardOutput world.log -RedirectStandardError world.err.log -PassThru -NoNewWindow
if (-not $p.WaitForExit(180000)) { $p.Kill(); "TIMEOUT" }

【待解决：单机主机判定缺陷（第 3/4 路接口，需协调）】
现象：单机 MISSION 下 EnemyManager 加载成功，但 is_host() 返回 false，
MissionState 为 null，不刷怪。
根因：net_service._mode 初始为 Mode.NONE；第 3 路 _determine_host() 在看到
Game.net != null 时调用 net.is_host()，NONE 状态下返回 false，于是把单机当客户端。
解法（二选一，需第 3/4 路负责人确认）：
- 第 4 路：启动时置 _mode=Mode.SOLO（或 is_host() 把 NONE 当单机主机）。
- 第 3 路：把 Game.net==null 或 net.is_solo()/is_host() 视为主机，
  并要求进入 MISSION 前显式调用 start_solo()/host_game()。

【下一步】
1. 确认以上 9 个测试套件当前是否全绿（尤其 E2E 与 UI）。
2. 解决 solo-host 判定后重跑全部测试 + E2E。
3. 更新 tests/integration/checklist.md，必要时移动 tag 到最新提交。

【Godot 4.8 实测 API 坑】
- 无 HemisphereLight3D；点光是 OmniLight3D。
- PackedByteArray 无 get_u8/set_u8：用 set(i,v)/get(i)；直接下标会越界。
- SurfaceTool 只有 begin/add_vertex/add_index/generate_normals/commit。
- StaticBody3D 无 shape：用 CollisionShape3D 子节点 + ConcavePolygonShape3D.set_faces()。
- MeshInstance3D 用 material_override；StandardMaterial3D 用 albedo_color/metallic。
- 组判断 is_in_group()；Label 对齐 horizontal_alignment。
- Variant 推断警告当错误：var x := <Variant> 必须显式写类型。
- Node.is_class() 只匹配原生类，不匹配脚本 class_name；按节点名或 n is ClassName 判断。
- Environment 无 fog_color/SKY_RADIAL_GRADIENT；用 fog_light_color 与 BG_COLOR。

【边界】
- 不改其他三路内部实现，只做接口对齐与集成；冲突以 project.godot、scenes/main.tscn、src/core/ 第 1 路为准。
- 不提交 .godot/、二进制、日志、probe_*.gd 临时文件。
- 每一小步提交并推送，提交信息说明改了什么/为什么/怎么验证。
```
