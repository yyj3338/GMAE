# 第 2 路下一任 AI 任务提示词（可直接粘贴）

你是 GMAE 四路并行开发的**第 2 路（机甲 / 驾驶舱 / 装配）**下一任 AI。

- 仓库：`https://github.com/yyj3338/GMAE`
- 你的分支：`work/part2-mech-cockpit`
- 引擎：Godot 4.8.stable（Windows，与你现有环境一致）
- 先读：`docs/integration/STATUS.md`

## 开始前

```text
git fetch origin
git checkout work/part2-mech-cockpit
git merge --ff-only origin/main     # 你的 head fa241fa 已合入 main，应可快进；失败改用 git merge origin/main
git log --oneline -3
```

## 当前集成状态

- 你的 head `fa241fa`（garage + HUD 事件 + tests/mech）已由 lead 合入集成并推送；`origin/main` 四路合一。
- 现有套件全部 exit 0（含 `tests/mech`、`e2e_flow` 111 项、`tests/ui` 235 项、`tests/net` 116 项、`net smoke`）。
- 但 lead 的**真实 NetService solo 流程探针**（`docs/integration/solo_flow_probe.gd`，32 项检查，31 通过）发现，
  现有单元测试没有覆盖到下面这些真实玩法/联机缺陷。按优先级修复。

## 必须修复的问题

### 1. 出生点类型不匹配（阻塞真实玩法）

- 世界 `src/world/voxel_world.gd::get_player_spawn_points(count)` 按契约返回 `Array[Transform3D]`
  （`transform.origin = Vector3(p.x, h + 1.0, p.y)`）。
- 你的 `src/mech/mech_manager.gd::_fetch_spawn_points` 只接受 `typeof(p) == TYPE_VECTOR3`，
  Transform3D 全被丢弃 → 重试 1 秒 → 回退 `_default_spawn_points`。
- 探针实测：机甲在 `(-2.5, 0, 0)`，应在地图出生点 `(33.5, 18, 40.5)`，偏差 57m，机甲在场地外/地下。
- 修复：`_fetch_spawn_points` 同时支持 `Transform3D`（取 `origin`，如需要可保留旋转/朝向）与 `Vector3`；
  `_spawn_players` 用世界出生点；`_default_spawn_points` 仅作真正无世界时的兜底。
- 在 `tests/mech` 增加带 Transform3D 世界的断言：机甲位置等于出生点 origin（容差内）。

### 2. 本地玩家 id 使用了非契约方法（阻塞联机）

- 契约里 NetService 只有 `get_local_id()`，没有 `get_unique_id()`。
- 你现在的代码：
  - `src/mech/mech_manager.gd::_resolve_local_peer_id`：`has_method("get_unique_id")` 失败 → `local_peer_id = 1`；
  - `src/mech/garage/garage_screen.gd::_is_local_player`：`int(id) == 1` 直接返回 true；随后才尝试 `get_unique_id`。
- 后果（真实客户端）：`local_peer_id` 变成 1 → 客户端把主机机甲当作本地拥有（`owned = pid == local_peer_id`）、
  自己的机甲被当远程，`is_authority = local_peer_id == 1` 错为 true（客户端会本地结算护甲/武器）；Garage 读到主机的 loadout。
- 修复：
  - `_resolve_local_peer_id` 改用 `Game.net.get_local_id()`；结果 `<= 0` 时回退 1（兼容无会话/直连阶段测试）。
  - `garage._is_local_player` 改用 `get_local_id()`（`<= 0` 回退 1）与条目 `id` 比较；**删除 `int(id) == 1` 短路**。
  - 不要调用 `get_unique_id`（如果确需 NetService 新增方法，先在报告中提出，由 lead/第 4 路决定）。
- 加测试：假 net 只暴露契约方法（没有 `get_unique_id`），client 场景 `local_id = 2`、roster 为 [host id1, self id2]：
  `local_peer_id == 2`；只有 id2 的机甲 locally_owned；`is_authority == false`；Garage 读取 self 的 loadout 而不是 host 的。
  solo/host（local_id=1）时 `is_authority == true`、id1 机甲 locally_owned。

