extends Node
## 第 3 路：真实 NetService 多进程联调 —— client 端。
## 由 res://tests/mission/run_net_mission_sync.tscn 启动，也可手动运行：
##   godot --headless --path . res://tests/mission/net_mission_client.tscn
##
## 覆盖（真实 NetService + 真实 Main + 真实 EnemyManager）：
##   1. 加入 → LOBBY → ready → 主机开始 → 本端进入 MISSION，EnemyManager 判为 client，
##      无本地 MissionState；
##   2. 敌人只由主机权威生成：本端通过 RPC 看到敌人，且不本地刷怪/不本地扣血；
##   3. 波次推进与计数由主机判定：本端收到 wave_changed / enemy_count_changed /
##      mission_notice；
##   4. 结算：本端 Game.finish_mission 恰好 1 次，last_result 与主机一致；
##   5. 第二阶段：主机重新开始任务后本端主动断开，验证主机侧任务不被破坏。
##
## 退出码 0 成功；1 失败（打印原因）。仅测试使用，端口 17791。

const PORT := 17791
const CLIENT_NAME := "MissionClient"
const OVERALL_TIMEOUT_SEC := 90.0
const MAIN_SCENE := "res://scenes/main.tscn"

var _net: Node = null
var _game: Node = null
var _start_ms: int = 0
var _done: bool = false
var _checks: int = 0
var _failures: PackedStringArray = []

var _wave_events: Array = []
var _count_events: Array = []
var _notice_events: Array = []
var _finish_count: int = 0
var _enemy_mgr: Node = null
var _rpc_enemy_ids: Array = []
var _last_ended_result: String = ""
var _last_ended_stats: Dictionary = {}


