extends Control
## GMAE 结算界面（第 4 路：联机与界面）。
## 读取 Game.last_result；主机可返回大厅（NetService.return_to_lobby），
## 客户端显示等待主机；所有人可离开房间（NetService.leave_game）。
## 不自行切阶段。

const UI := preload("res://src/ui/ui_theme.gd")
const TOTAL_WAVES := 3

var _net: Node = null

var _title_label: Label
var _subtitle_label: Label
var _unavailable_label: Label
var _stats_row: HBoxContainer
var _players_section: VBoxContainer
var _players_box: VBoxContainer
var _players_empty_label: Label
var _kills_value: Label
var _time_value: Label
var _waves_value: Label
var _return_button: Button
var _wait_host_label: Label
var _net_missing_label: Label
var _leave_button: Button
var _error_label: Label


func _ready() -> void:
	theme = UI.make_theme()
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_net = Game.net
	_build_ui()
	if not Game.mission_ended.is_connected(_on_mission_ended):
		Game.mission_ended.connect(_on_mission_ended)
	_refresh()


func _build_ui() -> void:
	var bg := UI.background(UI.COL_BG)
	add_child(bg)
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
	content.custom_minimum_size = Vector2(960, 0)
	content.add_theme_stylebox_override("panel", UI.flat_box(UI.COL_PANEL, UI.COL_BORDER, 1, 8, 34, 24))
	center.add_child(content)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	content.add_child(v)

	_title_label = UI.label("结算", 46, UI.COL_SAND, true, HORIZONTAL_ALIGNMENT_CENTER)
	_title_label.name = "ResultTitle"
	v.add_child(_title_label)
	_subtitle_label = UI.label("", 17, UI.COL_TEXT_DIM, false, HORIZONTAL_ALIGNMENT_CENTER)
	_subtitle_label.name = "ResultSubtitle"
	v.add_child(_subtitle_label)

	_unavailable_label = UI.label("结算数据不可用", 20, UI.COL_TEXT, false, HORIZONTAL_ALIGNMENT_CENTER)
	_unavailable_label.name = "UnavailableLabel"
	_unavailable_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_unavailable_label.visible = false
	v.add_child(_unavailable_label)

	# 统计三格
	_stats_row = HBoxContainer.new()
	_stats_row.name = "StatsRow"
	_stats_row.add_theme_constant_override("separation", 12)
	_stats_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(_stats_row)
	var kills_cell := _build_stat_cell("总击杀", "StatKillsValue")
	_kills_value = kills_cell[0]
	_stats_row.add_child(kills_cell[1])
	var time_cell := _build_stat_cell("用时", "StatTimeValue")
	_time_value = time_cell[0]
	_stats_row.add_child(time_cell[1])
	var waves_cell := _build_stat_cell("完成波数", "StatWavesValue")
	_waves_value = waves_cell[0]
	_stats_row.add_child(waves_cell[1])

	# 每名玩家击杀
	_players_section = VBoxContainer.new()
	_players_section.name = "PlayersSection"
	_players_section.add_theme_constant_override("separation", 6)
	v.add_child(_players_section)
	_players_section.add_child(UI.label("玩家战绩", 15, UI.COL_TEXT_DIM))
	_players_box = VBoxContainer.new()
	_players_box.name = "PlayersBox"
	_players_box.add_theme_constant_override("separation", 4)
	_players_section.add_child(_players_box)
	_players_empty_label = UI.label("无玩家统计", 15, UI.COL_TEXT_DIM)
	_players_empty_label.name = "PlayersEmptyLabel"
	_players_empty_label.visible = false
	_players_section.add_child(_players_empty_label)

	# 操作区
	var actions := HBoxContainer.new()
	actions.name = "Actions"
	actions.alignment = BoxContainer.ALIGNMENT_CENTER
	actions.add_theme_constant_override("separation", 14)
	v.add_child(actions)
	_return_button = UI.button("返回大厅", 220, 48)
	_return_button.name = "ReturnLobbyButton"
	actions.add_child(_return_button)
	_leave_button = UI.button("离开房间", 200, 48)
	_leave_button.name = "LeaveRoomButton"
	actions.add_child(_leave_button)

	_wait_host_label = UI.label("等待主机返回大厅…", 18, UI.COL_SAND, false, HORIZONTAL_ALIGNMENT_CENTER)
	_wait_host_label.name = "WaitHostLabel"
	_wait_host_label.visible = false
	v.add_child(_wait_host_label)

	_net_missing_label = UI.label("网络服务未就绪（Game.net 为空），无法返回大厅或离开房间。", 15, UI.COL_DANGER, false, HORIZONTAL_ALIGNMENT_CENTER)
	_net_missing_label.name = "NetMissingLabel"
	_net_missing_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_net_missing_label.visible = false
	v.add_child(_net_missing_label)

	_error_label = UI.label("", 15, UI.COL_DANGER, false, HORIZONTAL_ALIGNMENT_CENTER)
	_error_label.name = "ErrorLabel"
	_error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_error_label.visible = false
	v.add_child(_error_label)

	var footer := UI.label("主机返回大厅后，所有玩家会留在当前房间，客户端的准备状态会被重置。", 13, UI.COL_TEXT_DIM, false, HORIZONTAL_ALIGNMENT_CENTER)
	footer.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(footer)

	_return_button.pressed.connect(_on_return_pressed)
	_leave_button.pressed.connect(_on_leave_pressed)


