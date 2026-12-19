extends Node
## NetService 单进程测试（headless）。
## 运行：godot --headless --path . res://tests/net/run_net_tests.tscn
## 覆盖：房间码、solo 全流程、主机规则、校验、错误恢复、端口占用。
## 真实主机+客户端的握手/拒绝/RESULT 由 run_net_smoke.tscn 双进程测试覆盖。

const HOST_TEST_PORT_A := 17801
const HOST_TEST_PORT_B := 17802
const HOST_TEST_PORT_C := 17803
const HOST_TEST_PORT_D := 17804

var _failures: PackedStringArray = []
var _checks := 0


func _ready() -> void:
	await get_tree().process_frame
	if Game.net == null:
		_fail("Game.net 为 null：NetService 未被 Game 自动加载（检查 Game._ready 与 src/net/net_service.gd）")
		_finish()
		return
	await _test_room_code()
	await _test_solo_flow()
	await _test_host_rules()
	await _test_validation()
	await _test_guards_and_join_errors()
	await _test_occupied_port()
	await _test_join_failure_recovery()
	_finish()


# ---------------------------------------------------------------------------
# 测试用例
# ---------------------------------------------------------------------------

func _test_room_code() -> void:
	await _hard_reset()
	var net = Game.net
	var code: String = net.encode_room_code("192.168.1.23", 7777)
	_check(code.begins_with("GMAE-"), "房间码应以 GMAE- 开头，实际：%s" % code)
	_check(code.length() < 40, "IPv4 房间码应足够短，实际长度：%d" % code.length())
	var d: Dictionary = net.decode_room_code(code)
	_check(bool(d.get("ok", false)), "合法房间码应解码成功：%s" % str(d))
	_check(str(d.get("address", "")) == "192.168.1.23", "解码地址应往返一致")
	_check(int(d.get("port", 0)) == 7777, "解码端口应往返一致")
	_check(str(d.get("error", "")) == "", "成功时 error 应为空")

	# 复制粘贴友好：小写、带空格和多余连字符
	var messy := "  " + code.to_lower().replace("-", " - ") + "  "
	d = net.decode_room_code(messy)
	_check(bool(d.get("ok", false)), "小写/带空格/带连字符的房间码应可解码")
	_check(str(d.get("address", "")) == "192.168.1.23", "粘性房间码地址应一致")

	# 域名 + 最大端口
	code = net.encode_room_code("my-host.example.com", 65535)
	d = net.decode_room_code(code)
	_check(bool(d.get("ok", false)), "域名房间码应可解码：%s" % str(d))
	_check(str(d.get("address", "")) == "my-host.example.com", "域名应往返一致")
	_check(int(d.get("port", 0)) == 65535, "端口 65535 应往返一致")

	# 非法编码输入
	_check(net.encode_room_code("", 7777) == "", "空地址不应生成房间码")
	_check(net.last_error.contains("地址"), "空地址错误应为中文并提到地址，实际：%s" % net.last_error)
	_check(net.encode_room_code("bad address!", 7777) == "", "非法地址不应生成房间码")
	_check(net.last_error != "", "非法地址应有中文错误")
	_check(net.encode_room_code("192.168.1.5", 0) == "", "端口 0 不应生成房间码")
	_check(net.encode_room_code("192.168.1.5", 70000) == "", "端口 70000 不应生成房间码")
	_check(net.encode_room_code("192.168.1.5", -1) == "", "负端口不应生成房间码")
	_check(net.last_error.contains("端口"), "非法端口错误应提到端口，实际：%s" % net.last_error)

	# 非法解码
	var bad: Dictionary = net.decode_room_code("")
	_check(not bool(bad.get("ok", true)) and str(bad.get("error", "")) != "", "空房间码应解码失败并有中文原因")
	bad = net.decode_room_code("ABCD-1234")
	_check(not bool(bad.get("ok", true)) and str(bad.get("error", "")) != "", "错误前缀应解码失败")
	bad = net.decode_room_code("GMAE-!!!!")
	_check(not bool(bad.get("ok", true)), "非法字符应解码失败")

	# 篡改校验：翻转最后一个字符
	var valid: String = net.encode_room_code("10.0.0.8", 7777)
	var last := valid[valid.length() - 1]
	var repl := "A" if last != "A" else "B"
	var corrupted := valid.substr(0, valid.length() - 1) + repl
	bad = net.decode_room_code(corrupted)
	_check(not bool(bad.get("ok", true)), "被篡改的房间码应解码失败")
	_check(str(bad.get("error", "")).contains("校验"), "篡改错误应提示校验失败，实际：%s" % str(bad.get("error", "")))

	# 截断
	bad = net.decode_room_code(valid.substr(0, 8))
	_check(not bool(bad.get("ok", true)), "截断的房间码应解码失败")

	# 自动局域网 IP（不强制具体值，但不应为空/不应是非法格式）
	var lan: String = net.get_local_lan_ipv4()
	_check(lan != "" and not lan.contains(" "), "自动局域网 IPv4 不应为空，实际：%s" % lan)
	_check(bool(net.decode_room_code(net.encode_room_code(lan, 7777)).get("ok", false)), "自动局域网 IP 应能生成并解码房间码")


