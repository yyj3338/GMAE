extends Node
## 第 4 路 UI 测试（headless）。
## 运行：godot --headless --path . res://tests/ui/run_ui_tests.tscn
## 使用 tests/ui/fake_net.gd 模拟主机/客户端/单人，不建立真实网络。
## 覆盖：四场景加载与根类型、MainMenu 空 net/创建/加入/房间码/连接中恢复、
## LobbyPanel 宽度/名单/准备/开始/离开/客户端分支、ResultScreen 主机/客户端/空数据、
## HUD 状态/波次/通知/命中/受击/阵亡/任务结束、暂停层与鼠标捕获。

const FAKE_NET_PATH := "res://tests/ui/fake_net.gd"

const SCENE_MAIN_MENU := "res://src/ui/main_menu.tscn"
const SCENE_LOBBY_PANEL := "res://src/ui/lobby_panel.tscn"
const SCENE_HUD := "res://src/ui/hud.tscn"
const SCENE_RESULT_SCREEN := "res://src/ui/result_screen.tscn"

var _failures: PackedStringArray = []
var _checks := 0
var _real_net: Node = null
var _fake: Node = null


func _ready() -> void:
	await get_tree().process_frame
	# headless 默认窗口是 64x64，不代表运行时尺寸；测试按契约基准 1280x720 布局。
	get_window().size = Vector2i(1280, 720)
	await _wait_frames(2)
	_real_net = Game.net
	_fake = load(FAKE_NET_PATH).new()
	_fake.name = "FakeNet"
	add_child(_fake)
	await _test_scenes_exist()
	await _test_main_menu_null_net()
	await _test_main_menu_with_fake_net()
	await _test_main_menu_disconnect_reason()
	await _test_lobby_solo()
	await _test_lobby_host_and_client()
	await _test_result_screen()
	await _test_hud_events()
	await _test_hud_pause_and_mouse()
	await _test_hud_null_net()
	await _test_layout_1080p()
	Game.net = _real_net
	Game.set_phase(Game.Phase.MENU)
	Game.last_result = {}
	_finish()


# ---------------------------------------------------------------------------
# 场景加载
# ---------------------------------------------------------------------------

func _test_scenes_exist() -> void:
	for path in [SCENE_MAIN_MENU, SCENE_LOBBY_PANEL, SCENE_HUD, SCENE_RESULT_SCREEN]:
		_check(ResourceLoader.exists(path), "缺少场景：%s" % path)
		if ResourceLoader.exists(path):
			var res = load(path)
			_check(res is PackedScene, "%s 应为 PackedScene" % path)
			if res is PackedScene:
				var inst = (res as PackedScene).instantiate()
				_check(inst is Control, "%s 根节点应为 Control，实际：%s" % [path, inst.get_class()])
				if inst is Control:
					_check((inst as Control).anchors_preset >= 0, "场景可实例化")
				inst.free()


# ---------------------------------------------------------------------------
# MainMenu
# ---------------------------------------------------------------------------

func _test_main_menu_null_net() -> void:
	Game.net = null
	Game.set_phase(Game.Phase.MENU)
	var menu = _new_ui(SCENE_MAIN_MENU)
	await _wait_frames(3)
	_check(menu != null and menu.is_inside_tree(), "MainMenu 在 Game.net 为空时应能进入场景树")
	_check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "MainMenu 应确保鼠标可见")
	var err := _find(menu, "ErrorLabel")
	_check(err is Label and (err as Label).is_visible_in_tree() and str((err as Label).text).contains("网络服务未就绪"), "Game.net 为空时应有中文错误提示，实际：%s" % _text_of(err))
	_check(_button(menu, "SoloButton") != null and _button(menu, "SoloButton").disabled, "Game.net 为空时单人按钮应禁用")
	_check(_button(menu, "CreateRoomButton") != null and _button(menu, "CreateRoomButton").disabled, "Game.net 为空时创建房间按钮应禁用")
	_check(_button(menu, "JoinRoomButton") != null and _button(menu, "JoinRoomButton").disabled, "Game.net 为空时加入房间按钮应禁用")
	_check(_button(menu, "QuitButton") != null and not _button(menu, "QuitButton").disabled, "退出按钮应保持可用")
	_check(menu.size.x > 100.0 and menu.size.y > 100.0, "MainMenu 应铺满视口（%.0fx%.0f）" % [menu.size.x, menu.size.y])
	await _end_test(menu)


