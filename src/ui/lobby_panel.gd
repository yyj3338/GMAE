extends Control
## GMAE 大厅左侧信息栏（第 4 路：联机与界面）。
## 只负责：房间码/地址、模式、roster、客户端准备、主机开始任务、离开房间。
## 不实现装配 UI（第 2 路 GarageScreen 在右侧，由第 1 路布局）；本面板宽度约 420。

const UI := preload("res://src/ui/ui_theme.gd")
const PANEL_WIDTH := 420.0
const MAX_ROWS := 4

var _net: Node = null
var _ready_pending: bool = false
var _known_names: Dictionary = {}
var _info_timer: Timer = null

var _mode_label: Label
var _code_edit: LineEdit
var _copy_button: Button
var _address_label: Label
var _roster_count: Label
var _row_roots: Array[PanelContainer] = []
var _row_names: Array[Label] = []
var _row_roles: Array[Label] = []
var _row_states: Array[Label] = []
var _self_status: Label
var _ready_button: Button
var _start_button: Button
var _start_hint: Label
var _info_label: Label
var _error_label: Label
var _leave_button: Button


func _ready() -> void:
	theme = UI.make_theme()
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	# 防止被父容器拉伸盖住右侧 Garage：保持左侧 420 宽。
	size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	if custom_minimum_size.x < PANEL_WIDTH:
		custom_minimum_size = Vector2(PANEL_WIDTH, custom_minimum_size.y)
	if size.x < PANEL_WIDTH:
		size.x = PANEL_WIDTH
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_net = Game.net
	_build_ui()
	_bind_signals()
	_refresh()


