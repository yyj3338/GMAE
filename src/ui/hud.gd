extends Control
## GMAE 任务 HUD（第 4 路：联机与界面）。
## 只消费 Game 信号与 Game.net 的 roster，不实现任何战斗/敌人/武器逻辑。
## 鼠标模式由本节点拥有：MISSION 捕获；Esc 本地暂停层释放；关闭/离开/销毁恢复可见。
## 暂停只影响本地 UI 与输入：不暂停 get_tree()，不暂停世界/主机/其他玩家。

const UI := preload("res://src/ui/ui_theme.gd")
const MAX_PLAYERS := 4
const HIT_FADE_TIME := 0.35
const DAMAGE_INDICATOR_TIME := 1.1
const NOTICE_HOLD_TIME := 2.4
const NOTICE_FADE_TIME := 0.5
const HINT_HOLD_TIME := 6.0
const HINT_FADE_TIME := 0.8
const MAX_DAMAGE_MARKS := 6
## HUD 挂载晚于初始 mission_notice 时的补显时间窗（毫秒）；超过则不再补显旧通知。
const NOTICE_REPLAY_WINDOW_MS := 6000

const HINT_TEXT := "WASD 移动 · Space 跳跃/上升 · F 切换飞行 · Ctrl 下降 · Shift 加速\n鼠标左键 右臂开火 · 鼠标右键 左臂开火 · R 装填 · Esc 暂停"

var _net: Node = null
var _feed: Node = null
var _local_id: int = 1
var _local_alive: bool = true
var _local_dead: bool = false
var _paused: bool = false
var _mission_ended: bool = false

var _player_order: Array = []
var _player_names: Dictionary = {}
var _player_status: Dictionary = {}   # peer_id -> status
var _player_dead: Dictionary = {}     # peer_id -> true

var _wave_index: int = 1
var _total_waves: int = 3
var _wave_state: String = ""
var _enemies_alive: int = 0
var _enemies_remaining: int = 0
var _has_enemy_counts: bool = false

var _mission_time: float = 0.0
var _last_timer_second: int = -1
## 座舱绿色 HUD 激活时，隐藏本 HUD 的常驻面板/准星（保留暂停、命中/受击反馈）。
var _cockpit_mode: bool = false

var _hit_kind: int = 0
var _hit_alpha: float = 0.0
var _damage_marks: Array = []   # {"direction": Vector3, "age": float, "amount": float}

var _notice_tween: Tween = null
var _hint_tween: Tween = null

# 节点
var _team_panel: PanelContainer
var _team_rows: Array = []
var _team_name_labels: Array = []
var _team_armor_labels: Array = []
var _team_bars: Array = []
var _team_state_labels: Array = []

var _wave_panel: PanelContainer
var _wave_label: Label
var _wave_state_label: Label
var _enemy_label: Label

var _timer_panel: PanelContainer
var _timer_label: Label

var _notice_panel: PanelContainer
var _notice_label: Label

var _status_panel: PanelContainer
var _armor_bar: ProgressBar
var _armor_value: Label
var _fuel_bar: ProgressBar
var _fuel_value: Label

var _weapons_panel: PanelContainer
var _left_name: Label
var _left_ammo: Label
var _left_state: Label
var _right_name: Label
var _right_ammo: Label
var _right_state: Label

var _hint_panel: PanelContainer
var _banner_panel: PanelContainer
var _banner_label: Label

var _pause_overlay: Control
var _pause_resume_button: Button
var _pause_leave_button: Button


func _ready() -> void:
	theme = UI.make_theme()
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	set_process(true)
	_net = Game.net
	if _net != null:
		_feed = _net.get_node_or_null("HudFeed")
	_local_id = _resolve_local_id()
	_build_ui()
	_connect_signals()
	_prefill_from_cache()
	_refresh_team()
	_apply_local_status()
	_show_hint()
	_layout()
	resized.connect(_on_resized)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	queue_redraw()
	# autowrap 的 Label 在首帧拿到最终宽度后高度才稳定；下一帧再布局一次。
	_relayout_after_frame()


func _exit_tree() -> void:
	# 离开 MISSION / 被销毁：恢复鼠标可见。
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _resolve_local_id() -> int:
	if _net != null:
		var id := int(_net.get_local_id())
		if id > 0:
			return id
	return 1


# ---------------------------------------------------------------------------
# 构建 UI
# ---------------------------------------------------------------------------

