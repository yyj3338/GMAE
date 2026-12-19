# GMAE 第 1 路 · 任务拆分与另一台电脑 AI 协助说明

> 仓库：`D:\user\Desktop\DEMO\GMAE`
> 分支：`work/part1-world-core`
> 最近已推送提交：`d40bde4eddf28480342804984f6bb5068903e3e1`（P0-2 修复，全部测试通过）
> 引擎：Godot 4.8.stable（`D:\user\Desktop\DEMO\tools\godot-4.8\Godot_v4.8-stable_win64_console.exe`）

## 一、当前状态（已完成，可直接依赖）

| 项 | 路径 | 状态 |
| --- | --- | --- |
| 唯一 autoload `Game` | `src/core/game.gd` | 完成，`Game.Phase`(MENU/LOBBY/MISSION/RESULT)、信号族、`Game.net` 自动挂载 |
| 主流程编排 | `src/core/main.gd` | 完成，按阶段装卸世界/机甲/敌人/HUD，缺模块占位不崩 |
| 体素世界 | `src/world/voxel_world.gd` | 完成，96×48×96、种子 20261219、108 区块、网格+碰撞、球形破坏、出生点 |
| 区块 | `src/world/voxel_chunk.gd` | 完成，SurfaceTool 网格 + CollisionShape3D 凹面碰撞 |
| 主场景 | `scenes/main.tscn` | 完成，含 UILayer/UIRoot |
| 无头测试 | `tests/core`、`tests/world`、`tests/integration` | **三套全部通过** |

### 已验证命令（全部 exit 0，无 SCRIPT ERROR）

```powershell
$exe="D:\user\Desktop\DEMO\tools\godot-4.8\Godot_v4.8-stable_win64_console.exe"
& $exe --headless --path D:\user\Desktop\DEMO\GMAE --import
& $exe --headless --path D:\user\Desktop\DEMO\GMAE res://tests/core/run_core_tests.tscn
& $exe --headless --path D:\user\Desktop\DEMO\GMAE res://tests/world/run_world_tests.tscn
& $exe --headless --path D:\user\Desktop\DEMO\GMAE res://tests/integration/run_integration_smoke.tscn
```

**运行要点（务必遵守）**：输出必须重定向到文件再读（`> x.log 2>&1`），管道缓冲会吞输出；
编译失败时 Godot 不会自动退出而会挂起，务必用超时/杀进程（示例见文末）。

## 二、Godot 4.8 关键 API 事实（踩过的坑，别再踩）

这些都与常见 Godot 3.x / 早期 4.x 资料不同，是本机 4.8 的真实行为：

1. `Environment` 没有 `SKY_RADIAL_GRADIENT`、`fog_color`、`AMBIENT_SOURCE_SKY_COLOR`。
   可用：`background_mode=Environment.BG_COLOR`、`background_color`、`ambient_light_source=Environment.AMBIENT_SOURCE_COLOR`、
   `ambient_light_color/energy`、`fog_enabled`、`fog_light_color`、`fog_light_energy`、`fog_density`。
2. 没有 `HemisphereLight3D`，点光类名是 **`OmniLight3D`**（不是 `PointLight3D`）。
3. `PackedByteArray` 没有 `get_u8()` / `set_u8()`。用 **`arr.set(i, v)` / `arr.get(i)`**。
   直接 `arr[i]` 索引在 4.8 里会读到越界值（曾导致整张占用表全 0）。
4. `SurfaceTool` 只有 `begin(Mesh.PRIMITIVE_TRIANGLES)` / `add_vertex` / `add_index` /
   `generate_normals` / `commit(mesh)`。**没有** `get_vertex_count`、`add_triangle`、`update_normals`。
5. `StaticBody3D` / `CollisionObject3D` **没有 `shape` 属性**。用 `CollisionShape3D` 子节点承载
   `shape`；三角网格碰撞用 `ConcavePolygonShape3D.set_faces(PackedVector3Array)`（不是 `.data`）。
6. `MeshInstance3D` 没有 `material` 属性：用 `material_override`。
7. `StandardMaterial3D` 用 `albedo_color`、`metallic`（不是 `albedo` / `metalness` / `vertex_color_mix`）。
8. 节点组判断是 `is_in_group()`，不是 `has_group()`。
9. 该工程启用“把警告当错误”：`var x := <Variant表达式>` 会直接编译失败，必须显式标注类型
   （如 `var r: float = clamp(...)`、`var x: float = ...`）。
10. `Label` 的对齐属性是 `horizontal_alignment`，不是 `alignment`。

## 三、待办任务拆分（按优先级，供另一台电脑 AI 承担）

### T1（高）· 集成前置：合并第 4 路联机骨架
- 目标：把 `origin/work/part4-net-ui` 的 `src/net/net_service.gd` 合入 `work/part1-world-core`，
  确认 `Game.net` 非 null 且不破坏现有测试。
- 验收：三套测试仍 exit 0；`Game.net != null`；`Data/NetService` 挂载到 `Game` 子节点 `Net`。
- 注意：`project.godot`、`scenes/main.tscn`、`src/core/` 以第 1 路为准，冲突由第 1 路裁决；
  但不要删改第 4 路在 `src/net`、`src/ui` 的既有接口。
- 完成后重跑 `--import` 注册新 class_name。

### T2（高）· 集成：第 2 路机甲与第 3 路敌人
- 目标：按 `Main` 的约定路径合入：
  - `res://src/mech/mech_manager.tscn`
  - `res://src/enemies/enemy_manager.tscn`