### 3. W/S 失效 + 日志刷 InputMap 错误（阻塞操控）

- `src/mech/mech_manager.gd::_move_wish` 使用 `Input.is_action_pressed("move_up")` / `"move_down"`，
  但 `project.godot` 没有这两个动作（契约动作是 `move_forward` / `move_back`）。
- 结果：每物理帧报 `InputMap action "move_up"/"move_down" doesn't exist`，W/S 永远不产生移动意图。
  探针日志和 `tests/mech` 日志里都能看到。
- 修复：用 `move_forward`（y -= 1）/`move_back`（y += 1）；保持 x 为 left/right 的方向约定不变。
- 同时把它们统一切到契约动作（推荐）：`jump`（Space 跳跃/飞行上升）、`fly_toggle`（F 边沿切换）、
  `descend`（Ctrl 下降）、`sprint_boost`（Shift）、`fire_right`（鼠标左键→右臂）、`fire_left`（鼠标右键→左臂）、
  `reload`（R）——当前实现用的是 `Input.is_key_pressed(KEY_*)`/`is_mouse_button_pressed`，虽能用但绕过了输入映射；
  至少不要再产生 InputMap 错误，默认键位行为不得改变。注意契约里 `fire_right` 是左键、`fire_left` 是右键。

### 4. `spawn_all` 的 `get_tree()` 隐患

- `src/mech/mech_manager.gd::spawn_all` 的重试循环里 `await get_tree().create_timer(SPAWN_RETRY_INTERVAL).timeout`。
  管理节点在 await 期间被移除/释放时，下一轮 `get_tree()` 为 null → `SCRIPT ERROR`。
- 修复：循环前/await 前/await 后检查 `is_inside_tree()`（或 `is_instance_valid(self)`）；被释放时静默返回，
  不再启动后续重试/生成。第 1 路此前在 E2E 报过 `MechManager.spawn_all` 的 SCRIPT ERROR；修复后复跑 E2E 确认日志无该错误。

### 5. 复核集成

- 探针已验证（修复后不能回归）：真实 solo 下 HUD 通过 `HudFeed` 收到初始状态（`ArmorValue=430 / 430`、`TeamName0=SoloFlow（你）`）、
  Garage 可在 LOBBY 挂载。
- 清理 `tests/mech` 日志里的 InputMap 报错（应为 0）。
- 第 1 路会新增真实流程测试 `tests/integration/run_net_solo_flow`，其中断言机甲出生点在世界出生点原点；
  你的修复合入后应转绿。

## 验证与交付

- 先跑 `tests/mech`；再跑被影响的集成测试/E2E；最后跑全套：
  `core`、`world`、`integration smoke`、`e2e_flow`、`enemies`、`mission`、`mech`、`net/run_net_tests`、
  `net/run_net_smoke`、`ui`。全部 exit 0，日志无 SCRIPT ERROR / InputMap 错误 / RPC 错误
  （`tests/net` 的端口占用负向用例有 1 行预期 ENet ERROR）。
- 输出重定向到文件并加超时。
- 建议手动/半自动验证：在真实 solo 流程中确认机甲站在世界出生点、按 W/S 能前进后退、日志不再刷 InputMap 错误；
  用 client local_id=2 的测试确认所有权/权威判定。
- 完成后 `git push origin work/part2-mech-cockpit`，报告：最后提交哈希、改动文件、测试命令与结果、未决问题。

## 边界

- 不改 `src/net`、`src/ui`、`src/enemies`、`src/mission`、`src/core`；接口只按契约使用
  `get_players()`、`get_local_id()`、`set_loadout()`、`peer_left` 等。
- 不 push main、不 force-push、不移动 tag、不提交 `.godot/`、`*.log`、`*.exe`、临时探针。
- 每完成一小步就提交（消息说明改了什么/为什么/怎么验证）。
