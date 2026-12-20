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
## 战斗机风格驾驶舱 HUD 容器（挂在相机下）。
var _hud: CockpitHud = null
## 座舱第一人称武器显示（挂在相机下）。
var _fp_weapons: FirstPersonWeapons = null
## 射击反馈特效节点（枪口火光 / 曳光 / 命中火花）。
var _effects: MechEffects = null
## 第一人称相机。
var _camera: Camera3D = null
## 目标朝向（yaw）与俯仰（pitch）。
var _yaw: float = 0.0
var _pitch: float = 0.0

## ---- 武器状态（左右臂，主机追踪，随 player_status_changed 同步）----
## "right" / "left" -> { ammo, mag_size, reloading, reload_remaining, cooldown_remaining }
var weapon_state := {}
## 是否为主机权威（网络运行中主机为 true，客户端为 false；无网络为 true）。
var is_authority: bool = true


func _ready() -> void:
	add_to_group("damageable")
	add_to_group("player_mech")
	if peer_id > 0:
		set_meta("peer_id", peer_id)
	_ensure_collision()
	_ensure_camera()
	_build_cockpit()
	_effects = MechEffects.new()
	_effects.name = "Effects"
	add_child(_effects)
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
	# 物理层（project.godot）：层 0 world(bit 1) / 层 1 player_mech(bit 2) /
	# 层 2 enemy(bit 4) / 层 3 weakpoint(bit 8)。
	# 机甲自身在 player_mech 层，碰撞检测地形（world）以便落地；敌人层由敌人/射线各自处理。
	collision_layer = 2
	collision_mask = 1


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
	# 战斗机风格驾驶舱 HUD 挂在相机下，随视角移动。
	if _hud == null:
		_hud = CockpitHud.new()
		_hud.name = "CockpitHud"
		_camera.add_child(_hud)
		_hud.set_mech(self)
	# 座舱第一人称武器挂在相机下（四角小模型），初始隐藏，激活时显示。
	if _fp_weapons == null:
		_fp_weapons = FirstPersonWeapons.new()
		_fp_weapons.name = "FirstPersonWeapons"
		_camera.add_child(_fp_weapons)
		_fp_weapons.setup(self)
		_fp_weapons.visible = false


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
	# 本机第一人称下隐藏自身机身，避免穿模；其他端/第三视角显示机体外观。
	_body.visible = not _locally_owned
	add_child(_body)
	# 配装变化时刷新座舱第一人称武器外观。
	if _fp_weapons != null and is_instance_valid(_fp_weapons):
		_fp_weapons.refresh()


## 设置配装并重算机体属性；非法配装回退默认，不崩溃。
func set_loadout(new_loadout: Dictionary) -> void:
	loadout = PartLibrary.validate_loadout(new_loadout)
	set_stats(PartLibrary.compute_stats(loadout))
	_init_weapon_state()
	if armor <= 0.0 or armor > armor_max:
		armor = armor_max
	build_body()


## 初始化左右武器状态（弹匣满、无装填、无冷却）。
func _init_weapon_state() -> void:
	weapon_state = {}
	for side in ["right", "left"]:
		var w: Dictionary = stats.get(side + "_weapon", {})
		var mag: int = int(w.get("mag_size", 0))
		weapon_state[side] = {
			"ammo": mag,
			"mag_size": mag,
			"reloading": false,
			"reload_remaining": 0.0,
			"cooldown_remaining": 0.0,
			"reload_time": float(w.get("reload_time", 0.0)),
			"fire_interval": float(w.get("fire_interval", 0.2)),
			"damage": float(w.get("damage", 0.0)),
			"range": float(w.get("range", 0.0)),
			"impact_radius": float(w.get("impact_radius", 0.0)),
			"splash_radius": float(w.get("splash_radius", 0.0)),
			"weapon_name": str(w.get("weapon_name", "")),
		}


## 取某侧武器状态（"right" / "left"）。
func get_weapon_state(side: String) -> Dictionary:
	return weapon_state.get(side, {})


## 生成 HUD 契约用的左右武器字段。
func get_weapon_status(side: String) -> Dictionary:
	var st: Dictionary = weapon_state.get(side, {})
	return {
		"name": st.get("weapon_name", ""),
		"ammo": int(st.get("ammo", 0)),
		"mag_size": int(st.get("mag_size", 0)),
		"reloading": bool(st.get("reloading", false)),
	}