func _test_main_menu_with_fake_net() -> void:
	_setup_fake("host", [{"id": 1, "name": "Host", "ready": true, "loadout": {}}], 1)
	Game.set_phase(Game.Phase.MENU)
	var menu = _new_ui(SCENE_MAIN_MENU)
	await _wait_frames(3)
	_check(_button(menu, "SoloButton") != null and not _button(menu, "SoloButton").disabled, "有 net 时单人按钮应可用")
	_check(_button(menu, "CreateRoomButton") != null and not _button(menu, "CreateRoomButton").disabled, "有 net 时创建房间按钮应可用")
	_check(_button(menu, "JoinRoomButton") != null and not _button(menu, "JoinRoomButton").disabled, "有 net 时加入房间按钮应可用")
	_check(not _visible(menu, "CreatePanel"), "初始不显示创建房间面板")
	_check(not _visible(menu, "JoinPanel"), "初始不显示加入房间面板")
	_check(_has_text(menu, "房间码") and _has_text(menu, "中继") and _has_text(menu, "UDP"), "主菜单应说明房间码/无中继/公网 UDP 端口")
	_check_within(menu, "Content", "720p MainMenu 内容")

	# 呼号长度限制
	var name_edit = _find(menu, "NameEdit") as LineEdit
	_check(name_edit != null and name_edit.max_length == 16, "呼号输入应限制 16 字符")

	# 单人：提交去空白呼号 + 完整配装，进入连接中状态
	name_edit.text = "  Tester  "
	_button(menu, "SoloButton").pressed.emit()
	await _wait_frames(2)
	var c := _last_call("start_solo")
	_check(not c.is_empty(), "单人开始应调用 start_solo")
	_check(str((c.get("profile", {}) as Dictionary).get("name", "")) == "Tester", "应提交去除首尾空白后的呼号")
	var sent_loadout = (c.get("profile", {}) as Dictionary).get("loadout", {})
	_check(typeof(sent_loadout) == TYPE_DICTIONARY and (sent_loadout as Dictionary).has("torso") and (sent_loadout as Dictionary).has("legs"), "profile 应带完整配装")
	_check(_visible(menu, "StatusLabel") and _text(menu, "StatusLabel").contains("连接中"), "点击后应显示“连接中…”")
	_check(_button(menu, "SoloButton").disabled, "连接中应禁用重复点击")
	_check(_find(menu, "NameEdit").get("editable") == false, "连接中呼号输入应禁用")
	# 失败 → 恢复
	_fake.connection_failed.emit("测试连接失败：中文原因")
	await _wait_frames(2)
	_check(_visible(menu, "ErrorLabel") and _text(menu, "ErrorLabel").contains("测试连接失败"), "失败后应显示中文原因")
	_check(not _button(menu, "SoloButton").disabled, "失败后按钮应恢复可用")
	_check(not _visible(menu, "StatusLabel"), "失败后连接中状态应结束")

	# 创建房间面板
	_button(menu, "CreateRoomButton").pressed.emit()
	await _wait_frames(1)
	_check(_visible(menu, "CreatePanel"), "点击创建房间应显示创建面板")
	_check(not _visible(menu, "JoinPanel"), "创建面板显示时加入面板应隐藏")
	_check_within(menu, "Content", "720p MainMenu 创建面板")
	(_find(menu, "PortEdit") as LineEdit).text = "99999"
	_button(menu, "CreateConfirmButton").pressed.emit()
	await _wait_frames(1)
	_check(not _called("host_game"), "非法端口不应调用 host_game")
	_check(_visible(menu, "ErrorLabel") and _text(menu, "ErrorLabel").contains("端口"), "非法端口应有中文错误")
	(_find(menu, "PortEdit") as LineEdit).text = "7777"
	(_find(menu, "AdvertiseEdit") as LineEdit).text = "192.168.1.50"
	_button(menu, "CreateConfirmButton").pressed.emit()
	await _wait_frames(1)
	c = _last_call("host_game")
	_check(not c.is_empty() and int(c.get("port", 0)) == 7777 and str(c.get("advertised_address", "")) == "192.168.1.50", "创建房间应传端口与对外地址")
	_check(_button(menu, "CreateConfirmButton").disabled, "host 请求期间应禁用按钮")
	_fake.connection_failed.emit("端口被占用或被防火墙拦截")
	await _wait_frames(2)
	_check(not _button(menu, "CreateConfirmButton").disabled, "host 失败后应恢复")

	# 加入房间面板：地址+端口
	_button(menu, "JoinRoomButton").pressed.emit()
	await _wait_frames(1)
	_check(_visible(menu, "JoinPanel"), "点击加入房间应显示加入面板")
	_check(not _visible(menu, "CreatePanel"), "加入面板显示时创建面板应隐藏")
	(_find(menu, "JoinAddressEdit") as LineEdit).text = "192.168.1.50"
	(_find(menu, "JoinPortEdit") as LineEdit).text = "7777"
	_button(menu, "JoinConfirmButton").pressed.emit()
	await _wait_frames(1)
	c = _last_call("join_game")
	_check(not c.is_empty() and str(c.get("address", "")) == "192.168.1.50" and int(c.get("port", 0)) == 7777, "加入应传地址和端口")
	_fake.connection_failed.emit("连接超时：无法连接到主机")
	await _wait_frames(2)
	# 空地址不调用
	(_find(menu, "JoinAddressEdit") as LineEdit).text = "   "
	_button(menu, "JoinConfirmButton").pressed.emit()
	await _wait_frames(1)
	_check(_visible(menu, "ErrorLabel") and _text(menu, "ErrorLabel").contains("地址"), "空地址应有中文提示")
	_check_within(menu, "Content", "720p MainMenu 加入面板+错误")

	# 房间码加入
	(_find(menu, "JoinCodeEdit") as LineEdit).text = "GMAE-AAAA-BBBB-CCCC-DDDD"
	_button(menu, "JoinByCodeButton").pressed.emit()
	await _wait_frames(1)
	c = _last_call("join_by_code")
	_check(not c.is_empty() and str(c.get("code", "")) == "GMAE-AAAA-BBBB-CCCC-DDDD", "房间码加入应传房间码")
	_fake.connection_failed.emit("房间码校验失败：请确认已完整复制")
	await _wait_frames(2)
	(_find(menu, "JoinCodeEdit") as LineEdit).text = "   "
	_button(menu, "JoinByCodeButton").pressed.emit()
	await _wait_frames(1)
	_check(_visible(menu, "ErrorLabel") and _text(menu, "ErrorLabel").contains("房间码"), "空房间码应有中文提示")

	await _end_test(menu)


func _test_main_menu_disconnect_reason() -> void:
	# 主机离开后客户端回 MENU；新创建的 MainMenu 要显示一次中文原因。
	_setup_fake("host", [{"id": 1, "name": "Host", "ready": true, "loadout": {}}], 1)
	_fake.disconnect_reason_to_take = "房主已离开房间"
	Game.set_phase(Game.Phase.MENU)
	var menu = _new_ui(SCENE_MAIN_MENU)
	await _wait_frames(3)
	_check(_visible(menu, "ErrorLabel") and _text(menu, "ErrorLabel").contains("房主已离开房间"), "MainMenu 创建时应显示一次主机断开原因，实际：%s" % _text(menu, "ErrorLabel"))
	_check(str(_fake.disconnect_reason_to_take) == "", "MainMenu 读取后应清空一次性断开原因")
	await _free_ui(menu)
	var menu2 = _new_ui(SCENE_MAIN_MENU)
	await _wait_frames(3)
	_check(not _visible(menu2, "ErrorLabel"), "主机断开原因只应显示一次，重建菜单后不再显示")
	await _end_test(menu2)


# ---------------------------------------------------------------------------
# LobbyPanel
# ---------------------------------------------------------------------------

