## Mech
## 玩家可驾驶的机甲根节点（第 2 路拥有）。
##
## 职责：
## - 承载物理机体（CharacterBody3D + 胶囊碰撞体，半径 0.9m、总高 5.2m）；
## - 内置第一人称驾驶舱 Camera3D（离地约 4.5m、FOV≈85、near≈0.05）；
## - 舱框 / 仪表台 / 侧板 / 前视野边框不遮挡准星；
## - 鼠标水平转机甲朝向、俯仰约 ±75°，相机随本地机甲运动；
## - 装甲、受击与死亡的本地结算；
## - 移动 / 跳跃 / 简易飞行的物理内核（输入意图由 MechManager 提供）。
##
## 只第一人称。死亡 / 暂停时停止视角输入。

class_name Mech

extends CharacterBody3D

## 机甲总高（脚底 y = 0）。
const MECH_HEIGHT := 5.2
## 碰撞胶囊半径。
const CAPSULE_RADIUS := 0.9
## 第一人称相机离地高度。
const COCKPIT_CAM_Y := 4.5
## 相机俯仰上限（度）。
const PITCH_MAX_DEG := 75.0
## 相机俯仰上限（弧度）。
const PITCH_MAX := deg_to_rad(PITCH_MAX_DEG)
## 鼠标灵敏度。
const MOUSE_SENS := 0.0022
## 飞行高度上限。
const FLIGHT_Y_LIMIT := 38.0
## 橙色识别条颜色。
const ACCENT := Color(1.0, 0.478, 0.102)

## 网络 peer id（0 表示未分配）。
var peer_id: int = 0
## 当前配装（槽位 -> 零件 id）。
var loadout: Dictionary = {}
## 由 PartLibrary.compute_stats 得到的机体属性。
var stats: Dictionary = {}
## 护甲上限。
var armor_max: float = 0.0
## 当前护甲值。
var armor: float = 0.0
## 燃料上限。
var fuel_max: float = 0.0
## 当前燃料。
var fuel: float = 0.0
## 是否存活。
var alive: bool = true
## 是否暂停（暂停时停止视角与移动输入）。
var paused: bool = false
## 是否处于飞行模式。
var flying: bool = false
## 是否本机激活（相机接管视口）。
var _active := false
## 是否本机拥有（拥有者做输入与物理，非拥有者插值）。
var _locally_owned := true
## 远端变换（拥有者 RPC 同步，非拥有者插值目标）。
var remote_position := Vector3.ZERO
var remote_rotation := Quaternion.IDENTITY
var _remote_active := false
## 输入是否被禁用（死亡时）。
var _input_disabled := false
## 飞行垂直推力意图（+1 升、-1 降、0 无）。
var _fly_thrust: float = 0.0
## 冲刺意图（地面移动加速）。
var _sprint := false
## 水平移动意图（机甲本地空间，x = 左右、y = 前后）。
var _wish := Vector2.ZERO
## 机身视觉根（第一人称下隐藏，避免穿模）。
var _body: Node3D = null
## 驾驶舱框架根。
var _cockpit: Node3D = null
## 第一人称相机。
var _camera: Camera3D = null
## 目标朝向（yaw）与俯仰（pitch）。
var _yaw: float = 0.0
var _pitch: float = 0.0


func _ready() -> void:
	add_to_group("damageable")
	add_to_group("player_mech")
	if peer_id > 0:
		set_meta("peer_id", peer_id)
	_ensure_collision()
	_ensure_camera()
	_build_cockpit()
	if not loadout.is_empty():
		set_loadout(loadout)


## 确保存在胶囊碰撞体（半径 0.9、总高 5.2，脚底对齐 y=0）。
func _ensure_collision() -> void:
	var shape: CollisionShape3D = get_node_or_null("CollisionShape3D")
	if shape == null:
		shape = CollisionShape3D.new()
		shape.name = "CollisionShape3D"
		add_child(shape)
	var capsule: CapsuleShape3D = shape.shape as CapsuleShape3D
	if capsule == null:
		capsule = CapsuleShape3D.new()
		shape.shape = capsule
	capsule.radius = CAPSULE_RADIUS
	# Godot 4.8 的 CapsuleShape3D.height 为总高（含上下半球），直接取机甲总高。
	capsule.height = MECH_HEIGHT
	# 碰撞体中心抬到半高，使脚底落在 y = 0。
	shape.position = Vector3(0.0, MECH_HEIGHT * 0.5, 0.0)
	# 层 1 = 玩家机甲 / 可受击体，层 3 = 敌人，层 4 = 地形。
	collision_layer = 1
	collision_mask = 4


