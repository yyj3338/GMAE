extends Node
## 双进程冒烟的子进程：在主机 MISSION 阶段尝试加入，必须被主机拒绝并给出中文原因。
## 由 net_smoke_client.gd 通过 OS.execute 启动。退出码 0 表示按预期被拒绝，1 表示异常。

const PORT := 17777
const TIMEOUT_SEC := 12.0

var _net: Node = null
var _done: bool = false
var _reason: String = ""
var _failed_as_expected: bool = false
var _unexpected_lobby: bool = false
var _timed_out: bool = false
var _start_ms: int = 0


func _ready() -> void:
	_start_ms = Time.get_ticks_msec()
	_net = Game.net
	if _net == null:
		printerr("[SMOKE LATE] FAIL: Game.net 为 null")
		get_tree().quit(1)
		return
	await get_tree().process_frame
	Game.set_phase(Game.Phase.MENU)
	await get_tree().process_frame
	_net.connection_failed.connect(_on_connection_failed)
	_net.disconnected.connect(_on_disconnected)
	var err: Error = _net.join_game("127.0.0.1", PORT, {"name": "LateJoiner"})
	if err != OK:
		printerr("[SMOKE LATE] FAIL: join_game 失败：%s" % str(_net.last_error))
		get_tree().quit(1)
		return
	while not _done:
		if Game.phase == Game.Phase.LOBBY:
			_unexpected_lobby = true
			_done = true
			break
		if Time.get_ticks_msec() - _start_ms > int(TIMEOUT_SEC * 1000.0):
			_timed_out = true
			_done = true
			break
		await get_tree().process_frame
	if _unexpected_lobby:
		printerr("[SMOKE LATE] FAIL: 任务中竟然成功进入 LOBBY")
		_net.leave_game()
		get_tree().quit(1)
		return
	if _timed_out:
		printerr("[SMOKE LATE] FAIL: 等待拒绝超时（未收到中文拒绝原因）")
		_net.leave_game()
		get_tree().quit(1)
		return
	if _failed_as_expected:
		print("[SMOKE LATE] PASS: 任务中加入被拒绝：%s" % _reason)
		get_tree().quit(0)
	else:
		printerr("[SMOKE LATE] FAIL: 收到失败但不是预期的任务中拒绝原因：%s" % _reason)
		_net.leave_game()
		get_tree().quit(1)


func _on_connection_failed(reason: String) -> void:
	_reason = reason
	_failed_as_expected = reason.contains("任务已开始")
	_done = true


func _on_disconnected(reason: String) -> void:
	_reason = reason
	_failed_as_expected = reason.contains("任务已开始")
	_done = true