func _test_lobby_solo() -> void:
	_setup_fake("solo", [{"id": 1, "name": "SoloPilot", "ready": true, "loadout": {}}], 1)
	Game.set_phase(Game.Phase.LOBBY)
	var panel = _new_ui(SCENE_LOBBY_PANEL)
	await _wait_frames(3)
	_check(panel.custom_minimum_size.x >= 420.0, "LobbyPanel 最小宽度应 >= 420，实际 %.1f" % panel.custom_minimum_size.x)
	_check(panel.size.x >= 400.0 and panel.size.x <= 440.0, "LobbyPanel 宽度应约 420，实际 %.1f" % panel.size.x)
	_check(panel.size.x < get_viewport().get_visible_rect().size.x, "LobbyPanel 不应铺满全屏遮挡右侧 Garage")
	_check(panel.size_flags_horizontal == Control.SIZE_SHRINK_BEGIN, "LobbyPanel 不应在 HBox 中被拉伸")
	_check(_text(panel, "ModeLabel").contains("单人"), "单人模式应显示“单人”，实际：%s" % _text(panel, "ModeLabel"))
	_check(_visible(panel, "StartButton") and not _button(panel, "StartButton").disabled, "单人模式应显示并启用开始任务")
	_check(not _button(panel, "ReadyButton").visible, "单人模式不应显示准备按钮")
	_check(_text(panel, "RosterCount") == "1/4", "名单计数应为 1/4，实际：%s" % _text(panel, "RosterCount"))
	_check(_visible(panel, "PlayerRow0") and not _visible(panel, "PlayerRow1"), "应只显示 1 行名单")
	_check(_has_text(panel, "SoloPilot"), "名单应显示玩家名 SoloPilot")
	_check(_has_text(panel, "房主"), "名单应显示房主标识")
	_check(_text(panel, "SelfStatus").contains("房主"), "主机应显示你的状态：房主")
	_check(_text(panel, "StartHint").contains("单人"), "单人提示应说明自动准备")
	_check(_text(panel, "CodeEdit") == "", "单人模式房间码应为空")
	_check(_button(panel, "CopyCodeButton").disabled, "单人模式复制按钮应禁用")

	# 开始任务
	_button(panel, "StartButton").pressed.emit()
	await _wait_frames(2)
	_check(_called("request_start_mission"), "点击开始应调用 request_start_mission")
	_check(Game.phase == Game.Phase.MISSION, "开始成功后应进入 MISSION")
	# 失败路径：显示原因
	_fake.next_start_result = false
	_fake.next_start_error = "还有玩家未准备，无法开始任务"
	_button(panel, "StartButton").pressed.emit()
	await _wait_frames(2)
	_check(_visible(panel, "ErrorLabel") and _text(panel, "ErrorLabel").contains("未准备"), "开始失败应显示中文原因")

	# 离开
	_button(panel, "LeaveButton").pressed.emit()
	await _wait_frames(2)
	_check(_called("leave_game"), "点击离开应调用 leave_game")
	_check(Game.phase == Game.Phase.MENU, "离开后应回到 MENU（由 NetService/fake 负责）")
	await _end_test(panel)


func _test_lobby_host_and_client() -> void:
	# 主机：1 个未准备客户端
	_setup_fake("host", [
		{"id": 1, "name": "HostPilot", "ready": true, "loadout": {}},
		{"id": 2, "name": "Guest", "ready": false, "loadout": {}},
	], 1, "GMAE-TEST-CODE", "192.168.1.50", 7777)
	Game.set_phase(Game.Phase.LOBBY)
	var panel = _new_ui(SCENE_LOBBY_PANEL)
	await _wait_frames(3)
	_check(_text(panel, "ModeLabel").contains("主机"), "应显示主机模式")
	_check(_text(panel, "CodeEdit") == "GMAE-TEST-CODE", "应显示房间码")
	_check(not _button(panel, "CopyCodeButton").disabled, "有房间码时复制按钮应可用")
	_check(_visible(panel, "AddressLabel") and _text(panel, "AddressLabel").contains("192.168.1.50:7777"), "有地址时应显示 地址:端口")
	_check(_visible(panel, "PlayerRow1") and not _visible(panel, "PlayerRow2"), "应显示两行名单")
	_check(_has_text(panel, "Guest") and _has_text(panel, "未准备"), "应显示客户端未准备")
	_check(_has_text(panel, "HostPilot"), "应显示主机名")
	_check(_text(panel, "SelfStatus").contains("房主"), "主机自身状态应为房主")
	_check(_button(panel, "StartButton").disabled, "有客户端未准备时开始按钮应禁用")
	_check(_text(panel, "StartHint").contains("未准备"), "提示应说明等待未准备玩家")
	_check(not _button(panel, "ReadyButton").visible, "主机不显示准备按钮")

	# 复制房间码
	_button(panel, "CopyCodeButton").pressed.emit()
	await _wait_frames(1)
	_check(_visible(panel, "InfoLabel") and _text(panel, "InfoLabel").contains("已复制"), "复制房间码应有提示")

	# 客户端准备 → 主机名单刷新 → 开始可用
	_fake.players[1]["ready"] = true
	_fake.roster_changed.emit(_fake.get_players())
	await _wait_frames(2)
	_check(not _button(panel, "StartButton").disabled, "全部 ready 后开始按钮应启用")
	_check(_text(panel, "StartHint").contains("可以开始"), "全部 ready 后提示应说明可以开始")
	_check(_has_text(panel, "已准备"), "名单应显示已准备")
	# 开始失败显示原因
	_fake.next_start_result = false
	_fake.next_start_error = "当前不在大厅阶段，无法开始任务"
	_button(panel, "StartButton").pressed.emit()
	await _wait_frames(2)
	_check(_visible(panel, "ErrorLabel") and _text(panel, "ErrorLabel").contains("大厅"), "开始失败应显示原因")

	# 客户端掉线：roster_changed + peer_left
	_fake.players = [_fake.players[0]]
	_fake.roster_changed.emit(_fake.get_players())
	await _wait_frames(1)
	_fake.peer_left.emit(2)
	await _wait_frames(2)
	_check(_visible(panel, "InfoLabel") and _text(panel, "InfoLabel").contains("Guest"), "peer_left 应提示离开的玩家名")
	_check(not _visible(panel, "PlayerRow1"), "离开后名单行应隐藏")
	_check(_text(panel, "RosterCount") == "1/4", "离开后名单计数应更新")
	await _end_test(panel)

	# 客户端视角
	_setup_fake("client", [
		{"id": 1, "name": "HostPilot", "ready": true, "loadout": {}},
		{"id": 2, "name": "Guest", "ready": false, "loadout": {}},
	], 2, "GMAE-TEST-CODE", "127.0.0.1", 7777)
	Game.set_phase(Game.Phase.LOBBY)
	var panel2 = _new_ui(SCENE_LOBBY_PANEL)
	await _wait_frames(3)
	_check(_text(panel2, "ModeLabel").contains("客户端"), "应显示客户端模式")
	_check(_button(panel2, "StartButton") != null and not _button(panel2, "StartButton").visible, "客户端不应显示开始按钮")
	var ready_btn = _button(panel2, "ReadyButton")
	_check(ready_btn != null and ready_btn.visible and not ready_btn.disabled and ready_btn.text == "准备", "客户端应显示准备按钮")
	_check(_has_text(panel2, "Guest") and _has_text(panel2, "未准备"), "客户端应看到自己未准备")
	_check(_text(panel2, "SelfStatus").contains("未准备"), "客户端自身状态应为未准备")
	_check(_text(panel2, "StartHint").contains("准备"), "客户端提示应提示点击准备")
	_check(_text(panel2, "CodeEdit") == "GMAE-TEST-CODE", "客户应显示主机广播的房间码")
	_check(_visible(panel2, "AddressLabel") and _text(panel2, "AddressLabel").contains("127.0.0.1:7777"), "客户端应显示连接的地址")

	# 点击准备
	ready_btn.pressed.emit()
	await _wait_frames(2)
	var c := _last_call("set_ready")
	_check(not c.is_empty() and bool(c.get("ready", false)) == true, "点击准备应提交 true")
	_check(ready_btn.disabled, "准备请求期间按钮应禁用，等待主机名单")
	# 主机确认 → 取消准备
	_fake.players[1]["ready"] = true
	_fake.roster_changed.emit(_fake.get_players())
	await _wait_frames(2)
	_check(ready_btn.text == "取消准备" and not ready_btn.disabled, "主机确认后按钮应变为取消准备")
	_check(_has_text(panel2, "已准备"), "名单应显示已准备")
	_check(_text(panel2, "SelfStatus").contains("已准备"), "客户端自身状态应为已准备")
	_check(_text(panel2, "StartHint").contains("等待房主"), "已准备后应提示等待房主")
	ready_btn.pressed.emit()
	await _wait_frames(2)
	c = _last_call("set_ready")
	_check(not c.is_empty() and bool(c.get("ready", true)) == false, "取消准备应提交 false")
	# 客户端不能开始任务
	_check(not _called("request_start_mission"), "客户端 UI 不应调用 request_start_mission")
	await _end_test(panel2)


