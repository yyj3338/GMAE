## run_net_solo_flow.gd
## 真实 NetService 单人流程集成测试（第 1 路，headless）。
##
## 与 run_e2e_flow.gd 的分工：
##   - run_e2e_flow 直接 Game.set_phase(...)，只验证 Main 按阶段装卸、无孤儿/重复节点，
##     刻意**绕过 NetService**（该状态下 NetService 为 Mode.NONE，不是真实会话）。
##   - 本测试走**真实会话**：Game.net.start_solo → request_start_mission → finish_mission
##     → return_to_lobby → leave_game，验证真实流程下各模块的宿主判定、出生点、HUD 初始
##     状态、敌人刷新、结算与释放。**不直接调用 Game.set_phase(MISSION)**。
##
## 参考：docs/integration/solo_flow_probe.gd（lead 的手工探针），检查项整理为正式断言。
##
## 成功退出码 0；失败打印原因并 get_tree().quit(1)。看门狗保证任何异常下进程都能退出。
extends Node

const MAIN_SCENE := "res://scenes/main.tscn"
## 单人流程使用的本地呼号。
const LOCAL_NAME := "SoloFlow"
## 机甲实际出生点与世界出生点 origin 的容差（米）。
const MECH_SPAWN_TOLERANCE := 2.0
## 第一波敌人生成的等待上限（毫秒）。
const ENEMY_WAIT_MS := 15000
## 机甲生成等待上限（毫秒）。
const MECH_WAIT_MS := 10000
## 结算延迟（NetService 收到 mission_ended 后约 0.3s 切 RESULT）。
const RESULT_WAIT_MS := 3000
## 看门狗时长（秒）：主流程异常挂起时强制结束进程，避免测试挂死。
const WATCHDOG_SEC := 120.0

var _main: Node = null
var _failures: Array = []
var _checks := 0
var _wave_events: Array = []
var _enemy_events: Array = []
var _notices: Array = []
var _watchdog: Timer = null
var _finished := false


func _ready() -> void:
	# 看门狗：无论主流程如何，都保证进程退出。
	_watchdog = Timer.new()
	_watchdog.name = "Watchdog"
	_watchdog.one_shot = true
	_watchdog.wait_time = WATCHDOG_SEC
	_watchdog.timeout.connect(_on_watchdog)
	add_child(_watchdog)

	_main = load(MAIN_SCENE).instantiate()
	add_child(_main)
	# 等 Main 完成 _ready 的首次阶段同步。
	await _frames(3)

	Game.wave_changed.connect(func(a: int, b: int, c: String) -> void: _wave_events.append([a, b, c]))
	Game.enemy_count_changed.connect(func(a: int, b: int) -> void: _enemy_events.append([a, b]))
	Game.mission_notice.connect(func(t: String, s: int) -> void: _notices.append([t, s]))

	await _run_flow()
	_finish()


## 看门狗超时：主流程未在时限内结束，按失败收尾。
func _on_watchdog() -> void:
	if _finished:
		return
	_failures.append("看门狗超时：真实流程未在 %.0fs 内完成（可能挂起）。" % WATCHDOG_SEC)
	print("[net_solo] 看门狗超时，强制结束。")
	_finish()