func _build_stat_cell(caption: String, value_name: String) -> Array:
	var cell := UI.panel(UI.COL_PANEL_2, UI.COL_BORDER, 16, 10)
	cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var b := VBoxContainer.new()
	b.add_theme_constant_override("separation", 2)
	b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cell.add_child(b)
	var value_l := UI.label("—", 30, UI.COL_SAND, true, HORIZONTAL_ALIGNMENT_CENTER)
	value_l.name = value_name
	b.add_child(value_l)
	var cap_l := UI.label(caption, 13, UI.COL_TEXT_DIM, false, HORIZONTAL_ALIGNMENT_CENTER)
	b.add_child(cap_l)
	return [value_l, cell]


func _on_mission_ended(_result: String, _stats: Dictionary) -> void:
	# 客户端结果数据可能晚于阶段切换到达：收到后刷新一次。
	_refresh()


func _refresh() -> void:
	if _title_label == null:
		return
	# 操作区按当前网络状态显示
	if _net == null:
		_return_button.visible = false
		_wait_host_label.visible = false
		_net_missing_label.visible = true
		_leave_button.disabled = true
	else:
		_net_missing_label.visible = false
		_leave_button.disabled = false
		if _net.is_host():
			_return_button.visible = true
			_wait_host_label.visible = false
		else:
			_return_button.visible = false
			_wait_host_label.visible = true

	var lr = Game.last_result
	var valid := typeof(lr) == TYPE_DICTIONARY and not (lr as Dictionary).is_empty()
	var result := ""
	var stats: Dictionary = {}
	if valid:
		result = str((lr as Dictionary).get("result", ""))
		var s = (lr as Dictionary).get("stats", {})
		if typeof(s) == TYPE_DICTIONARY:
			stats = s
	if result != "victory" and result != "defeat":
		# 空/不完整
		_title_label.text = "结算"
		_title_label.add_theme_color_override("font_color", UI.COL_SAND)
		_subtitle_label.text = ""
		_unavailable_label.visible = true
		_stats_row.visible = false
		_players_section.visible = false
		return

	_unavailable_label.visible = false
	_stats_row.visible = true
	_players_section.visible = true
	if result == "victory":
		_title_label.text = "任务胜利"
		_title_label.add_theme_color_override("font_color", UI.COL_SAND)
		_subtitle_label.text = "所有波次已清空，巨兽威胁解除。"
	else:
		_title_label.text = "任务失败"
		_title_label.add_theme_color_override("font_color", UI.COL_DANGER)
		_subtitle_label.text = "机甲全灭，任务中止。"

	var kills := _as_int(stats.get("kills", 0))
	var time_seconds := _as_float(stats.get("time_seconds", 0.0))
	var waves := _as_int(stats.get("waves_cleared", 0))
	_kills_value.text = str(kills)
	_time_value.text = _format_time(time_seconds)
	_waves_value.text = "%d / %d" % [waves, TOTAL_WAVES]

	_refresh_players(stats)


