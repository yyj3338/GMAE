# GMAE Route 1 Handoff (for the next AI)

Repo: `D:\user\Desktop\DEMO\GMAE`
Branch: `work/part1-world-core`
Engine: Godot 4.8.stable (`D:\user\Desktop\DEMO\tools\godot-4.8\Godot_v4.8-stable_win64_console.exe`)
Tag: `v0.1.0` (annotated tag object `267ef5f`, targets commit `d3e57f4`; HEAD is `a82ab2a` — see §5 about moving the tag). Note: earlier docs wrongly said `8fc80b5`; that is a later commit, not the tag target.
Proxy for git: `$env:HTTPS_PROXY="http://127.0.0.1:7897"`

## 1. Done (route 1 = world + core + integration)

- P0-1 public baseline (`src/core/game.gd`, `src/core/main.gd`, `scenes/main.tscn`).
- P0-2 voxel world (`src/world/voxel_world.gd`, `src/world/voxel_chunk.gd`), Godot 4.8 API fixed.
- All four routes merged into this branch: route 4 (`src/net`, `src/ui`), route 2 (`src/mech`),
  route 3 (`src/enemies`, `src/mission`).
- `tests/ui` headless 1080p asserts fixed (commit `9efd8bf`: compare against actual viewport).
- End-to-end single-player flow case added: `tests/integration/run_e2e_flow.tscn` (commit `97c8695`).
- `v0.1.0` tag pushed (annotated tag `267ef5f`, targets commit `d3e57f4`; later commits did not move it).

## 2. Verified green (headless, exit 0) — 9 suites, re-checked

```powershell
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
& $exe --headless --path . res://tests/net/run_net_smoke.tscn
& $exe --headless --path . res://tests/ui/run_ui_tests.tscn
```

Latest run: `--import` exit=0 and all 9 suites exit=0. Counts: enemies 177 passed / 0 failed,
mission 93 passed / 0 failed, net 116 checks PASS, UI 235 checks PASS, E2E 111 checks / 0 failed.

Output must be redirected to a file and read back (pipes swallow output). If a script fails to
compile, Godot hangs instead of exiting, so always use a timeout/kill.

## 3. Open issue A — solo-host detection (route 3 + route 4 coordination, NOT route 1)

In MISSION, `EnemyManager` loads but `is_host()` returns false, `MissionState` is null, and no
enemies spawn.

Root cause: `net_service._mode` starts at `Mode.NONE`. Route 3's `_determine_host()` sees
`Game.net != null` (route 4 always provides it) and calls `net.is_host()`, which returns false
while `_mode == NONE`, so the mission manager treats solo play as a client.

Route 3 contract note: `Game.net == null` used to mean "solo host"; that assumption no longer
holds after route 4 is merged.

Resolution options (route 3 + route 4 to agree):
- Route 4: set `_mode = Mode.SOLO` on startup (or have `is_host()` treat `NONE` as solo host).
- Route 3: treat `Game.net == null` OR `net.is_solo()`/`net.is_host()` as host, and require an
  explicit `start_solo()`/`host_game()` call before MISSION.

Route 1 did not change route 3 or route 4 files (boundary). Recorded here for the coordinator.

## 4. Open issue B — E2E SCRIPT ERROR in route 2 (route 2 coordination, NOT route 1)

`tests/integration/run_e2e_flow.tscn` still exits 0 and its 111 assertions all pass, but the run
logs one `SCRIPT ERROR`:

```
ERROR: Parameter "data.tree" is null. at: get_tree (scene/main/node.h:559)
SCRIPT ERROR: Cannot call method 'create_timer' on a null value.
    at: MechManager.spawn_all (res://src/mech/mech_manager.gd:78)
```

`MechManager.spawn_all()` calls `await get_tree().create_timer(...)` during its retry loop, and
`get_tree()` is null at that point. This is route 2's internal implementation; route 1 does not
modify it. Hand off to route 2 to fix, then route 1 re-runs the E2E and confirms no `SCRIPT ERROR`.

## 5. Next tasks

1. Route 2: fix the `MechManager.spawn_all` `get_tree()` null (issue B). Route 1 re-runs E2E.
2. Route 3 + route 4: resolve solo-host detection (issue A). Route 1 re-runs the full suite + E2E.
3. Confirm the 9 suites are all exit 0 with no `SCRIPT ERROR`.
4. Decide whether to move the already-pushed tag `v0.1.0` from commit `d3e57f4` (tag object `267ef5f`) to the final commit
   (this force-updates the pushed tag — needs explicit approval) and/or merge into `main`
   (no force-push of branches).
5. Report.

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

## 7. Boundary

- Do not change routes 2/3/4 internal implementation; only interface alignment and integration.
  Conflicts resolve to `project.godot`, `scenes/main.tscn`, `src/core/` (route 1).
- Do not commit `.godot/`, binaries, logs, or temporary `probe_*.gd` files.
- Commit and push each small step, with a message stating what changed / why / how it was verified.