func _build_ui() -> void:
	# 小队列表（左上）
	_team_panel = UI.panel(UI.COL_PANEL, UI.COL_BORDER, 10, 8)
	_team_panel.name = "TeamPanel"
	_team_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_team_panel.custom_minimum_size = Vector2(320, 0)
	add_child(_team_panel)
	var tv := VBoxContainer.new()
	tv.add_theme_constant_override("separation", 4)
	tv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_team_panel.add_child(tv)
	tv.add_child(UI.label("小队", 13, UI.COL_TEXT_DIM))
	for i in MAX_PLAYERS:
		var row := HBoxContainer.new()
		row.name = "TeamRow%d" % i
		row.add_theme_constant_override("separation", 6)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.custom_minimum_size = Vector2(0, 26)
		tv.add_child(row)
		var name_l := UI.label("", 14, UI.COL_TEXT)
		name_l.name = "TeamName%d" % i
		name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_l.clip_text = true
		name_l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		row.add_child(name_l)
		var armor_l := UI.label("装甲 —", 13, UI.COL_TEXT)
		armor_l.name = "TeamArmor%d" % i
		armor_l.custom_minimum_size.x = 72
		armor_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(armor_l)
		var bar := UI.bar(UI.COL_ARMOR, 64, 8)
		bar.name = "TeamArmorBar%d" % i
		bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		bar.max_value = 100.0
		bar.value = 0.0
		row.add_child(bar)
		var state_l := UI.label("", 12, UI.COL_DANGER)
		state_l.name = "TeamState%d" % i
		state_l.custom_minimum_size.x = 38
		state_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(state_l)
		_team_rows.append(row)
		_team_name_labels.append(name_l)
		_team_armor_labels.append(armor_l)
		_team_bars.append(bar)
		_team_state_labels.append(state_l)

	# 波次 / 敌人（顶部中央）
	_wave_panel = UI.panel(UI.COL_PANEL, UI.COL_BORDER, 14, 8)
	_wave_panel.name = "WavePanel"
	_wave_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_wave_panel.custom_minimum_size = Vector2(260, 0)
	add_child(_wave_panel)
	var wv := VBoxContainer.new()
	wv.add_theme_constant_override("separation", 2)
	wv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_wave_panel.add_child(wv)
	_wave_label = UI.label("第 1/3 波", 20, UI.COL_TEXT, true, HORIZONTAL_ALIGNMENT_CENTER)
	_wave_label.name = "WaveLabel"
	wv.add_child(_wave_label)
	_enemy_label = UI.label("剩余敌人 —", 15, UI.COL_TEXT, false, HORIZONTAL_ALIGNMENT_CENTER)
	_enemy_label.name = "EnemyLabel"
	wv.add_child(_enemy_label)
	_wave_state_label = UI.label("", 13, UI.COL_TEXT_DIM, false, HORIZONTAL_ALIGNMENT_CENTER)
	_wave_state_label.name = "WaveStateLabel"
	wv.add_child(_wave_state_label)

	# 任务计时（右上）
	_timer_panel = UI.panel(UI.COL_PANEL, UI.COL_BORDER, 12, 6)
	_timer_panel.name = "TimerPanel"
	_timer_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_timer_panel.custom_minimum_size = Vector2(160, 0)
	add_child(_timer_panel)
	_timer_label = UI.label("任务时间 00:00", 14, UI.COL_TEXT_DIM, false, HORIZONTAL_ALIGNMENT_CENTER)
	_timer_label.name = "TimerLabel"
	_timer_panel.add_child(_timer_label)

	# 通知条（波次面板下方）
	_notice_panel = UI.panel(Color(0.06, 0.075, 0.09, 0.93), UI.COL_BORDER, 16, 10)
	_notice_panel.name = "NoticePanel"
	_notice_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_notice_panel.custom_minimum_size = Vector2(560, 0)
	_notice_panel.visible = false
	add_child(_notice_panel)
	_notice_label = UI.label("", 17, UI.COL_TEXT, false, HORIZONTAL_ALIGNMENT_CENTER)
	_notice_label.name = "NoticeLabel"
	_notice_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_notice_panel.add_child(_notice_label)

	# 装甲 / 燃料（左下）
	_status_panel = UI.panel(UI.COL_PANEL, UI.COL_BORDER, 14, 10)
	_status_panel.name = "StatusPanel"
	_status_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status_panel.custom_minimum_size = Vector2(340, 0)
	add_child(_status_panel)
	var sv := VBoxContainer.new()
	sv.add_theme_constant_override("separation", 6)
	sv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status_panel.add_child(sv)
	var armor_row := HBoxContainer.new()
	armor_row.add_theme_constant_override("separation", 8)
	armor_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sv.add_child(armor_row)
	armor_row.add_child(UI.label("装甲", 14, UI.COL_TEXT_DIM))
	armor_row.add_child(UI.spacer(true))
	_armor_value = UI.label("— / —", 14, UI.COL_TEXT)
	_armor_value.name = "ArmorValue"
	armor_row.add_child(_armor_value)
	_armor_bar = UI.bar(UI.COL_ARMOR, 300, 16)
	_armor_bar.name = "ArmorBar"
	_armor_bar.value = 0.0
	sv.add_child(_armor_bar)
	var fuel_row := HBoxContainer.new()
	fuel_row.add_theme_constant_override("separation", 8)
	fuel_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sv.add_child(fuel_row)
	fuel_row.add_child(UI.label("燃料", 14, UI.COL_TEXT_DIM))
	fuel_row.add_child(UI.spacer(true))
	_fuel_value = UI.label("— / —", 14, UI.COL_TEXT)
	_fuel_value.name = "FuelValue"
	fuel_row.add_child(_fuel_value)
	_fuel_bar = UI.bar(UI.COL_FUEL, 300, 12)
	_fuel_bar.name = "FuelBar"
	_fuel_bar.value = 0.0
	sv.add_child(_fuel_bar)

	# 左右武器（右下）
	_weapons_panel = UI.panel(UI.COL_PANEL, UI.COL_BORDER, 14, 10)
	_weapons_panel.name = "WeaponsPanel"
	_weapons_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_weapons_panel.custom_minimum_size = Vector2(360, 0)
	add_child(_weapons_panel)
	var wv2 := VBoxContainer.new()
	wv2.add_theme_constant_override("separation", 6)
	wv2.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_weapons_panel.add_child(wv2)
	var left_block := _build_weapon_block(wv2, "左臂（鼠标右键）", "Left")
	_left_name = left_block[0]
	_left_ammo = left_block[1]
	_left_state = left_block[2]
	var right_block := _build_weapon_block(wv2, "右臂（鼠标左键）", "Right")
	_right_name = right_block[0]
	_right_ammo = right_block[1]
	_right_state = right_block[2]

	# 操作提示（底部中央上方）
	_hint_panel = UI.panel(Color(0.06, 0.075, 0.09, 0.9), UI.COL_BORDER, 16, 10)
	_hint_panel.name = "HintPanel"
	_hint_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint_panel.custom_minimum_size = Vector2(760, 0)
	add_child(_hint_panel)
	# 提示文案自带换行，固定两行宽度；不用 autowrap，避免首帧宽度为 0 时 minimum height 爆大。
	var hint_label := UI.label(HINT_TEXT, 14, UI.COL_TEXT, false, HORIZONTAL_ALIGNMENT_CENTER)
	hint_label.name = "HintLabel"
	_hint_panel.add_child(hint_label)

	# 中央横幅：本地阵亡 / 任务结束
	_banner_panel = UI.panel(Color(0.08, 0.055, 0.055, 0.95), UI.COL_DANGER, 20, 12)
	_banner_panel.name = "BannerPanel"
	_banner_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_banner_panel.custom_minimum_size = Vector2(520, 0)
	_banner_panel.visible = false
	add_child(_banner_panel)
	# 横幅文案固定且较短（阵亡提示 / 任务完成 / 任务失败），不用 autowrap。
	_banner_label = UI.label("", 22, UI.COL_DANGER, true, HORIZONTAL_ALIGNMENT_CENTER)
	_banner_label.name = "BannerLabel"
	_banner_panel.add_child(_banner_label)

	# 本地暂停层（最上层）
	_build_pause_overlay()


