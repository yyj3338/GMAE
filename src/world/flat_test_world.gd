## flat_test_world.gd
## 超平坦测试地图（世界契约的测试变体，第 1 路）。
##
## 与 VoxelWorld 共用占用表、出生点与破坏接口契约，但地形高度场覆盖为常数，
## 得到一整片平整地面，用于在可预测的平地上验证机甲移动、战斗与地形破坏。
##
## 视觉：方形混凝土场地 + 均匀网格伸缩缝 + 低矮边界墙 + 蓝天白云。
## 碰撞：不用逐区块的 ConcavePolygonShape3D（CharacterBody3D 的胶囊在凹面体上
## move_and_slide 会卡死、不设 on_floor），改为一整块凸面体 BoxShape3D 地面。
extends VoxelWorld
class_name FlatTestWorld

## 超平坦地表高度（方块层索引）。地表可行走面 = FLAT_HEIGHT + 1。
const FLAT_HEIGHT := 4
## 伸缩缝网格间距（米）。
const GRID_STEP := 8.0
## 边界墙高度 / 厚度（米）。
const WALL_HEIGHT := 3.0
const WALL_THICK := 1.0

## 混凝土 / 伸缩缝 / 边界墙配色。
const COL_CONCRETE := Color(0.58, 0.60, 0.62)
const COL_JOINT := Color(0.22, 0.23, 0.25)
const COL_WALL := Color(0.50, 0.52, 0.54)
## 云朵配色。
const COL_CLOUD := Color(0.96, 0.97, 0.99)
## 天空配色。
const COL_SKY_TOP := Color(0.20, 0.46, 0.84)
const COL_SKY_HORIZON := Color(0.66, 0.81, 0.95)


## 覆盖高度场：整片平地，无起伏，无台地。
func _surface_height(_x: int, _z: int) -> int:
	return FLAT_HEIGHT


## 混凝土地面材质（覆盖父类的纯白顶点色材质）。
func _create_material() -> void:
	terrain_material = StandardMaterial3D.new()
	terrain_material.albedo_color = COL_CONCRETE
	terrain_material.roughness = 0.95
	terrain_material.metallic = 0.0


## 蓝天白云环境（覆盖父类的深色背景）。
func _setup_environment() -> void:
	var env := Environment.new()
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = COL_SKY_TOP
	sky_mat.sky_horizon_color = COL_SKY_HORIZON
	sky_mat.sky_curve = 0.15
	sky_mat.ground_bottom_color = Color(0.30, 0.32, 0.34)
	sky_mat.ground_horizon_color = Color(0.60, 0.66, 0.72)
	sky_mat.sun_angle_max = 30.0
	sky_mat.sun_curve = 0.1
	sky.sky_material = sky_mat
	env.sky = sky
	env.background_mode = Environment.BG_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.85
	env.ambient_light_sky_contribution = 1.0
	env.fog_enabled = true
	env.fog_light_color = Color(0.72, 0.82, 0.93)
	env.fog_light_energy = 0.6
	env.fog_density = 0.0025
	var world_env := WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	world_env.environment = env
	add_child(world_env)
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-48.0, -35.0, 0.0)
	sun.light_energy = 1.25
	sun.light_color = Color(1.0, 0.97, 0.9)
	sun.shadow_enabled = true
	add_child(sun)
	_create_clouds()


## 构建超平坦地面：混凝土方块 + 伸缩缝网格 + 边界墙 + 凸面体碰撞。
func _build_all_chunks() -> void:
	var top_y := float(FLAT_HEIGHT) + 1.0
	var center := Vector3(SIZE_X / 2.0, top_y * 0.5, SIZE_Z / 2.0)

	# 凸面体碰撞：整块地面，CharacterBody3D 在其上可可靠落地与滑动。
	var body := StaticBody3D.new()
	body.name = "Terrain"
	body.collision_layer = 1
	body.collision_mask = 0
	body.add_to_group(GROUP_TERRAIN)
	add_child(body)
	var shape := CollisionShape3D.new()
	shape.name = "CollisionShape"
	var box := BoxShape3D.new()
	box.size = Vector3(float(SIZE_X), top_y, float(SIZE_Z))
	shape.shape = box
	shape.position = center
	body.add_child(shape)

	# 视觉：混凝土地面，顶面即地表可行走面。
	var mesh_inst := MeshInstance3D.new()
	mesh_inst.name = "Mesh"
	var box_mesh := BoxMesh.new()
	box_mesh.size = Vector3(float(SIZE_X), top_y, float(SIZE_Z))
	mesh_inst.mesh = box_mesh
	mesh_inst.position = center
	mesh_inst.material_override = terrain_material
	add_child(mesh_inst)

	# 均匀网格伸缩缝（略高于地表，避免与地面 z-fighting）。
	_add_grid_joints(top_y)
	# 低矮边界墙（防止测试时走出场地）。
	_add_boundary_walls(top_y)

	print("[FlatTestWorld] 混凝土超平坦地面构建完成：%dx%d，顶面 y=%.1f，伸缩缝间距 %.0fm" % [
		SIZE_X, SIZE_Z, top_y, GRID_STEP])


