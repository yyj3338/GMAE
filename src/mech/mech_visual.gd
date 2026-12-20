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
## 高达机体配色：白 / 蓝 / 绿色荧光。
const W_WHITE := Color(0.90, 0.92, 0.95)
const W_BLUE := Color(0.16, 0.34, 0.68)
const W_GLOW_GREEN := Color(0.25, 1.0, 0.55)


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
	# 高达风格特征（frame_style=gundam）：细腰、绿色荧光、天线、发光眼、背部机械锤。
	var torso_visual := v_torso
	var gundam: bool = str(torso_visual.get("frame_style", "")) == "gundam"
	var glow_color := _hex(torso_visual, "glow_color", W_GLOW_GREEN)
	var waist_scale: float = _f(torso_visual, "waist_scale", 1.0)
	# 高达风格按参考图体态单独建模：厚重肩甲 + 收腰 + 棱角长腿 + 小头 + 背包推进。
	if gundam:
		_build_gundam_frame(root, v_torso, v_left, v_right, v_legs, v_pack,
			_visual(loadout, "left_shoulder"), _visual(loadout, "right_shoulder"))
		root.add_to_group("mech_visual")
		return root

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
	root.add_child(_box(Vector3(1.1 * torso_scale * waist_scale, 0.42, 0.82 * waist_scale), DETAIL, "Pelvis"))
	root.get_node("Pelvis").position = Vector3(0.0, 2.35, 0.0)
	# 高达：膝盖绿色荧光点缀。
	if gundam:
		for s in [-1.0, 1.0]:
			var knee := _glow_box(Vector3(0.2, 0.12, 0.08), glow_color, "KneeGlow")
			knee.position = Vector3(s * leg_x, 1.15 * leg_scale, 0.33 * leg_scale)
			root.add_child(knee)

	# ---- 躯干 ----
	var torso_h := 1.75 * torso_scale
	var torso_y := 2.35 + 0.21 + torso_h * 0.5
	root.add_child(_box(Vector3(1.35 * torso_scale, torso_h, 0.92 * torso_scale), torso_primary, "Torso"))
	root.get_node("Torso").position = Vector3(0.0, torso_y, 0.0)
	# 躯干橙色识别条。
	root.add_child(_box(Vector3(1.37 * torso_scale, 0.16, 0.94 * torso_scale), torso_accent, "TorsoStripe"))
	root.get_node("TorsoStripe").position = Vector3(0.0, torso_y - torso_h * 0.18, 0.0)
	# 高达：胸口绿色荧光核心 + 腰侧荧光。
	if gundam:
		var chest := _glow_box(Vector3(0.3, 0.22, 0.08), glow_color, "ChestGlow")
		chest.position = Vector3(0.0, torso_y + torso_h * 0.12, -0.47 * torso_scale)
		root.add_child(chest)
		for s in [-1.0, 1.0]:
			var waist_glow := _glow_box(Vector3(0.1, 0.16, 0.2), glow_color, "WaistGlow")
			waist_glow.position = Vector3(s * 0.48 * torso_scale * waist_scale, 2.4, 0.0)
			root.add_child(waist_glow)

	# ---- 头部 / 驾驶舱 ----
	var head_y := torso_y + torso_h * 0.5 + 0.34
	root.add_child(_box(Vector3(0.74, 0.62, 0.72), torso_primary, "Head"))
	root.get_node("Head").position = Vector3(0.0, head_y, 0.0)
	# 驾驶舱前视野边框（橙色）。
	root.add_child(_box(Vector3(0.6, 0.2, 0.04), torso_accent, "Visor"))
	root.get_node("Visor").position = Vector3(0.0, head_y + 0.03, -0.37)
	# 高达：蓝色 V 字天线 + 发光绿色眼。
	if gundam:
		for s in [-1.0, 1.0]:
			var eye := _glow_box(Vector3(0.17, 0.07, 0.05), glow_color, "Eye")
			eye.position = Vector3(s * 0.17, head_y + 0.06, -0.375)
			root.add_child(eye)
			var fin := _box(Vector3(0.06, 0.52, 0.05), W_BLUE, "Antenna")
			fin.position = Vector3(s * 0.2, head_y + 0.5, -0.12)
			fin.rotation_degrees = Vector3(0.0, 0.0, -s * 36.0)
			root.add_child(fin)

	# ---- 肩膀 ----
	var shoulder_y := torso_y + torso_h * 0.34
	var shoulder_x := (0.78 + 0.16 * (shoulder_scale - 1.0)) * torso_scale
	root.add_child(_box(Vector3(0.46 * shoulder_scale, 0.42, 0.56), torso_primary, "ShoulderL"))
	root.add_child(_box(Vector3(0.46 * shoulder_scale, 0.42, 0.56), torso_primary, "ShoulderR"))
	root.get_node("ShoulderL").position = Vector3(-shoulder_x, shoulder_y, 0.0)
	root.get_node("ShoulderR").position = Vector3(shoulder_x, shoulder_y, 0.0)
	# 高达：肩关节绿色荧光点缀。
	if gundam:
		for s in [-1.0, 1.0]:
			var shoulder_glow := _glow_box(Vector3(0.12, 0.26, 0.26), glow_color, "ShoulderGlow")
			shoulder_glow.position = Vector3(s * (shoulder_x + 0.24 * shoulder_scale), shoulder_y, 0.0)
			root.add_child(shoulder_glow)

	# 通用机身：左右肩部装备（肩炮 / 火箭巢）。
	_build_shoulder_gear(root, str(_visual(loadout, "left_shoulder").get("shoulder_type", "none")),
		-1.0, shoulder_x, shoulder_y + 0.5, 0.85, "Left")
	_build_shoulder_gear(root, str(_visual(loadout, "right_shoulder").get("shoulder_type", "none")),
		1.0, shoulder_x, shoulder_y + 0.5, 0.85, "Right")

	# ---- 手臂 + 武器 ----
	_build_arm(root, v_left, -1.0, shoulder_x, shoulder_y, "LeftArm", "LeftWeapon")
	_build_arm(root, v_right, 1.0, shoulder_x, shoulder_y, "RightArm", "RightWeapon")

	# ---- 背包 ----
	var pack_primary := _hex(v_pack, "primary_color", FALLBACK_PRIMARY)
	var thrusters: int = int(_f(v_pack, "thruster_count", 0))
	var ammo_box: bool = bool(v_pack.get("ammo_box", false))
	var pack_z := 0.55 * torso_scale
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
		nozzle.position = Vector3(-0.28 + i * 0.28, pack_y - 0.25, pack_z + 0.2)
		root.add_child(nozzle)
	# 高达：背部大型黑色机械锤 / 挂架。
	if bool(v_pack.get("back_hammer", false)):
		_build_back_hammer(root, pack_y, pack_z, torso_scale)

	root.add_to_group("mech_visual")
	return root