func _build_ui() -> void:
	var panel := UI.panel(UI.COL_PANEL, UI.COL_BORDER, 14, 14)
	panel.name = "Panel"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(panel)

	var scroll := ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.follow_focus = true
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.add_child(scroll)

	var v := VBoxContainer.new()
	v.name = "Content"
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 8)
	scroll.add_child(v)

	# 标题 + 模式
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 8)
	v.add_child(header)
	var title := UI.label("联机大厅", 26, UI.COL_SAND, true)
	header.add_child(title)
	header.add_child(UI.spacer(true))
	_mode_label = UI.label("模式：—", 14, UI.COL_TEXT_DIM)
	_mode_label.name = "ModeLabel"
	_mode_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	header.add_child(_mode_label)

	# 房间码
	v.add_child(UI.label("房间码", 14, UI.COL_TEXT_DIM))
	var code_row := HBoxContainer.new()
	code_row.add_theme_constant_override("separation", 8)
	v.add_child(code_row)
	_code_edit = LineEdit.new()
	_code_edit.name = "CodeEdit"
	_code_edit.editable = false
	_code_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_code_edit.custom_minimum_size = Vector2(0, 38)
	_code_edit.placeholder_text = "单人模式无需房间码"
	_code_edit.add_theme_font_size_override("font_size", 15)
	code_row.add_child(_code_edit)
	_copy_button = UI.button("复制", 72, 38)
	_copy_button.name = "CopyCodeButton"
	code_row.add_child(_copy_button)

	_address_label = UI.label("", 13, UI.COL_TEXT_DIM)
	_address_label.name = "AddressLabel"
	_address_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_address_label.visible = false
	v.add_child(_address_label)

	v.add_child(HSeparator.new())

	# 玩家名单
	var roster_header := HBoxContainer.new()
	roster_header.add_theme_constant_override("separation", 8)
	v.add_child(roster_header)
	roster_header.add_child(UI.label("玩家", 14, UI.COL_TEXT_DIM))
	roster_header.add_child(UI.spacer(true))
	_roster_count = UI.label("0/4", 14, UI.COL_TEXT_DIM)
	_roster_count.name = "RosterCount"
	_roster_count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	roster_header.add_child(_roster_count)

	var rows := VBoxContainer.new()
	rows.name = "RosterRows"
	rows.add_theme_constant_override("separation", 4)
	v.add_child(rows)
	for i in MAX_ROWS:
		var row := PanelContainer.new()
		row.name = "PlayerRow%d" % i
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.custom_minimum_size = Vector2(0, 30)
		row.add_theme_stylebox_override("panel", _row_style(false, false))
		rows.add_child(row)
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 8)
		h.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(h)
		var name_l := UI.label("", 15, UI.COL_TEXT)
		name_l.clip_text = true
		name_l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(name_l)
		var role_l := UI.label("", 12, UI.COL_TEXT_DIM)
		role_l.custom_minimum_size.x = 44
		role_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		h.add_child(role_l)
		var state_l := UI.label("", 12, UI.COL_TEXT_DIM)
		state_l.custom_minimum_size.x = 56
		state_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		h.add_child(state_l)
		_row_roots.append(row)
		_row_names.append(name_l)
		_row_roles.append(role_l)
		_row_states.append(state_l)

	# 自身状态
	_self_status = UI.label("你的状态：—", 14, UI.COL_TEXT)
	_self_status.name = "SelfStatus"
	v.add_child(_self_status)

	# 客户端：准备 / 取消准备
	_ready_button = UI.button("准备", 0, 40)
	_ready_button.name = "ReadyButton"
	_ready_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ready_button.visible = false
	v.add_child(_ready_button)

	# 主机：开始任务 + 提示
	_start_button = UI.button("开始任务", 0, 42)
	_start_button.name = "StartButton"
	_start_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(_start_button)
	_start_hint = UI.label("", 13, UI.COL_TEXT_DIM)
	_start_hint.name = "StartHint"
	_start_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_start_hint)

	_info_label = UI.label("", 13, UI.COL_INFO)
	_info_label.name = "InfoLabel"
	_info_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_info_label.visible = false
	v.add_child(_info_label)

	_error_label = UI.label("", 13, UI.COL_DANGER)
	_error_label.name = "ErrorLabel"
	_error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_error_label.visible = false
	v.add_child(_error_label)

	_leave_button = UI.button("离开房间", 0, 42)
	_leave_button.name = "LeaveButton"
	_leave_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(_leave_button)

	var footer := UI.label("房间码只含主机地址与端口，不提供中继/穿透/匹配；公网联机需在路由器开放 UDP 端口（默认 7777），或使用局域网/虚拟局域网。", 12, UI.COL_TEXT_DIM)
	footer.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(footer)

	_info_timer = Timer.new()
	_info_timer.name = "InfoTimer"
	_info_timer.one_shot = true
	_info_timer.wait_time = 1.8
	_info_timer.timeout.connect(_on_info_timer_timeout)
	add_child(_info_timer)

	_ready_button.pressed.connect(_on_ready_pressed)
	_start_button.pressed.connect(_on_start_pressed)
	_leave_button.pressed.connect(_on_leave_pressed)
	_copy_button.pressed.connect(_on_copy_pressed)


func _bind_signals() -> void:
	if _net != null:
		if not _net.roster_changed.is_connected(_on_roster_changed):
			_net.roster_changed.connect(_on_roster_changed)
		if not _net.room_code_changed.is_connected(_on_room_code_changed):
			_net.room_code_changed.connect(_on_room_code_changed)
		if not _net.peer_left.is_connected(_on_peer_left):
			_net.peer_left.connect(_on_peer_left)
		if not _net.connection_failed.is_connected(_on_net_connection_failed):
			_net.connection_failed.connect(_on_net_connection_failed)
		if not _net.disconnected.is_connected(_on_net_disconnected):
			_net.disconnected.connect(_on_net_disconnected)
	if not Game.phase_changed.is_connected(_on_phase_changed):
		Game.phase_changed.connect(_on_phase_changed)


# ---------------------------------------------------------------------------
# 刷新
# ---------------------------------------------------------------------------