## 主机端推进武器冷却与装填计时；装填完成补满弹匣。
## 返回 { right: 状态变化?, left: 状态变化? } 或用 changed 标记。
func tick_weapon(delta: float) -> bool:
	if not is_authority or not alive:
		return false
	var changed := false
	for side in weapon_state.keys():
		var st: Dictionary = weapon_state[side]
		# 冷却。
		if float(st.get("cooldown_remaining", 0.0)) > 0.0:
			st["cooldown_remaining"] = maxf(0.0, float(st["cooldown_remaining"]) - delta)
		# 装填。
		if bool(st.get("reloading", false)):
			st["reload_remaining"] = float(st.get("reload_remaining", 0.0)) - delta
			if float(st["reload_remaining"]) <= 0.0:
				st["reload_remaining"] = 0.0
				st["reloading"] = false
				st["ammo"] = int(st.get("mag_size", 0))
				changed = true
		# 打空自动换弹：弹匣为 0 且未在装填时自动开始装填。
		elif int(st.get("ammo", 0)) <= 0 and int(st.get("mag_size", 0)) > 0:
			st["reloading"] = true
			st["reload_remaining"] = float(st.get("reload_time", 0.0))
			changed = true
	return changed


## 主机端判定是否可开火；若可，扣弹匣并设冷却。返回 (是否可开火, 武器数据)。
func try_fire(side: String) -> Dictionary:
	var st: Dictionary = weapon_state.get(side, {})
	if not alive or not is_authority or st.is_empty():
		return {}
	if bool(st.get("reloading", false)):
		return {}
	if float(st.get("cooldown_remaining", 0.0)) > 0.0:
		return {}
	if int(st.get("ammo", 0)) <= 0:
		return {}
	st["ammo"] = int(st["ammo"]) - 1
	st["cooldown_remaining"] = float(st.get("fire_interval", 0.2))
	return {
		"damage": float(st.get("damage", 0.0)),
		"range": float(st.get("range", 0.0)),
		"impact_radius": float(st.get("impact_radius", 0.0)),
		"splash_radius": float(st.get("splash_radius", 0.0)),
		"weapon_name": str(st.get("weapon_name", "")),
		"mag_size": int(st.get("mag_size", 0)),
		"side": side,
	}


## 主机端开始装填（R 或弹匣为 0 时）。已在装填或弹匣已满返回 false。
func start_reload(side: String) -> bool:
	var st: Dictionary = weapon_state.get(side, {})
	if not alive or not is_authority or st.is_empty():
		return false
	if bool(st.get("reloading", false)):
		return false
	if int(st.get("ammo", 0)) >= int(st.get("mag_size", 0)):
		return false
	if float(st.get("mag_size", 0)) <= 0:
		return false
	st["reloading"] = true
	st["reload_remaining"] = float(st.get("reload_time", 0.0))
	return true


## 主机端把弹药 / 装填状态同步到所有端（本地状态 + RPC 广播）。
func sync_weapon_state() -> void:
	if not is_authority:
		return
	var payload := {}
	for side in weapon_state.keys():
		var st: Dictionary = weapon_state[side]
		payload[side] = {
			"ammo": int(st.get("ammo", 0)),
			"mag_size": int(st.get("mag_size", 0)),
			"reloading": bool(st.get("reloading", false)),
		}
	_apply_weapon_state(payload)
	emit_player_status()
	if multiplayer != null and multiplayer.has_multiplayer_peer() \
		and multiplayer.get_peers().size() > 0:
		rpc("apply_weapon_state_rpc", payload)


## RPC：所有端应用主机广播的武器状态。
@rpc("any_peer", "call_remote")
func apply_weapon_state_rpc(payload: Dictionary) -> void:
	_apply_weapon_state(payload)
	emit_player_status()