## 背部大型黑色机械锤 + 挂架（斜挂在背包后）。
static func _build_back_hammer(root: Node3D, pack_y: float, pack_z: float,
	torso_scale: float) -> void:
	var dark := Color(0.08, 0.085, 0.09)
	var steel := Color(0.16, 0.17, 0.18)
	# 挂架底座。
	var rack := _box(Vector3(0.92 * torso_scale, 0.16, 0.16), steel, "HammerRack")
	rack.position = Vector3(0.0, pack_y + 0.42, pack_z + 0.28)
	root.add_child(rack)
	# 锤柄（斜向上）。
	var arm_angle := deg_to_rad(-24.0)
	var shaft_len := 2.0
	var base := Vector3(0.34, pack_y - 0.25, pack_z + 0.34)
	var shaft := _box(Vector3(0.13, shaft_len, 0.13), dark, "HammerShaft")
	shaft.position = base + Vector3(sin(-arm_angle), cos(arm_angle), 0.0) * shaft_len * 0.5
	shaft.rotation.z = arm_angle
	root.add_child(shaft)
	# 锤头（顶部大型方块）。
	var head_pos := base + Vector3(sin(-arm_angle), cos(arm_angle), 0.0) * shaft_len
	var hammer_head := _box(Vector3(0.72, 0.42, 0.5), dark, "HammerHead")
	hammer_head.position = head_pos
	hammer_head.rotation.z = arm_angle
	root.add_child(hammer_head)
	# 锤头两端的金属箍。
	for s in [-1.0, 1.0]:
		var cap := _box(Vector3(0.16, 0.46, 0.54), steel, "HammerCap")
		cap.position = head_pos + Vector3(s * 0.36, 0.0, 0.0)
		cap.rotation.z = arm_angle
		root.add_child(cap)


