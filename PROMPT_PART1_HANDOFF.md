# GMAE 第 1 路 · 另一台电脑 AI 协助提示词（2025 更新版，复制即用）

> 基线：分支 `work/part1-world-core`，最新提交 `5bcecdf`（已推送 origin）。
> 四路（core/world、mech、enemies、net+ui）已全部合入本分支，主测试套件全绿。
> 引擎：`D:\user\Desktop\DEMO\tools\godot-4.8\Godot_v4.8-stable_win64_console.exe`

---

## 提示词（整段复制给另一台电脑的 AI）

```
你是 GMAE 四路并行开发中第 1 路（世界与核心 + 集成负责人）的助手。
仓库：D:\user\Desktop\DEMO\GMAE（Windows），分支：work/part1-world-core。
先读 PROMPT_PART1_HANDOFF.md 与 TASKS_PART1.md（含 Godot 4.8 踩坑清单与契约）。

【基线状态（已由主操作者完成，勿回退）】
- 提交 5bcecdf：P0-1/P0-2 完成，且已依次合入第 4 路(net+ui)、第 2 路(mech)、
  第 3 路(enemies+mission)。四路代码全部在本分支。
- 当前已通过的测试（headless，exit 0，无 SCRIPT ERROR）：
  * tests/core/run_core_tests.tscn        全部通过
  * tests/world/run_world_tests.tscn      全部通过（构建约 1.3s，108 区块）
  * tests/integration/run_integration_smoke.tscn  全部通过
  * tests/enemies/run_enemy_tests.tscn    177 passed / 0 failed
  * tests/mission/run_mission_tests.tscn  93 passed / 0 failed
  * tests/net/run_net_tests.tscn          116 checks PASS

【唯一已知失败：tests/ui，2 项，纯 headless 环境限制，非功能缺陷】
  FAIL: 1080p 下 MainMenu 应铺满视口，实际 1280x720
  FAIL: 1080p 下 HUD 应铺满视口，实际 1280x720
  原因：run_ui_tests.gd 里 get_window().size = Vector2i(1920,1080) 在 headless
  下不会生效（视口固定 1280x720）。这是第 4 路测试的 headless 假设问题。

【你的任务，按顺序，做完一项提交一项并推送】
1. 【优先】修复 tests/ui 的 2 个 headless 失败：把 1080p 布局断言改为
   「UI 应铺满当前实际视口」而不是硬编码 1920x1080，或让该用例在 headless 下
   改用可生效的视口尺寸。保持「UI 铺满视口」的验证意图不变，不要削弱覆盖。
   验证：tests/ui/run_ui_tests.tscn headless 全绿（0 failed）。
2. 端到端单机流程复核：用 headless 场景依次走 MENU→LOBBY→MISSION→RESULT，
   确认 Main 按阶段装卸、无孤儿节点、无重复节点、占位告警随模块合入而消失。
   如已有 tests/integration 覆盖，补齐或新增一条端到端用例。
3. 输出验证日志到 *.log（不要提交日志/探针文件），并把结论写进
   tests/integration/checklist.md。
4. 不要动：src/core/、src/world/、scenes/main.tscn、project.godot 以第 1 路为准；
   不修改其他路的核心实现，只做测试适配与接口对齐。

【跑测试固定写法（必须遵守）】
$exe="D:\user\Desktop\DEMO\tools\godot-4.8\Godot_v4.8-stable_win64_console.exe"
cd D:\user\Desktop\DEMO\GMAE
& $exe --headless --path . --import
& $exe --headless --path . res://tests/ui/run_ui_tests.tscn > ui.log 2>&1
然后读 ui.log。禁止用管道看输出（缓冲会吞输出）。
编译失败时 Godot 不自动退出会挂起，必须加超时：
$p = Start-Process -FilePath $exe -ArgumentList "--headless","--path",".","res://tests/ui/run_ui_tests.tscn" -RedirectStandardOutput ui.log -RedirectStandardError ui.err.log -PassThru -NoNewWindow
if (-not $p.WaitForExit(180000)) { $p.Kill(); "TIMEOUT" }

【提交与推送】
每完成一项：git commit（说明改了什么/为什么/怎么验证），然后：
$env:HTTPS_PROXY="http://127.0.0.1:7897"; git push origin work/part1-world-core

【Godot 4.8 API 必知（本机实测）】
1. 没有 HemisphereLight3D；点光是 OmniLight3D。
2. PackedByteArray 没有 get_u8/set_u8：用 set(i,v)/get(i)；arr[i] 会读越界。
3. SurfaceTool 只有 begin/add_vertex/add_index/generate_normals/commit。
4. StaticBody3D 没有 shape：用 CollisionShape3D 子节点 + ConcavePolygonShape3D.set_faces()。
5. MeshInstance3D 用 material_override；StandardMaterial3D 用 albedo_color/metallic。
6. 组判断 is_in_group()；Label 对齐 horizontal_alignment。
7. 本工程把 Variant 推断警告当错误：var x := <Variant> 必须显式写类型。
8. Environment 没有 fog_color / SKY_RADIAL_GRADIENT；用 fog_light_color 与 BG_COLOR。

【边界】
- 不实现机甲/敌人/联机/UI 的新玩法，只做集成、测试适配与验证。
- 不新增 autoload/插件/GDExtension/C#；不提交 .godot/、二进制、日志、探针文件。
- 临时探针 probe_*.gd 用完删除，绝不提交。
```

---

## 分工（主操作者 + 另一台电脑 AI）

| 任务 | 归属 | 验收 |
| --- | --- | --- |
| 修 tests/ui 的 2 个 headless 布局失败 | 另一台电脑 AI | tests/ui headless 0 failed |
| 端到端单机流程复核 + 补集成用例 | 另一台电脑 AI | 新增/扩展集成用例通过 |
| 更新 tests/integration/checklist.md | 另一台电脑 AI 记录，主操作者收口 | 与实际一致 |
| README 更新、tag v0.1.0、最终交付报告 | 主操作者（我） | tag 指向最终提交 |

冲突裁决权：第 1 路主操作者持有；另一台电脑 AI 遇冲突先记录、不擅改共享契约。