func _test_solo_flow() -> void:
	await _hard_reset()
	var net = Game.net
	var roster_events: Array = []
	var on_roster := func(players: Array) -> void:
		roster_events.append(players)
	net.roster_changed.connect(on_roster)

	var err: Error = net.start_solo({"name": "  Test\nPilot  ", "loadout": {"torso": "torso_ranger"}})
	_check(err == OK, "start_solo 应成功，实际错误：%s" % error_string(err))
	_check(Game.phase == Game.Phase.LOBBY, "solo 应进入 LOBBY")
	_check(net.is_solo() and net.is_host(), "solo 应同时是 is_solo 与 is_host")
	_check(net.get_local_id() == 1, "solo 本机 id 应为 1")
	_check(not roster_events.is_empty(), "start_solo 应发出 roster_changed")
	var players: Array = net.get_players()
	_check(players.size() == 1, "solo roster 应只有 1 人")
	_check(int(players[0]["id"]) == 1, "solo roster id 应为 1")
	_check(bool(players[0]["ready"]), "solo 主机应 ready")
	_check(str(players[0]["name"]) == "TestPilot", "名字应去空白/控制字符，实际：%s" % str(players[0]["name"]))
	_check(str(players[0]["loadout"].get("torso", "")) == "torso_ranger", "loadout 应被接受")

	# 外部拿到的是副本
	players[0]["name"] = "Hacked"
	players[0]["loadout"]["torso"] = "hacked"
	var fresh: Array = net.get_players()
	_check(str(fresh[0]["name"]) == "TestPilot", "get_players 应返回副本（名字不可被外部改）")
	_check(str(fresh[0]["loadout"].get("torso", "")) == "torso_ranger", "get_players 应返回深拷贝（loadout 不可被外部改）")
	net.roster_changed.disconnect(on_roster)

	# 主机/单人 ready 不可切换
	net.set_ready(false)
	await _wait_frames(2)
	_check(bool(net.get_players()[0]["ready"]), "solo 主机 ready 应恒为 true")

	# 开始任务
	var started: bool = net.request_start_mission()
	_check(started, "solo request_start_mission 应成功")
	_check(Game.phase == Game.Phase.MISSION, "开始后应进入 MISSION")
	_check(not net.request_start_mission(), "MISSION 中再次开始应失败")
	_check(net.last_error != "", "失败后 last_error 应有原因")

	# 结束任务 → 0.3s 后 RESULT
	Game.finish_mission("victory", {"kills": 12, "time_seconds": 300.0, "waves_cleared": 3, "players": {1: {"kills": 12, "armor": 50.0}}})
	await _wait(0.7)
	_check(Game.phase == Game.Phase.RESULT, "finish_mission 后经延迟应进入 RESULT，实际 phase=%d" % Game.phase)
	_check(str(Game.last_result.get("result", "")) == "victory", "last_result 应保留结果")
	_check(int(Game.last_result.get("stats", {}).get("kills", -1)) == 12, "last_result.stats 应保留")

	# 返回大厅
	net.return_to_lobby()
	await _wait_frames(2)
	_check(Game.phase == Game.Phase.LOBBY, "return_to_lobby 应进入 LOBBY")
	_check(bool(net.get_players()[0]["ready"]), "返回大厅后单人仍 ready")

	# 离开
	net.leave_game()
	await _wait(0.35)
	_check(Game.phase == Game.Phase.MENU, "leave_game 后应回 MENU")
	_check(net.get_players().is_empty(), "离开后 roster 应清空")
	_check(not net.is_host() and not net.is_solo(), "离开后既非主机也非 solo")
	_check(net.room_code == "", "离开后 room_code 应清空")
	_check(net.get_local_id() == 0, "离开后 local id 应为 0")


