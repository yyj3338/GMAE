## run_e2e_flow.gd
## 端到端单机流程集成测试（第 1 路，headless）。
## 用 headless 场景依次走 MENU → LOBBY → MISSION → RESULT，验证：
##   1. Main 按阶段装卸模块（各阶段仅存在该阶段应有的模块节点）；
##   2. 无孤儿节点（离开 MISSION 后世界/机甲/敌人/HUD 全部释放）；
##   3. 无重复节点（同一模块不会累积或重复创建）；
##   4. 已合入模块（world/mech/enemies/hud/menu/lobby/result）不再出现缺模块占位告警。
## 说明：LOBBY 侧 garage_screen.tscn 属第 2 路未合入资源，占位仍会提示，
##      本测试不将其判为失败，但会打印出来以便追踪（不削弱对已合入模块的覆盖）。
extends Node

const MAIN_SCENE := "res://scenes/main.tscn"
## 已合入的模块场景，出现对应缺模块占位即为失败。
const MERGED_PATHS := [
	"src/world/voxel_world.tscn",
	"src/mech/mech_manager.tscn",
	"src/enemies/enemy_manager.tscn",
	"src/ui/hud.tscn",
	"src/ui/main_menu.tscn",
	"src/ui/lobby_panel.tscn",
	"src/ui/result_screen.tscn",
]

var _main: Node = null
var _failures: Array = []
var _checks := 0


func _ready() -> void:
	_main = load(MAIN_SCENE).instantiate()
	add_child(_main)
	await get_tree().process_frame
	await get_tree().process_frame
	await _test_full_flow()
	if _failures.is_empty():
		print("[e2e] 端到端单机流程测试通过：%d 项检查。" % _checks)
		get_tree().quit(0)
	else:
		print("[e2e] 端到端单机流程测试失败，共 %d 项：" % _failures.size())
		for f in _failures:
			print("  - %s" % f)
		get_tree().quit(1)


func _collect(base: Node, out: Array[Node]) -> void:
	for c in base.get_children():
		out.append(c)
		_collect(c, out)


func _nodes() -> Array[Node]:
	var out: Array[Node] = []
	_collect(_main, out)
	return out


## 统计整棵 Main 子树中指定名字的节点数量。
func _count_named(name: String) -> int:
	var count := 0
	for n in _nodes():
		if n.name == name:
			count += 1
	return count


## 统计文本包含指定路径的占位 Label 数量。
func _count_placeholder_for(needle: String) -> int:
	var count := 0
	for n in _nodes():
		if n is Label and str(n.text).contains(needle):
			count += 1
	return count


func _test_full_flow() -> void:
	await _phase("MENU", Game.Phase.MENU, _check_menu)
	await _phase("LOBBY", Game.Phase.LOBBY, _check_lobby)
	await _phase("MISSION", Game.Phase.MISSION, _check_mission)
	await _phase("RESULT", Game.Phase.RESULT, _check_result)
	# 再走一轮，确认无累积（孤儿/重复）。
	await _phase("LOBBY", Game.Phase.LOBBY, _check_lobby)
	await _phase("MISSION", Game.Phase.MISSION, _check_mission)
	await _phase("RESULT", Game.Phase.RESULT, _check_result)


## 切换阶段并等待 Main 的异步装载完成。
func _phase(label: String, phase: int, check: Callable) -> void:
	Game.set_phase(phase)
	for _i in 6:
		await get_tree().process_frame
	check.call()
	_print_state(label)


func _check_menu() -> void:
	_check(Game.phase == Game.Phase.MENU, "MENU 阶段 Game.phase 应为 MENU")
	_check(Game.world == null, "MENU 阶段 Game.world 应为空")
	_check(_count_named("UILayer") == 1, "MENU 应只有 1 个 UILayer，实际 %d" % _count_named("UILayer"))
	_check(_count_named("MainMenu") == 1, "MENU 应恰好 1 个 MainMenu，实际 %d" % _count_named("MainMenu"))
	_check(_count_named("VoxelWorld") == 0, "MENU 不应残留世界节点，实际 %d" % _count_named("VoxelWorld"))
	_check(_count_named("MechManager") == 0, "MENU 不应残留机甲节点，实际 %d" % _count_named("MechManager"))
	_check(_count_named("EnemyManager") == 0, "MENU 不应残留敌人节点，实际 %d" % _count_named("EnemyManager"))
	_check(_count_named("HUD") == 0, "MENU 不应残留 HUD，实际 %d" % _count_named("HUD"))
	_check(_count_named("LobbyRoot") == 0, "MENU 不应残留 LobbyRoot，实际 %d" % _count_named("LobbyRoot"))
	_check(_count_named("ResultScreen") == 0, "MENU 不应残留 ResultScreen，实际 %d" % _count_named("ResultScreen"))
	_check_no_merged_placeholder()


