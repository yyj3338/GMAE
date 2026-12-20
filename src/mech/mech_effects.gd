## mech_effects.gd
## 机甲射击反馈特效（第 2 路拥有）。
##
## 提供枪口火光、弹道曳光、命中火花与环境冲击反馈，全部用 Godot 基础几何体
## （BoxMesh / CylinderMesh）与纯色材质程序化生成，不依赖外部贴图 / 模型。
##
## 每个特效自建节点 + Tween 淡出，结束后自动释放，不残留、不阻塞逻辑。
## 挂载在 Mech 下作为子节点，用世界坐标定位。

class_name MechEffects

extends Node3D

## 曳光存活时长（秒）。
const TRACER_LIFE := 0.06
## 枪口火光存活时长（秒）。
const FLASH_LIFE := 0.08
## 命中火花存活时长（秒）。
const IMPACT_LIFE := 0.35
## 命中火花数量。
const IMPACT_SHARDS := 8
## 火花飞散速度（米/秒）。
const IMPACT_SPEED := 6.0


func _ready() -> void:
	set_process(false)


## 枪口火光：在 muzzle_pos 处闪一下点光与发光块，随后淡出。
func muzzle_flash(muzzle_pos: Vector3, _dir: Vector3) -> void:
	if not is_inside_tree():
		return
	var light := OmniLight3D.new()
	light.name = "MuzzleFlashLight"
	light.light_energy = 6.0
	light.light_color = Color(1.0, 0.85, 0.55)
	add_child(light)
	light.global_position = muzzle_pos
	var flash := _voxel(Vector3(0.22, 0.22, 0.22), Color(1.0, 0.82, 0.45), "MuzzleFlash")
	add_child(flash)
	flash.global_position = muzzle_pos
	var tw := create_tween()
	tw.tween_property(light, "light_energy", 0.0, FLASH_LIFE)
	tw.tween_property(flash.material_override, "albedo_color", Color(1.0, 0.82, 0.45, 0.0), FLASH_LIFE)
	tw.tween_callback(func() -> void:
		if is_instance_valid(light):
			light.free()
		if is_instance_valid(flash):
			flash.free())


## 弹道曳光：从 from 到 to 拉一条细亮条，快速淡出，模拟子弹飞行轨迹。
func tracer(from: Vector3, to: Vector3) -> void:
	if not is_inside_tree() or from == to:
		return
	var dir := (to - from)
	var len := dir.length()
	if len < 0.01:
		return
	dir = dir.normalized()
	var mid := from + dir * (len * 0.5)
	# 构建沿方向的正交基（盒体局部 +Z 对齐飞行方向）。
	var up := Vector3.UP
	if absf(dir.y) > 0.99:
		up = Vector3(0.0, 0.0, 1.0)
	var right := dir.cross(up).normalized()
	var real_up := right.cross(dir).normalized()
	var basis := Basis(right, real_up, dir)

	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.05, 0.05, len)
	var inst := MeshInstance3D.new()
	inst.name = "Tracer"
	inst.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.95, 0.7, 1.0)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.9, 0.6)
	mat.emission_energy_multiplier = 2.0
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	inst.material_override = mat
	add_child(inst)
	inst.global_transform = Transform3D(basis, mid)

	var tw := create_tween()
	tw.tween_property(mat, "albedo_color", Color(1.0, 0.95, 0.7, 0.0), TRACER_LIFE)
	tw.tween_callback(func() -> void:
		if is_instance_valid(inst):
			inst.free())


## 命中火花 / 环境冲击：在 hit_pos 处炸出若干像素块碎片并淡出。
## big 为真时（重炮/溅射）碎片更多、更亮。
func impact(hit_pos: Vector3, normal: Vector3, big: bool = false) -> void:
	if not is_inside_tree():
		return
	var count := IMPACT_SHARDS * 2 if big else IMPACT_SHARDS
	var speed := IMPACT_SPEED * (1.6 if big else 1.0)
	var n := normal if normal.length_squared() > 0.001 else Vector3.UP
	n = n.normalized()
	for i in count:
		var shard := _voxel(Vector3(0.12, 0.12, 0.12),
			Color(1.0, 0.75, 0.35, 1.0), "ImpactShard%d" % i)
		add_child(shard)
		shard.global_position = hit_pos
		# 以法线为主方向 + 随机偏散。
		var dir := (n + Vector3(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0),
			randf_range(-1.0, 1.0))).normalized()
		var dest := hit_pos + dir * (speed * IMPACT_LIFE * randf_range(0.5, 1.0))
		var mat: StandardMaterial3D = shard.material_override
		var tw := create_tween()
		tw.tween_property(shard, "global_position", dest, IMPACT_LIFE)
		tw.tween_property(mat, "albedo_color", Color(1.0, 0.75, 0.35, 0.0), IMPACT_LIFE)
		tw.tween_callback(func() -> void:
			if is_instance_valid(shard):
				shard.free())


## 创建纯色像素块（BoxMesh），用于火花与枪口闪光。
func _voxel(size: Vector3, color: Color, name: String) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var inst := MeshInstance3D.new()
	inst.name = name
	inst.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.6
	mat.metallic = 0.2
	inst.material_override = mat
	return inst