func _test_host_rules() -> void:
	await _hard_reset()
	var net = Game.net
	var err: Error = net.host_game({"name": "Host"}, HOST_TEST_PORT_A, "127.0.0.1")
	_check(err == OK, "host_game 应成功，实际错误：%s" % error_string(err))
	_check(Game.phase == Game.Phase.LOBBY, "host_game 应进入 LOBBY")
	_check(net.is_host() and not net.is_solo(), "host 应 is_host 且非 solo")
	_check(net.get_local_id() == 1, "主机 id 应为 1")
	var players: Array = net.get_players()
	_check(players.size() == 1 and bool(players[0]["ready"]), "主机 roster 默认 1 人且 ready")
	_check(str(players[0]["name"]) == "Host", "主机名字应生效")
	_check(net.room_code != "", "主机遇有房间码")
	var d: Dictionary = net.decode_room_code(net.room_code)
	_check(bool(d.get("ok", false)) and str(d.get("address", "")) == "127.0.0.1" and int(d.get("port", 0)) == HOST_TEST_PORT_A, "房间码应编码广告地址+端口")
	_check(net.host_address == "127.0.0.1" and net.host_port == HOST_TEST_PORT_A, "host_address/host_port 应可读")

	# 主机 ready 不可切换
	net.set_ready(false)
	await _wait_frames(2)
	_check(bool(net.get_players()[0]["ready"]), "主机 ready 应恒为 true")

	# 主机 loadout 更新会广播本地 roster
	var loadout := {"torso": "torso_ranger", "left_arm": "arm_heavy", "right_arm": "arm_autocannon", "legs": "legs_biped", "backpack": "pack_thruster"}
	var roster_events: Array = []
	var on_roster := func(pl: Array) -> void:
		roster_events.append(pl)
	net.roster_changed.connect(on_roster)
	net.set_loadout(loadout)
	net.roster_changed.disconnect(on_roster)
	_check(not roster_events.is_empty(), "主机 set_loadout 应发出 roster_changed")
	_check(net.get_players()[0]["loadout"] == loadout, "主机 loadout 应更新")
	net.set_loadout(loadout)
	await _wait_frames(1)

	# 开始 + 结算 + 返回
	_check(net.request_start_mission(), "空房间（仅主机）应可开始")
	_check(Game.phase == Game.Phase.MISSION, "进入 MISSION")
	Game.finish_mission("defeat", {"kills": 0, "time_seconds": 5.0, "waves_cleared": 0, "players": {1: {"kills": 0, "armor": 0.0}}})
	await _wait(0.7)
	_check(Game.phase == Game.Phase.RESULT, "应进入 RESULT")
	net.return_to_lobby()
	await _wait_frames(2)
	_check(Game.phase == Game.Phase.LOBBY, "主机应可返回 LOBBY")
	_check(bool(net.get_players()[0]["ready"]), "返回后主机 ready 仍为 true")
	# 非 RESULT 调用 return_to_lobby 应给原因
	net.return_to_lobby()
	_check(net.last_error != "", "LOBBY 中 return_to_lobby 应设置 last_error")

	net.leave_game()
	await _wait(0.45)
	_check(Game.phase == Game.Phase.MENU, "主机离开应回 MENU")
	_check(net.get_players().is_empty() and net.room_code == "", "主机离开应清空会话")
	_check(net.get_mode() == "", "主机离开后 mode 应为空")