func _check_lobby() -> void:
	_check(Game.phase == Game.Phase.LOBBY, "LOBBY 阶段 Game.phase 应为 LOBBY")
	_check(Game.world == null, "LOBBY 阶段 Game.world 应为空")
	_check(_count_named("UILayer") == 1, "LOBBY 应只有 1 个 UILayer，实际 %d" % _count_named("UILayer"))
	_check(_count_named("LobbyRoot") == 1, "LOBBY 应恰好 1 个 LobbyRoot，实际 %d" % _count_named("LobbyRoot"))
	_check(_count_named("LobbyPanel") == 1, "LOBBY 应恰好 1 个 LobbyPanel，实际 %d" % _count_named("LobbyPanel"))
	_check(_count_named("MainMenu") == 0, "LOBBY 不应残留 MainMenu，实际 %d" % _count_named("MainMenu"))
	_check(_count_named("ResultScreen") == 0, "LOBBY 不应残留 ResultScreen，实际 %d" % _count_named("ResultScreen"))
	_check(_count_named("VoxelWorld") == 0, "LOBBY 不应残留世界节点，实际 %d" % _count_named("VoxelWorld"))
	_check(_count_named("MechManager") == 0, "LOBBY 不应残留机甲节点，实际 %d" % _count_named("MechManager"))
	_check(_count_named("EnemyManager") == 0, "LOBBY 不应残留敌人节点，实际 %d" % _count_named("EnemyManager"))
	_check(_count_named("HUD") == 0, "LOBBY 不应残留 HUD，实际 %d" % _count_named("HUD"))
	_check_no_merged_placeholder()
	# 已知缺口：第 2 路 garage_screen.tscn 未合入，占位仅在此处出现，作为信息记录。
	var garage := _count_placeholder_for("garage_screen.tscn")
	if garage > 0:
		print("[e2e] 已知缺口：LOBBY 存在 garage_screen.tscn 占位 %d 个（第 2 路资源未合入）。" % garage)


func _check_mission() -> void:
	_check(Game.phase == Game.Phase.MISSION, "MISSION 阶段 Game.phase 应为 MISSION")
	_check(is_instance_valid(Game.world), "MISSION 阶段 Game.world 应存在")
	_check(Game.world != null and Game.world.is_built(), "MISSION 阶段世界应完成构建")
	_check(Game.world != null and Game.world.get_parent() == _main, "世界应挂在 Main 下")
	_check(_count_named("VoxelWorld") == 1, "MISSION 应恰好 1 个世界节点，实际 %d" % _count_named("VoxelWorld"))
	_check(_count_named("MechManager") == 1, "MISSION 应恰好 1 个机甲管理器，实际 %d" % _count_named("MechManager"))
	_check(_count_named("EnemyManager") == 1, "MISSION 应恰好 1 个敌人管理器，实际 %d" % _count_named("EnemyManager"))
	_check(_count_named("HUD") == 1, "MISSION 应恰好 1 个 HUD，实际 %d" % _count_named("HUD"))
	_check(_count_named("LobbyRoot") == 0, "MISSION 不应残留 LobbyRoot，实际 %d" % _count_named("LobbyRoot"))
	_check(_count_named("MainMenu") == 0, "MISSION 不应残留 MainMenu，实际 %d" % _count_named("MainMenu"))
	_check(_count_named("ResultScreen") == 0, "MISSION 不应残留 ResultScreen，实际 %d" % _count_named("ResultScreen"))
	# 四路模块全部合入，MISSION 不应再有任何缺模块占位。
	_check(_count_placeholder_for("缺少模块") == 0, "MISSION 不应有缺模块占位，实际 %d" % _count_placeholder_for("缺少模块"))


func _check_result() -> void:
	_check(Game.phase == Game.Phase.RESULT, "RESULT 阶段 Game.phase 应为 RESULT")
	_check(Game.world == null, "RESULT 阶段 Game.world 应清空")
	_check(_count_named("UILayer") == 1, "RESULT 应只有 1 个 UILayer，实际 %d" % _count_named("UILayer"))
	_check(_count_named("ResultScreen") == 1, "RESULT 应恰好 1 个 ResultScreen，实际 %d" % _count_named("ResultScreen"))
	_check(_count_named("VoxelWorld") == 0, "RESULT 不应残留世界节点，实际 %d" % _count_named("VoxelWorld"))
	_check(_count_named("MechManager") == 0, "RESULT 不应残留机甲节点，实际 %d" % _count_named("MechManager"))
	_check(_count_named("EnemyManager") == 0, "RESULT 不应残留敌人节点，实际 %d" % _count_named("EnemyManager"))
	_check(_count_named("HUD") == 0, "RESULT 不应残留 HUD，实际 %d" % _count_named("HUD"))
	_check(_count_named("LobbyRoot") == 0, "RESULT 不应残留 LobbyRoot，实际 %d" % _count_named("LobbyRoot"))
	_check(_count_named("MainMenu") == 0, "RESULT 不应残留 MainMenu，实际 %d" % _count_named("MainMenu"))
	_check_no_merged_placeholder()


## 已合入模块不应出现缺模块占位；同时报告其他占位（如已知的 garage）。
func _check_no_merged_placeholder() -> void:
	for path in MERGED_PATHS:
		var n := _count_placeholder_for(path)
		_check(n == 0, "不应出现缺模块占位：%s（实际 %d）" % [path, n])
	var any_other := 0
	for n in _nodes():
		if n is Label and str(n.text).contains("缺少模块"):
			any_other += 1
	if any_other > 0:
		print("[e2e] 信息：当前阶段另有 %d 个缺模块占位（非已合入模块）。" % any_other)


func _print_state(label: String) -> void:
	print("[e2e] 阶段 %-7s 节点总数=%d world=%s" % [label, _nodes().size(), str(Game.world)])


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(message)