func _ready() -> void:
	_start_ms = Time.get_ticks_msec()
	# Same scene path as the host: EnemyManager RPCs are routed by node path.
	var main: Node = load(MAIN_SCENE).instantiate()
	main.name = "Main"
	add_child(main)
	_game = get_node_or_null("/root/Game")
	_net = _game.get("net") if _game != null else null
	if _net == null:
		_fail("Game.net 为 null（NetService 未加载）")
		_finish()
		return
	await get_tree().process_frame
	await get_tree().process_frame
	_game.set_phase(_game.Phase.MENU)
	await get_tree().process_frame
	_connect_game_signals()

	var err: Error = _net.join_game("127.0.0.1", PORT, {"name": CLIENT_NAME})
	if err != OK:
		_fail("join_game 失败：%s" % str(_net.last_error))
		_finish()
		return
	var ok: bool = await _wait_until(func() -> bool: return _game.phase == _game.Phase.LOBBY, 25.0)
	if not ok:
		_fail("客户端未进入 LOBBY（last_error=%s）" % str(_net.last_error))
		_finish()
		return
	_check(_game.phase == _game.Phase.LOBBY, "客户端进入 LOBBY")
	_check(not bool(_net.is_host()), "客户端 is_host() 应为 false")
	_check(int(_net.get_local_id()) > 1, "客户端 local id 应大于 1")

	_net.set_ready(true)
	ok = await _wait_until(func() -> bool:
		for p in _net.get_players():
			if int(p.get("id", 0)) == int(_net.get_local_id()):
				return bool(p.get("ready", false))
		return false, 15.0)
	_check(ok, "客户端 ready 已同步")

	# --- 1) 主机开始任务 → 两端进入 MISSION -------------------------------
	ok = await _wait_until(func() -> bool: return _game.phase == _game.Phase.MISSION, 30.0)
	if not ok:
		_fail("等待主机开始任务（MISSION）超时")
		_finish()
		return
	_check(_game.phase == _game.Phase.MISSION, "客户端进入 MISSION")
	# Main loads mission nodes asynchronously on both peers; wait for the
	# director to appear at the RPC path before asserting on it.
	var enemy_wait: bool = await _wait_until(
			func() -> bool: return _find_enemy_manager() != null, 15.0)
	_enemy_mgr = _find_enemy_manager()
	if _enemy_mgr == null or not enemy_wait:
		_fail("客户端 MISSION 中未找到 EnemyManager")
		_finish()
		return
	await get_tree().process_frame
	_check(bool(_enemy_mgr.is_host()) == false, "客户端侧 EnemyManager.is_host() 应为 false")
	_check(_enemy_mgr.get_state() == null, "客户端侧不应有本地 MissionState（波次由主机驱动）")

	# --- 2) 敌人由主机 RPC 同步到客户端 ------------------------------------
	var saw_enemy: bool = await _wait_until(
			func() -> bool: return get_tree().get_nodes_in_group("enemy").size() >= 1, 30.0)
	if not saw_enemy:
		_fail("客户端未通过 RPC 看到任何敌人")
		_finish()
		return
	_check(true, "客户端通过 RPC 看到主机生成的敌人")
	var client_enemy: Node = get_tree().get_nodes_in_group("enemy")[0]
	_check(bool(client_enemy.get("is_host_authority")) == false, "客户端敌人不具权威（无 AI）")
	var hp_before: float = float(client_enemy.get("hp"))
	_check(bool(client_enemy.call("apply_damage", 9999.0, (client_enemy as Node3D).global_position,
			Vector3.UP, 1, false)) == false, "客户端敌人拒绝本地 apply_damage")
	_check(is_equal_approx(float(client_enemy.get("hp")), hp_before), "客户端敌人 HP 不因本地调用改变")

	# --- 3) 波次/计数/通知由主机同步 --------------------------------------
	var wave_ok: bool = await _wait_until(func() -> bool: return not _wave_events.is_empty(), 30.0)
	_check(wave_ok, "客户端收到 wave_changed")
	var count_ok: bool = await _wait_until(func() -> bool: return not _count_events.is_empty(), 30.0)
	_check(count_ok, "客户端收到 enemy_count_changed")
	_check(not _notice_events.is_empty() or not _wave_events.is_empty(), "客户端收到任务事件")

	# --- 4) 结算：只结算一次，且与主机一致 --------------------------------
	ok = await _wait_until(func() -> bool: return _game.phase == _game.Phase.RESULT, 60.0)
	if not ok:
		_fail("等待 RESULT 超时（phase=%d）" % _game.phase)
		_finish()
		return
	_check(_game.phase == _game.Phase.RESULT, "客户端进入 RESULT")
	_check(_finish_count == 1, "客户端 Game.finish_mission 应恰好 1 次（实际 %d）" % _finish_count)
	_check(_last_ended_result == "victory", "客户端 mission_ended 结果为 victory（实际 %s）" % _last_ended_result)
	var lr: Dictionary = _read_last_result()
	_check(str(lr.get("result", "")) == "victory", "客户端结算结果为 victory（实际 %s）" % str(lr.get("result", "")))
	var stats: Dictionary = lr.get("stats", {})
	_check(int(stats.get("waves_cleared", -1)) == 3, "客户端 waves_cleared 应为 3")
	_check(int(stats.get("kills", -1)) == 5, "客户端 kills 应为 5（实际 %d）" % int(stats.get("kills", -1)))
	_check(stats.has("players"), "客户端 stats 含 players")
	# 等一会儿确认没有第二次结算。
	await get_tree().create_timer(1.0).timeout
	_check(_finish_count == 1, "结算后等待 1 秒仍只有 1 次 finish")

	# --- 5) 第二阶段：主机回到 LOBBY 后重新开始，本端主动断开 -------------
	ok = await _wait_until(func() -> bool: return _game.phase == _game.Phase.LOBBY, 20.0)
	if not ok:
		_fail("等待主机返回 LOBBY 超时")
		_finish()
		return
	_net.set_ready(true)
	ok = await _wait_until(func() -> bool:
		for p in _net.get_players():
			if int(p.get("id", 0)) == int(_net.get_local_id()):
				return bool(p.get("ready", false))
		return false, 15.0)
	if not ok:
		_fail("第二阶段 ready 未同步")
		_finish()
		return
	ok = await _wait_until(func() -> bool: return _game.phase == _game.Phase.MISSION, 30.0)
	if not ok:
		_fail("第二阶段未进入 MISSION")
		_finish()
		return
	_check(_game.phase == _game.Phase.MISSION, "第二阶段客户端进入 MISSION")
	await get_tree().create_timer(2.0).timeout
	# 主动离开：主机应收到 peer_left 并继续任务。
	_net.leave_game()
	await get_tree().create_timer(0.8).timeout
	_check(_game.phase == _game.Phase.MENU, "客户端主动离开后回到 MENU")
	_check(_net.get_players().is_empty(), "客户端离开后本地 roster 清空")
	_finish()