func _build_weapon_block(parent: VBoxContainer, title: String, prefix: String) -> Array:
	parent.add_child(UI.label(title, 12, UI.COL_TEXT_DIM))
	var name_row := HBoxContainer.new()
	name_row.add_theme_constant_override("separation", 8)
	name_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(name_row)
	var name_l := UI.label("—", 15, UI.COL_SAND, true)
	name_l.name = prefix + "WeaponName"
	name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_l.clip_text = true
	name_l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_row.add_child(name_l)
	var ammo_l := UI.label("弹药 —", 15, UI.COL_TEXT)
	ammo_l.name = prefix + "WeaponAmmo"
	ammo_l.custom_minimum_size.x = 120
	ammo_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	name_row.add_child(ammo_l)
	var state_l := UI.label("就绪", 13, UI.COL_TEXT_DIM)
	state_l.name = prefix + "WeaponState"
	parent.add_child(state_l)
	return [name_l, ammo_l, state_l]


func _build_pause_overlay() -> void:
	_pause_overlay = Control.new()
	_pause_overlay.name = "PauseOverlay"
	_pause_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_pause_overlay.visible = false
	_pause_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_pause_overlay)

	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.02, 0.03, 0.04, 0.72)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_pause_overlay.add_child(dim)

	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_pause_overlay.add_child(center)

	var panel := UI.panel(UI.COL_PANEL, UI.COL_SAND, 30, 24)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.custom_minimum_size = Vector2(460, 0)
	center.add_child(panel)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	panel.add_child(v)
	var title := UI.label("已暂停（本地）", 30, UI.COL_SAND, true, HORIZONTAL_ALIGNMENT_CENTER)
	v.add_child(title)
	var note := UI.label("仅暂停本地界面与输入。多人任务不会暂停世界或其他玩家。", 15, UI.COL_TEXT_DIM, false, HORIZONTAL_ALIGNMENT_CENTER)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(note)
	_pause_resume_button = UI.button("继续", 260, 46)
	_pause_resume_button.name = "PauseResumeButton"
	_pause_resume_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	v.add_child(_pause_resume_button)
	_pause_leave_button = UI.button("离开房间", 260, 46)
	_pause_leave_button.name = "PauseLeaveButton"
	_pause_leave_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	v.add_child(_pause_leave_button)

	_pause_resume_button.pressed.connect(func() -> void: set_pause_open(false))
	_pause_leave_button.pressed.connect(_on_pause_leave_pressed)


