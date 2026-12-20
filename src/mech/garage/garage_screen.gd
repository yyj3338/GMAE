## GarageScreen
## 大厅装配界面（第 2 路拥有）。
##
## 根 Control，custom_minimum_size 约 800×600，size_flags_horizontal = EXPAND_FILL，
## 由第 1 路放大厅右侧；不覆盖左侧 420px LobbyPanel，不实现 Ready/开始任务按钮。
##
## 功能：
## - 5 槽切换与零件列表（中文名称与描述、选中高亮）；
## - 程序化 3D 预览（SubViewport 内相机 + 灯光 + MechVisual，缓慢自转）；
## - 属性面板（护甲 / 速度 / 燃料 / 左右武器主要数值）；
## - 进入大厅读取本机 loadout；合法改动更新预览 / 属性、调 Game.net.set_loadout
##   并写 user://loadout.json；非法回退不崩溃。
##
## 仅使用 Control + SystemFont，不引入图片 / 字体 / 主题文件。

class_name GarageScreen

extends Control

## 槽位顺序与中文名。
const SLOT_ORDER := ["torso", "left_arm", "right_arm", "legs", "backpack", "left_shoulder", "right_shoulder"]
const SLOT_NAMES := {
	"torso": "躯干",
	"left_arm": "左臂",
	"right_arm": "右臂",
	"legs": "腿部",
	"backpack": "背包",
	"left_shoulder": "左肩",
	"right_shoulder": "右肩",
}
## 字体族回退。
const FONT_FAMILIES := ["Microsoft YaHei UI", "Microsoft YaHei", "Noto Sans CJK SC", "sans-serif"]
## 选中高亮色。
const HIGHLIGHT := Color(1.0, 0.478, 0.102)

## 当前配装（槽位 -> 零件 id）。
var loadout := {}
## 由配装得到的机体属性。
var stats := {}

## 界面根节点引用。
var _slot_buttons := {}
## 机体预设按钮：frame id -> Button。
var _frame_buttons := {}
var _part_list: ItemList = null
var _part_desc: Label = null
var _stats_label: Label = null
var _slot_title: Label = null
var _preview_viewport: SubViewport = null
var _preview_root: Node3D = null
var _preview_mech: Node3D = null
var _preview_spin := 0.0
## 当前选中槽位。
var _current_slot: String = "torso"
## 当前槽位零件列表（顺序）。
var _current_parts: Array = []
## 字体缓存。
var _font: SystemFont = null
## 程序化 UI 是否已构建。
var _built := false


func _ready() -> void:
	custom_minimum_size = Vector2(800, 600)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	mouse_filter = Control.MOUSE_FILTER_PASS
	_font = SystemFont.new()
	_font.font_names = PackedStringArray(FONT_FAMILIES)
	_build_ui()
	load_local_loadout()
	_refresh_all()


## 读取本机配装：net 存在从 get_players() 本地 id 条目取，否则 user://loadout.json 或默认。
func load_local_loadout() -> void:
	var raw: Dictionary = PartLibrary.get_default_loadout()
	if is_instance_valid(Game) and Game.net != null and Game.net.has_method("get_players"):
		var players = Game.net.get_players()
		if typeof(players) == TYPE_ARRAY:
			for entry in players:
				if typeof(entry) == TYPE_DICTIONARY and _is_local_player(entry):
					var lv = entry.get("loadout", {})
					if typeof(lv) == TYPE_DICTIONARY and not lv.is_empty():
						raw = lv
					break
	else:
		raw = PartLibrary.load_saved_loadout()
	loadout = PartLibrary.validate_loadout(raw)
	stats = PartLibrary.compute_stats(loadout)


## 判断玩家条目是否为本机（本地 id）。
## 契约：NetService 只有 get_local_id()，没有 get_unique_id()；
## 以 get_local_id() 与条目 id 比较，无会话 / 直连阶段（<= 0）回退 1，兼容单机。
func _is_local_player(entry: Dictionary) -> bool:
	var id = entry.get("id", entry.get("peer_id", entry.get("local_id", entry.get("unique_id", 0))))
	if not is_instance_valid(Game) or Game.net == null or not Game.net.has_method("get_local_id"):
		return int(id) == 1
	var local_id := int(Game.net.get_local_id())
	if local_id <= 0:
		local_id = 1
	return int(id) == local_id


## 切换槽位（刷新零件列表与槽位标题）。
func select_slot(slot: String) -> void:
	if not SLOT_ORDER.has(slot):
		return
	_current_slot = slot
	_refresh_part_list()


## 选择机体预设：整套替换 5 个槽位配装并刷新预览 / 属性 / 保存 / 上报。
func apply_frame(frame_id: String) -> void:
	var frame := FrameLibrary.get_frame(frame_id)
	if frame.is_empty():
		return
	loadout = PartLibrary.validate_loadout(frame.get("loadout", {}))
	stats = PartLibrary.compute_stats(loadout)
	_after_loadout_changed()