# =============================================================================
# 工具
# =============================================================================

func _connect_game_signals() -> void:
	if not _game.wave_changed.is_connected(_on_wave):
		_game.wave_changed.connect(_on_wave)
	if not _game.enemy_count_changed.is_connected(_on_count):
		_game.enemy_count_changed.connect(_on_count)
	if not _game.mission_notice.is_connected(_on_notice):
		_game.mission_notice.connect(_on_notice)
	if not _game.mission_ended.is_connected(_on_mission_ended):
		_game.mission_ended.connect(_on_mission_ended)


func _on_mission_ended(result: String, stats: Dictionary) -> void:
	# Game.finish_mission 每次被调用都会发 mission_ended；这里统计本端结算次数。
	_finish_count += 1
	_last_ended_result = result
	_last_ended_stats = stats.duplicate(true)


func _on_wave(wave_index: int, total_waves: int, state: String) -> void:
	_wave_events.append([wave_index, total_waves, state])


func _on_count(alive: int, remaining: int) -> void:
	_count_events.append([alive, remaining])


func _on_notice(text: String, severity: int) -> void:
	_notice_events.append([text, severity])


func _read_last_result() -> Dictionary:
	var lr: Variant = _game.get("last_result")
	if lr is Dictionary:
		return lr
	return {}


func _find_enemy_manager() -> Node:
	return _find_named(get_tree().root, "EnemyManager")


func _find_named(node: Node, target: String) -> Node:
	if node.name == target:
		return node
	for c in node.get_children():
		var hit := _find_named(c, target)
		if hit != null:
			return hit
	return null


func _process(_delta: float) -> void:
	if _done:
		return
	# 统计本端 finish_mission 次数（Game 是 autoload，直接读 last_result 变化不够，
	# 改用 mission_ended 计数以避免与主机侧重复统计）。
	if Time.get_ticks_msec() - _start_ms > int(OVERALL_TIMEOUT_SEC * 1000.0):
		_fail("client 总体超时（%.0fs）" % OVERALL_TIMEOUT_SEC)
		_finish()


func _wait_until(cond: Callable, timeout_sec: float) -> bool:
	var t0 := Time.get_ticks_msec()
	while not bool(cond.call()):
		if Time.get_ticks_msec() - t0 > int(timeout_sec * 1000.0):
			return false
		await get_tree().process_frame
	return true


func _check(cond: bool, msg: String) -> bool:
	_checks += 1
	if not cond:
		_fail(msg)
	return cond


func _fail(msg: String) -> void:
	_failures.append(msg)
	printerr("[NET MISSION CLIENT] FAIL: " + msg)


func _finish() -> void:
	if _done:
		return
	_done = true
	if _net != null and str(_net.get_mode()) != "":
		_net.leave_game()
	if _failures.is_empty():
		print("[NET MISSION CLIENT] PASS: %d 项检查通过" % _checks)
		get_tree().quit(0)
	else:
		printerr("[NET MISSION CLIENT] FAILED: %d 项失败 / %d 项检查" % [_failures.size(), _checks])
		get_tree().quit(1)
