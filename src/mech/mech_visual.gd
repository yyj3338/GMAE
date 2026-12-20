## MechVisual
## 程序化原创人形机甲外观（第 2 路拥有）。
##
## 仅使用 Godot 基础几何体（BoxMesh / CylinderMesh / CapsuleMesh）与
## StandardMaterial3D 纯色，不依赖任何外部模型 / 贴图 / 字体资源。
## 配色遵循军绿 / 沙黄 / 灰 + 橙色识别条。
##
## 提供静态函数 build_mech(loadout, stats)，机甲本体与大厅预览共用，避免重复构建。

class_name MechVisual

## 机甲总高（脚底 y = 0）。
const MECH_HEIGHT := 5.2
## 统一橙色识别条颜色。
const ACCENT := Color(1.0, 0.478, 0.102)
## 深色缝隙 / 细节颜色。
const DETAIL := Color(0.16, 0.18, 0.15)
## 缺省主色（零件数据缺失时使用）。
const FALLBACK_PRIMARY := Color(0.29, 0.368, 0.137)
## 缺省副色。
const FALLBACK_ACCENT := Color(0.35, 0.37, 0.4)
## 武器配色（参考图 1 / 图 2）：军绿挂架、枪灰机匣、哑光黑枪管、银灰弹簧/链节、黄铜炮弹、黄绿接头。
const W_OLIVE := Color(0.29, 0.36, 0.14)
const W_GUNMETAL := Color(0.22, 0.24, 0.26)
const W_BLACK := Color(0.06, 0.065, 0.07)
const W_SILVER := Color(0.62, 0.64, 0.66)
const W_BRASS := Color(0.72, 0.56, 0.26)
const W_CONNECTOR := Color(0.72, 0.78, 0.25)