## 应用武器状态到本地（不触发 RPC）。
func _apply_weapon_state(payload: Dictionary) -> void:
	for side in payload.keys():
		if not weapon_state.has(side):
			weapon_state[side] = {
				"ammo": 0, "mag_size": 0, "reloading": false,
				"reload_remaining": 0.0, "cooldown_remaining": 0.0,
				"reload_time": 0.0, "fire_interval": 0.2, "damage": 0.0,
				"range": 0.0, "impact_radius": 0.0, "splash_radius": 0.0,
				"weapon_name": "",
			}
		var st: Dictionary = weapon_state[side]
		var src: Dictionary = payload[side]
		st["ammo"] = int(src.get("ammo", st.get("ammo", 0)))
		st["mag_size"] = int(src.get("mag_size", st.get("mag_size", 0)))
		st["reloading"] = bool(src.get("reloading", st.get("reloading", false)))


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
	# Godot 4 的 viewport.camera_3d 是只读属性，改用 Camera3D.current 接管/释放相机。
	if active:
		_camera.make_current()
		_camera.current = true
	elif _camera.current:
		_camera.current = false
	# 驾驶舱 HUD 仅在本机激活机甲上显示。
	if _hud != null and is_instance_valid(_hud):
		_hud.visible = active and _locally_owned
	# 座舱第一人称武器同样只在本机激活机甲上显示。
	if _fp_weapons != null and is_instance_valid(_fp_weapons):
		_fp_weapons.visible = active and _locally_owned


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


## 装甲状态（HUD / 状态同步用）。
func get_armor_status() -> Dictionary:
	return {"armor": armor, "armor_max": armor_max, "alive": alive}


## 按契约发出 player_status_changed（字段固定，含左右武器主要数值）。
## 本地拥有者与所有端均可调用；HUD 由第 4 路实现，此处只发事件。
func emit_player_status() -> void:
	if not is_instance_valid(Game):
		return
	var status := {
		"armor": armor,
		"armor_max": armor_max,
		"alive": alive,
		"fuel": fuel,
		"fuel_max": fuel_max,
		"flying": flying,
		"left_weapon": get_weapon_status("left"),
		"right_weapon": get_weapon_status("right"),
	}
	Game.player_status_changed.emit(peer_id, status)


## 主机端 / 本地结算受击。扣护甲，<=0 判死。
## 返回本次是否致死。来源为 0 表示环境伤害。
## 客户端（is_authority == false）不做本地结算，返回 false。
func apply_damage(amount: float, hit_position: Vector3, hit_normal: Vector3,
	source_peer_id: int = 0, is_weakpoint: bool = false) -> bool:
	if not is_authority:
		return false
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
	_sync_armor_state()
	return died


## 主机端广播护甲 / 存活到所有端。
func _sync_armor_state() -> void:
	if not is_authority:
		return
	emit_player_status()
	if multiplayer != null and multiplayer.has_multiplayer_peer() \
		and multiplayer.get_peers().size() > 0:
		rpc("apply_armor_state_rpc", armor, armor_max, alive)


## RPC：所有端应用主机同步的护甲 / 存活。
@rpc("any_peer", "call_remote")
func apply_armor_state_rpc(new_armor: float, new_armor_max: float, new_alive: bool) -> void:
	armor = new_armor
	armor_max = new_armor_max
	alive = new_alive
	emit_player_status()
	if not alive and is_instance_valid(Game):
		Game.player_died.emit(peer_id)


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
	# 死亡停止装填与开火。
	for side in weapon_state.keys():
		var st: Dictionary = weapon_state[side]
		st["reloading"] = false
		st["reload_remaining"] = 0.0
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
## 每帧更新机体外观姿态：冲刺移动时半蹲前倾（半蹲 = 机身略微下沉前倾）。
## 本机第一人称机身隐藏；其他端可见该姿态。
func _process(delta: float) -> void:
	if _body == null or not is_instance_valid(_body):
		return
	var moving: bool = _wish.length() > 0.01
	var sprinting: bool = _sprint and moving and alive
	var target_pitch := deg_to_rad(-16.0) if sprinting else 0.0
	var target_y := -0.35 if sprinting else 0.0
	var k := clampf(delta * 9.0, 0.0, 1.0)
	_body.rotation.x = lerp_angle(_body.rotation.x, target_pitch, k)
	_body.position.y = lerpf(_body.position.y, target_y, k)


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
	# CharacterBody3D.velocity 是全局空间，必须乘机甲朝向（basis）才能相对朝向移动。
	var local_dir := Vector3(_wish.x, 0.0, _wish.y)
	var world_dir := Vector3.ZERO
	if local_dir.length() > 0.0:
		world_dir = global_transform.basis * local_dir.normalized()
		world_dir.y = 0.0
		if world_dir.length_squared() > 0.0001:
			world_dir = world_dir.normalized() * speed
		else:
			world_dir = Vector3.ZERO
	velocity.x = world_dir.x
	velocity.z = world_dir.z
	velocity.y -= gravity * delta
	move_and_slide()