# ---------------------------------------------------------------------------
# ResultScreen
# ---------------------------------------------------------------------------

func _test_result_screen() -> void:
	# 主机 + 胜利
	_setup_fake("host", [
		{"id": 1, "name": "Ace", "ready": true, "loadout": {}},
		{"id": 2, "name": "Rook", "ready": true, "loadout": {}},
	], 1)
	Game.set_phase(Game.Phase.RESULT)
	Game.last_result = {"result": "victory", "stats": {
		"kills": 17, "time_seconds": 305.0, "waves_cleared": 3,
		"players": {1: {"kills": 9, "armor": 62.0}, 2: {"kills": 8, "armor": 15.0}},
	}}
	var screen = _new_ui(SCENE_RESULT_SCREEN)
	await _wait_frames(3)
	_check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "ResultScreen 应确保鼠标可见")
	_check(_text(screen, "ResultTitle") == "任务胜利", "胜利标题应为任务胜利，实际：%s" % _text(screen, "ResultTitle"))
	_check(_text(screen, "StatKillsValue") == "17", "总击杀应显示 17，实际：%s" % _text(screen, "StatKillsValue"))
	_check(_text(screen, "StatTimeValue") == "5 分 05 秒", "用时应格式化为 5 分 05 秒，实际：%s" % _text(screen, "StatTimeValue"))
	_check(_text(screen, "StatWavesValue") == "3 / 3", "完成波数应为 3 / 3")
	_check(_has_text(screen, "Ace") and _has_text(screen, "Rook"), "应显示每名玩家名")
	_check(_has_text(screen, "击杀 9") and _has_text(screen, "击杀 8"), "应显示每名玩家击杀")
	_check(not _visible(screen, "UnavailableLabel"), "有数据时不应显示结算数据不可用")
	_check(_visible(screen, "ReturnLobbyButton") and not _button(screen, "ReturnLobbyButton").disabled, "主机应显示并启用返回大厅")
	_check(not _visible(screen, "WaitHostLabel"), "主机不应显示等待主机")
	_check(_visible(screen, "LeaveRoomButton"), "所有人应显示离开房间")
	_check(not _visible(screen, "NetMissingLabel"), "有 net 时不应显示网络服务未就绪")
	_check_within(screen, "Content", "720p ResultScreen 内容")

	_button(screen, "ReturnLobbyButton").pressed.emit()
	await _wait_frames(2)
	_check(_called("return_to_lobby"), "主机点击返回大厅应调用 return_to_lobby")
	_check(Game.phase == Game.Phase.LOBBY, "返回大厅成功后应进入 LOBBY")
	_check(not _visible(screen, "ErrorLabel"), "返回大厅成功不应显示错误")
	# 返回失败原因
	Game.set_phase(Game.Phase.RESULT)
	_fake.next_return_error = "只有房主可以返回大厅"
	_button(screen, "ReturnLobbyButton").pressed.emit()
	await _wait_frames(2)
	_check(_visible(screen, "ErrorLabel") and _text(screen, "ErrorLabel").contains("房主"), "返回大厅失败应显示原因")
	_fake.next_return_error = ""
	_button(screen, "LeaveRoomButton").pressed.emit()
	await _wait_frames(2)
	_check(_called("leave_game"), "点击离开房间应调用 leave_game")
	await _end_test(screen)

	# 主机 + 失败
	_setup_fake("host", [{"id": 1, "name": "Ace", "ready": true, "loadout": {}}], 1)
	Game.set_phase(Game.Phase.RESULT)
	Game.last_result = {"result": "defeat", "stats": {"kills": 3, "time_seconds": 12.5, "waves_cleared": 1, "players": {1: {"kills": 3, "armor": 0.0}}}}
	var screen2 = _new_ui(SCENE_RESULT_SCREEN)
	await _wait_frames(3)
	_check(_text(screen2, "ResultTitle") == "任务失败", "失败标题应为任务失败")
	_check(_text(screen2, "StatTimeValue") == "0 分 12 秒", "12.5 秒应显示 0 分 12 秒")
	_check(_text(screen2, "StatWavesValue") == "1 / 3", "完成波数应为 1 / 3")
	await _end_test(screen2)

	# 空 last_result
	_setup_fake("host", [{"id": 1, "name": "Ace", "ready": true, "loadout": {}}], 1)
	Game.set_phase(Game.Phase.RESULT)
	Game.last_result = {}
	var screen3 = _new_ui(SCENE_RESULT_SCREEN)
	await _wait_frames(3)
	_check(_visible(screen3, "UnavailableLabel") and _text(screen3, "UnavailableLabel") == "结算数据不可用", "空 last_result 应显示结算数据不可用")
	_check(_visible(screen3, "ReturnLobbyButton"), "空数据时主机仍可返回大厅")
	_check(not _visible(screen3, "StatsRow"), "空数据时不应显示统计")
	await _end_test(screen3)

	# 客户端（等待主机）
	_setup_fake("client", [
		{"id": 1, "name": "Ace", "ready": true, "loadout": {}},
		{"id": 2, "name": "Rook", "ready": true, "loadout": {}},
	], 2)
	Game.set_phase(Game.Phase.RESULT)
	Game.last_result = {"result": "victory", "stats": {"kills": 5, "time_seconds": 60.0, "waves_cleared": 1, "players": {1: {"kills": 3, "armor": 10.0}, 2: {"kills": 2, "armor": 30.0}}}}
	var screen4 = _new_ui(SCENE_RESULT_SCREEN)
	await _wait_frames(3)
	_check(_visible(screen4, "WaitHostLabel") and _text(screen4, "WaitHostLabel").contains("等待主机"), "客户端应显示等待主机返回大厅")
	_check(not _button(screen4, "ReturnLobbyButton").visible, "客户端不应显示返回大厅按钮")
	_check(_visible(screen4, "LeaveRoomButton") and not _button(screen4, "LeaveRoomButton").disabled, "客户端应可离开房间")
	_check(_has_text(screen4, "Rook") and _has_text(screen4, "击杀 2"), "客户端应显示每名玩家统计")
	_button(screen4, "LeaveRoomButton").pressed.emit()
	await _wait_frames(2)
	_check(_called("leave_game"), "客户端点击离开应调用 leave_game")
	await _end_test(screen4)

	# 客户端结果晚到：先空数据，随后 mission_ended 刷新
	_setup_fake("client", [{"id": 1, "name": "Ace", "ready": true, "loadout": {}}, {"id": 2, "name": "Rook", "ready": true, "loadout": {}}], 2)
	Game.set_phase(Game.Phase.RESULT)
	Game.last_result = {}
	var screen5 = _new_ui(SCENE_RESULT_SCREEN)
	await _wait_frames(3)
	_check(_visible(screen5, "UnavailableLabel"), "结果未到时先显示结算数据不可用")
	Game.finish_mission("victory", {"kills": 4, "time_seconds": 30.0, "waves_cleared": 1, "players": {2: {"kills": 4, "armor": 20.0}}})
	await _wait_frames(2)
	_check(_text(screen5, "ResultTitle") == "任务胜利", "结果晚到后应刷新为任务胜利")
	_check(_text(screen5, "StatKillsValue") == "4", "结果晚到后应刷新总击杀")
	_check(_has_text(screen5, "Rook"), "结果晚到后应刷新玩家名")
	await _end_test(screen5)

	# Game.net 为空
	Game.net = null
	Game.set_phase(Game.Phase.RESULT)
	Game.last_result = {}
	var screen6 = _new_ui(SCENE_RESULT_SCREEN)
	await _wait_frames(3)
	_check(_visible(screen6, "NetMissingLabel") and _text(screen6, "NetMissingLabel").contains("网络服务未就绪"), "net 为空时结算应有提示")
	_check(_button(screen6, "LeaveRoomButton") != null and _button(screen6, "LeaveRoomButton").disabled, "net 为空时离开按钮应禁用")
	_check(screen6.is_inside_tree(), "net 为空时结算界面不应崩溃")
	await _free_ui(screen6)
	Game.net = _real_net
	Game.set_phase(Game.Phase.MENU)
	Game.last_result = {}


