# GMAE Route 1 Handoff (for the next AI)

Repo: `D:\user\Desktop\DEMO\GMAE`
Branch: `work/part1-world-core`
Engine: Godot 4.8.stable (`D:\user\Desktop\DEMO\tools\godot-4.8\Godot_v4.8-stable_win64_console.exe`)
Tag: `v0.1.0` (points at HEAD `8fc80b5`)
Proxy for git: `$env:HTTPS_PROXY="http://127.0.0.1:7897"`

## 1. Done

- P0-1 public baseline (`src/core/game.gd`, `src/core/main.gd`, `scenes/main.tscn`).
- P0-2 voxel world (`src/world/voxel_world.gd`, `src/world/voxel_chunk.gd`), Godot 4.8 API fixed.
- All four routes merged: route 4 (`src/net`, `src/ui`), route 2 (`src/mech`), route 3 (`src/enemies`, `src/mission`).
- README + `tests/integration/checklist.md` updated; tag `v0.1.0` pushed.
- Second-machine prompt written: `PROMPT_PART1_HANDOFF.md`, `TASKS_PART1.md`.

## 2. Verified green (headless, exit 0, no SCRIPT ERROR)

```powershell
$exe="D:\user\Desktop\DEMO\tools\godot-4.8\Godot_v4.8-stable_win64_console.exe"
& $exe --headless --path . --import
& $exe --headless --path . res://tests/core/run_core_tests.tscn
& $exe --headless --path . res://tests/world/run_world_tests.tscn
& $exe --headless --path . res://tests/integration/run_integration_smoke.tscn
& $exe --headless --path . res://tests/enemies/run_enemy_tests.tscn   # 177 passed
& $exe --headless --path . res://tests/mission/run_mission_tests.tscn # 93 passed
& $exe --headless --path . res://tests/net/run_net_tests.tscn         # 116 PASS
```

Output must be redirected to a file and read back (pipes swallow output). If a script fails to compile, Godot hangs instead of exiting, so always use a timeout/kill.

## 3. One known failure (route 4, headless-only)

`tests/ui/run_ui_tests.tscn`: 2 of 233 checks fail. Both are 108p layout asserts: `get_window().size = Vector2i(1920,1080)` is not applied in headless, so the UI stays 1280x720. This is a route-4 test assumption issue, not a gameplay defect. Delegated to route 4.

## 4. Open integration finding (needs route 3 + route 4 coordination)

Single-player end-to-end probe (temporary, now deleted) found: in MISSION, `EnemyManager` is loaded, but `is_host()` returns false, `MissionState` is null, and no enemies spawn.

Root cause: `net_service._mode` starts at `Mode.NONE`. Route 3's `_determine_host()` sees `Game.net != null` (route 4 now always provides it) and calls `net.is_host()`, which returns false while `_mode == NONE`. So the mission manager treats solo play as a client and never builds `MissionState` or spawns waves.

Route 3 contract note: `Game.net == null` used to mean "solo host". That assumption no longer holds after route 4 is merged.

Resolution options (route 3 + route 4 to agree):
- Route 4: set `_mode = Mode.SOLO` on startup (or have `is_host()` treat `NONE` as solo host).
- Route 3: treat `Game.net == null` OR `net.is_solo()`/`net.is_host()` as host, and require an explicit `start_solo()`/`host_game()` call before MISSION.

I did not change route 3 or route 4 files (boundary). Recorded here for the next AI / coordinator.

## 5. Next tasks

1. Fix the `tests/ui` headless 108p asserts (route 4).
2. Resolve the solo-host detection above (route 3 + route 4), then re-run the full suite.
3. Re-run the end-to-end single-player probe after the fix; confirm enemies spawn and mission can finish.
4. Final: re-tag if needed, report.

## 6. Godot 4.8 API facts (measured on this machine)

- No `HemisphereLight3D`; point light is `OmniLight3D`.
- `PackedByteArray` has no `get_u8`/`set_u8`: use `set(i,v)`/`get(i)`. Index access reads out of bounds.
- `SurfaceTool`: `begin`/`add_vertex`/`add_index`/`generate_normals`/`commit` only.
- `StaticBody3D` has no `shape`: use a `CollisionShape3D` child; `ConcavePolygonShape3D.set_faces()`.
- `MeshInstance3D` uses `material_override`; `StandardMaterial3D` uses `albedo_color`/`metallic`.
- Group check is `is_in_group()`; `Label` alignment is `horizontal_alignment`.
- Variant inference warnings are errors: always annotate `var x: Type = ...`.
- `SceneTree`/`Window` do not expose `get_nodes()`; walk `get_children()` recursively.
- `Node.is_class()` matches native classes only, not script `class_name`; match by node name or `n is ClassName`.