## 由配装构建一台程序化机甲，返回根 Node3D（脚底 y = 0，面朝 -Z）。
## loadout：槽位 -> 零件 id；stats：由 PartLibrary.compute_stats 得到的机体属性（可为空）。
static func build_mech(loadout: Dictionary, stats: Dictionary = {}) -> Node3D:
	var root := Node3D.new()
	root.name = "Mech"

	var v_torso := _visual(loadout, "torso")
	var v_left := _visual(loadout, "left_arm")
	var v_right := _visual(loadout, "right_arm")
	var v_legs := _visual(loadout, "legs")
	var v_pack := _visual(loadout, "backpack")

	var torso_primary := _hex(v_torso, "primary_color", FALLBACK_PRIMARY)
	var torso_accent := _hex(v_torso, "accent_color", ACCENT)
	var torso_scale: float = _f(v_torso, "torso_scale", 1.0)
	var shoulder_scale: float = _f(v_torso, "shoulder_scale", 1.0)
	var leg_primary := _hex(v_legs, "primary_color", FALLBACK_PRIMARY)
	var leg_scale: float = _f(v_legs, "leg_scale", 1.0)

	# ---- 双腿 ----
	var leg_y_center := 1.1 * leg_scale
	var leg_h := 2.2 * leg_scale
	var leg_x := 0.42 * leg_scale
	root.add_child(_box(Vector3(0.46 * leg_scale, leg_h, 0.62 * leg_scale), leg_primary, "LegL"))
	root.add_child(_box(Vector3(0.46 * leg_scale, leg_h, 0.62 * leg_scale), leg_primary, "LegR"))
	var leg_l: MeshInstance3D = root.get_node("LegL")
	var leg_r: MeshInstance3D = root.get_node("LegR")
	leg_l.position = Vector3(-leg_x, leg_y_center, 0.0)
	leg_r.position = Vector3(leg_x, leg_y_center, 0.0)
	# 脚部。
	root.add_child(_box(Vector3(0.5 * leg_scale, 0.22, 0.74 * leg_scale), DETAIL, "FootL"))
	root.add_child(_box(Vector3(0.5 * leg_scale, 0.22, 0.74 * leg_scale), DETAIL, "FootR"))
	root.get_node("FootL").position = Vector3(-leg_x, 0.11 * leg_scale, 0.06 * leg_scale)
	root.get_node("FootR").position = Vector3(leg_x, 0.11 * leg_scale, 0.06 * leg_scale)

	# ---- 骨盆 ----
	root.add_child(_box(Vector3(1.1 * torso_scale, 0.42, 0.82), DETAIL, "Pelvis"))
	root.get_node("Pelvis").position = Vector3(0.0, 2.35, 0.0)

	# ---- 躯干 ----
	var torso_h := 1.75 * torso_scale
	var torso_y := 2.35 + 0.21 + torso_h * 0.5
	root.add_child(_box(Vector3(1.35 * torso_scale, torso_h, 0.92 * torso_scale), torso_primary, "Torso"))
	root.get_node("Torso").position = Vector3(0.0, torso_y, 0.0)
	# 躯干橙色识别条。
	root.add_child(_box(Vector3(1.37 * torso_scale, 0.16, 0.94 * torso_scale), torso_accent, "TorsoStripe"))
	root.get_node("TorsoStripe").position = Vector3(0.0, torso_y - torso_h * 0.18, 0.0)

	# ---- 头部 / 驾驶舱 ----
	var head_y := torso_y + torso_h * 0.5 + 0.34
	root.add_child(_box(Vector3(0.74, 0.62, 0.72), torso_primary, "Head"))
	root.get_node("Head").position = Vector3(0.0, head_y, 0.0)
	# 驾驶舱前视野边框（橙色）。
	root.add_child(_box(Vector3(0.6, 0.2, 0.04), torso_accent, "Visor"))
	root.get_node("Visor").position = Vector3(0.0, head_y + 0.03, -0.37)

	# ---- 肩膀 ----
	var shoulder_y := torso_y + torso_h * 0.34
	var shoulder_x := (0.78 + 0.16 * (shoulder_scale - 1.0)) * torso_scale
	root.add_child(_box(Vector3(0.46 * shoulder_scale, 0.42, 0.56), torso_primary, "ShoulderL"))
	root.add_child(_box(Vector3(0.46 * shoulder_scale, 0.42, 0.56), torso_primary, "ShoulderR"))
	root.get_node("ShoulderL").position = Vector3(-shoulder_x, shoulder_y, 0.0)
	root.get_node("ShoulderR").position = Vector3(shoulder_x, shoulder_y, 0.0)

	# ---- 手臂 + 武器 ----
	_build_arm(root, v_left, -1.0, shoulder_x, shoulder_y, "LeftArm", "LeftWeapon")
	_build_arm(root, v_right, 1.0, shoulder_x, shoulder_y, "RightArm", "RightWeapon")

	# ---- 背包 ----
	var pack_primary := _hex(v_pack, "primary_color", FALLBACK_PRIMARY)
	var thrusters: int = int(_f(v_pack, "thruster_count", 0))
	var ammo_box: bool = bool(v_pack.get("ammo_box", false))
	var pack_z := -0.55 * torso_scale
	var pack_y := torso_y + 0.1
	if ammo_box:
		root.add_child(_box(Vector3(1.0 * torso_scale, 0.9, 0.5), pack_primary, "Backpack"))
		root.get_node("Backpack").position = Vector3(0.0, pack_y, pack_z)
	else:
		root.add_child(_box(Vector3(1.0 * torso_scale, 0.8, 0.42), pack_primary, "Backpack"))
		root.get_node("Backpack").position = Vector3(0.0, pack_y, pack_z)
	# 推进器喷口。
	for i in thrusters:
		var nozzle := _cyl(0.1, 0.3, ACCENT, "Thruster%d" % i)
		nozzle.position = Vector3(-0.28 + i * 0.28, pack_y - 0.25, pack_z - 0.2)
		root.add_child(nozzle)

	root.add_to_group("mech_visual")
	return root