# ---------------------------------------------------------------------------
# HUD
# ---------------------------------------------------------------------------

func _test_hud_events() -> void:
	_setup_fake("solo", [{"id": 1, "name": "Tester", "ready": true, "loadout": {}}], 1)
	Game.set_phase(Game.Phase.MISSION)
	var hud = _new_ui(SCENE_HUD)
	await _wait_frames(3)
	_check(hud != null and hud.is_inside_tree(), "HUD 应能进入场景树")
	_check(hud.mouse_filter == Control.MOUSE_FILTER_IGNORE, "HUD 根应为被动层 mouse_filter=IGNORE")
	if _captures_mouse():
		_check(Input.mouse_mode == Input.MOUSE_MODE_CAPTURED, "HUD 创建于 MISSION 时应捕获鼠标")
	_check(_visible(hud, "TeamRow0") and not _visible(hud, "TeamRow1"), "应只显示本地玩家一行")
	_check(_text(hud, "TeamName0") == "Tester（你）", "本地玩家应高亮标记（你），实际：%s" % _text(hud, "TeamName0"))
	_check(_visible(hud, "HintPanel"), "首次进入任务应显示操作提示")
	_check(_has_text(hud, "WASD") and _has_text(hud, "Space") and _has_text(hud, "Esc"), "操作提示应包含 WASD/Space/Esc")
	_check(_text(hud, "TimerLabel").begins_with("任务时间"), "应显示任务计时")
	_check(_text(hud, "WaveLabel") == "第 1/3 波", "初始波次应为第 1/3 波")
	for panel_name in ["TeamPanel", "WavePanel", "TimerPanel", "StatusPanel", "WeaponsPanel", "HintPanel"]:
		_check_within(hud, panel_name, "720p HUD " + panel_name)
	var hint_rect := (_find(hud, "HintPanel") as Control).get_global_rect()
	var status_rect := (_find(hud, "StatusPanel") as Control).get_global_rect()
	var weapons_rect := (_find(hud, "WeaponsPanel") as Control).get_global_rect()
	_check(hint_rect.end.y <= minf(status_rect.position.y, weapons_rect.position.y) + 0.5, "720p 下操作提示不应压住底部面板")
	_check((_find(hud, "TeamPanel") as Control).get_global_rect().end.x < (_find(hud, "WavePanel") as Control).get_global_rect().position.x, "720p 下小队面板不应与波次面板重叠")

	# 本地状态
	var status := {
		"armor": 75.0, "armor_max": 100.0, "fuel": 40.0, "fuel_max": 100.0, "alive": true,
		"left_weapon": {"ammo": 5, "mag_size": 10, "reloading": false, "name": "重炮"},
		"right_weapon": {"ammo": 2, "mag_size": 30, "reloading": true, "name": "机炮"},
	}
	Game.player_status_changed.emit(1, status)
	await _wait_frames(2)
	_check(_text(hud, "ArmorValue") == "75 / 100", "装甲文本应更新，实际：%s" % _text(hud, "ArmorValue"))
	_check(is_equal_approx((_find(hud, "ArmorBar") as ProgressBar).value, 75.0), "装甲条应为 75")
	_check(_text(hud, "FuelValue") == "40 / 100", "燃料文本应更新，实际：%s" % _text(hud, "FuelValue"))
	_check(is_equal_approx((_find(hud, "FuelBar") as ProgressBar).value, 40.0), "燃料条应为 40")
	_check(_text(hud, "LeftWeaponName") == "重炮", "左臂武器名应更新")
	_check(_text(hud, "LeftWeaponAmmo") == "弹药 5 / 10", "左臂弹药应更新")
	_check(_text(hud, "LeftWeaponState") == "就绪", "左臂未装填应显示就绪")
	_check(_text(hud, "RightWeaponName") == "机炮", "右臂武器名应更新")
	_check(_text(hud, "RightWeaponAmmo") == "弹药 2 / 30", "右臂弹药应更新")
	_check(_text(hud, "RightWeaponState").contains("装填"), "右臂装填中应提示，实际：%s" % _text(hud, "RightWeaponState"))
	_check(_text(hud, "TeamArmor0") == "装甲 75", "队友列表护甲应同步")
	_check(_text(hud, "WaveStateLabel") == "", "未收到波次状态前不显示状态")

	# 波次 + 敌人
	Game.wave_changed.emit(2, 3, "active")
	Game.enemy_count_changed.emit(7, 12)
	await _wait_frames(2)
	_check(_text(hud, "WaveLabel") == "第 2/3 波", "波次文本应更新，实际：%s" % _text(hud, "WaveLabel"))
	_check(_text(hud, "EnemyLabel").contains("12") and _text(hud, "EnemyLabel").contains("7"), "敌人数应显示剩余与场上，实际：%s" % _text(hud, "EnemyLabel"))
	_check(_text(hud, "WaveStateLabel") == "进行中", "波次状态应为进行中")
	Game.wave_changed.emit(3, 3, "cleared")
	await _wait_frames(1)
	_check(_text(hud, "WaveStateLabel") == "已清空", "波次清空状态应为已清空")

	# 通知
	Game.mission_notice.emit("测试通知：第 2 波来袭", 1)
	await _wait_frames(2)
	_check(_visible(hud, "NoticePanel"), "mission_notice 应显示通知面板")
	_check(_text(hud, "NoticeLabel") == "测试通知：第 2 波来袭", "通知文本应更新")
	_check_within(hud, "NoticePanel", "720p HUD NoticePanel")
	_check((_find(hud, "NoticePanel") as Control).get_global_rect().position.y >= (_find(hud, "WavePanel") as Control).get_global_rect().end.y, "通知面板应位于波次面板下方")
	_check((_find(hud, "NoticePanel") as Control).get_global_rect().size.y <= 200.0, "通知面板高度应收敛（autowrap 不应把面板撑高），实际 %.0f" % (_find(hud, "NoticePanel") as Control).get_global_rect().size.y)

	# 命中反馈只认本机
	Game.hit_confirmed.emit(2, false, false, Vector3.ZERO)
	await _wait_frames(1)
	_check(float(hud.get("_hit_alpha")) == 0.0, "其他玩家的命中不应触发本机准星反馈")
	Game.hit_confirmed.emit(1, true, false, Vector3.ZERO)
	await _wait_frames(1)
	_check(int(hud.get("_hit_kind")) == 2 and float(hud.get("_hit_alpha")) > 0.0, "弱点命中应触发弱点反馈")
	Game.hit_confirmed.emit(1, false, true, Vector3.ZERO)
	await _wait_frames(1)
	_check(int(hud.get("_hit_kind")) == 3, "击杀命中应使用击杀反馈")

	# 受击方向只认本机
	Game.damage_taken.emit(2, 5.0, Vector3(1, 0, 0))
	await _wait_frames(1)
	_check((hud.get("_damage_marks") as Array).is_empty(), "其他玩家的受击不应触发本机受击方向")
	Game.damage_taken.emit(1, 12.0, Vector3(1, 0, 0))
	await _wait_frames(1)
	_check((hud.get("_damage_marks") as Array).size() == 1, "本机受击应产生受击方向标记")

	# 本地阵亡
	Game.player_died.emit(1)
	await _wait_frames(2)
	_check(_visible(hud, "BannerPanel"), "本地阵亡应显示横幅")
	_check(_text(hud, "BannerLabel") == "机体损毁，无法重生，等待任务结束", "本地阵亡文案应正确，实际：%s" % _text(hud, "BannerLabel"))
	_check_within(hud, "BannerPanel", "720p HUD BannerPanel")
	_check((_find(hud, "BannerPanel") as Control).get_global_rect().size.y <= 140.0, "阵亡横幅高度应收敛，实际 %.0f" % (_find(hud, "BannerPanel") as Control).get_global_rect().size.y)
	_check(_text(hud, "TeamState0") == "阵亡", "队友列表应标记阵亡")
	_check(_text(hud, "TeamArmor0") == "装甲 0", "阵亡后护甲应显示 0")

	# 任务结束横幅
	Game.mission_ended.emit("victory", {})
	await _wait_frames(2)
	_check(_text(hud, "BannerLabel") == "任务完成", "任务结束应显示任务完成")

	# 场景仍可正常访问（无错误）
	_check(_find(hud, "PauseOverlay") != null, "暂停层应存在")
	await _end_test(hud)


