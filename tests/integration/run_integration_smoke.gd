## run_integration_smoke.gd
## 集成冒烟 headless 测试（第 1 路）。
## 验证 Main 按阶段装卸模块、可连续两次进入/退出任务而不产生孤儿/重复节点。
## 第 2/3/4 路模块缺失时以占位运行，不崩溃。
extends Node

var _main: Node = null
var _failures: Array = []


func _ready() -> void:
	_main = load("res://scenes/main.tscn").instantiate()
	add_child(_main)
	await get_tree().process_frame
	await get_tree().process_frame
	_test_lobby()
	_test_mission_cycle_twice()
	if _failures.is_empty():
		print("[integration] 集成冒烟测试通过。")
		get_tree().quit(0)
	else:
		print("[integration] 测试失败，共 %d 项：" % _failures.size())
		for f in _failures:
			print("  - %s" % f)
		get_tree().quit(1)


func _count_world_nodes() -> int:
	var count := 0
	for node in get_tree().get_nodes():
		if node.name == "VoxelWorld":
			count += 1
	return count


func _count_placeholder_or_module(label: String) -> int:
	var count := 0
	for node in _main.get_tree().get_nodes():
		if node is Label and node.text.begins_with(label):
			count += 1
	return count


func _test_lobby() -> void:
	Game.set_phase(Game.Phase.LOBBY)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(Game.phase == Game.Phase.LOBBY, "阶段应为 LOBBY")
	# 大厅应有一个 HBoxContainer（含占位或真实模块）。
	var has_lobby_root := false
	for node in _main.get_tree().get_nodes():
		if node is HBoxContainer and node.name == "LobbyRoot":
			has_lobby_root = true
	_check(has_lobby_root, "LOBBY 应创建 HBoxContainer 布局")


func _test_mission_cycle_twice() -> void:
	for round in range(2):
		Game.set_phase(Game.Phase.MISSION)
		await get_tree().process_frame
		await get_tree().process_frame
		await get_tree().process_frame
		await get_tree().process_frame
		_check(Game.phase == Game.Phase.MISSION, "第 %d 轮应为 MISSION" % round)
		_check(is_instance_valid(Game.world), "第 %d 轮 Game.world 应存在" % round)
		_check(Game.world != null and Game.world.is_built(), "第 %d 轮世界应完成构建" % round)
		_check(_count_world_nodes() == 1, "第 %d 轮应恰好 1 个世界节点，实际 %d" % [round, _count_world_nodes()])
		Game.set_phase(Game.Phase.RESULT)
		await get_tree().process_frame
		await get_tree().process_frame
		_check(Game.phase == Game.Phase.RESULT, "第 %d 轮应切换到 RESULT" % round)
		_check(Game.world == null, "第 %d 轮离开任务后 Game.world 应清空" % round)
		_check(_count_world_nodes() == 0, "第 %d 轮应无残留世界节点，实际 %d" % [round, _count_world_nodes()])
	# 回到 LOBBY 后再退出，确认无累积。
	Game.set_phase(Game.Phase.LOBBY)
	await get_tree().process_frame
	_check(_count_world_nodes() == 0, "返回大厅后不应有世界节点残留")


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)
