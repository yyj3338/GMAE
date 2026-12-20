## main.gd
## 主场景编排（第 1 路）。监听 Game.phase_changed，按阶段装卸各模块场景。
## 不实现任何玩法，不做鼠标捕获，只做装载/卸载/布局与缺模块占位。
extends Node

## 各阶段所需场景路径（与共享契约一致）。
const MENU_SCENE := "res://src/ui/main_menu.tscn"
const LOBBY_PANEL_SCENE := "res://src/ui/lobby_panel.tscn"
const GARAGE_SCENE := "res://src/mech/garage/garage_screen.tscn"
const WORLD_SCENE := "res://src/world/voxel_world.tscn"
const MECH_SCENE := "res://src/mech/mech_manager.tscn"
const ENEMY_SCENE := "res://src/enemies/enemy_manager.tscn"
const HUD_SCENE := "res://src/ui/hud.tscn"
const RESULT_SCENE := "res://src/ui/result_screen.tscn"

## 需要跟踪以便清理的节点。
var _task_nodes: Array[Node] = []
var _ui_nodes: Array[Node] = []
var _ui_root: Container = null
## 任务装载代际：阶段再次切换时自增，旧的异步装载据此中止，避免重复/孤儿节点。
var _mission_generation: int = 0


func _ready() -> void:
	Game.phase_changed.connect(_on_phase_changed)
	# UIRoot 由场景文件提供；若缺失则自建，保证不崩溃。
	_ui_root = get_node_or_null("UILayer/UIRoot")
	if not is_instance_valid(_ui_root):
		_ui_root = Container.new()
		_ui_root.name = "UIRoot"
		var layer := get_node_or_null("UILayer")
		if is_instance_valid(layer):
			layer.add_child(_ui_root)
		else:
			var layer_new := CanvasLayer.new()
			layer_new.name = "UILayer"
			layer_new.layer = 10
			add_child(layer_new)
			layer_new.add_child(_ui_root)
	# 初始阶段可能是 MENU（默认）或被 NetService 提前切换，确保首次同步。
	_on_phase_changed(Game.phase)


## 阶段切换入口。
func _on_phase_changed(phase: int) -> void:
	_clear_all()
	if phase == Game.Phase.MISSION:
		_mission_generation += 1
	match phase:
		Game.Phase.MENU:
			_load_ui_single(MENU_SCENE)
		Game.Phase.LOBBY:
			_load_lobby()
		Game.Phase.MISSION:
			_load_mission()
		Game.Phase.RESULT:
			Game.world = null
			_load_ui_single(RESULT_SCENE)
		_:
			_set_placeholder("未知阶段：%d" % phase)


## MENU / RESULT：单个全屏 Control。
func _load_ui_single(path: String) -> void:
	var node := _instantiate_or_placeholder(path, "缺少模块：%s" % path)
	if is_instance_valid(node):
		_ui_root.add_child(node)
		_ui_nodes.append(node)


## LOBBY：左 LobbyPanel（最小宽 420）+ 右 GarageScreen（自适应填满）。
func _load_lobby() -> void:
	var hbox := HBoxContainer.new()
	hbox.name = "LobbyRoot"
	var left := _instantiate_or_placeholder(LOBBY_PANEL_SCENE, "缺少模块：%s" % LOBBY_PANEL_SCENE)
	if is_instance_valid(left):
		left.set_custom_minimum_size(Vector2(420.0, 0.0))
		hbox.add_child(left)
	var right := _instantiate_or_placeholder(GARAGE_SCENE, "缺少模块：%s" % GARAGE_SCENE)
	if is_instance_valid(right):
		hbox.add_child(right)
	_ui_root.add_child(hbox)
	_ui_nodes.append(hbox)


## MISSION：世界 →（等帧）→ 机甲管理器 →（等帧）→ 敌人管理器 → HUD。
func _load_mission() -> void:
	var gen := _mission_generation
	# 世界：先加入并赋给 Game.world，等至少一帧，保证碰撞与网格就绪。
	# 可通过项目设置 game/world_scene 切换测试地图（默认体素世界）。
	var world_scene: String = ProjectSettings.get_setting(
		"game/world_scene", WORLD_SCENE)
	var world := _instantiate_or_placeholder(world_scene, "缺少模块：%s" % world_scene)
	if is_instance_valid(world):
		add_child(world)
		Game.world = world
		_task_nodes.append(world)
	await get_tree().process_frame
	if gen != _mission_generation:
		return
	# 机甲管理器：必须在敌人生成前就位。
	var mech := _instantiate_or_placeholder(MECH_SCENE, "缺少模块：%s" % MECH_SCENE)
	if is_instance_valid(mech):
		add_child(mech)
		_task_nodes.append(mech)
	await get_tree().process_frame
	if gen != _mission_generation:
		return
	# 敌人管理器。
	var enemy := _instantiate_or_placeholder(ENEMY_SCENE, "缺少模块：%s" % ENEMY_SCENE)
	if is_instance_valid(enemy):
		add_child(enemy)
		_task_nodes.append(enemy)
	# HUD 最后加入（鼠标过滤由第 4 路自行设置）。
	var hud := _instantiate_or_placeholder(HUD_SCENE, "缺少模块：%s" % HUD_SCENE)
	if is_instance_valid(hud):
		_ui_root.add_child(hud)
		_ui_nodes.append(hud)


## 实例化场景；失败返回占位 Label（不崩溃）。
func _instantiate_or_placeholder(path: String, message: String) -> Node:
	if ResourceLoader.exists(path):
		var scene: PackedScene = load(path)
		if is_instance_valid(scene):
			var inst := scene.instantiate()
			inst.name = inst.name if inst.name != "" else path.get_file()
			return inst
	push_warning("[Main] %s" % message)
	return _make_placeholder(message)


func _make_placeholder(message: String) -> Label:
	var label := Label.new()
	label.text = message
	label.set_anchors_preset(Control.PRESET_FULL_RECT)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 22)
	label.add_theme_color_override("font_color", Color(0.9, 0.6, 0.2))
	return label


## 在 UIRoot 中显示一个占位提示。
func _set_placeholder(message: String) -> void:
	var label := _make_placeholder(message)
	_ui_root.add_child(label)
	_ui_nodes.append(label)


## 清理任务节点与 UI 节点，避免孤儿节点和重复节点。
func _clear_all() -> void:
	# 先清任务（3D）节点，再清 UI。
	for node in _task_nodes:
		if is_instance_valid(node):
			if node == Game.world:
				Game.world = null
			var parent := node.get_parent()
			if is_instance_valid(parent):
				parent.remove_child(node)
			node.queue_free()
	_task_nodes.clear()
	for node in _ui_nodes:
		if is_instance_valid(node):
			var parent := node.get_parent()
			if is_instance_valid(parent):
				parent.remove_child(node)
			node.queue_free()
	_ui_nodes.clear()


## 供测试使用：同步清理（立即释放）。
func clear_scenes() -> void:
	_clear_all()
	await get_tree().process_frame