func _connect_signals() -> void:
	if not Game.player_status_changed.is_connected(_on_player_status_changed):
		Game.player_status_changed.connect(_on_player_status_changed)
	if not Game.player_died.is_connected(_on_player_died):
		Game.player_died.connect(_on_player_died)
	if not Game.hit_confirmed.is_connected(_on_hit_confirmed):
		Game.hit_confirmed.connect(_on_hit_confirmed)
	if not Game.damage_taken.is_connected(_on_damage_taken):
		Game.damage_taken.connect(_on_damage_taken)
	if not Game.enemy_count_changed.is_connected(_on_enemy_count_changed):
		Game.enemy_count_changed.connect(_on_enemy_count_changed)
	if not Game.wave_changed.is_connected(_on_wave_changed):
		Game.wave_changed.connect(_on_wave_changed)
	if not Game.mission_notice.is_connected(_on_mission_notice):
		Game.mission_notice.connect(_on_mission_notice)
	if not Game.mission_ended.is_connected(_on_mission_ended):
		Game.mission_ended.connect(_on_mission_ended)
	if not Game.phase_changed.is_connected(_on_phase_changed):
		Game.phase_changed.connect(_on_phase_changed)
	if _net != null:
		if not _net.roster_changed.is_connected(_on_roster_changed):
			_net.roster_changed.connect(_on_roster_changed)
		if not _net.peer_left.is_connected(_on_peer_left):
			_net.peer_left.connect(_on_peer_left)


# ---------------------------------------------------------------------------
# 从 HudFeed 读取 HUD 晚挂载时可能错过的初始数据
# ---------------------------------------------------------------------------

func _prefill_from_cache() -> void:
	if _feed == null:
		return
	var cached_statuses = _feed.statuses
	if typeof(cached_statuses) == TYPE_DICTIONARY:
		for pid in (cached_statuses as Dictionary).keys():
			var st = cached_statuses[pid]
			if typeof(st) == TYPE_DICTIONARY:
				_player_status[int(pid)] = (st as Dictionary).duplicate(true)
	var cached_dead = _feed.dead
	if typeof(cached_dead) == TYPE_DICTIONARY:
		for pid in (cached_dead as Dictionary).keys():
			_player_dead[int(pid)] = true
	if bool(_feed.has_wave):
		_apply_wave(int(_feed.wave.get("wave_index", 1)), int(_feed.wave.get("total_waves", 3)), str(_feed.wave.get("state", "")))
	if bool(_feed.has_enemy):
		_apply_enemy_counts(int(_feed.enemy.get("alive", 0)), int(_feed.enemy.get("remaining", 0)))
	var ln = _feed.last_notice
	if typeof(ln) == TYPE_DICTIONARY and not (ln as Dictionary).is_empty():
		var elapsed := Time.get_ticks_msec() - int((ln as Dictionary).get("time_msec", 0))
		var text := str((ln as Dictionary).get("text", ""))
		if text != "" and elapsed >= 0 and elapsed <= NOTICE_REPLAY_WINDOW_MS:
			_show_notice(text, int((ln as Dictionary).get("severity", 0)))
	if _player_dead.has(_local_id):
		_show_local_death()


# ---------------------------------------------------------------------------
# 布局（直接子节点，按根尺寸手动定位，适配 720p/1080p）
# ---------------------------------------------------------------------------

func _on_resized() -> void:
	_layout()
	# 窗口尺寸改变后，autowrap 标签的宽度也会变；下一帧再量一次高度。
	_relayout_after_frame()


## 延迟到下一帧再布局一次（不保留协程/await）：autowrap 标签在首次拿到宽度后
## minimum height 才会稳定。用 SceneTree.process_frame 的一次性连接，HUD 被释放时
## 连接会自动断开，不会出现“对已释放实例恢复协程”的风险。
func _relayout_after_frame() -> void:
	var tree := get_tree()
	if tree == null:
		return
	if not tree.process_frame.is_connected(_on_relayout_frame):
		tree.process_frame.connect(_on_relayout_frame, CONNECT_ONE_SHOT)


func _on_relayout_frame() -> void:
	if is_inside_tree() and _team_panel != null:
		_layout()


func _layout() -> void:
	if _team_panel == null:
		return
	if size.x < 10.0 or size.y < 10.0:
		return
	var margin := 16.0
	_team_panel.reset_size()
	_team_panel.position = Vector2(margin, margin)

	_wave_panel.reset_size()
	_wave_panel.position = Vector2((size.x - _wave_panel.size.x) * 0.5, margin)

	_timer_panel.reset_size()
	_timer_panel.position = Vector2(size.x - _timer_panel.size.x - margin, margin)

	_notice_panel.reset_size()
	_notice_panel.position = Vector2((size.x - _notice_panel.size.x) * 0.5, _wave_panel.position.y + _wave_panel.size.y + 10.0)

	_status_panel.reset_size()
	_status_panel.position = Vector2(margin, size.y - _status_panel.size.y - margin)

	_weapons_panel.reset_size()
	_weapons_panel.position = Vector2(size.x - _weapons_panel.size.x - margin, size.y - _weapons_panel.size.y - margin)

	_hint_panel.reset_size()
	_hint_panel.position = Vector2((size.x - _hint_panel.size.x) * 0.5, size.y - _hint_panel.size.y - 190.0)

	_banner_panel.reset_size()
	_banner_panel.position = Vector2((size.x - _banner_panel.size.x) * 0.5, size.y * 0.58 - _banner_panel.size.y * 0.5)