## 高达风格机体（按参考图体态重建）：厚重肩甲 + 肩炮舱、收腰、棱角长腿、
## 小头 + 蓝色 V 字天线、绿色发光眼与荧光点缀、背包推进单元、背部黑色机械锤。
static func _build_gundam_frame(root: Node3D, v_torso: Dictionary, v_left: Dictionary,
	v_right: Dictionary, v_legs: Dictionary, v_pack: Dictionary,
	v_lshoulder: Dictionary = {}, v_rshoulder: Dictionary = {}) -> void:
	var white := _hex(v_torso, "primary_color", W_WHITE)
	var blue := _hex(v_torso, "accent_color", W_BLUE)
	var glow := _hex(v_torso, "glow_color", W_GLOW_GREEN)
	var dark := DETAIL
	var leg_white := _hex(v_legs, "primary_color", W_WHITE)
	var leg_blue := _hex(v_legs, "accent_color", W_BLUE)
	var torso_scale: float = _f(v_torso, "torso_scale", 1.0)
	var shoulder_scale: float = _f(v_torso, "shoulder_scale", 1.55)

	# ---- 棱角长腿（宽站姿）----
	for s in [-1.0, 1.0]:
		var side := "L" if s < 0.0 else "R"
		var hip_x := 0.46
		var thigh := _box(Vector3(0.48, 0.95, 0.6), leg_white, "Thigh" + side)
		thigh.position = Vector3(s * hip_x, 2.38, 0.0)
		root.add_child(thigh)
		var knee := _box(Vector3(0.52 * leg_scale_of(v_legs), 0.36, 0.6), leg_blue, "Knee" + side)
		knee.position = Vector3(s * hip_x, 1.86, -0.02)
		root.add_child(knee)
		var knee_glow := _glow_box(Vector3(0.2, 0.1, 0.08), glow, "KneeGlow")
		knee_glow.position = Vector3(s * hip_x, 1.86, -0.32)
		root.add_child(knee_glow)
		var shin := _box(Vector3(0.42, 1.3, 0.56), leg_white, "Shin" + side)
		shin.position = Vector3(s * hip_x, 1.05, 0.02)
		root.add_child(shin)
		var shin_plate := _box(Vector3(0.34, 0.9, 0.1), leg_blue, "ShinPlate" + side)
		shin_plate.position = Vector3(s * hip_x, 1.1, -0.34)
		root.add_child(shin_plate)
		var ankle := _box(Vector3(0.28, 0.2, 0.32), dark, "Ankle" + side)
		ankle.position = Vector3(s * hip_x, 0.36, 0.04)
		root.add_child(ankle)
		var foot := _box(Vector3(0.55, 0.24, 0.95), dark, "Foot" + side)
		foot.position = Vector3(s * hip_x, 0.12, 0.08)
		root.add_child(foot)
		var toe := _box(Vector3(0.5, 0.16, 0.3), leg_blue, "Toe" + side)
		toe.position = Vector3(s * hip_x, 0.1, -0.42)
		root.add_child(toe)

	# ---- 收腰 + 裙甲 ----
	var waist := _box(Vector3(0.55, 0.34, 0.5), dark, "Waist")
	waist.position = Vector3(0.0, 2.9, 0.0)
	root.add_child(waist)
	var crotch := _box(Vector3(0.4, 0.42, 0.5), dark, "Crotch")
	crotch.position = Vector3(0.0, 2.66, 0.0)
	root.add_child(crotch)
	for s in [-1.0, 1.0]:
		var skirt := _box(Vector3(0.28, 0.62, 0.52), blue, "Skirt")
		skirt.position = Vector3(s * 0.5, 2.72, 0.02)
		skirt.rotation_degrees = Vector3(0.0, 0.0, -s * 6.0)
		root.add_child(skirt)
		var waist_glow := _glow_box(Vector3(0.08, 0.14, 0.16), glow, "WaistGlow")
		waist_glow.position = Vector3(s * 0.38, 3.0, 0.0)
		root.add_child(waist_glow)

	# ---- 胸腔 ----
	var abdomen := _box(Vector3(0.78, 0.4, 0.6), white, "Abdomen")
	abdomen.position = Vector3(0.0, 3.12, 0.0)
	root.add_child(abdomen)
	var chest := _box(Vector3(1.05 * torso_scale, 0.82, 0.85), white, "Chest")
	chest.position = Vector3(0.0, 3.62, 0.0)
	root.add_child(chest)
	var chest_blue := _box(Vector3(0.5, 0.5, 0.08), blue, "ChestBlue")
	chest_blue.position = Vector3(0.0, 3.62, -0.44)
	root.add_child(chest_blue)
	var chest_glow := _glow_box(Vector3(0.22, 0.16, 0.06), glow, "ChestGlow")
	chest_glow.position = Vector3(0.0, 3.68, -0.49)
	root.add_child(chest_glow)
	var collar := _box(Vector3(0.55, 0.2, 0.55), dark, "Collar")
	collar.position = Vector3(0.0, 4.08, 0.0)
	root.add_child(collar)

	# ---- 小头 + 天线 + 绿色发光眼 ----
	var head := _box(Vector3(0.4, 0.4, 0.44), white, "Head")
	head.position = Vector3(0.0, 4.34, 0.0)
	root.add_child(head)
	var faceplate := _box(Vector3(0.3, 0.2, 0.05), blue, "Faceplate")
	faceplate.position = Vector3(0.0, 4.30, -0.23)
	root.add_child(faceplate)
	for s in [-1.0, 1.0]:
		var eye := _glow_box(Vector3(0.08, 0.06, 0.04), glow, "Eye")
		eye.position = Vector3(s * 0.1, 4.36, -0.24)
		root.add_child(eye)
		var fin := _box(Vector3(0.06, 0.5, 0.05), blue, "Antenna")
		fin.position = Vector3(s * 0.12, 4.66, -0.05)
		fin.rotation_degrees = Vector3(0.0, 0.0, -s * 34.0)
		root.add_child(fin)

	# ---- 厚重肩甲 + 肩部装备 ----
	for s in [-1.0, 1.0]:
		var shoulder_x := 0.95 + 0.36 * shoulder_scale
		var shoulder := _box(Vector3(0.82 * shoulder_scale, 0.72, 0.92), white, "ShoulderArmor")
		shoulder.position = Vector3(s * shoulder_x, 4.02, 0.0)
		root.add_child(shoulder)
		var shoulder_top := _box(Vector3(0.86 * shoulder_scale, 0.16, 0.96), blue, "ShoulderTop")
		shoulder_top.position = Vector3(s * shoulder_x, 4.42, 0.0)
		root.add_child(shoulder_top)
		var gear_vis: Dictionary = v_lshoulder if s < 0.0 else v_rshoulder
		var stype: String = str(gear_vis.get("shoulder_type", "none"))
		if stype == "none" or stype == "":
			# 无肩部武器时保留黑色肩炮舱外观。
			var pod := _box(Vector3(0.5, 0.34, 0.95), dark, "ShoulderPod")
			pod.position = Vector3(s * shoulder_x, 4.72, -0.05)
			root.add_child(pod)
			for b in 2:
				var barrel := _cyl(0.05, 0.55, dark, "PodBarrel")
				barrel.position = Vector3(s * shoulder_x + (-0.12 + 0.24 * b), 4.7, -0.62)
				barrel.rotation = Vector3(PI * 0.5, 0.0, 0.0)
				root.add_child(barrel)
		else:
			_build_shoulder_gear(root, stype, s, shoulder_x, 4.72, 1.0,
				"Left" if s < 0.0 else "Right")
		var sg := _glow_box(Vector3(0.1, 0.16, 0.2), glow, "ShoulderGlow")
		sg.position = Vector3(s * (shoulder_x + 0.42 * shoulder_scale), 4.05, 0.0)
		root.add_child(sg)

	# ---- 手臂 + 武器（复用通用手臂/武器拼装）----
	_build_arm(root, v_left, -1.0, 0.95, 3.9, "LeftArm", "LeftWeapon")
	_build_arm(root, v_right, 1.0, 0.95, 3.9, "RightArm", "RightWeapon")

	# ---- 背包推进单元 + 机械锤 ----
	var pack_color := _hex(v_pack, "primary_color", Color(0.1, 0.11, 0.12))
	var back := _box(Vector3(1.0, 0.86, 0.42), pack_color, "Backpack")
	back.position = Vector3(0.0, 3.7, 0.6)
	root.add_child(back)
	for s in [-1.0, 1.0]:
		var thruster := _box(Vector3(0.3, 0.7, 0.32), pack_color, "ThrusterUnit")
		thruster.position = Vector3(s * 0.42, 3.6, 0.86)
		root.add_child(thruster)
		var nozzle := _cyl(0.12, 0.28, blue, "ThrusterNozzle")
		nozzle.position = Vector3(s * 0.42, 3.2, 0.9)
		root.add_child(nozzle)
	if bool(v_pack.get("back_hammer", false)):
		_build_back_hammer(root, 3.6, 0.6, torso_scale)


