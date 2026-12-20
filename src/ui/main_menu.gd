extends Control
## GMAE 主菜单（第 4 路：联机与界面）。
## 负责：呼号、单人开始、创建房间、加入房间、房间码加入、连接中状态与中文错误提示。
## 不做场景切换：成功后由 NetService 调 Game.set_phase(LOBBY)，第 1 路 Main 负责装卸。

const UI := preload("res://src/ui/ui_theme.gd")
const MAX_NAME_LEN := 16
const DEFAULT_PORT_TEXT := "7777"
const LOADOUT_FILE := "user://loadout.json"

var _net: Node = null
var _busy: bool = false

var _name_edit: LineEdit
var _solo_button: Button
var _create_button: Button
var _join_button: Button
var _quit_button: Button
var _create_panel: PanelContainer
var _join_panel: PanelContainer
var _port_edit: LineEdit
var _advertise_edit: LineEdit
var _create_confirm: Button
var _join_address_edit: LineEdit
var _join_port_edit: LineEdit
var _join_confirm: Button
var _join_code_edit: LineEdit
var _join_code_button: Button
var _status_label: Label
var _error_label: Label

## 可选地图（场景路径由 Main 的 game/world_scene 读取）。
const MAPS := [
	{"name": "体素战场", "scene": "res://src/world/voxel_world.tscn"},
	{"name": "超平坦测试场", "scene": "res://src/world/flat_test_world.tscn"},
]
## 本地地图选择持久化文件。
const MAP_SETTINGS_PATH := "user://settings.cfg"
## 当前选中的地图场景路径。
var _map_scene: String = "res://src/world/voxel_world.tscn"
## 地图切换按钮（与 MAPS 一一对应）。
var _map_buttons: Array = []


func _ready() -> void:
	theme = UI.make_theme()
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_load_map_selection()
	_build_ui()
	_net = Game.net
	_bind_signals()
	_refresh_availability()
	# 主机离开后本菜单可能是新建的，之前发出的 disconnected 可能没收到：读取一次性原因。
	if _net != null:
		var reason: String = ""
		if _net.has_method("take_disconnect_reason"):
			reason = str(_net.take_disconnect_reason())
		if reason != "":
			_show_error(reason)
	elif _error_label != null:
		_show_error("网络服务未就绪（Game.net 为空）。请确认 res://src/net/net_service.gd 已被 Game 正常加载。")