# ---------------------------------------------------------------------------
# 鼠标捕获 / 暂停层
# ---------------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	if Game.phase != Game.Phase.MISSION:
		return
	if event.is_action_pressed("pause"):
		set_pause_open(not _paused)
		get_viewport().set_input_as_handled()


## 打开/关闭本地暂停层。暂停不暂停 get_tree()、世界或主机。
func set_pause_open(open: bool) -> void:
	if _pause_overlay == null:
		return
	if open and Game.phase != Game.Phase.MISSION:
		return
	_paused = open
	_pause_overlay.visible = open
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if open else Input.MOUSE_MODE_CAPTURED
	queue_redraw()


func is_pause_open() -> bool:
	return _paused


func _on_pause_leave_pressed() -> void:
	if _net != null:
		_net.leave_game()
	else:
		Game.set_phase(Game.Phase.MENU)


func _on_phase_changed(phase: int) -> void:
	if phase != Game.Phase.MISSION:
		_paused = false
		if _pause_overlay != null:
			_pause_overlay.visible = false
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		queue_redraw()


# ---------------------------------------------------------------------------
# Game 信号
# ---------------------------------------------------------------------------

func _on_player_status_changed(peer_id: int, status: Dictionary) -> void:
	_player_status[peer_id] = status.duplicate(true)
	if status.has("alive") and not bool(status["alive"]):
		_player_dead[peer_id] = true
	if peer_id == _local_id:
		_apply_local_status()
		if _player_dead.has(peer_id):
			_show_local_death()
	_update_team_row(peer_id)


func _on_player_died(peer_id: int) -> void:
	_player_dead[peer_id] = true
	if peer_id == _local_id:
		_show_local_death()
	_update_team_row(peer_id)


func _on_hit_confirmed(peer_id: int, weakpoint: bool, killed: bool, _world_position: Vector3) -> void:
	if peer_id != _local_id:
		return
	_hit_kind = 3 if killed else (2 if weakpoint else 1)
	_hit_alpha = 1.0
	queue_redraw()


func _on_damage_taken(peer_id: int, amount: float, from_direction: Vector3) -> void:
	if peer_id != _local_id:
		return
	_damage_marks.append({"direction": from_direction, "age": 0.0, "amount": amount})
	while _damage_marks.size() > MAX_DAMAGE_MARKS:
		_damage_marks.pop_front()
	queue_redraw()


func _on_wave_changed(wave_index: int, total_waves: int, state: String) -> void:
	_apply_wave(wave_index, total_waves, state)


func _on_enemy_count_changed(alive: int, remaining: int) -> void:
	_apply_enemy_counts(alive, remaining)


func _on_mission_notice(text: String, severity: int) -> void:
	_show_notice(text, severity)


func _on_mission_ended(result: String, _stats: Dictionary) -> void:
	_mission_ended = true
	if result == "victory":
		_show_banner("任务完成", UI.COL_SAND, Color(0.09, 0.085, 0.06, 0.95))
	else:
		_show_banner("任务失败", UI.COL_DANGER, Color(0.08, 0.055, 0.055, 0.95))


func _on_roster_changed(_players: Array) -> void:
	_refresh_team()


func _on_peer_left(peer_id: int) -> void:
	_player_status.erase(peer_id)
	_player_dead.erase(peer_id)
	_refresh_team()


# ---------------------------------------------------------------------------
# 状态应用
# ---------------------------------------------------------------------------