## 确保存在第一人称相机。
func _ensure_camera() -> void:
	if _camera != null:
		return
	_camera = get_node_or_null("CockpitCamera")
	if _camera == null:
		_camera = Camera3D.new()
		_camera.name = "CockpitCamera"
		add_child(_camera)
	_camera.fov = 85.0
	_camera.near = 0.05
	_camera.far = 600.0
	_camera.position = Vector3(0.0, COCKPIT_CAM_Y, 0.0)
	_camera.rotation = Vector3.ZERO


## 构建驾驶舱框架：舱框 / 仪表台 / 侧板 / 前视野边框，中间留出准星通道。
func _build_cockpit() -> void:
	if _cockpit != null:
		return
	_cockpit = Node3D.new()
	_cockpit.name = "Cockpit"
	add_child(_cockpit)
	var frame := Color(0.12, 0.13, 0.12)
	var glass := Color(0.22, 0.3, 0.36)
	# 顶部舱框。
	_mk_box(_cockpit, Vector3(1.7, 0.16, 0.9), frame, "CockpitTop")
	_cockpit.get_node("CockpitTop").position = Vector3(0.0, COCKPIT_CAM_Y + 0.55, -0.25)
	# 底部仪表台（相机前下方，不遮挡准星）。
	_mk_box(_cockpit, Vector3(1.5, 0.34, 0.6), frame, "CockpitDash")
	_cockpit.get_node("CockpitDash").position = Vector3(0.0, COCKPIT_CAM_Y - 0.55, 0.35)
	# 左右侧板。
	_mk_box(_cockpit, Vector3(0.14, 0.7, 0.9), frame, "CockpitSideL")
	_cockpit.get_node("CockpitSideL").position = Vector3(-0.85, COCKPIT_CAM_Y - 0.02, -0.2)
	_mk_box(_cockpit, Vector3(0.14, 0.7, 0.9), frame, "CockpitSideR")
	_cockpit.get_node("CockpitSideR").position = Vector3(0.85, COCKPIT_CAM_Y - 0.02, -0.2)
	# 前视野下边框（低于准星）。
	_mk_box(_cockpit, Vector3(1.3, 0.12, 0.14), frame, "CockpitBrow")
	_cockpit.get_node("CockpitBrow").position = Vector3(0.0, COCKPIT_CAM_Y - 0.28, 0.5)
	# 座舱玻璃/遮光罩（半透明，位于上方，不挡中心）。
	_mk_box(_cockpit, Vector3(1.7, 0.4, 0.06), glass, "CockpitCanopy")
	var canopy := _cockpit.get_node("CockpitCanopy")
	canopy.position = Vector3(0.0, COCKPIT_CAM_Y + 0.25, 0.12)
	var mat: StandardMaterial3D = canopy.material_override as StandardMaterial3D
	if mat != null:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_color = Color(glass.r, glass.g, glass.b, 0.18)


## 创建纯色 BoxMesh 实例。
func _mk_box(parent: Node3D, size: Vector3, color: Color, name: String) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var inst := MeshInstance3D.new()
	inst.name = name
	inst.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.8
	mat.metallic = 0.2
	inst.material_override = mat
	parent.add_child(inst)
	return inst


## 构建机身视觉（第一人称下隐藏）。
func build_body(visual_loadout: Dictionary = {}) -> void:
	if _body != null:
		_body.free()
	var lv := visual_loadout if not visual_loadout.is_empty() else loadout
	_body = MechVisual.build_mech(lv, stats)
	_body.name = "MechBody"
	_body.visible = false
	add_child(_body)


## 设置配装并重算机体属性；非法配装回退默认，不崩溃。
func set_loadout(new_loadout: Dictionary) -> void:
	loadout = PartLibrary.validate_loadout(new_loadout)
	set_stats(PartLibrary.compute_stats(loadout))
	if armor <= 0.0 or armor > armor_max:
		armor = armor_max
	build_body()