func _test_validation() -> void:
	await _hard_reset()
	var net = Game.net
	var default_loadout: Dictionary = (Game.DEFAULT_LOADOUT as Dictionary).duplicate(true)

	# 非字符串名字 → Pilot；非字典 loadout → 默认
	var err: Error = net.start_solo({"name": 12345, "loadout": "not-a-dict"})
	_check(err == OK, "start_solo 应接受并修正非法 profile")
	var p: Dictionary = net.get_players()[0]
	_check(str(p["name"]) == "Pilot", "非字符串名字应回退 Pilot，实际：%s" % str(p["name"]))
	_check(p["loadout"] == default_loadout, "非字典 loadout 应回退默认配装")
	net.leave_game()
	await _wait(0.1)

	# 空白名字 → Pilot；空字典 → 默认配装
	net.start_solo({"name": "   ", "loadout": {}})
	p = net.get_players()[0]
	_check(str(p["name"]) == "Pilot", "空白名字应回退 Pilot")
	_check(p["loadout"] == default_loadout, "空 loadout 应回退默认配装")
	net.leave_game()
	await _wait(0.1)

	# 超长名字截断到 16
	var long_name := "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
	net.start_solo({"name": long_name, "loadout": default_loadout.duplicate(true)})
	p = net.get_players()[0]
	_check(str(p["name"]) == long_name.substr(0, 16), "长名字应截断到16字符，实际：%s" % str(p["name"]))
	_check(str(p["name"]).length() == 16, "名字长度应为16")
	net.leave_game()
	await _wait(0.1)

	# 控制字符移除
	var noisy_name: String = "A" + char(7) + "B" + "\n" + "C" + char(8) + "D"
	net.start_solo({"name": noisy_name, "loadout": {"torso": 5, "legs": "legs_biped"}})
	p = net.get_players()[0]
	_check(str(p["name"]) == "ABCD", "控制字符应被移除，实际：%s" % str(p["name"]))
	_check(p["loadout"].get("legs", "") == "legs_biped", "loadout 中合法的字符串项应保留")
	_check(not p["loadout"].has("torso"), "loadout 中非字符串值应被丢弃")
	net.leave_game()
	await _wait(0.1)

	# profile 深拷贝：调用方之后修改入参不应影响 roster
	var ld: Dictionary = default_loadout.duplicate(true)
	net.start_solo({"name": "Copy", "loadout": ld})
	ld["torso"] = "mutated"
	_check(str(net.get_players()[0]["loadout"].get("torso", "")) == str(default_loadout.get("torso", "")), "profile loadout 应深拷贝")
	net.leave_game()
	await _wait(0.1)

	# 默认配装确实是 Game.DEFAULT_LOADOUT 的深拷贝
	net.start_solo({})
	_check(net.get_players()[0]["loadout"] == default_loadout, "缺省 profile 应使用默认配装")
	_check(net.get_players()[0]["loadout"] != null, "默认配装应存在")
	net.leave_game()
	await _wait(0.1)


func _test_guards_and_join_errors() -> void:
	await _hard_reset()
	var net = Game.net

	# 不在 LOBBY 时不能开始
	_check(not net.request_start_mission() and net.last_error != "", "MENU 中 request_start_mission 应失败并给原因")

	# 加入参数错误
	var err: Error = net.join_game("", 7777, {})
	_check(err != OK, "空地址加入应失败")
	_check(net.last_error.contains("地址"), "空地址错误应为中文并提到地址")
	err = net.join_game("bad address", 7777, {})
	_check(err != OK and net.last_error != "", "非法地址加入应失败并有中文原因")
	err = net.join_game("127.0.0.1", 0, {})
	_check(err != OK and net.last_error.contains("端口"), "非法端口加入应失败并提到端口")
	var code_err: Error = net.join_by_code("GMAE-AAAA-AAAA-AAAA-AAAA", {})
	_check(code_err != OK and net.last_error.contains("校验"), "坏房间码加入应失败并给中文校验原因，实际：%s" % net.last_error)
	_check(net.get_mode() == "" and Game.phase == Game.Phase.MENU, "加入失败后应回到可操作状态")
	_check(net.get_players().is_empty(), "加入失败后 roster 应为空")

	# 失败后仍能正常开始
	_check(net.start_solo({}) == OK and Game.phase == Game.Phase.LOBBY, "加入失败后仍可正常开始")
	# 已在会话中时拒绝其它入口
	_check(net.start_solo({}) != OK, "会话中 start_solo 应失败")
	_check(net.host_game({}, HOST_TEST_PORT_B, "127.0.0.1") != OK, "会话中 host_game 应失败")
	_check(net.join_game("127.0.0.1", HOST_TEST_PORT_B, {}) != OK, "会话中 join_game 应失败")
	net.leave_game()
	await _wait(0.3)

	# 主机参数错误
	_check(net.host_game({}, 0, "") != OK, "端口 0 建房应失败")
	_check(net.host_game({}, 70000, "") != OK, "端口 70000 建房应失败")
	_check(net.host_game({}, HOST_TEST_PORT_B, "bad address!") != OK, "非法对外地址建房应失败")
	_check(net.get_mode() == "" and Game.phase == Game.Phase.MENU, "建房失败后应回到可操作状态")
	_check(not net.is_host(), "建房失败后不应是主机")