## 读取腿部缩放（缺省 1.0）。
static func leg_scale_of(v_legs: Dictionary) -> float:
	return _f(v_legs, "leg_scale", 1.0)


## 肩部装备外观：肩炮（长炮管）或火箭巢（4 管）；带肩部枪口标记节点。
static func _build_shoulder_gear(root: Node3D, stype: String, sgn: float, sx: float,
	sy: float, s: float, label: String) -> void:
	if stype == "" or stype == "none":
		return
	var x: float = sgn * sx
	var dark := Color(0.08, 0.085, 0.09)
	if stype == "cannon":
		var body := _box(Vector3(0.44 * s, 0.3 * s, 0.9 * s), dark, label + "ShoulderCannonBody")
		body.position = Vector3(x, sy, 0.0)
		root.add_child(body)
		_barrel(root, Vector3(x, sy, -0.85 * s), 0.075 * s, 1.5 * s, W_BLACK,
			label + "ShoulderCannonBarrel")
		var brake := _cyl(0.1 * s, 0.22 * s, W_GUNMETAL, label + "ShoulderCannonBrake")
		brake.position = Vector3(x, sy, -1.55 * s)
		brake.rotation = Vector3(PI * 0.5, 0.0, 0.0)
		root.add_child(brake)
		_muzzle_marker(root, Vector3(x, sy, -1.68 * s), label + "ShoulderMuzzle")
	elif stype == "rockets":
		var pod := _box(Vector3(0.5 * s, 0.42 * s, 0.85 * s), dark, label + "RocketPod")
		pod.position = Vector3(x, sy, 0.0)
		root.add_child(pod)
		for i in 4:
			var tube := _cyl(0.055 * s, 0.32 * s, W_GUNMETAL, label + "RocketTube%d" % i)
			tube.position = Vector3(x + (-0.13 + 0.26 * float(i % 2)) * s,
				sy + (0.09 if i < 2 else -0.09) * s, -0.6 * s)
			tube.rotation = Vector3(PI * 0.5, 0.0, 0.0)
			root.add_child(tube)
		_muzzle_marker(root, Vector3(x, sy, -0.78 * s), label + "ShoulderMuzzle")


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

	# 武器外形（像素块拼装：重炮 → 图 1 单管链炮；光束步枪 → 高达步枪；自动机炮 → 图 2 六管加特林）。
	var wtype: String = visual.get("weapon_type", "autocannon")
	var wx := side * (x + 0.22 * arm_scale)
	var wy := shoulder_y - 1.5
	if wtype == "cannon":
		_build_chaincannon(root, wx, wy, arm_scale, weapon_name)
	elif wtype == "rifle":
		_build_rifle(root, wx, wy, arm_scale, weapon_name)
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


