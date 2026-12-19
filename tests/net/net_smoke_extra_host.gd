extends Node
## 补充 smoke 场景 —— host 端。
## 覆盖：
##   1) 客户端 A 在 MISSION 中离开：主机收到 peer_left、roster 清掉该玩家、阶段仍为 MISSION、游戏继续；
##   2) 主机在只剩自己时 finish_mission → RESULT → return_to_lobby → LOBBY；
##   3) 客户端 B 在 LOBBY 加入并 ready；主机离开 → 客户端 B 收到带中文原因的 disconnected。
## 端口 17778（测试用）。

const PORT := 17778
const HOST_NAME := "ExtraHost"
const OVERALL_TIMEOUT_SEC := 40.0

var _net: Node = null
var _start_ms: int = 0
var _done: bool = false
var _checks: int = 0
var _failures: PackedStringArray = []
var _peer_left_id: int = -1


func _ready() -> void:
	_start_ms = Time.get_ticks_msec()
	_net = Game.net
	if _net == null:
		_fail("Game.net 为 null")
		_finish()
		return
	await get_tree().process_frame
	Game.set_phase(Game.Phase.MENU)
	await get_tree().process_frame
	_net.peer_left.connect(func(id: int) -> void: _peer_left_id = id)

	var err: Error = _net.host_game({"name": HOST_NAME}, PORT, "127.0.0.1")
	if err != OK:
		_fail("host_game 失败：%s" % str(_net.last_error))
		_finish()
		return
	_check(Game.phase == Game.Phase.LOBBY, "host_game 后应进入 LOBBY")

	# 客户端 A 加入并准备
	var ok: bool = await _wait_until(func() -> bool: return _net.get_players().size() >= 2, 12.0)
	if not ok:
		_fail("等待客户端 A 加入超时")
		_finish()
		return
	_check(not bool(_find_remote().get("ready", true)), "客户端 A 初始 ready 应为 false")
	ok = await _wait_until(func() -> bool:
		var r := _find_remote()
		return not r.is_empty() and bool(r.get("ready", false)), 12.0)
	if not ok:
		_fail("等待客户端 A ready 超时")
		_finish()
		return
	if not _net.request_start_mission():
		_fail("request_start_mission 失败：%s" % str(_net.last_error))
		_finish()
		return
	_check(Game.phase == Game.Phase.MISSION, "应进入 MISSION")

	# 客户端 A 在任务中离开
	ok = await _wait_until(func() -> bool: return _peer_left_id > 1, 12.0)
	if not ok:
		_fail("任务中客户端 A 离开后主机未收到 peer_left")
		_finish()
		return
	_check(Game.phase == Game.Phase.MISSION, "客户端掉线后主机阶段仍应为 MISSION（游戏继续）")
	_check(_net.get_players().size() == 1, "任务中掉线后主机 roster 应只剩自己")
	_check(int(_net.get_players()[0]["id"]) == 1, "剩余条目应是主机")

	# 主机继续并结束任务
	await get_tree().create_timer(0.2).timeout
	Game.finish_mission("victory", {"kills": 5, "time_seconds": 60.0, "waves_cleared": 1, "players": {1: {"kills": 5, "armor": 90.0}}})
	ok = await _wait_until(func() -> bool: return Game.phase == Game.Phase.RESULT, 3.0)
	if not ok:
		_fail("客户端掉线后主机无法通过 finish_mission 进入 RESULT")
		_finish()
		return
	_check(Game.phase == Game.Phase.RESULT, "主机应仍然可以进入 RESULT")
	_net.return_to_lobby()
	_check(Game.phase == Game.Phase.LOBBY, "主机应可返回 LOBBY")

	# 客户端 B 在 LOBBY 加入
	ok = await _wait_until(func() -> bool: return _net.get_players().size() >= 2, 15.0)
	if not ok:
		_fail("等待客户端 B 加入超时")
		_finish()
		return
	_check(_net.get_players().size() == 2, "返回大厅后应允许新客户端加入")
	_check(not bool(_find_remote().get("ready", true)), "客户端 B 初始 ready 应为 false")
	ok = await _wait_until(func() -> bool:
		var r := _find_remote()
		return not r.is_empty() and bool(r.get("ready", false)), 12.0)
	if not ok:
		_fail("等待客户端 B ready 超时")
		_finish()
		return
	_check(bool(_find_remote().get("ready", false)), "客户端 B ready 应同步")

	# 给 B 留出完成断言的时间，然后主机离开（B 应收到 disconnected + 中文原因）
	await get_tree().create_timer(0.4).timeout
	_net.leave_game()
	await get_tree().create_timer(0.5).timeout
	_check(Game.phase == Game.Phase.MENU, "主机离开后应回到 MENU")
	_finish()


func _process(_delta: float) -> void:
	if _done:
		return
	if Time.get_ticks_msec() - _start_ms > int(OVERALL_TIMEOUT_SEC * 1000.0):
		_fail("extra host 总体超时")
		_finish()


func _find_remote() -> Dictionary:
	for p in _net.get_players():
		if int(p.get("id", 0)) != 1:
			return p
	return {}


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
	printerr("[EXTRA HOST] FAIL: " + msg)


func _finish() -> void:
	if _done:
		return
	_done = true
	if _failures.is_empty():
		print("[EXTRA HOST] PASS: %d 项检查通过" % _checks)
		get_tree().quit(0)
	else:
		printerr("[EXTRA HOST] FAILED: %d 项失败 / %d 项检查" % [_failures.size(), _checks])
		get_tree().quit(1)
