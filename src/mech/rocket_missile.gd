## rocket_missile.gd
## 肩部火箭炮发射的追踪导弹（第 2 路拥有）。
##
## 弹道：发射后先向斜上方爬升（顶点带少量随机水平偏移 → 随机弹道），
## 随后加速俯冲向下击中目标；飞行途中持续喷出尾气，命中时触发爆炸回调。
## 仅主机调用 on_impact 结算伤害；客户端只做视觉（visual_only）。

class_name RocketMissile

extends Node3D

## 起点 / 目标点 / 目标节点。
var from_pos := Vector3.ZERO
var target_point := Vector3.ZERO
var target_obj: Object = null
## 发射延迟、爬升时间、俯冲时间、顶点。
var delay := 0.0
var rise_time := 0.36
var dive_time := 0.95
var apex := Vector3.ZERO
## 伤害 / 溅射（命中时通过回调交给主机结算）。
var damage := 0.0
var splash := 0.0
## 仅视觉（客户端）。
var visual_only := false
## 命中回调：on_impact(pos: Vector3, target: Object, damage: float, splash: float)
var on_impact: Callable = Callable()

var _t := 0.0
var _puff_acc := 0.0
var _done := false


## 初始化导弹：from 起点、to 目标点、target 目标节点（可为 null）。
func setup(from: Vector3, to: Vector3, target: Object, delay_sec: float,
		p_damage: float, p_splash: float, callback: Callable,
		p_visual_only: bool) -> void:
	from_pos = from
	target_point = to
	target_obj = target
	delay = delay_sec
	damage = p_damage
	splash = p_splash
	on_impact = callback
	visual_only = p_visual_only
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	# 先上飞：顶点在起点上方，并带少量随机水平偏移（随机弹道）。
	apex = from + Vector3(rng.randf_range(-3.0, 3.0), rng.randf_range(6.0, 10.0),
		rng.randf_range(-3.0, 3.0))
	rise_time = rng.randf_range(0.30, 0.42)
	dive_time = rng.randf_range(0.80, 1.15)
	global_position = from
	add_to_group("rocket_missile")
	_build_visual()


## 导弹本体（发光小弹体 + 尾焰光）。
func _build_visual() -> void:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.72, 0.32)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.68, 0.28)
	mat.emission_energy_multiplier = 3.0
	var body := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(0.16, 0.16, 0.62)
	body.mesh = box
	body.material_override = mat
	add_child(body)
	var light := OmniLight3D.new()
	light.light_energy = 1.5
	light.light_color = Color(1.0, 0.68, 0.32)
	add_child(light)


func _process(delta: float) -> void:
	if _done:
		return
	_t += delta
	if _t < delay:
		return
	var tt := _t - delay
	if tt < rise_time:
		# 爬升：先快后慢。
		var k := clampf(tt / rise_time, 0.0, 1.0)
		global_position = from_pos.lerp(apex, sqrt(k))
	else:
		# 俯冲：先慢后快地加速落向目标（目标移动时持续追踪）。
		var k2 := clampf((tt - rise_time) / dive_time, 0.0, 1.0)
		var tp := target_point
		if target_obj != null and is_instance_valid(target_obj) and target_obj is Node3D:
			tp = (target_obj as Node3D).global_position
		global_position = apex.lerp(tp, k2 * k2)
		if k2 >= 1.0:
			_explode()
			return
	# 尾气：沿途喷出逐渐淡出的烟团。
	_puff_acc += delta
	if _puff_acc >= 0.03:
		_puff_acc = 0.0
		_spawn_puff()


## 喷出一团尾气（挂在父节点上，逐渐淡出后释放）。
func _spawn_puff() -> void:
	var parent := get_parent()
	if parent == null:
		return
	var puff := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.14, 0.14, 0.14)
	puff.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.82, 0.82, 0.86, 0.75)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	puff.material_override = mat
	parent.add_child(puff)
	puff.global_position = global_position + Vector3(randf_range(-0.12, 0.12),
		randf_range(-0.12, 0.12), randf_range(-0.12, 0.12))
	puff.scale = Vector3.ONE * randf_range(0.8, 1.4)
	var tw := puff.create_tween()
	tw.tween_property(mat, "albedo_color", Color(0.82, 0.82, 0.86, 0.0), 0.5)
	tw.tween_callback(func() -> void:
		if is_instance_valid(puff):
			puff.free())


## 命中：主机回调结算伤害并播放爆炸，然后释放。
func _explode() -> void:
	_done = true
	if not visual_only and on_impact.is_valid():
		on_impact.call(global_position, target_obj, damage, splash)
	queue_free()