## 设置机体属性（保留当前护甲比例）。
func set_stats(new_stats: Dictionary) -> void:
	stats = new_stats
	armor_max = stats.get("armor_max", 0.0)
	fuel_max = stats.get("fuel_max", 0.0)
	if fuel_max > 0.0:
		fuel = clamp(fuel, 0.0, fuel_max)
	if armor_max > 0.0 and armor > armor_max:
		armor = armor_max


## 设置 peer id 并同步 meta（供 MechManager 在节点就绪前后调用）。
func set_peer_id(id: int) -> void:
	peer_id = id
	if id > 0:
		set_meta("peer_id", id)


## 获取 peer id。
func get_peer_id() -> int:
	return peer_id


## 是否存活。
func is_alive() -> bool:
	return alive


## 瞄准点（第一人称相机世界坐标）。
func get_aim_point() -> Vector3:
	if _camera != null:
		return _camera.global_position
	return global_position


## 瞄准方向（相机前方）。
func get_aim_direction() -> Vector3:
	if _camera != null:
		return -_camera.global_transform.basis.z
	return -global_transform.basis.z


## 机甲前方（本地 -Z 转世界）。
func get_forward_vector() -> Vector3:
	return -global_transform.basis.z


## 机甲右方（本地 +X 转世界）。
func get_right_vector() -> Vector3:
	return global_transform.basis.x


## 是否为本机激活机甲（接管相机）。
func is_active() -> bool:
	return _active


## 激活 / 取消激活第一人称相机。
func set_active(active: bool) -> void:
	_active = active
	if _camera == null:
		return
	# 无头 / Dummy 显示服务器下 viewport 的 camera_3d 不可写，跳过。
	if is_headless_display():
		return
	if active:
		_camera.make_current()
		get_viewport().camera_3d = _camera
	elif get_viewport().camera_3d == _camera:
		get_viewport().camera_3d = null


## 暂停 / 恢复（暂停停止视角与移动输入）。
func set_paused(p: bool) -> void:
	paused = p


## 是否本机拥有。
func is_locally_owned() -> bool:
	return _locally_owned


## 设置本机拥有（拥有者做输入与物理，非拥有者插值）。
func set_locally_owned(owned: bool) -> void:
	_locally_owned = owned


## 是否可响应输入（本机拥有、存活、未暂停且鼠标被捕获）。
func can_receive_input() -> bool:
	return _locally_owned and alive and not paused and not _input_disabled and _mouse_captured()


## 应用远端变换（非拥有者位置 / 朝向插值目标）。
func apply_remote_transform(pos: Vector3, rot: Quaternion) -> void:
	remote_position = pos
	remote_rotation = rot
	_remote_active = true


## 由拥有者端同步变换到所有端（非拥有者端应用，拥有者端忽略）。
@rpc("any_peer")
func sync_transform(pos: Vector3, rot: Quaternion) -> void:
	if not _locally_owned:
		apply_remote_transform(pos, rot)


## 本机是否可响应视角输入。
func _can_look() -> bool:
	return alive and not paused and not _input_disabled and _mouse_captured()


## 是否运行在无头 / Dummy 显示服务器（viewport 相机不可写）。
static func is_headless_display() -> bool:
	var name: String = DisplayServer.get_name()
	return name == "headless" or name == "Dummy"


## 鼠标是否被捕获（无头 / Dummy 环境视为可输入）。
static func _mouse_captured() -> bool:
	if is_headless_display():
		return true
	return DisplayServer.mouse_get_mode() == DisplayServer.MOUSE_MODE_CAPTURED


func _input(event: InputEvent) -> void:
	if not _can_look():
		return
	if event is InputEventMouseMotion:
		var motion: InputEventMouseMotion = event
		_yaw -= motion.relative.x * MOUSE_SENS
		_pitch -= motion.relative.y * MOUSE_SENS
		_pitch = clamp(_pitch, -PITCH_MAX, PITCH_MAX)
		rotation.y = _yaw
		if _camera != null:
			_camera.rotation.x = _pitch