func _move_flying(delta: float, gravity: float) -> void:
	var speed: float = stats.get("flight_speed", 10.0)
	var boost: float = stats.get("boost_multiplier", 1.0)
	# Shift 在飞行中作为加速。
	if _sprint:
		speed *= boost
	var local_dir := Vector3(_wish.x, 0.0, _wish.y)
	var world_dir := Vector3.ZERO
	if local_dir.length() > 0.0:
		world_dir = global_transform.basis * local_dir.normalized()
		world_dir.y = 0.0
		if world_dir.length_squared() > 0.0001:
			world_dir = world_dir.normalized()
	velocity.x = world_dir.x * speed
	velocity.z = world_dir.z * speed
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


## ---- 射击射线解析（主机权威）----

## 射线掩码：1（玩家机甲 / 可受击体）| 4（地形）| 8（敌人）。
const SHOT_MASK := 1 | 4 | 8


## 主机端执行一次射击射线，返回结果字典（空表示未命中）。
## weapon：try_fire 返回的武器数据；origin / direction：可省略则取自身瞄准。
func resolve_shot(weapon: Dictionary, origin: Vector3 = Vector3.INF,
	direction: Vector3 = Vector3.INF) -> Dictionary:
	if not is_authority or not alive:
		return {}
	var w: Dictionary = weapon
	var range: float = float(w.get("range", 0.0))
	if range <= 0.0:
		return {}
	var from := origin
	if from == Vector3.INF:
		from = get_aim_point()
	var dir := direction
	if dir == Vector3.INF or dir.length_squared() < 0.0001:
		dir = get_aim_direction()
	dir = dir.normalized()
	var to := from + dir * range
	var space := get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(from, to, SHOT_MASK)
	query.collide_with_areas = true
	if is_inside_tree():
		# 排除自身与所有碰撞体（相机在胶囊内，否则射线会先打到自己）。
		var exclude := [get_rid()]
		for child in get_children():
			if child is CollisionShape3D:
				var cs: CollisionShape3D = child
				if cs.shape != null:
					exclude.append(cs.shape.get_rid())
		query.exclude = exclude
	var hit := space.intersect_ray(query)
	var side: String = str(w.get("side", "right"))
	# 重炮 / 溅射武器用更明显的命中反馈。
	var big_fx: bool = float(w.get("splash_radius", 0.0)) > 0.0 \
		or float(w.get("impact_radius", 0.0)) >= 1.0
	if hit.is_empty():
		# 未命中：仍显示枪口火光与飞向最大射程的曳光。
		_play_shot_effects(side, to, Vector3.UP, false, big_fx)
		return {}
	var collider: Object = hit.get("collider")
	var hit_pos: Vector3 = hit.get("position", to)
	var hit_normal: Vector3 = hit.get("normal", Vector3.UP)
	_play_shot_effects(side, hit_pos, hit_normal, true, big_fx)
	var result := {
		"collider": collider,
		"position": hit_pos,
		"normal": hit_normal,
		"damage": float(w.get("damage", 0.0)),
		"killed": false,
		"weakpoint": false,
	}
	if collider == null or not is_instance_valid(collider):
		return result
	# 地形冲击坑（独立于敌人判定，先处理，避免被敌人分支拦下）。
	if collider.is_in_group("voxel_terrain") and is_instance_valid(Game) and Game.world != null:
		if Game.world.has_method("apply_impact_damage"):
			Game.world.apply_impact_damage(hit_pos, float(w.get("impact_radius", 0.0)))
	# 不给玩家 / 队友造成伤害。
	var is_enemy: bool = collider.is_in_group("enemy") if collider.has_method("is_in_group") else false
	if not is_enemy:
		# 命中反馈（无伤害）仍发出，供 HUD 显示。
		_emit_hit_confirmed(false, false, hit_pos)
		return result
	var dmg_mult := 1.0
	var weak := false
	if collider.is_in_group("weakpoint"):
		weak = true
		dmg_mult = float(collider.get_meta("damage_multiplier", 2.0))
	elif not collider.is_in_group("damageable"):
		return result
	# 取可受击对象（弱点节点通过 get_damageable() 取主体）。
	var target: Object = collider
	if collider.has_method("get_damageable"):
		target = collider.get_damageable()
	var final_damage: float = float(w.get("damage", 0.0)) * dmg_mult
	result["weakpoint"] = weak
	result["damage"] = final_damage
	var killed := false
	if target != null and target.has_method("apply_damage"):
		var died = target.apply_damage(final_damage, hit_pos, hit_normal, peer_id, weak)
		killed = bool(died) if typeof(died) == TYPE_BOOL else false
	result["killed"] = killed
	result["target"] = target
	# 重炮溅射：对附近敌人施加伤害（不递归地形）。
	var splash: float = float(w.get("splash_radius", 0.0))
	if splash > 0.0:
		_apply_splash(hit_pos, splash, final_damage, target)
	# 命中反馈给射击者。
	_emit_hit_confirmed(weak, killed, hit_pos)
	return result