func _apply_local_status() -> void:
	var status: Dictionary = _player_status.get(_local_id, {})
	if status.is_empty():
		_armor_value.text = "— / —"
		_fuel_value.text = "— / —"
		_armor_bar.max_value = 100.0
		_armor_bar.value = 0.0
		_fuel_bar.max_value = 100.0
		_fuel_bar.value = 0.0
		_paint_bar(_armor_bar, UI.COL_ARMOR)
		_paint_bar(_fuel_bar, UI.COL_FUEL)
		_apply_weapon_ui(_left_name, _left_ammo, _left_state, {}, "左臂武器")
		_apply_weapon_ui(_right_name, _right_ammo, _right_state, {}, "右臂武器")
		return
	var armor := float(status.get("armor", 0.0))
	var armor_max := float(status.get("armor_max", 100.0))
	if armor_max <= 0.0:
		armor_max = 100.0
	_armor_bar.max_value = armor_max
	_armor_bar.value = clampf(armor, 0.0, armor_max)
	_armor_value.text = "%d / %d" % [roundi(maxf(armor, 0.0)), roundi(armor_max)]
	_paint_bar(_armor_bar, UI.COL_DANGER if armor / armor_max <= 0.25 else UI.COL_ARMOR)
	var fuel := float(status.get("fuel", 0.0))
	var fuel_max := float(status.get("fuel_max", 100.0))
	if fuel_max <= 0.0:
		fuel_max = 100.0
	_fuel_bar.max_value = fuel_max
	_fuel_bar.value = clampf(fuel, 0.0, fuel_max)
	_fuel_value.text = "%d / %d" % [roundi(maxf(fuel, 0.0)), roundi(fuel_max)]
	_paint_bar(_fuel_bar, UI.COL_ORANGE if fuel / fuel_max <= 0.15 else UI.COL_FUEL)
	_apply_weapon_ui(_left_name, _left_ammo, _left_state, status.get("left_weapon", {}), "左臂武器")
	_apply_weapon_ui(_right_name, _right_ammo, _right_state, status.get("right_weapon", {}), "右臂武器")


func _apply_weapon_ui(name_l: Label, ammo_l: Label, state_l: Label, weapon, fallback_name: String) -> void:
	if typeof(weapon) != TYPE_DICTIONARY or (weapon as Dictionary).is_empty():
		name_l.text = fallback_name
		ammo_l.text = "弹药 —"
		state_l.text = "就绪"
		state_l.add_theme_color_override("font_color", UI.COL_TEXT_DIM)
		return
	var w: Dictionary = weapon
	var wname := str(w.get("name", ""))
	name_l.text = wname if wname != "" else fallback_name
	var ammo := int(w.get("ammo", 0))
	var mag := int(w.get("mag_size", 0))
	if mag > 0:
		ammo_l.text = "弹药 %d / %d" % [ammo, mag]
	else:
		ammo_l.text = "弹药 —"
	var reloading := bool(w.get("reloading", false))
	if reloading:
		state_l.text = "装填中…"
		state_l.add_theme_color_override("font_color", UI.COL_SAND)
	elif ammo <= 0:
		state_l.text = "空仓"
		state_l.add_theme_color_override("font_color", UI.COL_DANGER)
	else:
		state_l.text = "就绪"
		state_l.add_theme_color_override("font_color", UI.COL_TEXT_DIM)


func _apply_wave(wave_index: int, total_waves: int, state: String) -> void:
	_wave_index = maxi(1, wave_index)
	_total_waves = maxi(1, total_waves)
	_wave_state = state
	_wave_label.text = "第 %d/%d 波" % [_wave_index, _total_waves]
	match state:
		"preparing":
			_wave_state_label.text = "准备中"
			_wave_state_label.add_theme_color_override("font_color", UI.COL_SAND)
		"active":
			_wave_state_label.text = "进行中"
			_wave_state_label.add_theme_color_override("font_color", UI.COL_OK)
		"cleared":
			_wave_state_label.text = "已清空"
			_wave_state_label.add_theme_color_override("font_color", UI.COL_TEXT_DIM)
		_:
			_wave_state_label.text = state
			_wave_state_label.add_theme_color_override("font_color", UI.COL_TEXT_DIM)
	_layout()


func _apply_enemy_counts(alive: int, remaining: int) -> void:
	_enemies_alive = alive
	_enemies_remaining = remaining
	_has_enemy_counts = true
	if alive != remaining:
		_enemy_label.text = "剩余敌人 %d · 场上 %d" % [remaining, alive]
	else:
		_enemy_label.text = "剩余敌人 %d" % remaining
	_layout()


func _show_notice(text: String, severity: int) -> void:
	if _cockpit_mode:
		# 座舱绿色 HUD 自行显示通知。
		return
	if _notice_panel == null:
		return
	var color := UI.COL_TEXT
	var border := UI.COL_BORDER
	match severity:
		1:
			color = UI.COL_SAND
			border = UI.COL_ORANGE
		2:
			color = UI.COL_OK
			border = UI.COL_OK
		_:
			color = UI.COL_TEXT
			border = UI.COL_SAND
	_notice_label.text = text
	_notice_label.add_theme_color_override("font_color", color)
	_notice_panel.add_theme_stylebox_override("panel", UI.flat_box(Color(0.06, 0.075, 0.09, 0.93), border, 1, 6, 16, 10))
	_notice_panel.visible = true
	_notice_panel.modulate.a = 1.0
	if _notice_tween != null and _notice_tween.is_valid():
		_notice_tween.kill()
	_notice_tween = create_tween()
	_notice_tween.tween_interval(NOTICE_HOLD_TIME)
	_notice_tween.tween_property(_notice_panel, "modulate:a", 0.0, NOTICE_FADE_TIME)
	_notice_tween.tween_callback(func() -> void:
		if _notice_panel != null:
			_notice_panel.visible = false
	)
	_layout()
	# 通知面板第一次显示（或文本变长）时，通知 Label 的自动换行高度
	# 需要先拿到面板内部宽度；下一帧再布局一次，面板高度才会收敛。
	_relayout_after_frame()


