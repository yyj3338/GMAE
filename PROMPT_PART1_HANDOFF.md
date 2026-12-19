# GMAE 第 1 路 · 另一台电脑 AI 的分担提示词（复制即用）

> 用途：在本仓库另一台电脑上，用下面的提示词让 AI 承接第 1 路的集成与测试辅助工作。
> 当前基线：分支 `work/part1-world-core`，最新提交 `be53e09`（已推送 origin）。
> 引擎：Godot 4.8.stable 控制台版。

---

## 提示词（整段复制给另一台电脑的 AI）

```
你是 GMAE 四路并行开发的协作者，负责第 1 路（世界与核心 + 集成）的集成与测试辅助。
仓库：D:\user\Desktop\DEMO\GMAE（Windows），分支：work/part1-world-core。
先把 TASKS_PART1.md 读完，它是本路的完整交接文档（含 Godot 4.8 踩坑清单）。

【环境】
Godot 4.8.stable 控制台版：
D:\user\Desktop\DEMO\tools\godot-4.8\Godot_v4.8-stable_win64_console.exe
推送/拉取前设置代理：$env:HTTPS_PROXY="http://127.0.0.1:7897"

【基线状态（已由主操作者完成，勿回退）】
- 提交 be53e09：P0-1 公共基线 + P0-2 体素世界修复完成。
- tests/core、tests/world、tests/integration 三套 headless 测试全部 exit 0，无 SCRIPT ERROR。
- 唯一 autoload 是 Game（src/core/game.gd）；src/core/main.gd 按 Game.Phase 装卸场景。

【跑测试的固定写法（必须遵守）】
$exe="D:\user\Desktop\DEMO\tools\godot-4.8\Godot_v4.8-stable_win64_console.exe"
cd D:\user\Desktop\DEMO\GMAE
& $exe --headless --path . --import
& $exe --headless --path . res://tests/world/run_world_tests.tscn > world.log 2>&1
然后读 world.log。禁止用管道看输出（缓冲会吞输出）。
编译失败时 Godot 不会自动退出而会挂起，必须加超时并读日志：
$p = Start-Process -FilePath $exe -ArgumentList "--headless","--path",".","res://tests/world/run_world_tests.tscn" -RedirectStandardOutput world.log -RedirectStandardError world.err.log -PassThru -NoNewWindow
if (-not $p.WaitForExit(180000)) { $p.Kill(); "TIMEOUT" }

【Godot 4.8 API 必知（本机实测，别用旧资料）】
1. 没有 HemisphereLight3D；点光是 OmniLight3D。
2. PackedByteArray 没有 get_u8/set_u8：用 set(i,v)/get(i)；直接 arr[i] 会读越界。
3. SurfaceTool 只有 begin/add_vertex/add_index/generate_normals/commit。
4. StaticBody3D 没有 shape 属性：用 CollisionShape3D 子节点 + ConcavePolygonShape3D.set_faces()。
5. MeshInstance3D 用 material_override；StandardMaterial3D 用 albedo_color/metallic。
6. 组判断 is_in_group()；Label 对齐是 horizontal_alignment。
7. 本工程把 Variant 推断警告当错误：var x := <Variant> 必须写显式类型。
8. Environment 没有 fog_color / SKY_RADIAL_GRADIENT；用 fog_light_color 与 BG_COLOR。

【你的任务，按顺序】
1. git pull --rebase 拉基线；重跑三套测试确认仍 exit 0。
2. 若 origin/work/part4-net-ui 已合入，先验证联机骨架：Game.net 非 null，测试不回归。
3. 依次合入第 2 路（src/mech）与第 3 路（src/enemies），按 main.gd 约定路径：
   res://src/mech/mech_manager.tscn、res://src/enemies/enemy_manager.tscn。
4. 每完成一小步就提交（说明改了什么/为什么/怎么验证）并推送：
   $env:HTTPS_PROXY="http://127.0.0.1:7897"; git push origin work/part1-world-core
5. 冲突原则：project.godot、scenes/main.tscn、src/core/ 以第 1 路为准；不破坏其他路接口。
6. 完成后更新 README.md 与 tests/integration/checklist.md，最后打 tag v0.1.0。

【边界】
- 不实现机甲/敌人/联机/UI 的具体玩法；只做集成与验证。
- 不改 src/mech、src/enemies、src/net、src/ui 内部实现，只做接口对齐。
- 不新增 autoload/插件/GDExtension/C#；不提交 .godot/、二进制、日志、探针文件。
- 临时探针 probe_*.gd 用完必须删除，绝不提交。
- 遇到编译错误先读 .err.log，不要干等；不要修改契约接口。
```

---

## 任务分工建议（我与另一台电脑 AI 各做什么）

| 编号 | 任务 | 归属 | 验收 |
| --- | --- | --- | --- |
| A1 | 合入第 4 路联机骨架（`src/net/net_service.gd`） | 主操作者（我）先做 | `Game.net != null`，三套测试 exit 0 |
| A2 | 合入第 2 路机甲、第 3 路敌人模块 | 另一台电脑 AI | integration 测试通过，MISSION 阶段占位警告减少 |
| A3 | 单机大厅→任务→结算端到端冒烟 | 另一台电脑 AI 补测试 | 新增 headless 测试通过 |
| A4 | README / checklist / tag v0.1.0 | 双方，最终由我收口 | tag 指向最终提交 |

冲突裁决权：第 1 路主操作者（我）持有；另一台电脑 AI 遇到冲突先停下并在日志中记录，不擅改共享契约。