func _test_hud_pause_and_mouse() -> void:
	_setup_fake("host", [{"id": 1, "name": "HostPilot", "ready": true, "loadout": {}}], 1)
	Game.set_phase(Game.Phase.MISSION)
	var hud = _new_ui(SCENE_HUD)
	await _wait_frames(3)
	if _captures_mouse():
		_check(Input.mouse_mode == Input.MOUSE_MODE_CAPTURED, "HUD 应捕获鼠标")

	# 打开暂停层
	hud.set_pause_open(true)
	await _wait_frames(2)
	_check(_visible(hud, "PauseOverlay"), "暂停层应显示")
	_check(hud.is_pause_open(), "is_pause_open 应为 true")
	if _captures_mouse():
		_check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "暂停层应释放鼠标")
	_check(not get_tree().paused, "暂停层不得暂停 SceneTree")
	_check(_has_text(hud, "已暂停") and _has_text(hud, "继续") and _has_text(hud, "离开房间"), "暂停层应有继续/离开房间")
	# 继续
	_button(hud, "PauseResumeButton").pressed.emit()
	await _wait_frames(2)
	_check(not _visible(hud, "PauseOverlay"), "继续应关闭暂停层")
	_check(not hud.is_pause_open(), "继续后暂停状态应为 false")
	if _captures_mouse():
		_check(Input.mouse_mode == Input.MOUSE_MODE_CAPTURED, "继续应重新捕获鼠标")

	# Esc 输入路径（pause 动作）
	var ev_down := InputEventAction.new()
	ev_down.action = "pause"
	ev_down.pressed = true
	Input.parse_input_event(ev_down)
	await _wait_frames(3)
	_check(hud.is_pause_open(), "Esc（pause 动作）应打开暂停层")
	if _captures_mouse():
		_check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "Esc 暂停应释放鼠标")
	var ev_up := InputEventAction.new()
	ev_up.action = "pause"
	ev_up.pressed = false
	Input.parse_input_event(ev_up)
	await _wait_frames(1)
	var ev_down2 := InputEventAction.new()
	ev_down2.action = "pause"
	ev_down2.pressed = true
	Input.parse_input_event(ev_down2)
	await _wait_frames(3)
	_check(not hud.is_pause_open(), "再次 Esc 应关闭暂停层")
	if _captures_mouse():
		_check(Input.mouse_mode == Input.MOUSE_MODE_CAPTURED, "再次 Esc 关闭后应重新捕获鼠标")
	var ev_up2 := InputEventAction.new()
	ev_up2.action = "pause"
	ev_up2.pressed = false
	Input.parse_input_event(ev_up2)
	await _wait_frames(1)

	# 离开 MISSION：鼠标恢复可见、暂停层关闭
	hud.set_pause_open(true)
	await _wait_frames(1)
	Game.set_phase(Game.Phase.RESULT)
	await _wait_frames(2)
	_check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "离开 MISSION 应恢复鼠标可见")
	_check(not hud.is_pause_open(), "离开 MISSION 应关闭暂停层")
	_check(not _visible(hud, "PauseOverlay"), "离开 MISSION 后暂停层应隐藏")
	# 销毁 HUD 也恢复可见
	await _free_ui(hud)
	_check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "HUD 销毁后鼠标应可见")

	# 暂停层“离开房间”
	_setup_fake("host", [{"id": 1, "name": "HostPilot", "ready": true, "loadout": {}}], 1)
	Game.set_phase(Game.Phase.MISSION)
	var hud2 = _new_ui(SCENE_HUD)
	await _wait_frames(3)
	hud2.set_pause_open(true)
	await _wait_frames(1)
	_button(hud2, "PauseLeaveButton").pressed.emit()
	await _wait_frames(2)
	_check(_called("leave_game"), "暂停层离开房间应调用 leave_game")
	_check(Game.phase == Game.Phase.MENU, "离开后应回到 MENU")
	await _end_test(hud2)