func _refresh() -> void:
	if _ready_button == null:
		return
	if _net == null:
		_mode_label.text = "模式：—"
		_code_edit.text = ""
		_code_edit.placeholder_text = "网络服务未就绪"
		_copy_button.disabled = true
		_address_label.visible = false
		_roster_count.text = "0/4"
		for i in MAX_ROWS:
			_row_roots[i].visible = false
		_self_status.text = "你的状态：—"
		_ready_button.visible = false
		_start_button.visible = true
		_start_button.disabled = true
		_start_hint.text = "网络服务未就绪"
		_leave_button.disabled = true
		_show_error("网络服务未就绪（Game.net 为空）")
		return

	var mode := str(_net.get_mode())
	var players: Array = _net.get_players()
	var local_id := int(_net.get_local_id())
	var host_mode := mode == "host" or mode == "solo" or mode == ""

	match mode:
		"solo":
			_mode_label.text = "模式：单人"
		"host":
			_mode_label.text = "模式：主机（房主）"
		"client":
			_mode_label.text = "模式：客户端"
		_:
			_mode_label.text = "模式：—"

	# 房间码 / 地址
	var code := str(_net.room_code)
	_code_edit.text = code
	if mode == "solo":
		_code_edit.placeholder_text = "单人模式无需房间码"
	elif mode == "client":
		_code_edit.placeholder_text = "房间码由房主提供"
	else:
		_code_edit.placeholder_text = "创建房间后生成"
	_copy_button.disabled = code == ""
	var addr := str(_net.host_address)
	var port := int(_net.host_port)
	if addr != "" and port > 0:
		_address_label.text = "地址：%s:%d" % [addr, port]
		_address_label.visible = true
	else:
		_address_label.visible = false

	# 名单
	_roster_count.text = "%d/4" % players.size()
	for i in MAX_ROWS:
		var row := _row_roots[i]
		if i >= players.size():
			row.visible = false
			continue
		row.visible = true
		var p: Dictionary = players[i]
		var pid := int(p.get("id", 0))
		var pname := str(p.get("name", "Pilot"))
		var is_host := pid == 1
		var ready := bool(p.get("ready", false))
		var is_local := pid == local_id
		_known_names[pid] = pname
		_row_names[i].text = pname
		_row_names[i].add_theme_color_override("font_color", UI.COL_SAND if is_local else UI.COL_TEXT)
		_row_roles[i].text = "房主" if is_host else "客户端"
		if is_host:
			_row_states[i].text = "房主"
			_row_states[i].add_theme_color_override("font_color", UI.COL_SAND)
		elif ready:
			_row_states[i].text = "已准备"
			_row_states[i].add_theme_color_override("font_color", UI.COL_OK)
		else:
			_row_states[i].text = "未准备"
			_row_states[i].add_theme_color_override("font_color", UI.COL_TEXT_DIM)
		var row_style: StyleBox = _row_style(is_local, is_host)
		row.add_theme_stylebox_override("panel", row_style)

	# 自身条目
	var local_entry: Dictionary = {}
	for p in players:
		if int((p as Dictionary).get("id", 0)) == local_id:
			local_entry = p
			break
	var local_ready := bool(local_entry.get("ready", false))
	if mode == "solo":
		_self_status.text = "你的状态：房主（单人）"
	elif mode == "host":
		_self_status.text = "你的状态：房主"
	elif mode == "client":
		_self_status.text = "你的状态：" + ("已准备" if local_ready else "未准备")
		_self_status.add_theme_color_override("font_color", UI.COL_OK if local_ready else UI.COL_TEXT)
	else:
		_self_status.text = "你的状态：—"

	# 准备按钮（仅客户端）
	_ready_button.visible = mode == "client"
	if mode == "client":
		_ready_button.text = "取消准备" if local_ready else "准备"
		_ready_button.disabled = _ready_pending

	# 开始按钮（主机/单人）
	_start_button.visible = host_mode
	var all_ready := _all_clients_ready(players)
	var can_start := host_mode and Game.phase == Game.Phase.LOBBY and all_ready
	_start_button.disabled = not can_start
	if mode == "solo":
		_start_hint.text = "单人模式自动准备，可直接开始任务" if can_start else "当前不在大厅阶段"
	elif host_mode:
		if Game.phase != Game.Phase.LOBBY:
			_start_hint.text = "当前不在大厅阶段"
		elif not all_ready:
			_start_hint.text = "还有玩家未准备，等待全部准备后即可开始"
		else:
			_start_hint.text = "所有玩家已准备，可以开始任务"
	else:
		if local_ready:
			_start_hint.text = "已准备，等待房主开始任务"
		else:
			_start_hint.text = "点击“准备”，等待房主开始任务"

	_leave_button.disabled = false
	if _net == null:
		_leave_button.disabled = true


