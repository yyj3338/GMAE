extends Node
## 第 3 路：真实 NetService 多进程联调 —— host 端。
## 由 res://tests/mission/run_net_mission_sync.tscn 启动，也可手动运行：
##   godot --headless --path . res://tests/mission/net_mission_host.tscn
##
## 覆盖（真实 NetService + 真实 Main + 真实 EnemyManager/MechManager）：
##   1. host_game → 等客户端 ready → request_start_mission → 两端进入 MISSION，
##      本端 EnemyManager 为 host 且 MissionState 建立；
##   2. 敌人只在主机侧权威生成，客户端通过 RPC 看到同样的敌人数量/波次计数；
##   3. 波次推进与击杀由主机判定，客户端收到 wave_changed / enemy_count_changed /
##      mission_notice；
##   4. 最后一波清空 → 本端 finish_mission 恰好一次 → 两端各恰好一次结束，
##      RESULT 后 last_result 一致（结果 + 关键 stats）；
##   5. 客户端在任务中掉线（peer_left）→ 任务状态不被破坏、roster 更新、
##      不崩溃、不继续向断开的 peer 发 RPC 报错；
##   6. 团灭（所有玩家死亡）→ defeat 结算只发生一次。
##
## 退出码 0 成功；1 失败（打印原因）。仅测试使用，端口 17791。

const PORT := 17791
const HOST_NAME := "MissionHost"
const OVERALL_TIMEOUT_SEC := 90.0
const MAIN_SCENE := "res://scenes/main.tscn"

## 为了在 headless 里跑完三波，把波次压到很小并由测试直接清空。
const MISSION_WAVES: Array = [{"scuttler": 3}, {"carapace": 1}, {"colossus": 1}]

var _net: Node = null
var _game: Node = null
var _start_ms: int = 0
var _done: bool = false
var _checks: int = 0
var _failures: PackedStringArray = []

var _wave_events: Array = []
var _count_events: Array = []
var _notice_events: Array = []
var _mission_ended_count: int = 0
var _peer_left_ids: Array = []
var _enemy_mgr: Node = null