func _show_hint() -> void:
	if _cockpit_mode:
		return
	if _hint_panel == null:
		return
	_hint_panel.visible = true
	_hint_panel.modulate.a = 1.0
	if _hint_tween != null and _hint_tween.is_valid():
		_hint_tween.kill()
	_hint_tween = create_tween()
	_hint_tween.tween_interval(HINT_HOLD_TIME)
	_hint_tween.tween_property(_hint_panel, "modulate:a", 0.0, HINT_FADE_TIME)
	_hint_tween.tween_callback(func() -> void:
		if _hint_panel != null:
			_hint_panel.visible = false
	)


func _show_local_death() -> void:
	if _local_dead:
		return
	_local_dead = true
	_local_alive = false
	_show_banner("机体损毁，无法重生，等待任务结束", UI.COL_DANGER, Color(0.08, 0.055, 0.055, 0.95))
	queue_redraw()


func _show_banner(text: String, color: Color, bg: Color) -> void:
	if _cockpit_mode:
		# 座舱绿色 HUD 自行显示结算/损毁横幅。
		return
	if _banner_panel == null:
		return
	_banner_label.text = text
	_banner_label.add_theme_color_override("font_color", color)
	_banner_panel.add_theme_stylebox_override("panel", UI.flat_box(bg, color, 1, 6, 20, 12))
	_banner_panel.visible = true
	_layout()


func _paint_bar(bar: ProgressBar, color: Color) -> void:
	if bar == null:
		return
	if bar.has_meta("fill_color") and bar.get_meta("fill_color") == color:
		return
	bar.set_meta("fill_color", color)
	bar.add_theme_stylebox_override("fill", UI.flat_box(color, Color(0, 0, 0, 0), 0, 2, 0, 0))


# ---------------------------------------------------------------------------
# 小队列表
# ---------------------------------------------------------------------------

func _refresh_team() -> void:
	_player_order.clear()
	_player_names.clear()
	var players: Array = []
	if _net != null:
		players = _net.get_players()
	if players.is_empty():
		players = [{"id": _local_id, "name": "Pilot"}]
	for p in players:
		if typeof(p) != TYPE_DICTIONARY:
			continue
		var pid := int((p as Dictionary).get("id", 0))
		if pid <= 0 or _player_order.has(pid):
			continue
		_player_order.append(pid)
		_player_names[pid] = str((p as Dictionary).get("name", "Pilot"))
	for i in MAX_PLAYERS:
		var show := i < _player_order.size()
		(_team_rows[i] as HBoxContainer).visible = show
		if show:
			_update_team_row(int(_player_order[i]))
	_layout()


func _update_team_row(peer_id: int) -> void:
	var idx := _player_order.find(peer_id)
	if idx < 0 or idx >= MAX_PLAYERS:
		return
	var is_local := peer_id == _local_id
	var pname := str(_player_names.get(peer_id, "Pilot"))
	_team_name_labels[idx].text = (pname + "（你）") if is_local else pname
	_team_name_labels[idx].add_theme_color_override("font_color", UI.COL_SAND if is_local else UI.COL_TEXT)
	var dead := _player_dead.has(peer_id)
	var status: Dictionary = _player_status.get(peer_id, {})
	var bar: ProgressBar = _team_bars[idx]
	if dead:
		_team_armor_labels[idx].text = "装甲 0"
		bar.max_value = 100.0
		bar.value = 0.0
		_paint_bar(bar, UI.COL_DANGER)
		_team_state_labels[idx].text = "阵亡"
	else:
		if status.is_empty():
			_team_armor_labels[idx].text = "装甲 —"
			bar.max_value = 100.0
			bar.value = 0.0
			_paint_bar(bar, UI.COL_ARMOR)
		else:
			var armor := float(status.get("armor", 0.0))
			var armor_max := float(status.get("armor_max", 100.0))
			if armor_max <= 0.0:
				armor_max = 100.0
			_team_armor_labels[idx].text = "装甲 %d" % roundi(maxf(armor, 0.0))
			bar.max_value = armor_max
			bar.value = clampf(armor, 0.0, armor_max)
			_paint_bar(bar, UI.COL_DANGER if armor / armor_max <= 0.25 else UI.COL_ARMOR)
		_team_state_labels[idx].text = ""


# ---------------------------------------------------------------------------
# 每帧：淡出与任务计时（不重建 UI）
# ---------------------------------------------------------------------------

