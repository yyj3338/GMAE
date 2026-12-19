extends Node
## 双进程 headless 联机冒烟测试 —— host 端。
## 由 tests/net/run_net_smoke.tscn 启动，或在另一个终端手动运行：
##   godot --headless --path . res://tests/net/net_smoke_host.tscn
## 流程：host_game → 等客户端加入并 ready → 开始 MISSION →
##       等“任务中晚加入”被拒绝 → finish_mission → RESULT → 返回 LOBBY →
##       等客户端离开（peer_left）→ 离开 → 退出码 0。
## 退出码 0 成功；1 失败（打印原因）。仅测试使用，不属于游戏逻辑。

const PORT := 17777
const HOST_NAME := "SmokeHost"
const OVERALL_TIMEOUT_SEC := 35.0

var _net: Node = null
var _start_ms: int = 0
var _done: bool = false
var _checks: int = 0
var _failures: PackedStringArray = []
var _rejected_observed: bool = false
var _peer_left_seen: int = -1


func _ready() -> void:
	_start_ms = Time.get_ticks_msec()
	_net = Game.net
	if _net == null:
		_fail("Game.net 为 null（NetService 未加载）")
		_finish()
		return
	await get_tree().process_frame
	Game.set_phase(Game.Phase.MENU)
	await get_tree().process_frame
	_net.peer_left.connect(_on_peer_left)
	if not multiplayer.peer_connected.is_connected(_on_mp_peer_connected):
		multiplayer.peer_connected.connect(_on_mp_peer_connected)
	if not multiplayer.peer_disconnected.is_connected(_on_mp_peer_disconnected):
		multiplayer.peer_disconnected.connect(_on_mp_peer_disconnected)

	var err: Error = _net.host_game({"name": HOST_NAME}, PORT, "127.0.0.1")
	if err != OK:
		_fail("host_game 失败：%s" % str(_net.last_error))
		_finish()
		return
	_check(Game.phase == Game.Phase.LOBBY, "host_game 后应进入 LOBBY")
	_check(_net.is_host() and not _net.is_solo(), "host 应 is_host 且非 solo")
	_check(int(_net.get_local_id()) == 1, "主机本地 id 应为 1")
	_check(str(_net.room_code) != "", "主机应生成房间码")
	_check(str(_net.decode_room_code(_net.room_code).get("address", "")) == "127.0.0.1", "房间码应编码广告地址")

	# 等客户端握手完成
	var ok: bool = await _wait_until(func() -> bool: return _net.get_players().size() >= 2, 12.0)
	if not ok:
		_fail("等待客户端加入超时")
		_finish()
		return
	_check(_net.get_players().size() == 2, "roster 应有 2 人")
	var remote := _find_remote()
	_check(not remote.is_empty(), "应能看到客户端 roster 条目")
	_check(not bool(remote.get("ready", true)), "客户端初始 ready 应为 false")
	_check(_host_ready(), "主机在 roster 中应恒为 ready")

	# 等客户端 ready
	ok = await _wait_until(func() -> bool:
		var r := _find_remote()
		return not r.is_empty() and bool(r.get("ready", false)), 12.0)
	if not ok:
		_fail("等待客户端 ready 超时")
		_finish()
		return
	_check(_all_clients_ready(), "客户端 ready 后应满足开始条件")

	if not _net.request_start_mission():
		_fail("request_start_mission 失败：%s" % str(_net.last_error))
		_finish()
		return
	_check(Game.phase == Game.Phase.MISSION, "开始后应进入 MISSION")

	# 等“任务中晚加入”被拒绝（主机看到未入 roster 的 peer 断开）
	ok = await _wait_until(func() -> bool: return _rejected_observed, 15.0)
	if not ok:
		_fail("未观察到任务中晚加入被拒绝")
	# 即使没观察到，也继续收尾，尽量让其余断言跑完

	await get_tree().create_timer(0.25).timeout
	Game.finish_mission("victory", {
		"kills": 21, "time_seconds": 300.0, "waves_cleared": 3,
		"players": {1: {"kills": 11, "armor": 80.0}, 2: {"kills": 10, "armor": 55.0}},
	})
	ok = await _wait_until(func() -> bool: return Game.phase == Game.Phase.RESULT, 3.0)
	if not ok:
		_fail("finish_mission 后 0.3s 内未进入 RESULT（当前 phase=%d）" % Game.phase)
		_finish()
		return
	_check(Game.phase == Game.Phase.RESULT, "应进入 RESULT")

	_net.return_to_lobby()
	# 立即检查：不要给客户端抢先离开的机会（客户端会等一小会儿再 leave）。
	_check(Game.phase == Game.Phase.LOBBY, "return_to_lobby 后应进入 LOBBY")
	_check(_net.get_players().size() == 2, "返回大厅应保留 roster 连接")
	remote = _find_remote()
	_check(not remote.is_empty() and not bool(remote.get("ready", true)), "返回大厅后客户端 ready 应重置为 false")
	_check(_host_ready(), "返回大厅后主机 ready 仍应为 true")

	ok = await _wait_until(func() -> bool: return _peer_left_seen > 1, 12.0)
	if not ok:
		_fail("等待客户端离开（peer_left）超时")
	else:
		_check(_peer_left_seen > 1, "客户端离开应发出 peer_left")
		await get_tree().process_frame
		_check(_net.get_players().size() == 1, "客户端离开后 roster 应只剩主机")
		_check(not _net.get_players().is_empty() and int(_net.get_players()[0]["id"]) == 1, "剩余 host 条目 id 应为 1")

	_net.leave_game()
	await get_tree().create_timer(0.4).timeout
	_check(Game.phase == Game.Phase.MENU, "主机离开后应回到 MENU")
	_check(_net.get_players().is_empty(), "主机离开后 roster 应为空")
	_finish()


func _process(_delta: float) -> void:
	if _done:
		return
	if Time.get_ticks_msec() - _start_ms > int(OVERALL_TIMEOUT_SEC * 1000.0):
		_fail("host smoke 总体超时（%.0fs）" % OVERALL_TIMEOUT_SEC)
		_finish()


func _on_mp_peer_connected(_id: int) -> void:
	pass


func _on_mp_peer_disconnected(id: int) -> void:
	if Game.phase != Game.Phase.MISSION:
		return
	# NetService 的信号处理先注册，此时 roster 已更新；不在 roster 的 peer 即被拒绝的晚加入者。
	for p in _net.get_players():
		if int(p.get("id", 0)) == id:
			return
	_rejected_observed = true


func _on_peer_left(peer_id: int) -> void:
	_peer_left_seen = peer_id


func _find_remote() -> Dictionary:
	for p in _net.get_players():
		if int(p.get("id", 0)) != 1:
			return p
	return {}


func _host_ready() -> bool:
	for p in _net.get_players():
		if int(p.get("id", 0)) == 1 and bool(p.get("ready", false)):
			return true
	return false


func _all_clients_ready() -> bool:
	for p in _net.get_players():
		if int(p.get("id", 0)) == 1:
			continue
		if not bool(p.get("ready", false)):
			return false
	return true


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
	printerr("[SMOKE HOST] FAIL: " + msg)


func _finish() -> void:
	if _done:
		return
	_done = true
	if _failures.is_empty():
		print("[SMOKE HOST] PASS: %d 项检查通过" % _checks)
		get_tree().quit(0)
	else:
		printerr("[SMOKE HOST] FAILED: %d 项失败 / %d 项检查" % [_failures.size(), _checks])
		get_tree().quit(1)
