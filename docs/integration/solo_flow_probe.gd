extends Node
## 参考探针：真实 NetService solo 流程（lead 在本机验证集成用，第 1 路可据此整理为正式测试）。
## MENU → start_solo → LOBBY(+Garage) → request_start_mission → MISSION（真实机甲/敌人/HUD）
## → finish_mission → RESULT → return_to_lobby → LOBBY → leave_game → MENU。

const MAIN_SCENE := "res://scenes/main.tscn"

var _main: Node = null
var _failures: Array = []
var _checks := 0
var _wave_events: Array = []
var _enemy_events: Array = []
var _notices: Array = []


func _ready() -> void:
	_main = load(MAIN_SCENE).instantiate()
	add_child(_main)
	await _frames(3)
	_checks += 1
	_check(Game.phase == Game.Phase.MENU, "initial phase MENU")
	_check(Game.net != null, "Game.net present")
	Game.wave_changed.connect(func(a: int, b: int, c: String) -> void: _wave_events.append([a, b, c]))
	Game.enemy_count_changed.connect(func(a: int, b: int) -> void: _enemy_events.append([a, b]))
	Game.mission_notice.connect(func(t: String, s: int) -> void: _notices.append([t, s]))

	# 1) 单人开始
	var err: Error = Game.net.start_solo({"name": "SoloFlow"})
	_check(err == OK, "start_solo OK (err=%s last_error=%s)" % [error_string(err), str(Game.net.last_error)])
	await _frames(8)
	_check(Game.phase == Game.Phase.LOBBY, "LOBBY after start_solo (phase=%d)" % Game.phase)
	_check(_count("LobbyRoot") == 1, "LobbyRoot exists")
	_check(_count("GarageScreen") >= 1, "GarageScreen exists in lobby")
	_check(_count_placeholders() == 0, "no placeholders in lobby (found %d)" % _count_placeholders())

	# 2) 主机开始任务
	var started: bool = Game.net.request_start_mission()
	_check(started, "request_start_mission true (last_error=%s)" % str(Game.net.last_error))
	await _frames(4)
	_check(Game.phase == Game.Phase.MISSION, "MISSION after request (phase=%d)" % Game.phase)

	var enemy := _find("EnemyManager")
	var mech_mgr := _find("MechManager")
	var hud := _find("HUD")
	_check(enemy != null, "EnemyManager exists")
	_check(mech_mgr != null, "MechManager exists")
	_check(hud != null, "HUD exists")
	if enemy != null:
		_check(enemy.is_host() == true, "EnemyManager._determine_host true in solo")
		_check(enemy.get_state() != null, "EnemyManager MissionState non-null")
		_check(enemy.get_roster_ids().has(1), "EnemyManager roster includes host id 1, got %s" % str(enemy.get_roster_ids()))

	# 3) 本地机甲生成
	var t0 := Time.get_ticks_msec()
	while get_tree().get_nodes_in_group("player_mech").size() < 1 and Time.get_ticks_msec() - t0 < 10000:
		await _frames(1)
	var mechs := get_tree().get_nodes_in_group("player_mech")
	_check(mechs.size() >= 1, "player_mech spawned in solo (got %d after %.1fs)" % [mechs.size(), (Time.get_ticks_msec() - t0) / 1000.0])
	if mechs.size() > 0 and Game.world != null:
		var raw = Game.world.get_player_spawn_points(1)
		if typeof(raw) == TYPE_ARRAY and (raw as Array).size() > 0:
			var first = (raw as Array)[0]
			var expected: Vector3 = first.origin if first is Transform3D else Vector3(first)
			var actual: Vector3 = (mechs[0] as Node3D).global_position
			var d: float = actual.distance_to(expected)
			_check(d < 2.0, "mech spawned near world spawn point (actual=%s expected=%s dist=%.2f)" % [str(actual), str(expected), d])

	# 4) HUD 是否通过 HudFeed 拿到初始状态
	if hud != null:
		var armor_label: Variant = hud.find_child("ArmorValue", true, false)
		if armor_label != null:
			var txt := str(armor_label.get("text"))
			print("[probe] HUD ArmorValue=", txt)
			_check(txt != "— / —" and txt != "<missing>", "HUD got initial armor status via HudFeed (text=%s)" % txt)
		var team_name: Variant = hud.find_child("TeamName0", true, false)
		if team_name != null:
			print("[probe] HUD TeamName0=", str(team_name.get("text")))

	# 5) 第一波敌人生成
	var t1 := Time.get_ticks_msec()
	while get_tree().get_nodes_in_group("enemy").size() < 1 and Time.get_ticks_msec() - t1 < 15000:
		await _frames(1)
	var enemies := get_tree().get_nodes_in_group("enemy")
	_check(enemies.size() >= 1, "enemies spawned in solo (got %d after %.1fs)" % [enemies.size(), (Time.get_ticks_msec() - t1) / 1000.0])
	_check(not _wave_events.is_empty(), "wave_changed emitted (count=%d)" % _wave_events.size())
	_check(not _enemy_events.is_empty(), "enemy_count_changed emitted (count=%d)" % _enemy_events.size())
	print("[probe] waves=", _wave_events, " enemy_events=", _enemy_events, " notices=", _notices)

	# 6) 结束任务 → RESULT（NetService 延迟 0.3s）
	if Game.phase == Game.Phase.MISSION:
		Game.finish_mission("victory", {"kills": 3, "time_seconds": 12.0, "waves_cleared": 1, "players": {1: {"kills": 3, "armor": 80.0}}})
	var t2 := Time.get_ticks_msec()
	while Game.phase != Game.Phase.RESULT and Time.get_ticks_msec() - t2 < 3000:
		await _frames(1)
	_check(Game.phase == Game.Phase.RESULT, "RESULT after finish_mission (phase=%d)" % Game.phase)
	_check(_count("ResultScreen") >= 1, "ResultScreen exists in RESULT")
	_check(_count("EnemyManager") == 0 and _count("MechManager") == 0, "mission nodes freed in RESULT")

	# 7) 返回大厅
	Game.net.return_to_lobby()
	await _frames(8)
	_check(Game.phase == Game.Phase.LOBBY, "LOBBY after return_to_lobby (phase=%d)" % Game.phase)
	_check(_count("LobbyRoot") == 1, "LobbyRoot exists after return")
	_check(_count("GarageScreen") >= 1, "GarageScreen exists after return")
	_check(_count_placeholders() == 0, "no placeholders after return")

	# 8) 离开 → MENU
	Game.net.leave_game()
	await _frames(8)
	_check(Game.phase == Game.Phase.MENU, "MENU after leave_game (phase=%d)" % Game.phase)
	_check(_count("MainMenu") >= 1, "MainMenu exists after leave")
	_check(str(Game.net.get_mode()) == "", "net mode empty after leave")

	if _failures.is_empty():
		print("[probe] SOLO FLOW PASS: %d checks" % _checks)
		get_tree().quit(0)
	else:
		print("[probe] SOLO FLOW FAILED: %d failures / %d checks" % [_failures.size(), _checks])
		for f in _failures:
			print("  - ", f)
		get_tree().quit(1)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _walk(n: Node, out: Array) -> void:
	for c in n.get_children():
		out.append(c)
		_walk(c, out)


func _all() -> Array:
	var out: Array = []
	_walk(_main, out)
	return out


func _count(node_name: String) -> int:
	var c := 0
	for n in _all():
		if n.name == node_name:
			c += 1
	return c


func _count_placeholders() -> int:
	var c := 0
	for n in _all():
		if n is Label and str((n as Label).text).contains("缺少模块"):
			c += 1
	return c


func _find(node_name: String) -> Node:
	for n in _all():
		if n.name == node_name:
			return n
	return null


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_failures.append(msg)
		print("[probe] FAIL: ", msg)