## 取某侧武器枪口世界坐标：优先用机身上的枪口节点，缺失时按本地偏移回退。
func get_muzzle_world(side: String) -> Vector3:
	var node_name := "RightWeaponMuzzle" if side == "right" else "LeftWeaponMuzzle"
	if _body != null and is_instance_valid(_body):
		var muzzle := _body.get_node_or_null(node_name)
		if muzzle is Node3D:
			return (muzzle as Node3D).global_position
	var offset := Vector3(1.05 if side == "right" else -1.05, 2.25, -1.3)
	return global_transform * offset


## 播放一次射击反馈（本机），并把同样的反馈广播给其他端。
func _play_shot_effects(side: String, to: Vector3, hit_normal: Vector3,
	has_hit: bool, big: bool) -> void:
	_show_shot_effects(side, to, hit_normal, has_hit, big)
	if multiplayer != null and multiplayer.has_multiplayer_peer() \
		and multiplayer.get_peers().size() > 0:
		rpc("apply_shot_effects_rpc", side, to, hit_normal, has_hit, big)


## 仅在本端显示射击反馈：枪口火光 + 曳光 + 命中火花。
func _show_shot_effects(side: String, to: Vector3, hit_normal: Vector3,
	has_hit: bool, big: bool) -> void:
	if _effects == null or not is_instance_valid(_effects):
		return
	var muzzle := get_muzzle_world(side)
	var dir := (to - muzzle)
	_effects.muzzle_flash(muzzle, dir)
	_effects.tracer(muzzle, to)
	if has_hit:
		_effects.impact(to, hit_normal, big)


## RPC：所有端播放主机广播的射击反馈。
@rpc("any_peer", "call_remote", "unreliable")
func apply_shot_effects_rpc(side: String, to: Vector3, hit_normal: Vector3,
	has_hit: bool, big: bool) -> void:
	_show_shot_effects(side, to, hit_normal, has_hit, big)


## 发出命中反馈；客户端也收到（供客户端 HUD 显示命中标记）。
func _emit_hit_confirmed(weak: bool, killed: bool, pos: Vector3) -> void:
	if is_instance_valid(Game):
		Game.hit_confirmed.emit(peer_id, weak, killed, pos)
	if multiplayer != null and multiplayer.has_multiplayer_peer() \
		and multiplayer.get_peers().size() > 0:
		rpc("apply_hit_confirmed_rpc", peer_id, weak, killed, pos)


## RPC：其他端本机发出命中反馈（按射击者 peer_id）。
@rpc("any_peer", "call_remote", "reliable")
func apply_hit_confirmed_rpc(shooter: int, weak: bool, killed: bool, pos: Vector3) -> void:
	if is_instance_valid(Game):
		Game.hit_confirmed.emit(shooter, weak, killed, pos)


## 对附近敌人施加溅射伤害（不伤害玩家 / 队友，不重复主目标）。
func _apply_splash(center: Vector3, radius: float, damage: float, primary: Object) -> void:
	var tree := get_tree()
	if tree == null:
		return
	for node in tree.get_nodes_in_group("enemy"):
		if node == null or not is_instance_valid(node) or node == primary:
			continue
		if not (node is Node3D):
			continue
		var n3: Node3D = node
		if n3.global_position.distance_to(center) > radius:
			continue
		var target: Object = node
		if node.has_method("get_damageable"):
			target = node.get_damageable()
		if target != null and target.has_method("apply_damage"):
			target.apply_damage(damage, center, Vector3.UP, peer_id, false)