func _build_ui() -> void:
	var bg := UI.background(UI.COL_BG)
	add_child(bg)

	# 顶部装饰条
	var stripe := ColorRect.new()
	stripe.color = UI.COL_SAND
	stripe.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stripe.anchor_right = 1.0
	stripe.offset_bottom = 4.0
	bg.add_child(stripe)

	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var content := PanelContainer.new()
	content.name = "Content"
	content.custom_minimum_size = Vector2(1040, 0)
	content.add_theme_stylebox_override("panel", UI.flat_box(UI.COL_PANEL, UI.COL_BORDER, 1, 8, 34, 24))
	center.add_child(content)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	content.add_child(v)

	# 标题 + 副标题
	var title_row := HBoxContainer.new()
	title_row.add_theme_constant_override("separation", 16)
	v.add_child(title_row)
	var title := UI.label("GMAE", 52, UI.COL_SAND, true)
	title.name = "Title"
	title_row.add_child(title)
	var title_col := VBoxContainer.new()
	title_col.add_theme_constant_override("separation", 0)
	title_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_row.add_child(title_col)
	title_col.add_child(UI.label("垂直切片", 20, UI.COL_TEXT, true))
	title_col.add_child(UI.label("3D 体素机甲合作 PvE · 原创机甲 · 三波巨兽", 14, UI.COL_TEXT_DIM))

	var desc := UI.label("2–4 人合作 PvE：驾驶可装配机甲，在可破坏的体素战场上抵御三波原创巨兽。", 16, UI.COL_TEXT)
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(desc)

	# 呼号
	var name_row := HBoxContainer.new()
	name_row.add_theme_constant_override("separation", 12)
	v.add_child(name_row)
	name_row.add_child(UI.label("呼号", 16, UI.COL_TEXT_DIM))
	_name_edit = LineEdit.new()
	_name_edit.name = "NameEdit"
	_name_edit.max_length = MAX_NAME_LEN
	_name_edit.custom_minimum_size = Vector2(260, 40)
	_name_edit.placeholder_text = "Pilot"
	_name_edit.text = _default_call_sign()
	name_row.add_child(_name_edit)
	var name_hint := UI.label("1–16 个字符 · 其他玩家在房间名单中看到的名字", 13, UI.COL_TEXT_DIM)
	name_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_hint.clip_text = true
	name_row.add_child(name_hint)

	# 地图选择
	var map_row := HBoxContainer.new()
	map_row.add_theme_constant_override("separation", 8)
	v.add_child(map_row)
	map_row.add_child(UI.label("地图", 16, UI.COL_TEXT_DIM))
	var map_group := ButtonGroup.new()
	for def in MAPS:
		var mb := UI.button(str(def["name"]), 150, 38)
		mb.toggle_mode = true
		mb.button_group = map_group
		mb.button_pressed = str(def["scene"]) == _map_scene
		var scene_path: String = str(def["scene"])
		mb.pressed.connect(func() -> void: _on_map_selected(scene_path))
		map_row.add_child(mb)
		_map_buttons.append(mb)
	var map_hint := UI.label("多人游戏时所有玩家需选择相同地图", 13, UI.COL_TEXT_DIM)
	map_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	map_hint.clip_text = true
	map_row.add_child(map_hint)

	# 主按钮
	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 10)
	v.add_child(btn_row)
	_solo_button = UI.button("单人开始", 176, 46)
	_solo_button.name = "SoloButton"
	_solo_button.focus_mode = Control.FOCUS_ALL
	btn_row.add_child(_solo_button)
	_create_button = UI.button("创建房间", 176, 46)
	_create_button.name = "CreateRoomButton"
	btn_row.add_child(_create_button)
	_join_button = UI.button("加入房间", 176, 46)
	_join_button.name = "JoinRoomButton"
	btn_row.add_child(_join_button)
	btn_row.add_child(UI.spacer(true))
	_quit_button = UI.button("退出", 110, 46)
	_quit_button.name = "QuitButton"
	btn_row.add_child(_quit_button)

	# 连接中 / 错误提示
	_status_label = UI.label("连接中…", 16, UI.COL_SAND)
	_status_label.name = "StatusLabel"
	_status_label.visible = false
	v.add_child(_status_label)
	_error_label = UI.label("", 15, UI.COL_DANGER)
	_error_label.name = "ErrorLabel"
	_error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_error_label.visible = false
	v.add_child(_error_label)

	# 创建房间面板
	_create_panel = UI.panel(UI.COL_PANEL_2, UI.COL_BORDER, 18, 14)
	_create_panel.name = "CreatePanel"
	_create_panel.visible = false
	v.add_child(_create_panel)
	var cv := VBoxContainer.new()
	cv.add_theme_constant_override("separation", 8)
	_create_panel.add_child(cv)
	cv.add_child(UI.label("创建房间", 18, UI.COL_SAND, true))
	var c_row := HBoxContainer.new()
	c_row.add_theme_constant_override("separation", 10)
	cv.add_child(c_row)
	c_row.add_child(UI.label("端口", 15, UI.COL_TEXT_DIM))
	_port_edit = LineEdit.new()
	_port_edit.name = "PortEdit"
	_port_edit.text = DEFAULT_PORT_TEXT
	_port_edit.max_length = 5
	_port_edit.custom_minimum_size = Vector2(110, 40)
	_port_edit.placeholder_text = "7777"
	c_row.add_child(_port_edit)
	c_row.add_child(UI.label("对外地址（可选）", 15, UI.COL_TEXT_DIM))
	_advertise_edit = LineEdit.new()
	_advertise_edit.name = "AdvertiseEdit"
	_advertise_edit.custom_minimum_size = Vector2(340, 40)
	_advertise_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_advertise_edit.placeholder_text = "留空自动使用局域网 IPv4；公网请填公网 IP 或域名"
	c_row.add_child(_advertise_edit)
	var c_row2 := HBoxContainer.new()
	c_row2.add_theme_constant_override("separation", 12)
	cv.add_child(c_row2)
	_create_confirm = UI.button("创建", 140, 44)
	_create_confirm.name = "CreateConfirmButton"
	c_row2.add_child(_create_confirm)
	var c_hint := UI.label("创建后进入大厅；把房间码或“地址:端口”告诉队友。默认 UDP 端口 7777，最多 4 人。", 13, UI.COL_TEXT_DIM)
	c_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	c_row2.add_child(c_hint)

	# 加入房间面板
	_join_panel = UI.panel(UI.COL_PANEL_2, UI.COL_BORDER, 18, 14)
	_join_panel.name = "JoinPanel"
	_join_panel.visible = false
	v.add_child(_join_panel)
	var jv := VBoxContainer.new()
	jv.add_theme_constant_override("separation", 8)
	_join_panel.add_child(jv)
	jv.add_child(UI.label("加入房间", 18, UI.COL_SAND, true))
	var j_row := HBoxContainer.new()
	j_row.add_theme_constant_override("separation", 10)
	jv.add_child(j_row)
	j_row.add_child(UI.label("地址", 15, UI.COL_TEXT_DIM))
	_join_address_edit = LineEdit.new()
	_join_address_edit.name = "JoinAddressEdit"
	_join_address_edit.custom_minimum_size = Vector2(320, 40)
	_join_address_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_join_address_edit.placeholder_text = "主机 IPv4 或域名，例如 192.168.1.20"
	j_row.add_child(_join_address_edit)
	j_row.add_child(UI.label("端口", 15, UI.COL_TEXT_DIM))
	_join_port_edit = LineEdit.new()
	_join_port_edit.name = "JoinPortEdit"
	_join_port_edit.text = DEFAULT_PORT_TEXT
	_join_port_edit.max_length = 5
	_join_port_edit.custom_minimum_size = Vector2(110, 40)
	_join_port_edit.placeholder_text = "7777"
	j_row.add_child(_join_port_edit)
	_join_confirm = UI.button("加入", 140, 44)
	_join_confirm.name = "JoinConfirmButton"
	j_row.add_child(_join_confirm)
	var j_row2 := HBoxContainer.new()
	j_row2.add_theme_constant_override("separation", 10)
	jv.add_child(j_row2)
	j_row2.add_child(UI.label("房间码", 15, UI.COL_TEXT_DIM))
	_join_code_edit = LineEdit.new()
	_join_code_edit.name = "JoinCodeEdit"
	_join_code_edit.custom_minimum_size = Vector2(300, 40)
	_join_code_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_join_code_edit.placeholder_text = "GMAE-XXXX-XXXX-XXXX-XXXX"
	j_row2.add_child(_join_code_edit)
	_join_code_button = UI.button("用房间码加入", 160, 44)
	_join_code_button.name = "JoinByCodeButton"
	j_row2.add_child(_join_code_button)
	var j_hint := UI.label("房间码只包含主机地址和端口，不提供中继/穿透/匹配；公网联机需要在路由器开放 UDP 端口，或使用局域网/虚拟局域网（VPN）。", 13, UI.COL_TEXT_DIM)
	j_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	jv.add_child(j_hint)

	# 底部说明
	var footer := UI.label("最多 4 人（1 主机 + 3 客户端）· 所有玩家需使用相同的 Godot 4.8 与游戏版本。房间码不含中继/穿透；公网联机请在路由器开放 UDP 端口（默认 7777），或使用局域网/虚拟局域网。", 13, UI.COL_TEXT_DIM)
	footer.name = "FooterNote"
	footer.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(footer)

	# 信号
	_solo_button.pressed.connect(_on_solo_pressed)
	_create_button.pressed.connect(_on_create_toggle_pressed)
	_join_button.pressed.connect(_on_join_toggle_pressed)
	_quit_button.pressed.connect(_on_quit_pressed)
	_create_confirm.pressed.connect(_on_create_confirm_pressed)
	_join_confirm.pressed.connect(_on_join_confirm_pressed)
	_join_code_button.pressed.connect(_on_join_code_confirm_pressed)
	_port_edit.text_submitted.connect(_on_create_edit_submitted)
	_advertise_edit.text_submitted.connect(_on_create_edit_submitted)
	_join_address_edit.text_submitted.connect(_on_join_edit_submitted)
	_join_port_edit.text_submitted.connect(_on_join_edit_submitted)
	_join_code_edit.text_submitted.connect(_on_code_edit_submitted)
	_name_edit.grab_focus()