func _test_hud_null_net() -> void:
	Game.net = null
	Game.set_phase(Game.Phase.MISSION)
	var hud = _new_ui(SCENE_HUD)
	await _wait_frames(3)
	_check(hud != null and hud.is_inside_tree(), "HUD 在 Game.net 为空时不应崩溃")
	_check(_visible(hud, "TeamRow0") and _text(hud, "TeamName0").contains("Pilot"), "net 为空时 HUD 应回退本地玩家 id=1（Pilot）")
	Game.player_status_changed.emit(1, {
		"armor": 50.0, "armor_max": 100.0, "fuel": 25.0, "fuel_max": 100.0, "alive": true,
		"left_weapon": {"ammo": 1, "mag_size": 2, "reloading": false, "name": "L"},
		"right_weapon": {"ammo": 0, "mag_size": 2, "reloading": true, "name": "R"},
	})
	await _wait_frames(2)
	_check(_text(hud, "ArmorValue") == "50 / 100", "net 为空时仍应响应状态信号")
	_check(_text(hud, "RightWeaponState").contains("装填"), "net 为空时武器状态仍应更新")
	await _free_ui(hud)
	Game.net = _real_net
	Game.set_phase(Game.Phase.MENU)
	Game.last_result = {}


# ---------------------------------------------------------------------------
# 1080p 布局
# ---------------------------------------------------------------------------

