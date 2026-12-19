extends Node
## 双进程 headless 联机冒烟测试 —— client 端。
## 流程：join_game → LOBBY → 校验 roster/ready 规则 → set_ready(true) → MISSION →
##       启动“晚加入”子进程验证任务中拒绝加入 → 等 RESULT 并校验 last_result →
##       等主机返回 LOBBY（ready 重置）→ leave_game → MENU → 退出码 0。
## 退出码 0 成功；1 失败（打印原因）。仅测试使用。

const PORT := 17777
const CLIENT_NAME := "SmokeClient"
const LATE_JOIN_SCENE := "res://tests/net/net_smoke_late_join.tscn"
const OVERALL_TIMEOUT_SEC := 35.0

var _net: Node = null
var _start_ms: int = 0
var _done: bool = false
var _checks: int = 0
var _failures: PackedStringArray = []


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

	# 用房间码加入（覆盖 encode → decode → join_game 全路径）；按 IP/端口加入由场景 2 覆盖。
	var code: String = _net.encode_room_code("127.0.0.1", PORT)
	_check(code.begins_with("GMAE-"), "客户端应能生成房间码")
	var err: Error = _net.join_by_code(code, {"name": CLIENT_NAME})
	if err != OK:
		_fail("join_by_code 失败：%s" % str(_net.last_error))
		_finish()
		return
	_check(Game.phase == Game.Phase.MENU, "客户端连接中仍应停留在 MENU")

	var ok: bool = await _wait_until(func() -> bool: return Game.phase == Game.Phase.LOBBY, 12.0)
	if not ok:
		_fail("客户端未进入 LOBBY（last_error=%s）" % str(_net.last_error))
		_finish()
		return
	_check(Game.phase == Game.Phase.LOBBY, "握手完成后客户端应进入 LOBBY")
	_check(not _net.is_host(), "客户端不应 is_host")
	_check(not _net.is_solo(), "客户端不应 is_solo")
	_check(int(_net.get_local_id()) > 1, "客户端本地 id 应大于 1，实际 %d" % int(_net.get_local_id()))
	_check(_net.get_players().size() == 2, "客户端应看到 2 人 roster")
	_check(_host_ready(), "客户端应看到主机 ready=true")
	var me := _find_self()
	_check(not me.is_empty(), "客户端应看到自己的 roster 条目")
	_check(not bool(me.get("ready", true)), "客户端自身初始 ready 应为 false")
	_check(str(_net.room_code) != "", "客户端应收到主机广播的房间码")
	_check(_net.room_code == code, "客户端收到的房间码应与主机侧编码一致")

	# 客户端不是主机：本地调用 request_start_mission 必须失败，不能触发主机/阶段。
	_check(not _net.request_start_mission(), "客户端调用 request_start_mission 应失败")
	_check(Game.phase == Game.Phase.LOBBY, "客户端失败的开始请求不应改变阶段")
	_net.set_ready(true)
	ok = await _wait_until(func() -> bool:
		var s := _find_self()
		return not s.is_empty() and bool(s.get("ready", false)), 8.0)
	if not ok:
		_fail("客户端 ready 未同步回自身")
		_finish()
		return
	_check(bool(_find_self().get("ready", false)), "set_ready(true) 后自身 ready 应为 true")

	# 等主机开始任务
	ok = await _wait_until(func() -> bool: return Game.phase == Game.Phase.MISSION, 15.0)
	if not ok:
		_fail("等待主机开始任务（MISSION）超时")
		_finish()
		return
	_check(Game.phase == Game.Phase.MISSION, "应进入 MISSION")

	# 在 MISSION 中启动第三个进程，验证任务中拒绝加入
	var child_out: Array = []
	var godot := OS.get_executable_path()
	var project_dir := ProjectSettings.globalize_path("res://")
	var child_args := PackedStringArray(["--headless", "--path", project_dir, LATE_JOIN_SCENE])
	var child_code: int = OS.execute(godot, child_args, child_out, true)
	var child_text := ""
	for line in child_out:
		child_text += str(line) + "\n"
	_check(child_code == 0, "任务中的晚加入客户端应被拒绝并退出 0，实际 %d；输出：%s" % [child_code, child_text])

	# 等主机结束任务 → RESULT
	ok = await _wait_until(func() -> bool: return Game.phase == Game.Phase.RESULT, 15.0)
	if not ok:
		_fail("等待 RESULT 超时（phase=%d）" % Game.phase)
		_finish()
		return
	_check(Game.phase == Game.Phase.RESULT, "应进入 RESULT")
	var lr = Game.last_result
	var result_ok := typeof(lr) == TYPE_DICTIONARY and str((lr as Dictionary).get("result", "")) == "victory"
	_check(result_ok, "客户端结算数据 result 应为 victory，实际：%s" % str(lr))
	if result_ok:
		var stats = (lr as Dictionary).get("stats", {})
		_check(typeof(stats) == TYPE_DICTIONARY and int((stats as Dictionary).get("kills", -1)) == 21, "客户端结算数据 stats.kills 应为 21")
		_check(typeof(stats) == TYPE_DICTIONARY and int((stats as Dictionary).get("waves_cleared", -1)) == 3, "客户端结算数据 waves_cleared 应为 3")

	# 等主机返回大厅
	ok = await _wait_until(func() -> bool: return Game.phase == Game.Phase.LOBBY, 12.0)
	if not ok:
		_fail("等待主机返回大厅超时")
		_finish()
		return
	_check(Game.phase == Game.Phase.LOBBY, "主机返回后客户端应进入 LOBBY")
	_check(_net.get_players().size() == 2, "返回大厅后连接与 roster 应保留")
	_check(not bool(_find_self().get("ready", true)), "返回大厅后客户端 ready 应重置为 false")
	_check(_host_ready(), "返回大厅后主机 ready 仍应为 true")

	# 留一点时间给主机完成“返回大厅后 roster 仍在”的断言，再离开。
	await get_tree().create_timer(0.6).timeout
	# 离开：主机应收到 peer_left
	_net.leave_game()
	await get_tree().create_timer(0.4).timeout
	_check(Game.phase == Game.Phase.MENU, "客户端离开后应回到 MENU")
	_check(_net.get_players().is_empty(), "客户端离开后本地 roster 应清空")
	_finish()


func _process(_delta: float) -> void:
	if _done:
		return
	if Time.get_ticks_msec() - _start_ms > int(OVERALL_TIMEOUT_SEC * 1000.0):
		_fail("client smoke 总体超时（%.0fs）" % OVERALL_TIMEOUT_SEC)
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
	printerr("[SMOKE CLIENT] FAIL: " + msg)


func _finish() -> void:
	if _done:
		return
	_done = true
	if _net != null and str(_net.get_mode()) != "":
		_net.leave_game()
	if _failures.is_empty():
		print("[SMOKE CLIENT] PASS: %d 项检查通过" % _checks)
		get_tree().quit(0)
	else:
		printerr("[SMOKE CLIENT] FAILED: %d 项失败 / %d 项检查" % [_failures.size(), _checks])
		get_tree().quit(1)