## 按当前配装高亮匹配的机体预设按钮。
func _refresh_frame_buttons() -> void:
	for frame in FrameLibrary.get_frames():
		var fid: String = str(frame.get("id", ""))
		var b = _frame_buttons.get(fid, null)
		if b == null:
			continue
		var preset := PartLibrary.validate_loadout(frame.get("loadout", {}))
		b.button_pressed = (preset == loadout)


## 选中某零件（合法则更新配装、预览、属性并保存 / 上报）。
func select_part(part_id: String) -> void:
	var candidate := loadout.duplicate()
	candidate[_current_slot] = part_id
	var validated := PartLibrary.validate_loadout(candidate)
	if validated[_current_slot] != part_id:
		# 非法零件，回退不崩溃。
		return
	loadout = validated
	stats = PartLibrary.compute_stats(loadout)
	_after_loadout_changed()


## 配装改动后的统一处理：刷新预览 / 属性、上报 net、写入本地。
func _after_loadout_changed() -> void:
	_apply_preview()
	_refresh_stats()
	_refresh_part_list()
	_refresh_frame_buttons()
	if is_instance_valid(Game) and Game.net != null and Game.net.has_method("set_loadout"):
		Game.net.set_loadout(loadout)
	PartLibrary.save_loadout(loadout)


## 刷新预览 / 列表 / 属性（初始）。
func _refresh_all() -> void:
	_apply_preview()
	_refresh_part_list()
	_refresh_stats()
	_refresh_frame_buttons()


## 构建全部 UI。
func _build_ui() -> void:
	if _built:
		return
	_built = true
	# 主横向布局：左（槽位 + 零件列表 + 描述）| 右（3D 预览 + 属性）。
	var root_box := HBoxContainer.new()
	root_box.set_anchors_preset(Control.PRESET_FULL_RECT)
	root_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root_box.add_theme_constant_override("separation", 8)
	add_child(root_box)

	# ---- 左列 ----
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(360, 0)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override("separation", 6)
	root_box.add_child(left)

	_slot_title = Label.new()
	_slot_title.text = "当前槽位："
	_apply_font(_slot_title, 16)
	left.add_child(_slot_title)

	# 机体预设选择（游骑兵 / 堡垒 / 蓝白高达）。
	var frame_row := HBoxContainer.new()
	frame_row.add_theme_constant_override("separation", 4)
	left.add_child(frame_row)
	var frame_lbl := Label.new()
	frame_lbl.text = "机体"
	_apply_font(frame_lbl, 14)
	frame_row.add_child(frame_lbl)
	var frame_group := ButtonGroup.new()
	for frame in FrameLibrary.get_frames():
		var fid: String = str(frame.get("id", ""))
		var fb := Button.new()
		fb.text = str(frame.get("name", fid))
		fb.custom_minimum_size = Vector2(84, 30)
		fb.toggle_mode = true
		fb.button_group = frame_group
		fb.pressed.connect(func(): apply_frame(fid))
		_apply_font(fb, 13)
		frame_row.add_child(fb)
		_frame_buttons[fid] = fb

	var slot_box := HBoxContainer.new()
	slot_box.add_theme_constant_override("separation", 4)
	left.add_child(slot_box)
	for slot in SLOT_ORDER:
		var b := Button.new()
		b.text = SLOT_NAMES.get(slot, slot)
		b.custom_minimum_size = Vector2(50, 30)
		_apply_font(b, 12)
		b.toggle_mode = true
		b.pressed.connect(func(): select_slot(slot))
		slot_box.add_child(b)
		_slot_buttons[slot] = b

	_part_list = ItemList.new()
	_part_list.custom_minimum_size = Vector2(340, 220)
	_part_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_part_list.add_theme_font_override("font", _font)
	_part_list.add_theme_font_size_override("font_size", 14)
	_part_list.item_selected.connect(_on_part_selected)
	left.add_child(_part_list)

	_part_desc = Label.new()
	_part_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_part_desc.custom_minimum_size = Vector2(340, 90)
	_apply_font(_part_desc, 13)
	left.add_child(_part_desc)

	# ---- 右列 ----
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 6)
	root_box.add_child(right)

	# 3D 预览：SubViewportContainer + SubViewport + 相机/灯光/MechVisual。
	var preview_cont := SubViewportContainer.new()
	preview_cont.custom_minimum_size = Vector2(400, 320)
	preview_cont.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview_cont.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview_cont.stretch = true
	right.add_child(preview_cont)

	_preview_viewport = SubViewport.new()
	_preview_viewport.size = Vector2(400, 320)
	_preview_viewport.own_world_3d = true
	_preview_viewport.transparent_bg = false
	preview_cont.add_child(_preview_viewport)

	_preview_root = Node3D.new()
	_preview_root.name = "PreviewRoot"
	_preview_viewport.add_child(_preview_root)

	# 灯光。
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-40, -35, 0)
	light.light_energy = 1.4
	_preview_root.add_child(light)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.07, 0.08, 0.09)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.4, 0.42, 0.45)
	e.ambient_light_energy = 0.8
	env.environment = e
	_preview_root.add_child(env)

	# 相机。
	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 4.2, 9.0)
	_preview_root.add_child(cam)
	cam.look_at(Vector3(0.0, 2.6, 0.0))
	cam.fov = 45.0

	# 属性面板。
	_stats_label = Label.new()
	_stats_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_stats_label.custom_minimum_size = Vector2(400, 120)
	_apply_font(_stats_label, 13)
	right.add_child(_stats_label)