func _ready() -> void:
	_start_ms = Time.get_ticks_msec()
	# Main owns the phase orchestration (it loads world/mech/enemy/HUD when the
	# phase becomes MISSION), so every peer must have it in the tree exactly
	# like the real game. Both peers instantiate it at the same path.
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
	_net.peer_left.connect(func(id: int) -> void: _peer_left_ids.append(id))

	var err: Error = _net.host_game({"name": HOST_NAME}, PORT, "127.0.0.1")
	if err != OK:
		_fail("host_game 失败：%s" % str(_net.last_error))
		_finish()
		return
	_check(_game.phase == _game.Phase.LOBBY, "host_game 后应进入 LOBBY")

	# --- 1) 等客户端加入并 ready，然后开始任务 -----------------------------
	var ok: bool = await _wait_until(func() -> bool: return _net.get_players().size() >= 2, 20.0)
	if not ok:
		_fail("等待客户端加入超时")
		_finish()
		return
	_check(_net.get_players().size() == 2, "roster 应有 2 人")
	ok = await _wait_until(func() -> bool:
		for p in _net.get_players():
			if int(p.get("id", 0)) != 1 and bool(p.get("ready", false)):
				return true
		return false, 20.0)
	if not ok:
		_fail("等待客户端 ready 超时")
		_finish()
		return
	if not _net.request_start_mission():
		_fail("request_start_mission 失败：%s" % str(_net.last_error))
		_finish()
		return
	_check(_game.phase == _game.Phase.MISSION, "开始后主机应进入 MISSION")

	# --- 2) 主机侧导演是权威 host ----------------------------------------
	# Main loads the mission nodes asynchronously (world -> frame -> mech ->
	# frame -> enemy manager), so wait for it rather than assuming it is ready.
	var enemy_ready: bool = await _wait_until(
			func() -> bool: return _find_enemy_manager() != null, 15.0)
	_enemy_mgr = _find_enemy_manager()
	if _enemy_mgr == null or not enemy_ready:
		_fail("MISSION 中未找到 EnemyManager")
		_finish()
		return
	_apply_mission_options()
	_check(bool(_enemy_mgr.is_host()), "主机侧 EnemyManager.is_host() 应为 true")
	_check(_enemy_mgr.get_state() != null, "主机侧 MissionState 应已建立")
	_check(_enemy_mgr.get_roster_ids().has(1), "主机 roster 应含主机 id 1")
	var roster_has_client: bool = _enemy_mgr.get_roster_ids().size() >= 2
	_check(roster_has_client, "主机 roster 应含客户端（实际 %s）" % str(_enemy_mgr.get_roster_ids()))

	# --- 3) 第一波敌人在主机侧生成 ----------------------------------------
	ok = await _wait_until(func() -> bool: return get_tree().get_nodes_in_group("enemy").size() >= 1, 20.0)
	if not ok:
		_fail("主机侧未生成任何敌人")
		_finish()
		return
	_check(true, "第一波敌人已在主机侧生成")
	_check(not _wave_events.is_empty(), "主机收到 wave_changed")
	var count_ok: bool = await _wait_until(func() -> bool: return not _count_events.is_empty(), 10.0)
	_check(count_ok, "主机收到 enemy_count_changed")

	# 让客户端先看到第一波敌人（客户端断言依赖它），再推进波次。
	await get_tree().create_timer(2.0).timeout

	# --- 4) 由主机清空全部波次（击杀由主机判定）---------------------------
	var cleared: bool = await _clear_all_waves(45.0)
	if not cleared:
		_fail("主机未能在超时内清空三波敌人")
		_finish()
		return
	_check(true, "三波敌人已由主机清空")

	# 断言 EnemyManager 已 finished 必须在仍处于 MISSION 时做（Main 进入
	# RESULT 后会释放任务节点）。清空后等待一帧让 EnemyManager 完成结算。
	await get_tree().process_frame
	var finished_before_result: bool = _enemy_mgr != null and is_instance_valid(_enemy_mgr) \
			and bool(_enemy_mgr.is_finished())
	_check(finished_before_result, "主机侧 EnemyManager 在进入 RESULT 前已标记 finished")
	var result_before: String = str(_enemy_mgr.get_result()) if (finished_before_result) else ""
	_check(result_before == "victory", "主机侧 EnemyManager 结果为 victory（实际 %s）" % result_before)

	ok = await _wait_until(func() -> bool: return _game.phase == _game.Phase.RESULT, 15.0)
	if not ok:
		_fail("清空后未进入 RESULT（phase=%d）" % _game.phase)
		_finish()
		return
	_check(_game.phase == _game.Phase.RESULT, "清空后主机进入 RESULT")
	_check(_mission_ended_count == 1, "主机侧 Game.mission_ended 应恰好 1 次（实际 %d）" % _mission_ended_count)
	var lr_host: Dictionary = _read_last_result()
	_check(str(lr_host.get("result", "")) == "victory", "主机侧结果为 victory（实际 %s）" % str(lr_host.get("result", "")))
	var stats_host: Dictionary = lr_host.get("stats", {})
	_check(int(stats_host.get("waves_cleared", -1)) == 3, "主机侧 waves_cleared 应为 3")
	_check(int(stats_host.get("kills", -1)) == 5, "主机侧 kills 应为 5（3+1+1）实际 %d" % int(stats_host.get("kills", -1)))
	_check(_wave_events.size() >= 6, "三波事件已发生（%d 个事件）" % _wave_events.size())

	# --- 5) 返回大厅，准备第二阶段：客户端掉线 ----------------------------
	# NetService.return_to_lobby() 是 void：调用后以 Game.phase 判定成功与否。
	_net.return_to_lobby()
	await get_tree().process_frame
	await get_tree().create_timer(0.3).timeout
	_check(_game.phase == _game.Phase.LOBBY, "返回大厅后应进入 LOBBY")
	# 客户端在新一轮 LOBBY 里重新 ready，然后开始第二阶段。
	ok = await _wait_until(func() -> bool:
		for p in _net.get_players():
			if int(p.get("id", 0)) != 1 and bool(p.get("ready", false)):
				return true
		return false, 20.0)
	if not ok:
		_fail("第二阶段：等待客户端重新 ready 超时")
		_finish()
		return
	_peer_left_ids.clear()
	_mission_ended_count = 0
	if not _net.request_start_mission():
		_fail("第二阶段 request_start_mission 失败：%s" % str(_net.last_error))
		_finish()
		return
	_check(_game.phase == _game.Phase.MISSION, "第二阶段进入 MISSION")
	# Main 异步装载任务节点：等新一轮的 EnemyManager 出现再配置。
	await _wait_until(func() -> bool: return _find_enemy_manager() != null, 15.0)
	_enemy_mgr = _find_enemy_manager()
	if _enemy_mgr == null:
		_fail("第二阶段未找到 EnemyManager")
		_finish()
		return
	_apply_mission_options()
	var enemies_started: bool = await _wait_until(
			func() -> bool: return get_tree().get_nodes_in_group("enemy").size() >= 1, 20.0)
	if not enemies_started:
		_fail("第二阶段主机侧未生成敌人")
		_finish()
		return

	# --- 6) 客户端掉线：任务继续，roster 更新，不崩溃 ---------------------
	ok = await _wait_until(func() -> bool: return not _peer_left_ids.is_empty(), 30.0)
	if not ok:
		_fail("等待客户端掉线（peer_left）超时")
		_finish()
		return
	_check(_game.phase == _game.Phase.MISSION, "客户端掉线后主机阶段仍应为 MISSION")
	await get_tree().process_frame
	_check(_net.get_players().size() == 1, "掉线后主机 roster 应只剩自己")
	_check(_enemy_mgr.get_player_alive_map().size() == 1 and int(_net.get_local_id()) == 1,
			"掉线后任务存活玩家表应只剩主机")
	_check(_enemy_mgr.is_finished() == false, "掉线不结束任务（其余玩家仍可继续）")
	# 让任务再跑一会儿，确认不会向已断开 peer 发 RPC 而报错。
	await get_tree().create_timer(2.0).timeout
	_check(_game.phase == _game.Phase.MISSION, "掉线后任务继续运行 2 秒仍为 MISSION")

	# --- 7) 团灭 → defeat，只结算一次 -------------------------------------
	_game.player_died.emit(1)
	ok = await _wait_until(func() -> bool: return _game.phase == _game.Phase.RESULT, 15.0)
	if not ok:
		_fail("团灭后未进入 RESULT（phase=%d）" % _game.phase)
		_finish()
		return
	_check(_mission_ended_count == 1, "团灭结算应恰好 1 次（实际 %d）" % _mission_ended_count)
	var lr_defeat: Dictionary = _read_last_result()
	_check(str(lr_defeat.get("result", "")) == "defeat", "团灭结果为 defeat（实际 %s）" % str(lr_defeat.get("result", "")))
	# 再等一会儿：确认没有第二次结算。
	await get_tree().create_timer(1.0).timeout
	_check(_mission_ended_count == 1, "结算后等待 1 秒仍只有 1 次 mission_ended")

	_net.leave_game()
	await get_tree().create_timer(0.4).timeout
	_check(_game.phase == _game.Phase.MENU, "主机离开后应回到 MENU")
	_finish()