## 检测是否存在本地激活机甲（驾驶舱绿色 HUD 激活）；切换时隐藏/恢复旧面板。
func _update_cockpit_mode() -> void:
	var active := false
	var tree := get_tree()
	if tree != null:
		for m in tree.get_nodes_in_group("player_mech"):
			if is_instance_valid(m) and m.has_method("is_locally_owned") and m.is_locally_owned() \
				and m.has_method("is_active") and m.is_active():
				active = true
				break
	if active == _cockpit_mode:
		return
	_cockpit_mode = active
	var hide_panels: Array = [
		_team_panel, _wave_panel, _timer_panel, _status_panel, _weapons_panel,
		_hint_panel, _banner_panel, _notice_panel,
	]
	if active:
		for p in hide_panels:
			if p != null:
				p.visible = false
		queue_redraw()
	else:
		# 座舱 HUD 消失（机甲释放）时恢复常驻面板。
		for p in [_team_panel, _wave_panel, _timer_panel, _status_panel, _weapons_panel]:
			if p != null:
				p.visible = true
		queue_redraw()


func _process(delta: float) -> void:
	_update_cockpit_mode()
	_mission_time += delta
	var sec := int(_mission_time)
	if sec != _last_timer_second:
		_last_timer_second = sec
		if _timer_label != null:
			_timer_label.text = "任务时间 %02d:%02d" % [int(sec / 60.0), sec % 60]
	var redraw := false
	if _hit_alpha > 0.0:
		_hit_alpha = maxf(0.0, _hit_alpha - delta / HIT_FADE_TIME)
		redraw = true
	if not _damage_marks.is_empty():
		var kept: Array = []
		for mark in _damage_marks:
			mark["age"] = float(mark["age"]) + delta
			if float(mark["age"]) < DAMAGE_INDICATOR_TIME:
				kept.append(mark)
		_damage_marks = kept
		redraw = true
	if redraw:
		queue_redraw()


# ---------------------------------------------------------------------------
# 自绘：准星、命中反馈、受击方向
# 约定：damage_taken 的 from_direction 为“从本地玩家指向伤害来源”的世界方向向量。
# ---------------------------------------------------------------------------

func _draw() -> void:
	if _paused:
		return
	var center := size * 0.5
	# 座舱绿色 HUD 激活时，准星由座舱 HUD 绘制，旧 HUD 只保留命中/受击反馈。
	if not _cockpit_mode:
		var base := UI.COL_TEXT
		var alpha := 0.9 if _local_alive else 0.22
		var col := Color(base.r, base.g, base.b, alpha)
		var shadow := Color(0.0, 0.0, 0.0, 0.5 * alpha)
		var gap := 5.0
		var arm_len := 11.0
		for d in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
			var dir: Vector2 = d
			var a: Vector2 = center + dir * gap
			var b: Vector2 = center + dir * (gap + arm_len)
			draw_line(a, b, shadow, 4.0, true)
			draw_line(a, b, col, 2.0, true)
		draw_circle(center, 1.6, col)

	# 命中反馈：普通（骨白）/ 弱点（黄）/ 击杀（橙），尺寸递增，短时淡出
	if _hit_alpha > 0.0:
		var hit_color := UI.COL_TEXT
		var inner := 9.0
		var outer := 17.0
		var width := 3.0
		if _hit_kind == 2:
			hit_color = UI.COL_WEAKPOINT
			inner = 10.0
			outer = 22.0
			width = 3.5
		elif _hit_kind == 3:
			hit_color = UI.COL_ORANGE
			inner = 11.0
			outer = 27.0
			width = 4.0
		hit_color.a = clampf(_hit_alpha, 0.0, 1.0)
		for d in [Vector2(1, 1), Vector2(1, -1), Vector2(-1, 1), Vector2(-1, -1)]:
			var nd: Vector2 = (d as Vector2).normalized()
			draw_line(center + nd * inner, center + nd * outer, hit_color, width, true)

	# 受击方向：根据本地相机朝向，在屏幕边缘画弧
	if not _damage_marks.is_empty():
		var cam := get_viewport().get_camera_3d()
		if cam != null:
			var cb := cam.global_transform.basis
			var right := Vector3(cb.x.x, 0.0, cb.x.z)
			var fwd := Vector3(-cb.z.x, 0.0, -cb.z.z)
			if right.length_squared() > 0.0001 and fwd.length_squared() > 0.0001:
				right = right.normalized()
				fwd = fwd.normalized()
				var radius := minf(size.x, size.y) * 0.42
				for mark in _damage_marks:
					var d3: Vector3 = mark["direction"]
					var flat := Vector3(d3.x, 0.0, d3.z)
					if flat.length_squared() < 0.0001:
						continue
					flat = flat.normalized()
					var dir2 := Vector2(flat.dot(right), -flat.dot(fwd))
					if dir2.length_squared() < 0.0001:
						continue
					dir2 = dir2.normalized()
					var ang := dir2.angle()
					var remaining := 1.0 - clampf(float(mark["age"]) / DAMAGE_INDICATOR_TIME, 0.0, 1.0)
					var dc := UI.COL_DANGER
					dc.a = 0.25 + 0.7 * remaining
					var back := Color(0.0, 0.0, 0.0, dc.a * 0.5)
					draw_arc(center, radius, ang - 0.26, ang + 0.26, 20, back, 14.0, true)
					draw_arc(center, radius, ang - 0.24, ang + 0.24, 20, dc, 9.0, true)
