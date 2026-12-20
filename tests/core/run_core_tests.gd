## run_core_tests.gd
## 核心契约 headless 测试（第 1 路）。
## 验证 Game 自动加载、默认配装、阶段切换、任务结束信号与 NetService 缺失容错。
extends Node

var _phase_signals := 0
var _mission_signals := 0
var _last_mission_result := ""
var _last_mission_stats: Dictionary = {}
var _failures: Array = []


func _ready() -> void:
	_check(is_instance_valid(Game), "Game 自动加载必须存在")
	_check(Game.phase == Game.Phase.MENU, "初始阶段应为 MENU")
	_test_default_loadout()
	_test_phase_changes()
	_test_mission_finish()
	_test_net_absent()
	if _failures.is_empty():
		print("[core] 全部核心契约测试通过。")
		get_tree().quit(0)
	else:
		print("[core] 测试失败，共 %d 项：" % _failures.size())
		for f in _failures:
			print("  - %s" % f)
		get_tree().quit(1)


func _test_default_loadout() -> void:
	var expected := {
		"torso": "torso_ranger",
		"left_arm": "arm_autocannon",
		"right_arm": "arm_autocannon",
		"legs": "legs_biped",
		"backpack": "pack_thruster",
		"left_shoulder": "shoulder_empty",
		"right_shoulder": "shoulder_empty",
	}
	_check(Game.DEFAULT_LOADOUT == expected, "DEFAULT_LOADOUT 与契约不一致")
	var copy := Game.default_loadout()
	copy["torso"] = "changed"
	_check(Game.DEFAULT_LOADOUT["torso"] == "torso_ranger", "default_loadout() 必须是深拷贝")


func _test_phase_changes() -> void:
	Game.phase_changed.connect(_on_phase_changed)
	Game.set_phase(Game.Phase.LOBBY)
	_check(_phase_signals == 1, "set_phase(LOBBY) 应触发一次 phase_changed")
	_check(Game.phase == Game.Phase.LOBBY, "phase 应变为 LOBBY")
	Game.set_phase(Game.Phase.LOBBY)
	_check(_phase_signals == 1, "重复设置同阶段不应重复触发 phase_changed")
	# 进入 MISSION 应清空上一局结果。
	Game.finish_mission("defeat", {"kills": 0})
	Game.set_phase(Game.Phase.RESULT)
	Game.set_phase(Game.Phase.LOBBY)
	Game.set_phase(Game.Phase.MISSION)
	_check(Game.last_result.is_empty(), "进入 MISSION 应清空 last_result")
	_check(_phase_signals == 4, "阶段切换信号次数应为 4")
	Game.phase_changed.disconnect(_on_phase_changed)


func _test_mission_finish() -> void:
	Game.mission_ended.connect(_on_mission_ended)
	var stats := {"kills": 3, "time_seconds": 12.5, "waves_cleared": 1, "players": {}}
	Game.finish_mission("victory", stats)
	_check(_mission_signals == 1, "finish_mission 应触发一次 mission_ended")
	_check(_last_mission_result == "victory", "mission_ended 应携带 victory")
	_check(_last_mission_stats == stats, "mission_ended 应携带 stats")
	_check(Game.last_result["result"] == "victory", "last_result.result 应为 victory")
	_check(Game.last_result["stats"] == stats, "last_result.stats 应为 stats")
	Game.mission_ended.disconnect(_on_mission_ended)


func _test_net_absent() -> void:
	# 第 4 路 net_service.gd 已合入：Game.net 应被挂载为 Game 的子节点 "Net"。
	# 若文件不存在（其他分支）Game.net 为 null 且不崩溃——两种状态都允许。
	var net_path := "res://src/net/net_service.gd"
	if ResourceLoader.exists(net_path):
		_check(Game.net != null, "net_service.gd 存在时 Game.net 应被挂载")
		_check(Game.net == Game.get_node_or_null("Net"), "Game.net 应为 Game 的子节点 Net")
	else:
		_check(Game.net == null, "net_service.gd 缺失时 Game.net 应为 null")
	_check(Game.world == null, "初始 Game.world 应为 null")


func _on_phase_changed(_phase: int) -> void:
	_phase_signals += 1


func _on_mission_ended(result: String, stats: Dictionary) -> void:
	_mission_signals += 1
	_last_mission_result = result
	_last_mission_stats = stats


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)