func _run_flow() -> void:
	# 1) 初始状态：MENU + 已挂载的真实 NetService。
	_check(Game.phase == Game.Phase.MENU, "初始阶段应为 MENU（phase=%d）" % Game.phase)
	_check(Game.net != null and Game.net.has_method("start_solo"), "Game.net 应存在且具备 start_solo")

	# 2) start_solo → LOBBY（含 LobbyRoot / GarageScreen，无缺模块占位）。
	var err: Error = Game.net.start_solo({"name": LOCAL_NAME})
	_check(err == OK, "start_solo 返回 OK（err=%s last_error=%s）" % [error_string(err), str(Game.net.last_error)])
	await _wait_phase(Game.Phase.LOBBY, 5000)
	_check(Game.phase == Game.Phase.LOBBY, "start_solo 后应进入 LOBBY（phase=%d）" % Game.phase)
	_check(_count("LobbyRoot") == 1, "LOBBY 应恰好 1 个 LobbyRoot，实际 %d" % _count("LobbyRoot"))
	_check(_count("GarageScreen") >= 1, "LOBBY 应存在 GarageScreen，实际 %d" % _count("GarageScreen"))
	_check(_count_placeholders() == 0, "LOBBY 不应有缺模块占位，实际 %d" % _count_placeholders())

	# 3) request_start_mission → MISSION；EnemyManager 按真实主机处理。
	var started: bool = Game.net.request_start_mission()
	_check(started, "request_start_mission 返回 true（last_error=%s）" % str(Game.net.last_error))
	await _wait_phase(Game.Phase.MISSION, 5000)
	_check(Game.phase == Game.Phase.MISSION, "request_start_mission 后应进入 MISSION（phase=%d）" % Game.phase)
	await _wait_until(func() -> bool: return _find("EnemyManager") != null, 5000)

	var enemy := _find("EnemyManager")
	var mech_mgr := _find("MechManager")
	_check(enemy != null, "MISSION 应存在 EnemyManager")
	_check(mech_mgr != null, "MISSION 应存在 MechManager")
	if enemy != null:
		_check(enemy.is_host() == true, "真实流程下 EnemyManager.is_host() 应为 true")
		_check(enemy.get_state() != null, "真实流程下 EnemyManager MissionState 应非空")
		var roster: Array = enemy.get_roster_ids()
		_check(roster.has(1), "EnemyManager roster 应含主机 id 1，实际 %s" % str(roster))

	# 4) 本地机甲生成，且贴近世界契约出生点（依赖第 2 路出生点修复，断言不可删）。
	await _wait_until(func() -> bool: return get_tree().get_nodes_in_group("player_mech").size() >= 1, MECH_WAIT_MS)
	var mechs := get_tree().get_nodes_in_group("player_mech")
	_check(mechs.size() >= 1, "player_mech 组应至少生成 1 台机甲，实际 %d" % mechs.size())
	if mechs.size() > 0 and Game.world != null and mechs[0] is Node3D:
		var raw = Game.world.get_player_spawn_points(1)
		if typeof(raw) == TYPE_ARRAY and (raw as Array).size() > 0:
			var first = (raw as Array)[0]
			var expected: Vector3 = first.origin if first is Transform3D else Vector3(first)
			var actual: Vector3 = (mechs[0] as Node3D).global_position
			var dist: float = actual.distance_to(expected)
			_check(dist < MECH_SPAWN_TOLERANCE,
				"机甲出生点应贴近世界出生点（actual=%s expected=%s dist=%.2f，容差 %.1f）"
				% [str(actual), str(expected), dist, MECH_SPAWN_TOLERANCE])
		else:
			_failures.append("世界 get_player_spawn_points(1) 未返回可用 Transform3D/Vector3")

	# 5) HUD 通过 HudFeed / 实时信号拿到初始状态。
	await _frames(3)
	var hud := _find("HUD")
	_check(hud != null, "MISSION 应存在 HUD")
	# HudFeed 由 NetService 挂为子节点（Game.net 下），不在 Main 子树中。
	_check(Game.net != null and Game.net.get_node_or_null("HudFeed") != null,
		"NetService 应挂载 HudFeed 缓存节点")
	if hud != null:
		var armor_label: Variant = hud.find_child("ArmorValue", true, false)
		if armor_label != null:
			var armor_text := str(armor_label.get("text"))
			print("[net_solo] HUD ArmorValue=", armor_text)
			_check(armor_text != "— / —", "HUD ArmorValue 不应停留在初始占位（text=%s）" % armor_text)
		else:
			_failures.append("HUD 未找到 ArmorValue 标签")
		var team_name: Variant = hud.find_child("TeamName0", true, false)
		if team_name != null:
			var name_text := str(team_name.get("text"))
			print("[net_solo] HUD TeamName0=", name_text)
			_check(name_text.contains(LOCAL_NAME),
				"HUD TeamName0 应含本地呼号 %s（text=%s）" % [LOCAL_NAME, name_text])
		else:
			_failures.append("HUD 未找到 TeamName0 标签")

	# 6) 第一波敌人实际生成，并已发出 wave / enemy / notice 事件。
	await _wait_until(func() -> bool: return get_tree().get_nodes_in_group("enemy").size() >= 1, ENEMY_WAIT_MS)
	var enemies := get_tree().get_nodes_in_group("enemy")
	_check(enemies.size() >= 1, "enemy 组应至少生成 1 个敌人，实际 %d" % enemies.size())
	_check(not _wave_events.is_empty(), "wave_changed 应已发出（%d 次）" % _wave_events.size())
	_check(not _enemy_events.is_empty(), "enemy_count_changed 应已发出（%d 次）" % _enemy_events.size())
	_check(not _notices.is_empty(), "mission_notice 应已发出（%d 次）" % _notices.size())
	print("[net_solo] waves=%s enemy_events=%s notices=%s" % [str(_wave_events), str(_enemy_events), str(_notices)])

	# 7) finish_mission → 约 0.3s 由 NetService 切 RESULT；任务节点被释放。
	Game.finish_mission("victory", {
		"kills": 3, "time_seconds": 12.0, "waves_cleared": 1,
		"players": {1: {"kills": 3, "armor": 80.0}},
	})
	await _wait_phase(Game.Phase.RESULT, RESULT_WAIT_MS)
	_check(Game.phase == Game.Phase.RESULT, "finish_mission 后应约 0.3s 进入 RESULT（phase=%d）" % Game.phase)
	await _wait_until(func() -> bool: return _count("EnemyManager") == 0 and _count("MechManager") == 0, 3000)
	_check(_count("ResultScreen") >= 1, "RESULT 应存在 ResultScreen，实际 %d" % _count("ResultScreen"))
	_check(_count("EnemyManager") == 0 and _count("MechManager") == 0, "RESULT 应释放 EnemyManager/MechManager")
	_check(Game.world == null, "RESULT 应清空 Game.world")

	# 8) return_to_lobby → LOBBY（重新挂载、无占位）。
	Game.net.return_to_lobby()
	await _wait_phase(Game.Phase.LOBBY, 5000)
	_check(Game.phase == Game.Phase.LOBBY, "return_to_lobby 后应回到 LOBBY（phase=%d）" % Game.phase)
	_check(_count("LobbyRoot") == 1, "返回大厅后应存在 LobbyRoot，实际 %d" % _count("LobbyRoot"))
	_check(_count("GarageScreen") >= 1, "返回大厅后应存在 GarageScreen，实际 %d" % _count("GarageScreen"))
	_check(_count_placeholders() == 0, "返回大厅后不应有缺模块占位，实际 %d" % _count_placeholders())

	# 9) leave_game → MENU，会话模式清空。
	Game.net.leave_game()
	await _wait_phase(Game.Phase.MENU, 5000)
	_check(Game.phase == Game.Phase.MENU, "leave_game 后应回到 MENU（phase=%d）" % Game.phase)
	_check(_count("MainMenu") >= 1, "MENU 应存在 MainMenu，实际 %d" % _count("MainMenu"))
	_check(str(Game.net.get_mode()) == "", "leave_game 后 net 模式应为空（mode=%s）" % str(Game.net.get_mode()))