# =============================================================================
# 三波清理
# =============================================================================

## 反复击杀场上敌人，直到 EnemyManager 判定任务结束（victory）或超时。
func _clear_all_waves(timeout_sec: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(timeout_sec * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if _enemy_mgr == null or not is_instance_valid(_enemy_mgr):
			return false
		if bool(_enemy_mgr.is_finished()):
			return true
		for e in get_tree().get_nodes_in_group("enemy"):
			if e.has_method("is_alive") and bool(e.call("is_alive")):
				var pos: Vector3 = (e as Node3D).global_position
				e.call("apply_damage", 999999.0, pos, Vector3.UP, 1, false)
		await get_tree().process_frame
	return _enemy_mgr != null and bool(_enemy_mgr.is_finished())


# =============================================================================
# EnemyManager 选项注入（缩短三波时长，便于 headless 测试）
# =============================================================================
## Main 在 MISSION 阶段实例化 res://src/enemies/enemy_manager.tscn；本测试无法
## 在 add_child 之前设置 options_override，因此在找到节点后替换其 MissionState
## 的波次与节奏。注意：真实联机由 Main 提供默认波次，本测试只缩短时长。

func _apply_mission_options() -> void:
	if _enemy_mgr == null or not is_instance_valid(_enemy_mgr):
		return
	if not bool(_enemy_mgr.is_host()):
		# 客户端不跑本地 MissionState，只按 RPC 显示。
		return
	var state: Variant = _enemy_mgr.get_state()
	if state == null:
		return
	state.setup(MISSION_WAVES, {
		"start_delay": 0.4,
		"wave_gap": 0.4,
		"spawn_interval": 0.05,
		"max_concurrent": 10,
	})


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


func _on_wave(wave_index: int, total_waves: int, state: String) -> void:
	_wave_events.append([wave_index, total_waves, state])


func _on_count(alive: int, remaining: int) -> void:
	_count_events.append([alive, remaining])


func _on_notice(text: String, severity: int) -> void:
	_notice_events.append([text, severity])


func _on_mission_ended(_result: String, _stats: Dictionary) -> void:
	_mission_ended_count += 1


func _read_last_result() -> Dictionary:
	var lr: Variant = _game.get("last_result")
	if lr is Dictionary:
		return lr
	return {}


func _find_enemy_manager() -> Node:
	var root: Node = get_tree().root
	return _find_named(root, "EnemyManager")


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
	if Time.get_ticks_msec() - _start_ms > int(OVERALL_TIMEOUT_SEC * 1000.0):
		_fail("host 总体超时（%.0fs）" % OVERALL_TIMEOUT_SEC)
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
	printerr("[NET MISSION HOST] FAIL: " + msg)


func _finish() -> void:
	if _done:
		return
	_done = true
	if _net != null and str(_net.get_mode()) != "":
		_net.leave_game()
	if _failures.is_empty():
		print("[NET MISSION HOST] PASS: %d 项检查通过" % _checks)
		get_tree().quit(0)
	else:
		printerr("[NET MISSION HOST] FAILED: %d 项失败 / %d 项检查" % [_failures.size(), _checks])
		get_tree().quit(1)