## 主机端 / 本地结算受击。扣护甲，<=0 判死。
## 返回本次是否致死。来源为 0 表示环境伤害。
func apply_damage(amount: float, hit_position: Vector3, hit_normal: Vector3,
	source_peer_id: int = 0, is_weakpoint: bool = false) -> bool:
	if not alive or amount <= 0.0:
		return false
	armor -= amount
	var died := false
	if armor <= 0.0:
		armor = 0.0
		die()
		died = true
	var dir := hit_normal
	if dir == Vector3.ZERO and hit_position != Vector3.ZERO:
		dir = (global_position - hit_position).normalized()
	if is_instance_valid(Game):
		Game.damage_taken.emit(peer_id, amount, dir)
	return died


## 死亡：禁用输入、停止运动、发死亡事件（不重生）。
func die() -> void:
	if not alive:
		return
	alive = false
	_input_disabled = true
	set_process_input(false)
	velocity = Vector3.ZERO
	flying = false
	_fly_thrust = 0.0
	_wish = Vector2.ZERO
	if is_instance_valid(Game):
		Game.player_died.emit(peer_id)


## ---- 移动 / 飞行物理内核（意图由 MechManager 提供）----

## 设置水平移动意图（机甲本地空间，x = 左右、y = 前后，范围 -1..1）。
func set_wish(wish: Vector2) -> void:
	_wish = wish


## 设置飞行垂直推力意图（+1 升、-1 降、0 无）。
func set_fly_thrust(thrust: float) -> void:
	_fly_thrust = clamp(thrust, -1.0, 1.0)


## 设置冲刺意图。
func set_sprint(sprint: bool) -> void:
	_sprint = sprint


## 是否已收到远端变换。
func has_remote_transform() -> bool:
	return _remote_active


## 请求跳跃（仅地面且非飞行）。返回是否成功起跳。
func request_jump() -> bool:
	if flying or not is_on_floor():
		return false
	velocity.y = stats.get("jump_velocity", 9.0)
	return true


## 切换飞行模式。燃料耗尽时自动退出飞行。
func set_flying(enable: bool) -> void:
	if not enable:
		flying = false
		_fly_thrust = 0.0
		return
	if fuel <= 0.0:
		flying = false
		return
	flying = true


## 每帧物理：重力、移动、飞行与燃料（仅本机拥有者）。
func _physics_process(delta: float) -> void:
	if not alive or not _locally_owned:
		return
	_update_fuel(delta)
	var gravity: float = 9.8 * stats.get("gravity_scale", 1.0)
	if flying:
		_move_flying(delta, gravity)
	else:
		_move_ground(delta, gravity)


func _move_ground(delta: float, gravity: float) -> void:
	var speed: float = stats.get("walk_speed", 5.0)
	if _sprint:
		speed *= stats.get("boost_multiplier", 1.0)
	# wish.y = -1 表示向前（机甲本地 -Z），wish.x = +1 表示向右（本地 +X）。
	var dir := Vector3(_wish.x, 0.0, _wish.y)
	if dir.length() > 0.0:
		dir = dir.normalized() * speed
	else:
		dir = Vector3.ZERO
	velocity.x = dir.x
	velocity.z = dir.z
	velocity.y -= gravity * delta
	move_and_slide()


func _move_flying(delta: float, gravity: float) -> void:
	var speed: float = stats.get("flight_speed", 10.0)
	var boost: float = stats.get("boost_multiplier", 1.0)
	# Shift 在飞行中作为加速。
	if _sprint:
		speed *= boost
	var dir := Vector3(_wish.x, 0.0, _wish.y)
	if dir.length() > 0.0:
		dir = dir.normalized()
	else:
		dir = Vector3.ZERO
	velocity.x = dir.x * speed
	velocity.z = dir.z * speed
	velocity.y = _fly_thrust * speed
	# 飞行高度上限，避免无限上升。
	if global_position.y > FLIGHT_Y_LIMIT:
		global_position.y = FLIGHT_Y_LIMIT
		velocity.y = 0.0
	move_and_slide()


## 更新燃料：飞行消耗、静止恢复。
func _update_fuel(delta: float) -> void:
	if fuel_max <= 0.0:
		return
	var burn: float = stats.get("fuel_burn", 0.0)
	var regen: float = stats.get("fuel_regen", 0.0)
	if flying:
		fuel = maxf(0.0, fuel - burn * delta)
		if fuel <= 0.0:
			flying = false
			_fly_thrust = 0.0
	else:
		fuel = minf(fuel_max, fuel + regen * delta)