func _bind_signals() -> void:
	if _net != null:
		if not _net.connection_failed.is_connected(_on_net_connection_failed):
			_net.connection_failed.connect(_on_net_connection_failed)
		if not _net.disconnected.is_connected(_on_net_disconnected):
			_net.disconnected.connect(_on_net_disconnected)
	if not Game.phase_changed.is_connected(_on_phase_changed):
		Game.phase_changed.connect(_on_phase_changed)


func _default_call_sign() -> String:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	return "Pilot%d" % rng.randi_range(100, 999)


## 读取本地保存的地图选择，应用到 Main 使用的 game/world_scene。
## 若本项目设置已被显式指定（当前会话 / 测试），以显式值为准，不覆盖。
func _load_map_selection() -> void:
	var default_scene: String = str(MAPS[0]["scene"])
	var explicit := ProjectSettings.has_setting("game/world_scene")
	var desired := str(ProjectSettings.get_setting("game/world_scene", default_scene))
	if not explicit:
		var saved := ""
		var cfg := ConfigFile.new()
		if cfg.load(MAP_SETTINGS_PATH) == OK:
			saved = str(cfg.get_value("game", "map_scene", ""))
		for def in MAPS:
			if str(def["scene"]) == saved:
				desired = saved
				break
	_map_scene = default_scene
	for def in MAPS:
		if str(def["scene"]) == desired:
			_map_scene = desired
			break
	ProjectSettings.set_setting("game/world_scene", _map_scene)