func _process(delta: float) -> void:
	# 预览缓慢自转。
	if _preview_mech != null and is_instance_valid(_preview_mech):
		_preview_spin += delta * 0.4
		_preview_mech.rotation.y = _preview_spin


## 刷新零件列表（当前槽位）。
func _refresh_part_list() -> void:
	if _part_list == null:
		return
	_part_list.clear()
	_current_parts = PartLibrary.get_slot_parts(_current_slot)
	var selected_index := -1
	for i in _current_parts.size():
		var part: Dictionary = _current_parts[i]
		var label: String = part.get("name", part.get("id", ""))
		_part_list.add_item(label)
		if part.get("id", "") == loadout.get(_current_slot, ""):
			selected_index = i
	if selected_index >= 0:
		_part_list.select(selected_index)
		_update_part_desc(_current_parts[selected_index])
	# 槽位按钮高亮。
	for slot in _slot_buttons.keys():
		var b: Button = _slot_buttons[slot]
		b.modulate = HIGHLIGHT if slot == _current_slot else Color.WHITE
		if b is Button:
			b.button_pressed = slot == _current_slot
	if _slot_title != null:
		_slot_title.text = "当前槽位：%s" % SLOT_NAMES.get(_current_slot, _current_slot)


## 选中零件列表项。
func _on_part_selected(index: int) -> void:
	if index < 0 or index >= _current_parts.size():
		return
	var part: Dictionary = _current_parts[index]
	_update_part_desc(part)
	select_part(part.get("id", ""))


## 更新零件描述。
func _update_part_desc(part: Dictionary) -> void:
	if _part_desc == null:
		return
	var name: String = part.get("name", part.get("id", ""))
	var desc: String = part.get("description", "")
	_part_desc.text = "%s\n%s" % [name, desc]


## 刷新属性面板。
func _refresh_stats() -> void:
	if _stats_label == null:
		return
	var s: Dictionary = stats
	var lw: Dictionary = s.get("left_weapon", {})
	var rw: Dictionary = s.get("right_weapon", {})
	var lsw: Dictionary = s.get("left_shoulder_weapon", {})
	var rsw: Dictionary = s.get("right_shoulder_weapon", {})
	_stats_label.text = "\n".join([
		"护甲：%.0f" % float(s.get("armor_max", 0.0)),
		"步行速度：%.1f" % float(s.get("walk_speed", 0.0)),
		"飞行速度：%.1f" % float(s.get("flight_speed", 0.0)),
		"燃料：%.0f（恢复 %.1f）" % [float(s.get("fuel_max", 0.0)), float(s.get("fuel_regen", 0.0))],
		"左臂武器：%s  伤害 %.0f  弹匣 %d" % [
			str(lw.get("weapon_name", "无")), float(lw.get("damage", 0.0)), int(lw.get("mag_size", 0))],
		"右臂武器：%s  伤害 %.0f  弹匣 %d" % [
			str(rw.get("weapon_name", "无")), float(rw.get("damage", 0.0)), int(rw.get("mag_size", 0))],
		"左肩装备：%s  伤害 %.0f" % [
			str(lsw.get("weapon_name", "无")), float(lsw.get("damage", 0.0))],
		"右肩装备：%s  伤害 %.0f" % [
			str(rsw.get("weapon_name", "无")), float(rsw.get("damage", 0.0))],
	])


## 重建 3D 预览机甲。
func _apply_preview() -> void:
	if _preview_root == null:
		return
	if _preview_mech != null and is_instance_valid(_preview_mech):
		_preview_mech.free()
	_preview_mech = MechVisual.build_mech(loadout, stats)
	if _preview_mech != null:
		_preview_root.add_child(_preview_mech)


## 给控件应用字体与字号。
func _apply_font(c: Control, font_size: int) -> void:
	if _font == null:
		return
	c.add_theme_font_override("font", _font)
	c.add_theme_font_size_override("font_size", font_size)