## 构建单侧手臂（含武器外形），side：-1 左 / +1 右。
static func _build_arm(root: Node3D, visual: Dictionary, side: float,
	shoulder_x: float, shoulder_y: float, arm_name: String, weapon_name: String) -> void:
	var primary := _hex(visual, "primary_color", FALLBACK_PRIMARY)
	var arm_scale: float = _f(visual, "arm_scale", 1.0)
	var x := shoulder_x + 0.16 * arm_scale

	# 上臂。
	var upper := _box(Vector3(0.34 * arm_scale, 0.82, 0.34 * arm_scale), primary, arm_name + "Upper")
	upper.position = Vector3(side * x, shoulder_y - 0.55, 0.0)
	root.add_child(upper)
	# 前臂。
	var fore := _box(Vector3(0.36 * arm_scale, 0.7, 0.36 * arm_scale), primary, arm_name + "Fore")
	fore.position = Vector3(side * x, shoulder_y - 1.45, 0.0)
	root.add_child(fore)
	# 肩部连接球。
	var joint := _cyl(0.2 * arm_scale, 0.2, DETAIL, arm_name + "Joint")
	joint.position = Vector3(side * shoulder_x, shoulder_y, 0.0)
	root.add_child(joint)

	# 武器外形（像素块拼装：重炮 → 图 1 单管链炮；自动机炮 → 图 2 六管加特林）。
	var wtype: String = visual.get("weapon_type", "autocannon")
	var wx := side * (x + 0.22 * arm_scale)
	var wy := shoulder_y - 1.5
	if wtype == "cannon":
		_build_chaincannon(root, wx, wy, arm_scale, weapon_name)
	else:
		_build_gatling(root, wx, wy, arm_scale, weapon_name)


## 图 1：单管重型链炮（军绿装甲挂架 + 枪灰机匣 + 细长枪管 + 螺旋复进弹簧 + 弧形弹链）。
static func _build_chaincannon(root: Node3D, wx: float, wy: float, s: float,
	weapon_name: String) -> void:
	# 上部军绿弧形装甲挂架 + 铆钉。
	var mount := _box(Vector3(0.64 * s, 0.2 * s, 0.74 * s), W_OLIVE, weapon_name + "MountBase")
	mount.position = Vector3(wx, wy + 0.5 * s, 0.08 * s)
	root.add_child(mount)
	var armor := _box(Vector3(0.5 * s, 0.16 * s, 0.58 * s), W_OLIVE, weapon_name + "MountArmor")
	armor.position = Vector3(wx, wy + 0.66 * s, 0.05 * s)
	root.add_child(armor)
	for i in 4:
		var bolt := _box(Vector3(0.06, 0.06, 0.06), W_SILVER, weapon_name + "Bolt%d" % i)
		bolt.position = Vector3(wx + (-0.24 + 0.16 * i) * s, wy + 0.37 * s, -0.34 * s)
		root.add_child(bolt)
	# 深枪灰机匣 + 电机 / 液压管细节。
	var receiver := _box(Vector3(0.48 * s, 0.44 * s, 0.78 * s), W_GUNMETAL, weapon_name + "Body")
	receiver.position = Vector3(wx, wy + 0.16 * s, 0.16 * s)
	root.add_child(receiver)
	var motor := _cyl(0.12 * s, 0.34 * s, W_GUNMETAL, weapon_name + "Motor")
	motor.position = Vector3(wx - 0.16 * s, wy + 0.36 * s, 0.28 * s)
	root.add_child(motor)
	var hose := _box(Vector3(0.07 * s, 0.07 * s, 0.5 * s), W_BLACK, weapon_name + "Hose")
	hose.position = Vector3(wx + 0.2 * s, wy + 0.28 * s, 0.25 * s)
	root.add_child(hose)
	# 细长黑色枪管 + 制退器。
	_barrel(root, Vector3(wx, wy + 0.16 * s, -0.62 * s), 0.075 * s, 1.5 * s,
		W_BLACK, weapon_name + "Barrel")
	var brake := _cyl(0.11 * s, 0.26 * s, W_GUNMETAL, weapon_name + "MuzzleBrake")
	brake.position = Vector3(wx, wy + 0.16 * s, -1.45 * s)
	brake.rotation = Vector3(PI * 0.5, 0.0, 0.0)
	root.add_child(brake)
	# 机匣后方银灰螺旋复进弹簧（竖直）。
	for j in 5:
		var coil := _cyl(0.14 * s, 0.055 * s, W_SILVER, weapon_name + "SpringCoil%d" % j)
		coil.position = Vector3(wx, wy + (0.02 + j * 0.09) * s, 0.66 * s)
		coil.rotation = Vector3(PI * 0.5, 0.0, 0.0)
		root.add_child(coil)
	# 右上方弧形金属弹链（银灰链节 + 深色炮弹）。
	for i in 11:
		var t := float(i) / 10.0
		var ang := lerpf(0.2, PI - 0.2, t)
		var shell_color := W_BRASS if i % 2 == 0 else W_SILVER
		var shell := _box(Vector3(0.16, 0.16, 0.16) * s, shell_color,
			weapon_name + "Belt%d" % i)
		shell.position = Vector3(
			wx + 0.34 * s + 0.09 * s * sin(ang),
			wy + 0.26 * s + 0.44 * s * sin(ang),
			0.2 * s - 0.34 * s * cos(ang))
		shell.rotation = Vector3(0.0, 0.0, ang * 0.35)
		root.add_child(shell)
	# 枪口标记节点（特效使用）。
	_muzzle_marker(root, Vector3(wx, wy + 0.16 * s, -1.58 * s), weapon_name + "Muzzle")