func _all_clients_ready(players: Array) -> bool:
	for p in players:
		if typeof(p) != TYPE_DICTIONARY:
			continue
		var pid := int((p as Dictionary).get("id", 0))
		if pid == 1:
			continue
		if not bool((p as Dictionary).get("ready", false)):
			return false
	return true


func _row_style(local: bool, host: bool) -> StyleBoxFlat:
	if local:
		return UI.flat_box(Color(0.2, 0.176, 0.118, 0.85), UI.COL_SAND, 1, 3, 10, 5)
	if host:
		return UI.flat_box(Color(0.106, 0.125, 0.145, 0.85), UI.COL_BORDER, 1, 3, 10, 5)
	return UI.flat_box(Color(0.09, 0.106, 0.122, 0.85), UI.COL_BORDER_SOFT, 1, 3, 10, 5)


# ---------------------------------------------------------------------------
# 提示
# ---------------------------------------------------------------------------

func _show_error(msg: String) -> void:
	if _error_label == null:
		return
	var text := str(msg).strip_edges()
	_error_label.text = text
	_error_label.visible = text != ""


func _clear_error() -> void:
	if _error_label == null:
		return
	_error_label.text = ""
	_error_label.visible = false


func _flash_info(text: String, seconds: float = 1.8) -> void:
	if _info_label == null:
		return
	_info_label.text = text
	_info_label.visible = text != ""
	# 用本面板的子 Timer 而不是 SceneTreeTimer + lambda：面板被释放时 Timer 一并释放，
	# 不会出现回调打到已释放实例的情况；重复提示会重新计时。
	if _info_timer != null:
		_info_timer.start(seconds)


func _on_info_timer_timeout() -> void:
	if _info_label != null:
		_info_label.visible = false
		_info_label.text = ""


func _net_error(fallback: String) -> String:
	if _net != null:
		var e := str(_net.last_error)
		if e != "":
			return e
	return fallback


# ---------------------------------------------------------------------------
# 信号
# ---------------------------------------------------------------------------

func _on_roster_changed(_players: Array) -> void:
	_ready_pending = false
	_clear_error()
	_refresh()


func _on_room_code_changed(_code: String) -> void:
	_refresh()


func _on_peer_left(peer_id: int) -> void:
	var pname := str(_known_names.get(peer_id, "玩家 %d" % peer_id))
	_flash_info("玩家 %s 已离开房间" % pname)
	_refresh()


func _on_net_connection_failed(reason: String) -> void:
	_show_error(reason)


func _on_net_disconnected(reason: String) -> void:
	_show_error(reason)


func _on_phase_changed(_phase: int) -> void:
	_refresh()


# ---------------------------------------------------------------------------
# 按钮
# ---------------------------------------------------------------------------

func _on_ready_pressed() -> void:
	if _net == null or _ready_pending:
		return
	var mode := str(_net.get_mode())
	if mode != "client":
		return
	var local_id := int(_net.get_local_id())
	var local_ready := false
	for p in _net.get_players():
		if typeof(p) == TYPE_DICTIONARY and int((p as Dictionary).get("id", 0)) == local_id:
			local_ready = bool((p as Dictionary).get("ready", false))
			break
	_ready_pending = true
	_clear_error()
	_net.set_ready(not local_ready)
	_refresh()


func _on_start_pressed() -> void:
	if _net == null:
		return
	if not _net.is_host():
		_show_error("只有房主可以开始任务")
		return
	if not _net.request_start_mission():
		_show_error(_net_error("无法开始任务"))
		return
	_clear_error()


func _on_copy_pressed() -> void:
	if _net == null:
		return
	var code := str(_net.room_code)
	if code == "":
		return
	if DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
		DisplayServer.clipboard_set(code)
	_flash_info("房间码已复制")


func _on_leave_pressed() -> void:
	if _net == null:
		return
	_net.leave_game()