func _refresh_players(stats: Dictionary) -> void:
	for c in _players_box.get_children():
		_players_box.remove_child(c)
		c.queue_free()
	var players_raw = stats.get("players", {})
	var names := _roster_names()
	var entries: Array = []
	if typeof(players_raw) == TYPE_DICTIONARY:
		for key in (players_raw as Dictionary).keys():
			var pid := _as_int(key)
			if pid <= 0:
				continue
			var entry = (players_raw as Dictionary)[key]
			var k := 0
			var a := 0.0
			if typeof(entry) == TYPE_DICTIONARY:
				k = _as_int((entry as Dictionary).get("kills", 0))
				a = _as_float((entry as Dictionary).get("armor", 0.0))
			entries.append({"id": pid, "kills": k, "armor": a})
	entries.sort_custom(func(x: Dictionary, y: Dictionary) -> bool:
		return int(x["id"]) < int(y["id"])
	)
	if entries.is_empty():
		_players_empty_label.visible = true
		return
	_players_empty_label.visible = false
	for e in entries:
		var pid := int(e["id"])
		var display_name := str(names.get(pid, "玩家 %d" % pid))
		var row := HBoxContainer.new()
		row.name = "ResultPlayerRow%d" % pid
		row.add_theme_constant_override("separation", 12)
		var name_l := UI.label(display_name, 16, UI.COL_TEXT)
		name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_l.clip_text = true
		name_l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		row.add_child(name_l)
		var kills_l := UI.label("击杀 %d" % int(e["kills"]), 16, UI.COL_SAND)
		kills_l.custom_minimum_size.x = 110
		kills_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(kills_l)
		var armor_l := UI.label("剩余装甲 %d" % roundi(maxf(0.0, float(e["armor"]))), 15, UI.COL_TEXT_DIM)
		armor_l.custom_minimum_size.x = 130
		armor_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(armor_l)
		_players_box.add_child(row)


func _roster_names() -> Dictionary:
	var out: Dictionary = {}
	if _net == null:
		return out
	for p in _net.get_players():
		if typeof(p) == TYPE_DICTIONARY:
			out[int((p as Dictionary).get("id", 0))] = str((p as Dictionary).get("name", "Pilot"))
	return out


func _format_time(seconds: float) -> String:
	var total := int(maxf(0.0, seconds))
	return "%d 分 %02d 秒" % [int(total / 60.0), total % 60]


func _as_int(v) -> int:
	if typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT:
		return int(v)
	if typeof(v) == TYPE_STRING and (v as String).is_valid_int():
		return int(v)
	return 0


func _as_float(v) -> float:
	if typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT:
		return float(v)
	if typeof(v) == TYPE_STRING and (v as String).is_valid_float():
		return float(v)
	return 0.0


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


func _on_return_pressed() -> void:
	_clear_error()
	if _net == null:
		_show_error("网络服务未就绪，无法返回大厅")
		return
	_net.return_to_lobby()
	if Game.phase == Game.Phase.RESULT:
		var e := ""
		if str(_net.last_error) != "":
			e = str(_net.last_error)
		if e == "":
			e = "无法返回大厅（只有房主且处于结算阶段时可以返回）"
		_show_error(e)


func _on_leave_pressed() -> void:
	_clear_error()
	if _net != null:
		_net.leave_game()
	else:
		Game.set_phase(Game.Phase.MENU)