func _test_occupied_port() -> void:
	await _hard_reset()
	var net = Game.net
	var blocker := ENetMultiplayerPeer.new()
	var err := blocker.create_server(HOST_TEST_PORT_C, 1)
	if err != OK:
		print("[NET TEST] 跳过端口占用检查：测试用阻塞端口无法创建（%s）" % error_string(err))
		return
	var herr: Error = net.host_game({}, HOST_TEST_PORT_C, "127.0.0.1")
	_check(herr != OK, "端口被占用时 host_game 应失败")
	_check(net.last_error != "", "端口占用应有中文原因")
	_check(net.last_error.contains("端口"), "端口占用原因应提到端口，实际：%s" % net.last_error)
	_check(net.get_mode() == "" and Game.phase == Game.Phase.MENU, "端口占用失败后应回到可操作状态")
	blocker.close()
	await _wait_frames(3)


func _test_join_failure_recovery() -> void:
	await _hard_reset()
	var net = Game.net
	# GDScript 的 lambda 按值捕获局部变量；用 Array（引用类型）接信号参数。
	var captured: Array = []
	var on_failed := func(r: String) -> void:
		captured.append(r)
	net.connection_failed.connect(on_failed)
	var err: Error = net.join_game("127.0.0.1", HOST_TEST_PORT_D, {})
	_check(err == OK, "加入未监听的合法地址/端口应返回 OK（失败异步到达），实际：%s" % error_string(err))
	var t0 := Time.get_ticks_msec()
	while captured.is_empty() and Time.get_ticks_msec() - t0 < 13000:
		await get_tree().process_frame
	net.connection_failed.disconnect(on_failed)
	var reason := str(captured[0]) if not captured.is_empty() else ""
	_check(reason != "", "连接未监听端口应在超时内发出 connection_failed（避免 UI 永远卡在连接中）")
	_check(reason.contains("连接") or reason.contains("超时") or reason.contains("主机"), "连接失败原因应为中文，实际：%s" % reason)
	_check(Game.phase == Game.Phase.MENU, "连接失败后应停留在 MENU")
	_check(net.get_mode() == "", "连接失败后会话模式应清空")
	_check(net.get_players().is_empty(), "连接失败后 roster 应为空")
	_check(net.start_solo({}) == OK, "连接失败后应可立即重新开始单人")
	net.leave_game()
	await _wait(0.3)


# ---------------------------------------------------------------------------
# 工具
# ---------------------------------------------------------------------------

func _hard_reset() -> void:
	var net = Game.net
	if net != null and net.get_mode() != "":
		net.leave_game()
	await _wait(0.45)
	Game.set_phase(Game.Phase.MENU)
	Game.last_result = {}
	await _wait_frames(2)


func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func _wait_frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _check(cond: bool, msg: String) -> bool:
	_checks += 1
	if not cond:
		_fail(msg)
	return cond


func _fail(msg: String) -> void:
	_failures.append(msg)
	printerr("[NET TEST] FAIL: " + msg)


func _finish() -> void:
	if _failures.is_empty():
		print("[NET TEST] PASS: %d 项检查通过" % _checks)
		get_tree().quit(0)
	else:
		printerr("[NET TEST] FAILED: %d 项失败 / %d 项检查" % [_failures.size(), _checks])
		get_tree().quit(1)