## 在地表上铺一层均匀网格伸缩缝（沿 X / Z 每 GRID_STEP 米一条深色细缝）。
func _add_grid_joints(top_y: float) -> void:
	var joint_mat := StandardMaterial3D.new()
	joint_mat.albedo_color = COL_JOINT
	joint_mat.roughness = 0.9
	var y := top_y + 0.012
	var step := int(GRID_STEP)
	for x in range(step, SIZE_X, step):
		_add_box_mesh(Vector3(float(x), y, SIZE_Z * 0.5),
			Vector3(0.14, 0.02, float(SIZE_Z)), joint_mat, "JointX%d" % x)
	for z in range(step, SIZE_Z, step):
		_add_box_mesh(Vector3(SIZE_X * 0.5, y, float(z)),
			Vector3(float(SIZE_X), 0.02, 0.14), joint_mat, "JointZ%d" % z)


## 沿场地四周加低矮混凝土墙（网格 + 碰撞）。
func _add_boundary_walls(top_y: float) -> void:
	var wall_mat := StandardMaterial3D.new()
	wall_mat.albedo_color = COL_WALL
	wall_mat.roughness = 0.95
	var wall_cy := top_y + WALL_HEIGHT * 0.5
	# 北 / 南墙（沿 X 方向）。
	for z in [WALL_THICK * 0.5, float(SIZE_Z) - WALL_THICK * 0.5]:
		var pos := Vector3(SIZE_X * 0.5, wall_cy, z)
		var size := Vector3(float(SIZE_X), WALL_HEIGHT, WALL_THICK)
		_add_box_mesh(pos, size, wall_mat, "WallNS")
		_add_box_collider(pos, size)
	# 西 / 东墙（沿 Z 方向）。
	for x in [WALL_THICK * 0.5, float(SIZE_X) - WALL_THICK * 0.5]:
		var pos := Vector3(x, wall_cy, SIZE_Z * 0.5)
		var size := Vector3(WALL_THICK, WALL_HEIGHT, float(SIZE_Z))
		_add_box_mesh(pos, size, wall_mat, "WallEW")
		_add_box_collider(pos, size)


## 添加一个盒体网格节点。
func _add_box_mesh(pos: Vector3, size: Vector3, mat: Material, name: String) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var inst := MeshInstance3D.new()
	inst.name = name
	inst.mesh = mesh
	inst.position = pos
	inst.material_override = mat
	add_child(inst)
	return inst


## 添加一个盒体静态碰撞体（地形层）。
func _add_box_collider(pos: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	add_child(body)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	body.position = pos


## 生成若干扁平云团（不依赖贴图，固定随机种子保证确定性）。
func _create_clouds() -> void:
	var cloud_mat := StandardMaterial3D.new()
	cloud_mat.albedo_color = COL_CLOUD
	cloud_mat.roughness = 1.0
	cloud_mat.metallic = 0.0
	var clouds := Node3D.new()
	clouds.name = "Clouds"
	add_child(clouds)
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261220
	for c in 12:
		var cx := rng.randf_range(-60.0, 156.0)
		var cz := rng.randf_range(-60.0, 156.0)
		var cy := rng.randf_range(46.0, 66.0)
		for p in 4:
			var cloud := MeshInstance3D.new()
			var sphere := SphereMesh.new()
			sphere.radius = 1.0
			sphere.height = 2.0
			var sx := rng.randf_range(9.0, 20.0)
			var sy := rng.randf_range(2.2, 4.0)
			var sz := rng.randf_range(7.0, 15.0)
			cloud.scale = Vector3(sx, sy, sz)
			cloud.position = Vector3(
				cx + rng.randf_range(-12.0, 12.0),
				cy + rng.randf_range(-1.5, 1.5),
				cz + rng.randf_range(-10.0, 10.0))
			cloud.mesh = sphere
			cloud.material_override = cloud_mat
			clouds.add_child(cloud)