- 验收：`tests/integration/run_integration_smoke.tscn` 通过，且 MISSION 阶段不再出现占位 Label
  警告（或仅剩无关警告）；连续两轮 MISSION→RESULT 无孤儿节点。

### T3（中）· 端到端单机流程冒烟
- 目标：MENU→LOBBY→MISSION→RESULT 全流程跑通；补写/扩展 `tests/integration` 覆盖该路径。
- 验收：新增测试可 headless 通过；截图/日志无报错。

### T4（中）· 文档与交付
- 目标：更新 `README.md`；补 `tests/integration/checklist.md`；打 tag `v0.1.0`。
- 验收：tag 指向最终合并提交；README 与 checklist 与实际一致。

## 四、给另一台电脑 AI 的提示词（可直接粘贴）

```text
你是 GMAE 四路并行开发的协作者，负责第 1 路（世界与核心 + 集成）的收尾与集成测试辅助。
仓库：D:\user\Desktop\DEMO\GMAE（Windows），分支：work/part1-world-core。

【环境】
Godot 4.8.stable 控制台版：
D:\user\Desktop\DEMO\tools\godot-4.8\Godot_v4.8-stable_win64_console.exe
网络不稳定，git push/pull 前设置：$env:HTTPS_PROXY="http://127.0.0.1:7897"

【现状（已由上一轮完成，勿回退）】
- P0-1 公共基线、P0-2 体素世界已完成并推送，提交 d40bde4。
- tests/core、tests/world、tests/integration 三套 headless 测试全部通过（exit 0，无 SCRIPT ERROR）。
- src/core/game.gd 是唯一 autoload Game；src/core/main.gd 按 Game.Phase 装卸场景。

【跑测试的固定写法（必须遵守）】
$exe="D:\user\Desktop\DEMO\tools\godot-4.8\Godot_v4.8-stable_win64_console.exe"
cd D:\user\Desktop\DEMO\GMAE
& $exe --headless --path . --import
& $exe --headless --path . res://tests/world/run_world_tests.tscn > world.log 2>&1
然后读 world.log，不要用管道看输出（会被缓冲吞掉）。
编译失败时 Godot 不会自动退出而会挂起，务必加超时：
$p = Start-Process -FilePath $exe -ArgumentList "--headless","--path",".","res://tests/world/run_world_tests.tscn" -RedirectStandardOutput world.log -RedirectStandardError world.err.log -PassThru -NoNewWindow
if (-not $p.WaitForExit(180000)) { $p.Kill(); "TIMEOUT" }

【Godot 4.8 API 必知（本机实测）】
1. 没有 HemisphereLight3D；点光是 OmniLight3D。
2. PackedByteArray 没有 get_u8/set_u8：用 set(i,v)/get(i)；直接 arr[i] 会读越界。
3. SurfaceTool 只有 begin/add_vertex/add_index/generate_normals/commit；没有 get_vertex_count、
   add_triangle、update_normals。
4. StaticBody3D 没有 shape 属性：用 CollisionShape3D 子节点；ConcavePolygonShape3D 用 set_faces()。
5. MeshInstance3D 用 material_override；StandardMaterial3D 用 albedo_color/metallic。
6. 组判断是 is_in_group()。Label 对齐是 horizontal_alignment。
7. 本工程把“Variant 推断”警告当错误：var x := <Variant> 必须写显式类型。

【你的任务，按顺序】
1. 先拉取并确认基线：git pull --rebase；重跑三套测试确认仍 exit 0。
2. 若 origin/work/part4-net-ui 已合入，优先验证联机骨架：Game.net 非 null，测试不回归。
3. 依次合入第 2 路（src/mech）与第 3 路（src/enemies）模块，按 Main 约定路径：
   src/mech/mech_manager.tscn、src/enemies/enemy_manager.tscn。
4. 每完成一小步就提交（提交信息说明改了什么/为什么/怎么验证），并推送：
   $env:HTTPS_PROXY="http://127.0.0.1:7897"; git push origin work/part1-world-core
5. 解决冲突原则：project.godot、scenes/main.tscn、src/core/ 以第 1 路为准；不破坏其他路接口。
6. 完成后更新 README.md 与 tests/integration/checklist.md，打 tag v0.1.0。

【边界】
- 不实现机甲/敌人/联机/UI 的具体玩法；只做集成与验证。
- 不改其他三路目录（src/mech、src/enemies、src/net、src/ui）的内部实现，只做接口对齐。
- 不新增 autoload/插件/GDExtension/C#；不提交 .godot/、二进制、日志、探针文件。
- 临时探针（probe_*.gd）用完必须删除，不能提交。
```

## 五、已知问题与需协调者处理事项

1. `Main` 的占位警告在缺模块时会大量输出（预期行为，模块合入后消失）。
2. 集成测试对“缺模块占位”有依赖（`_count_placeholder_or_module` 等）；第 2/3/4 路合入后需同步更新。
3. `tests/world` 的 `set_block`/`apply_impact_remote` 测试点已迁到 (60,16,60) 与 (62,15,62)，
   避开前面测试挖出的坑；后续若改地形高度算法需复核这些点仍为实心。
4. 需要协调者确认：第 4 路的 `net_service.gd` 何时合入、第 2/3 路模块的 `.tscn` 确切路径是否如契约所述。