## 图 2：六管转管加特林（枪灰方形机匣 + 6 根平行枪管 + U 型弯曲弹链）。
static func _build_gatling(root: Node3D, wx: float, wy: float, s: float,
	weapon_name: String) -> void:
	# 深灰方形机匣 + 后座。
	var receiver := _box(Vector3(0.5 * s, 0.48 * s, 0.82 * s), W_GUNMETAL, weapon_name + "Body")
	receiver.position = Vector3(wx, wy + 0.18 * s, 0.15 * s)
	root.add_child(receiver)
	var rear := _box(Vector3(0.4 * s, 0.4 * s, 0.3 * s), W_BLACK, weapon_name + "Rear")
	rear.position = Vector3(wx, wy + 0.18 * s, 0.63 * s)
	root.add_child(rear)
	# 外露线缆 + 黄绿色接头。
	for k in 3:
		var wire := _box(Vector3(0.05 * s, 0.05 * s, 0.45 * s), W_BLACK,
			weapon_name + "Wire%d" % k)
		wire.position = Vector3(wx + (-0.22 + 0.22 * k) * s, wy + 0.43 * s, 0.0)
		root.add_child(wire)
	var connector := _box(Vector3(0.1 * s, 0.1 * s, 0.12 * s), W_CONNECTOR,
		weapon_name + "Connector")
	connector.position = Vector3(wx + 0.26 * s, wy + 0.2 * s, 0.2 * s)
	root.add_child(connector)
	# 6 根平行黑色枪管（圆柱集束）。
	for n in 6:
		var a := TAU * float(n) / 6.0
		_barrel(root, Vector3(wx + 0.15 * s * cos(a), wy + 0.18 * s + 0.15 * s * sin(a),
			-0.7 * s), 0.055 * s, 1.5 * s, W_BLACK, weapon_name + "Barrel%d" % n)
	# 枪口箍 / 中部固定环。
	for c in 2:
		var z := (-0.55 if c == 0 else -1.25) * s
		var clamp := _cyl(0.24 * s, 0.1 * s, W_SILVER, weapon_name + "Clamp%d" % c)
		clamp.position = Vector3(wx, wy + 0.18 * s, z)
		clamp.rotation = Vector3(PI * 0.5, 0.0, 0.0)
		root.add_child(clamp)
	# U 型弯曲弹链：机匣下方垂落再向上接入供弹口。
	for i in 13:
		var t := float(i) / 12.0
		var ang := lerpf(PI, 0.0, t)
		var shell_color := W_BRASS if i % 2 == 0 else W_SILVER
		var shell := _box(Vector3(0.16, 0.16, 0.16) * s, shell_color,
			weapon_name + "Belt%d" % i)
		shell.position = Vector3(
			wx + 0.36 * s,
			wy + 0.15 * s - 0.5 * s * sin(ang),
			0.15 * s + 0.42 * s * cos(ang))
		shell.rotation = Vector3(ang * 0.25, 0.0, 0.0)
		root.add_child(shell)
	# 枪口标记节点（特效使用）。
	_muzzle_marker(root, Vector3(wx, wy + 0.18 * s, -1.5 * s), weapon_name + "Muzzle")


