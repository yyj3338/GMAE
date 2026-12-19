extends Node
## 补充 smoke 场景 —— client 端。角色由 `-- a` / `-- b` 用户参数指定：
##   a：加入并 ready → 进入 MISSION → 主动 leave_game（验证主机会收到 peer_left 并继续）
##   b：加入并 ready（主机已从 RESULT 返回 LOBBY）→ 等主机离开 → 收到 disconnected + 中文原因 → MENU
## 端口 17778（测试用）。

const PORT := 17778
const OVERALL_TIMEOUT_SEC := 35.0

var _net: Node = null
var _role: String = "a"
var _start_ms: int = 0
var _done: bool = false
var _checks: int = 0
var _failures: PackedStringArray = []
var _disconnect_reason: String = ""
var _connection_fail_reason: String = ""


func _ready() -> void:
	_start_ms = Time.get_ticks_msec()
	var user_args := OS.get_cmdline_user_args()
	if user_args.size() > 0:
		_role = str(user_args[0])
	_net = Game.net
	if _net == null:
		_fail("Game.net 为 null")
		_finish()
		return
	await get_tree().process_frame
	Game.set_phase(Game.Phase.MENU)
	await get_tree().process_frame
	_net.disconnected.connect(func(reason: String) -> void: _disconnect_reason = reason)
	_net.connection_failed.connect(func(reason: String) -> void: _connection_fail_reason = reason)

	var err: Error = _net.join_game("127.0.0.1", PORT, {"name": "ExtraClient" + _role.to_upper()})
	if err != OK:
		_fail("join_game 失败：%s" % str(_net.last_error))
		_finish()
		return
	var ok: bool = await _wait_until(func() -> bool:
		return Game.phase == Game.Phase.LOBBY or _connection_fail_reason != "", 12.0)
	if _connection_fail_reason != "":
		_fail("连接失败：%s" % _connection_fail_reason)
		_finish()
		return
	if not ok:
		_fail("未进入 LOBBY（last_error=%s）" % str(_net.last_error))
		_finish()
		return
	_check(Game.phase == Game.Phase.LOBBY, "客户端应进入 LOBBY")
	_check(_net.get_players().size() == 2, "客户端应看到 2 人 roster")
	_check(not bool(_find_self().get("ready", true)), "客户端初始 ready 应为 false")
	_check(_host_ready(), "主机 ready 应为 true")
	_net.set_ready(true)
	ok = await _wait_until(func() -> bool:
		var s := _find_self()
		return not s.is_empty() and bool(s.get("ready", false)), 8.0)
	if not ok:
		_fail("ready 未同步")
		_finish()
		return

	if _role == "a":
		ok = await _wait_until(func() -> bool: return Game.phase == Game.Phase.MISSION, 15.0)
		if not ok:
			_fail("角色 A 未进入 MISSION")
			_finish()
			return
		_check(Game.phase == Game.Phase.MISSION, "角色 A 应进入 MISSION")
		await get_tree().create_timer(0.4).timeout
		_net.leave_game()
		await get_tree().create_timer(0.4).timeout
		_check(Game.phase == Game.Phase.MENU, "角色 A 任务中主动离开后应回到 MENU")
		_check(_net.get_players().is_empty(), "角色 A 离开后本地 roster 应清空")
		_finish()
		return

	# 角色 B：等主机离开
	ok = await _wait_until(func() -> bool:
		return _disconnect_reason != "" and Game.phase == Game.Phase.MENU, 15.0)
	if not ok:
		_fail("角色 B 未收到主机的 disconnected 或未回到 MENU（reason=%s phase=%d）" % [_disconnect_reason, Game.phase])
		_finish()
		return
	_check(_disconnect_reason != "", "主机离开应发出 disconnected")
	_check(_disconnect_reason.contains("房主"), "主机离开原因应为中文并说明房主离开，实际：%s" % _disconnect_reason)
	_check(Game.phase == Game.Phase.MENU, "主机离开后客户端应回到 MENU")
	_check(str(_net.last_disconnect_reason) != "", "NetService 应记录 last_disconnect_reason 供 MainMenu 显示")
	var taken := ""
	if _net.has_method("take_disconnect_reason"):
		taken = str(_net.take_disconnect_reason())
	_check(taken != "" and taken == _disconnect_reason, "take_disconnect_reason 应返回并可一次性取走原因，实际：%s" % taken)
	_check(_net.get_players().is_empty(), "断开后本地 roster 应清空")
	_finish()


func _process(_delta: float) -> void:
	if _done:
		return
	if Time.get_ticks_msec() - _start_ms > int(OVERALL_TIMEOUT_SEC * 1000.0):
		_fail("extra client(%s) 总体超时" % _role)
		_finish()


func _find_self() -> Dictionary:
	var id := int(_net.get_local_id())
	for p in _net.get_players():
		if int(p.get("id", 0)) == id:
			return p
	return {}


func _host_ready() -> bool:
	for p in _net.get_players():
		if int(p.get("id", 0)) == 1:
			return bool(p.get("ready", false))
	return false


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
	printerr("[EXTRA CLIENT %s] FAIL: " % _role + msg)


func _finish() -> void:
	if _done:
		return
	_done = true
	if _net != null and str(_net.get_mode()) != "":
		_net.leave_game()
	if _failures.is_empty():
		print("[EXTRA CLIENT %s] PASS: %d 项检查通过" % [_role, _checks])
		get_tree().quit(0)
	else:
		printerr("[EXTRA CLIENT %s] FAILED: %d 项失败 / %d 项检查" % [_role, _failures.size(), _checks])
		get_tree().quit(1)