## 高达风格：白蓝配色的光束步枪（白机身 + 蓝护木 / 瞄准镜 + 深灰枪管 + 绿色传感器）。
static func _build_rifle(root: Node3D, wx: float, wy: float, s: float,
	weapon_name: String) -> void:
	# 白色主体。
	var body := _box(Vector3(0.3 * s, 0.32 * s, 0.95 * s), W_WHITE, weapon_name + "Body")
	body.position = Vector3(wx, wy + 0.12 * s, 0.05 * s)
	root.add_child(body)
	# 蓝色护木 / 枪托。
	var fore := _box(Vector3(0.34 * s, 0.2 * s, 0.55 * s), W_BLUE, weapon_name + "Fore")
	fore.position = Vector3(wx, wy + 0.16 * s, -0.45 * s)
	root.add_child(fore)
	var stock := _box(Vector3(0.24 * s, 0.26 * s, 0.3 * s), W_BLUE, weapon_name + "Stock")
	stock.position = Vector3(wx, wy + 0.12 * s, 0.68 * s)
	root.add_child(stock)
	# 瞄准镜 + 绿色传感器。
	var scope := _box(Vector3(0.14 * s, 0.14 * s, 0.42 * s), W_BLUE, weapon_name + "Scope")
	scope.position = Vector3(wx, wy + 0.34 * s, 0.08 * s)
	root.add_child(scope)
	var sensor := _glow_box(Vector3(0.1, 0.06, 0.06) * s, W_GLOW_GREEN, weapon_name + "Sensor")
	sensor.position = Vector3(wx, wy + 0.34 * s, -0.16 * s)
	root.add_child(sensor)
	# 细长深灰枪管。
	_barrel(root, Vector3(wx, wy + 0.12 * s, -0.85 * s), 0.06 * s, 1.25 * s,
		W_GUNMETAL, weapon_name + "Barrel")
	# 枪口标记节点（特效使用）。
	_muzzle_marker(root, Vector3(wx, wy + 0.12 * s, -1.5 * s), weapon_name + "Muzzle")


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


## 构建一把独立的武器模型（根在原点、枪口朝 -Z），供座舱第一人称视角显示。
## 与机甲本体上的武器共用同一套像素块拼装代码。
static func build_weapon_model(weapon_type: String) -> Node3D:
	var root := Node3D.new()
	root.name = "WeaponModel"
	if weapon_type == "cannon":
		_build_chaincannon(root, 0.0, 0.0, 1.0, "FPW")
	elif weapon_type == "rifle":
		_build_rifle(root, 0.0, 0.0, 1.0, "FPW")
	else:
		_build_gatling(root, 0.0, 0.0, 1.0, "FPW")
	return root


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


## 创建带自发光（绿色荧光）的 BoxMesh 像素块。
static func _glow_box(size: Vector3, color: Color, name: String) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var inst := _instance(mesh, color, name)
	var mat := inst.material_override as StandardMaterial3D
	if mat != null:
		mat.emission_enabled = true
		mat.emission = color
		mat.emission_energy_multiplier = 2.0
	return inst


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