## 等待阶段切换，超时返回 false。
func _wait_phase(phase: int, timeout_ms: int) -> bool:
	var t0 := Time.get_ticks_msec()
	while Game.phase != phase and Time.get_ticks_msec() - t0 < timeout_ms:
		await get_tree().process_frame
	return Game.phase == phase


## 等待谓词为真，超时返回 false。
func _wait_until(cond: Callable, timeout_ms: int) -> bool:
	var t0 := Time.get_ticks_msec()
	while not bool(cond.call()) and Time.get_ticks_msec() - t0 < timeout_ms:
		await get_tree().process_frame
	return bool(cond.call())


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame


func _walk(n: Node, out: Array) -> void:
	for c in n.get_children():
		out.append(c)
		_walk(c, out)


## Main 子树中所有节点（不含测试自身）。
func _nodes() -> Array[Node]:
	var out: Array[Node] = []
	if _main != null:
		_walk(_main, out)
	return out


func _count(node_name: String) -> int:
	var count := 0
	for n in _nodes():
		if n.name == node_name:
			count += 1
	return count


func _count_placeholders() -> int:
	var count := 0
	for n in _nodes():
		if n is Label and str(n.text).contains("缺少模块"):
			count += 1
	return count


func _find(node_name: String) -> Node:
	for n in _nodes():
		if n.name == node_name:
			return n
	return null


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(message)
		print("[net_solo] FAIL: ", message)


func _finish() -> void:
	if _finished:
		return
	_finished = true
	if _watchdog != null:
		_watchdog.stop()
	if _failures.is_empty():
		print("[net_solo] 真实 NetService 单人流程测试通过：%d 项检查。" % _checks)
		get_tree().quit(0)
	else:
		print("[net_solo] 真实 NetService 单人流程测试失败：%d 项失败 / %d 项检查。"
			% [_failures.size(), _checks])
		for f in _failures:
			print("  - %s" % f)
		get_tree().quit(1)