## 切换地图：更新项目设置并写入本地配置，下次开始任务生效。
func _on_map_selected(scene_path: String) -> void:
	for def in MAPS:
		if str(def["scene"]) == scene_path:
			_map_scene = scene_path
			break
	ProjectSettings.set_setting("game/world_scene", _map_scene)
	var cfg := ConfigFile.new()
	cfg.set_value("game", "map_scene", _map_scene)
	cfg.save(MAP_SETTINGS_PATH)


# ---------------------------------------------------------------------------
# 状态 / 提示
# ---------------------------------------------------------------------------

func _refresh_availability() -> void:
	var net_ok := _net != null
	var locked := _busy or not net_ok
	if _solo_button != null:
		_solo_button.disabled = locked
		_create_button.disabled = locked
		_join_button.disabled = locked
		_create_confirm.disabled = locked
		_join_confirm.disabled = locked
		_join_code_button.disabled = locked
		_port_edit.editable = not locked
		_advertise_edit.editable = not locked
		_join_address_edit.editable = not locked
		_join_port_edit.editable = not locked
		_join_code_edit.editable = not locked
		_name_edit.editable = not _busy
	if _quit_button != null:
		_quit_button.disabled = false


func _set_busy(busy: bool) -> void:
	_busy = busy
	if _status_label != null:
		_status_label.visible = busy
		if busy:
			_status_label.text = "连接中…"
	_refresh_availability()


func _show_error(msg: String) -> void:
	if _error_label == null:
		return
	var text := str(msg).strip_edges()
	_error_label.text = text
	_error_label.visible = text != ""


func _clear_error() -> void:
	if _error_label != null:
		_error_label.visible = false
		_error_label.text = ""


func _net_error(fallback: String) -> String:
	if _net != null:
		var e := str(_net.last_error)
		if e != "":
			return e
	return fallback


# ---------------------------------------------------------------------------
# 按钮
# ---------------------------------------------------------------------------

func _on_solo_pressed() -> void:
	if _busy or _net == null:
		_refresh_availability()
		return
	_clear_error()
	_set_busy(true)
	var err: Error = _net.start_solo(_profile_for_request())
	if err != OK:
		_show_error(_net_error("无法开始单人游戏"))
		_set_busy(false)


func _on_create_toggle_pressed() -> void:
	if _busy or _net == null:
		return
	_clear_error()
	var show := not _create_panel.visible
	_create_panel.visible = show
	_join_panel.visible = false
	if show:
		_port_edit.grab_focus()


func _on_join_toggle_pressed() -> void:
	if _busy or _net == null:
		return
	_clear_error()
	var show := not _join_panel.visible
	_join_panel.visible = show
	_create_panel.visible = false
	if show:
		_join_address_edit.grab_focus()


