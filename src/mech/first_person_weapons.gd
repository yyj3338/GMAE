## first_person_weapons.gd
## 座舱第一人称武器显示（第 2 路拥有）。
##
## 在相机四角显示 3D 像素块武器模型（小尺寸、不挡准星）：
##   左下 = 左手持武器，右下 = 右手持武器，
##   左上 = 左肩武器，右上 = 右肩武器。
## 模型复用 MechVisual 的武器拼装代码；随移动轻微呼吸/晃动。
## 只对本地激活机甲可见（由 Mech.set_active 控制显隐）。

class_name FirstPersonWeapons

extends Node3D

## 手持武器 / 肩部武器的缩放。
const HAND_SCALE := 0.30
const SHOULDER_SCALE := 0.20
## 相机本地坐标（x 右、y 上、-z 前）下的四角位置：紧贴屏幕边缘。
const HAND_POS := Vector3(1.55, -1.02, -1.15)
const SHOULDER_POS := Vector3(1.75, 0.98, -1.35)

## 所属机甲。
var _mech: Mech = null
## 晃动相位。
var _time: float = 0.0
## 待晃动的节点与其基准位置。
var _nodes: Array = []
var _bases: Array = []


## 绑定机甲并构建武器模型（配装变化时调用）。
func setup(mech: Mech) -> void:
	_mech = mech
	_rebuild()


## 配装变化后重建四把武器。
func refresh() -> void:
	_rebuild()


## 重建四角武器模型。
func _rebuild() -> void:
	# 立即释放旧模型（queue_free 会延迟到帧末，导致新节点被自动改名 HandL2 等）。
	for c in get_children():
		c.free()
	_nodes.clear()
	_bases.clear()
	if _mech == null or not is_instance_valid(_mech):
		return
	for side in ["left", "right"]:
		var sgn := -1.0 if side == "left" else 1.0
		var wtype := _weapon_type(side)
		# 手持（下角）。
		var hand := MechVisual.build_weapon_model(wtype)
		hand.name = "Hand" + ("L" if side == "left" else "R")
		hand.scale = Vector3.ONE * HAND_SCALE
		hand.position = Vector3(HAND_POS.x * sgn, HAND_POS.y, HAND_POS.z)
		hand.rotation_degrees = Vector3(-4.0, -12.0 * sgn, 0.0)
		add_child(hand)
		_nodes.append(hand)
		_bases.append(hand.position)
		# 肩部（上角）。
		var shoulder := MechVisual.build_weapon_model(wtype)
		shoulder.name = "Shoulder" + ("L" if side == "left" else "R")
		shoulder.scale = Vector3.ONE * SHOULDER_SCALE
		shoulder.position = Vector3(SHOULDER_POS.x * sgn, SHOULDER_POS.y, SHOULDER_POS.z)
		shoulder.rotation_degrees = Vector3(-8.0, -10.0 * sgn, 0.0)
		add_child(shoulder)
		_nodes.append(shoulder)
		_bases.append(shoulder.position)


## 取某侧手臂武器的类型（autocannon / cannon）。
func _weapon_type(side: String) -> String:
	if _mech == null or not is_instance_valid(_mech):
		return "autocannon"
	var part_id: String = str(_mech.loadout.get(side + "_arm", ""))
	var part := PartLibrary.get_part(part_id)
	if part.is_empty():
		return "autocannon"
	var vis = part.get("visual", {})
	if typeof(vis) == TYPE_DICTIONARY:
		return str(vis.get("weapon_type", "autocannon"))
	return "autocannon"


func _process(delta: float) -> void:
	if _mech == null or not is_instance_valid(_mech):
		return
	_time += delta
	var speed: float = _mech.velocity.length()
	var bob: float = clampf(speed / 8.0, 0.0, 1.0)
	for i in _nodes.size():
		var n: Node3D = _nodes[i]
		if not is_instance_valid(n):
			continue
		var base: Vector3 = _bases[i]
		var phase := _time * 7.0 + float(i) * 0.9
		# 移动时上下轻微颠簸 + 常态呼吸。
		var dy := absf(sin(phase)) * 0.012 * bob + sin(_time * 1.6 + float(i)) * 0.004
		var dx := sin(phase * 0.5) * 0.010 * bob + sin(_time * 1.1 + float(i) * 1.3) * 0.003
		n.position = base + Vector3(dx, dy, 0.0)