## 沿本地 -Z 方向的枪管（CylinderMesh 默认沿 Y，旋转到 Z）。
static func _barrel(root: Node3D, pos: Vector3, radius: float, length: float,
	color: Color, name: String) -> MeshInstance3D:
	var inst := _cyl(radius, length, color, name)
	inst.position = pos
	inst.rotation = Vector3(PI * 0.5, 0.0, 0.0)
	root.add_child(inst)
	return inst


## 枪口标记节点（枪口火光 / 曳光起点）。
static func _muzzle_marker(root: Node3D, pos: Vector3, name: String) -> void:
	var marker := Node3D.new()
	marker.name = name
	marker.position = pos
	root.add_child(marker)


## 从配装取某槽位零件的 visual 字典，缺失返回空字典。
static func _visual(loadout: Dictionary, slot: String) -> Dictionary:
	var pid: String = loadout.get(slot, "")
	if pid == "":
		return {}
	var part := PartLibrary.get_part(pid)
	if part == null:
		return {}
	var v = part.get("visual", {})
	if typeof(v) != TYPE_DICTIONARY:
		return {}
	return v


## 读取颜色字段，缺失返回 fallback。
static func _hex(visual: Dictionary, key: String, fallback: Color) -> Color:
	var s: String = visual.get(key, "")
	if s == "":
		return fallback
	var c := Color.from_string(s, fallback)
	return c if c != Color.WHITE or s == "" else fallback


## 读取数值字段，缺失或非法返回 fallback。
static func _f(visual: Dictionary, key: String, fallback: float) -> float:
	var v = visual.get(key, fallback)
	if typeof(v) != TYPE_FLOAT and typeof(v) != TYPE_INT:
		return fallback
	return float(v)


## 创建纯色 BoxMesh 网格实例。
static func _box(size: Vector3, color: Color, name: String) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	return _instance(mesh, color, name)


## 创建纯色 CylinderMesh 网格实例（默认沿 Y 轴）。
## CylinderMesh 属性名为 top_radius / bottom_radius / height。
static func _cyl(radius: float, height: float, color: Color, name: String) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	return _instance(mesh, color, name)


## 创建纯色 CapsuleMesh 网格实例。
static func _capsule(radius: float, height: float, color: Color, name: String) -> MeshInstance3D:
	var mesh := CapsuleMesh.new()
	mesh.radius = radius
	mesh.height = height
	return _instance(mesh, color, name)


## 统一的网格实例创建。
static func _instance(mesh: PrimitiveMesh, color: Color, name: String) -> MeshInstance3D:
	var inst := MeshInstance3D.new()
	inst.name = name
	inst.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.75
	mat.metallic = 0.15
	inst.material_override = mat
	return inst