func _on_create_confirm_pressed() -> void:
	if _busy or _net == null:
		return
	_clear_error()
	var port := _parse_port(_port_edit.text)
	if port < 0:
		_show_error("端口必须是 1 到 65535 之间的整数")
		_port_edit.grab_focus()
		return
	_set_busy(true)
	var err: Error = _net.host_game(_profile_for_request(), port, _advertise_edit.text.strip_edges())
	if err != OK:
		_show_error(_net_error("无法创建房间"))
		_set_busy(false)


func _on_join_confirm_pressed() -> void:
	if _busy or _net == null:
		return
	_clear_error()
	var addr := _join_address_edit.text.strip_edges()
	if addr == "":
		_show_error("主机地址不能为空")
		_join_address_edit.grab_focus()
		return
	var port := _parse_port(_join_port_edit.text)
	if port < 0:
		_show_error("端口必须是 1 到 65535 之间的整数")
		_join_port_edit.grab_focus()
		return
	_set_busy(true)
	var err: Error = _net.join_game(addr, port, _profile_for_request())
	if err != OK:
		_show_error(_net_error("无法加入房间"))
		_set_busy(false)


func _on_join_code_confirm_pressed() -> void:
	if _busy or _net == null:
		return
	_clear_error()
	var code := _join_code_edit.text.strip_edges()
	if code == "":
		_show_error("请输入房间码，例如 GMAE-XXXX-XXXX-XXXX-XXXX")
		_join_code_edit.grab_focus()
		return
	_set_busy(true)
	var err: Error = _net.join_by_code(code, _profile_for_request())
	if err != OK:
		_show_error(_net_error("房间码无效"))
		_set_busy(false)


func _on_quit_pressed() -> void:
	get_tree().quit()


func _on_create_edit_submitted(_text: String) -> void:
	_on_create_confirm_pressed()


func _on_join_edit_submitted(_text: String) -> void:
	_on_join_confirm_pressed()


func _on_code_edit_submitted(_text: String) -> void:
	_on_join_code_confirm_pressed()


# ---------------------------------------------------------------------------
# 网络信号
# ---------------------------------------------------------------------------

func _on_net_connection_failed(reason: String) -> void:
	if _busy:
		_show_error(reason)
		_set_busy(false)


func _on_net_disconnected(reason: String) -> void:
	if _busy:
		_show_error(reason)
		_set_busy(false)


func _on_phase_changed(phase: int) -> void:
	# 离开菜单进入 LOBBY 后本节点会被 Main 卸载；若没有卸载（独立测试），
	# 在回到 MENU 时恢复可操作状态。
	if phase == Game.Phase.MENU and _busy:
		_set_busy(false)


# ---------------------------------------------------------------------------
# 数据
# ---------------------------------------------------------------------------

func _profile_for_request() -> Dictionary:
	var n := _name_edit.text.strip_edges()
	if n == "":
		n = "Pilot"
	if n.length() > MAX_NAME_LEN:
		n = n.substr(0, MAX_NAME_LEN)
	return {"name": n, "loadout": _initial_loadout()}


## 优先读取第 2 路 GarageScreen 保存的 user://loadout.json（存在且合法时），
## 否则使用 Game.DEFAULT_LOADOUT。只读取，不修改该文件。
func _initial_loadout() -> Dictionary:
	var result: Dictionary = {}
	var defaults = Game.DEFAULT_LOADOUT
	if typeof(defaults) == TYPE_DICTIONARY:
		result = (defaults as Dictionary).duplicate(true)
	if not FileAccess.file_exists(LOADOUT_FILE):
		return result
	var f := FileAccess.open(LOADOUT_FILE, FileAccess.READ)
	if f == null:
		return result
	var parsed = JSON.parse_string(f.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		return result
	for k in (parsed as Dictionary).keys():
		if typeof(k) != TYPE_STRING:
			continue
		var v = (parsed as Dictionary)[k]
		if typeof(v) == TYPE_STRING and result.has(k):
			result[k] = v
	return result


func _parse_port(text: String) -> int:
	var s := text.strip_edges()
	if not s.is_valid_int():
		return -1
	var v := int(s)
	if v < 1 or v > 65535:
		return -1
	return v