func _test_layout_1080p() -> void:
	# 尝试切到 1080p：真实窗口下生效（1920x1080）；headless 的 DisplayServer
	# 会把视口钳制到固定基准尺寸（实测 1280x720），因此断言对象改为「当前实际视口」，
	# 验证意图不变——UI 必须铺满它实际所在视口，而不是硬编码 1920x1080。
	get_window().size = Vector2i(1920, 1080)
	await _wait_frames(3)
	var vp := get_viewport().get_visible_rect().size
	print("[UI TEST] 1080p 布局用例：实际视口 %.0fx%.0f（window.size=%s）" % [vp.x, vp.y, str(get_window().size)])

	# MainMenu
	_setup_fake("host", [{"id": 1, "name": "Host", "ready": true, "loadout": {}}], 1)
	Game.set_phase(Game.Phase.MENU)
	var menu = _new_ui(SCENE_MAIN_MENU)
	await _wait_frames(3)
	_check(is_equal_approx(menu.size.x, vp.x) and is_equal_approx(menu.size.y, vp.y), "当前视口下 MainMenu 应铺满视口（%.0fx%.0f），实际 %.0fx%.0f" % [vp.x, vp.y, menu.size.x, menu.size.y])
	_check_within(menu, "Content", "1080p MainMenu 内容")
	_button(menu, "CreateRoomButton").pressed.emit()
	await _wait_frames(1)
	_check_within(menu, "Content", "1080p MainMenu 创建面板")
	await _end_test(menu)

	# HUD
	_setup_fake("solo", [{"id": 1, "name": "Tester", "ready": true, "loadout": {}}], 1)
	Game.set_phase(Game.Phase.MISSION)
	var hud = _new_ui(SCENE_HUD)
	await _wait_frames(3)
	_check(is_equal_approx(hud.size.x, vp.x) and is_equal_approx(hud.size.y, vp.y), "当前视口下 HUD 应铺满视口（%.0fx%.0f），实际 %.0fx%.0f" % [vp.x, vp.y, hud.size.x, hud.size.y])
	for panel_name in ["TeamPanel", "WavePanel", "TimerPanel", "StatusPanel", "WeaponsPanel", "HintPanel"]:
		_check_within(hud, panel_name, "1080p HUD " + panel_name)
	var hint_rect := (_find(hud, "HintPanel") as Control).get_global_rect()
	var status_rect := (_find(hud, "StatusPanel") as Control).get_global_rect()
	var weapons_rect := (_find(hud, "WeaponsPanel") as Control).get_global_rect()
	_check(hint_rect.end.y <= minf(status_rect.position.y, weapons_rect.position.y) + 0.5, "1080p 下操作提示不应压住底部面板")
	_check((_find(hud, "TeamPanel") as Control).get_global_rect().end.x < (_find(hud, "WavePanel") as Control).get_global_rect().position.x, "1080p 下小队面板不应与波次面板重叠")
	await _end_test(hud)

	# ResultScreen
	_setup_fake("host", [
		{"id": 1, "name": "Ace", "ready": true, "loadout": {}},
		{"id": 2, "name": "Rook", "ready": true, "loadout": {}},
	], 1)
	Game.set_phase(Game.Phase.RESULT)
	Game.last_result = {"result": "victory", "stats": {
		"kills": 17, "time_seconds": 305.0, "waves_cleared": 3,
		"players": {1: {"kills": 9, "armor": 62.0}, 2: {"kills": 8, "armor": 15.0}},
	}}
	var screen = _new_ui(SCENE_RESULT_SCREEN)
	await _wait_frames(3)
	_check_within(screen, "Content", "1080p ResultScreen 内容")
	_check(_text(screen, "ResultTitle") == "任务胜利", "1080p 下结算内容应正常")
	await _end_test(screen)

	# LobbyPanel 仍保持约 420 宽
	_setup_fake("host", [
		{"id": 1, "name": "Host", "ready": true, "loadout": {}},
		{"id": 2, "name": "Guest", "ready": false, "loadout": {}},
	], 1, "GMAE-1080-TEST", "192.168.1.50", 7777)
	Game.set_phase(Game.Phase.LOBBY)
	var panel = _new_ui(SCENE_LOBBY_PANEL)
	await _wait_frames(3)
	_check(panel.size.x >= 400.0 and panel.size.x <= 440.0, "1080p 下 LobbyPanel 宽度仍应约 420，实际 %.0f" % panel.size.x)
	_check(panel.custom_minimum_size.x >= 420.0, "1080p 下 LobbyPanel 最小宽仍应为 420")
	_check_within(panel, "Content", "1080p LobbyPanel 内容")
	await _end_test(panel)

	get_window().size = Vector2i(1280, 720)
	await _wait_frames(3)


# ---------------------------------------------------------------------------
# 工具
# ---------------------------------------------------------------------------

## headless DisplayServer 不支持真实鼠标捕获（始终为 VISIBLE）；仅在非 headless 下断言捕获状态。
func _captures_mouse() -> bool:
	return DisplayServer.get_name() != "headless"


func _setup_fake(mode: String, players: Array, local_id: int, code: String = "", address: String = "", port: int = 0) -> void:
	_fake.reset_calls()
	_fake.last_error = ""
	_fake.next_start_result = true
	_fake.next_start_error = ""
	_fake.next_return_error = ""
	_fake.disconnect_reason_to_take = ""
	_fake.configure(mode, players, local_id, code, address, port)
	Game.net = _fake


func _new_ui(scene_path: String) -> Control:
	var ps: PackedScene = load(scene_path)
	var inst := ps.instantiate() as Control
	add_child(inst)
	return inst


func _free_ui(ui: Node) -> void:
	if is_instance_valid(ui):
		ui.queue_free()
	await _wait_frames(3)


func _end_test(ui: Control) -> void:
	await _free_ui(ui)
	Game.net = _real_net
	if Game.phase != Game.Phase.MENU:
		Game.set_phase(Game.Phase.MENU)
	Game.last_result = {}
	await _wait_frames(2)


func _find(root: Node, node_name: String) -> Node:
	if root == null:
		return null
	return root.find_child(node_name, true, false)


func _button(root: Node, node_name: String) -> Button:
	var n := _find(root, node_name)
	if n is Button:
		return n as Button
	return null


func _visible(root: Node, node_name: String) -> bool:
	var n := _find(root, node_name)
	return n != null and n is CanvasItem and (n as CanvasItem).is_visible_in_tree()


func _text(root: Node, node_name: String) -> String:
	var n := _find(root, node_name)
	return _text_of(n)


func _text_of(n) -> String:
	if n == null:
		return "<missing>"
	if n is Label or n is Button or n is LineEdit:
		return str(n.get("text"))
	return str(n)


func _check_within(root: Node, node_name: String, label: String) -> void:
	var n := _find(root, node_name)
	if not (n is Control):
		_check(false, "%s：找不到 Control 节点 %s" % [label, node_name])
		return
	var r := (n as Control).get_global_rect()
	var vp := get_viewport().get_visible_rect()
	_check(vp.encloses(r), "%s 超出视口 %.0fx%.0f：%s" % [label, vp.size.x, vp.size.y, str(r)])


func _has_text(root: Node, needle: String) -> bool:
	if root == null:
		return false
	if root is Label or root is Button or root is LineEdit:
		if str(root.get("text")).contains(needle):
			return true
	for c in root.get_children():
		if _has_text(c, needle):
			return true
	return false


func _called(method: String) -> bool:
	for c in _fake.calls:
		if typeof(c) == TYPE_DICTIONARY and str((c as Dictionary).get("method", "")) == method:
			return true
	return false


func _last_call(method: String) -> Dictionary:
	var found: Dictionary = {}
	for c in _fake.calls:
		if typeof(c) == TYPE_DICTIONARY and str((c as Dictionary).get("method", "")) == method:
			found = c
	return found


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
	printerr("[UI TEST] FAIL: " + msg)


func _finish() -> void:
	if _failures.is_empty():
		print("[UI TEST] PASS: %d 项检查通过" % _checks)
		get_tree().quit(0)
	else:
		printerr("[UI TEST] FAILED: %d 项失败 / %d 项检查" % [_failures.size(), _checks])
		get_tree().quit(1)
