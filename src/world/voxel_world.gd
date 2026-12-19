## voxel_world.gd
## GMAE 体素世界（第 1 路拥有）。
## 96×48×96、1m 方块、16×16×16 区块、固定种子 20261219。
## 所有端用同一确定性算法生成基础地形；主机的球形破坏通过 RPC 同步给客户端。
## 只实现地形、网格、碰撞、破坏与出生点，不含任何玩法逻辑。
extends Node3D
class_name VoxelWorld

## 世界尺寸（单位：方块）。
const SIZE_X := 96
const SIZE_Y := 48
const SIZE_Z := 96
## 区块边长（16×16×16）。
const CHUNK := 16
## 固定生成种子，四台电脑必须一致。
const SEED := 20261219
## 飞行高度上限（世界 Y 约 38m，且高于最高地形 12m 以上）。
const FLY_LIMIT := 38.0
## 世界根节点与地形碰撞体组名（与共享契约一致）。
const GROUP_WORLD := "voxel_world"
const GROUP_TERRAIN := "voxel_terrain"

## 地形纯色材质（由代码生成，无外部贴图）。
var terrain_material: StandardMaterial3D
## 方块占用表：1 = 实心，0 = 空。索引 (y * SIZE_Z + z) * SIZE_X + x。
var _occupancy: PackedByteArray
## 区块表：key = Vector3i(cx, cy, cz)，value = VoxelChunk。
var _chunks: Dictionary = {}
## 是否已完成初始构建。
var _built := false


## 主机判定：有 peer 时用多玩家权威，无 peer（单人/测试）时视为主机。
func _is_host_authority() -> bool:
	if get_multiplayer().get_peers().size() == 0:
		return true
	return is_multiplayer_authority()


## 是否已完成初始构建（公开）。
func is_built() -> bool:
	return _built


func _ready() -> void:
	add_to_group(GROUP_WORLD)
	_setup_environment()
	_create_material()
	_occupancy = PackedByteArray()
	_occupancy.resize(SIZE_X * SIZE_Y * SIZE_Z)
	var t0 := Time.get_ticks_msec()
	_prepare_occupancy()
	_build_all_chunks()
	_built = true
	print("[VoxelWorld] 构建完成：%dx%dx%d，区块 %d，耗时 %d ms" % [
		SIZE_X, SIZE_Y, SIZE_Z, _chunks.size(), int(Time.get_ticks_msec() - t0),
	])


## 程序化环境：天空渐变 + 雾 + 方向光 + 半球光。不使用任何贴图。
func _setup_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.12, 0.16, 0.24)
	env.sky_type = Environment.SKY_RADIAL_GRADIENT
	env.sky_top_color = Color(0.08, 0.13, 0.30)
	env.sky_horizon_color = Color(0.42, 0.52, 0.70)
	env.sky_equator_color = Color(0.28, 0.38, 0.55)
	env.sky_pole_color = Color(0.07, 0.11, 0.24)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY_COLOR
	env.ambient_light_color = Color(0.55, 0.62, 0.75)
	env.ambient_light_energy = 0.7
	env.fog_enabled = true
	env.fog_color = Color(0.62, 0.70, 0.82)
	env.fog_light_color = Color(0.75, 0.82, 0.95)
	env.fog_light_energy = 0.6
	env.fog_density = 0.012
	var world_env := WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	world_env.environment = env
	add_child(world_env)
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.transform = Transform3D().looking_at(Vector3(0.0, -1.0, 0.2), Vector3.UP)
	sun.light_energy = 1.1
	sun.light_color = Color(1.0, 0.97, 0.92)
	sun.shadow_enabled = false
	add_child(sun)
	var hemi := HemisphereLight3D.new()
	hemi.name = "HemisphereLight"
	hemi.light_energy = 0.55
	hemi.sky_color = Color(0.55, 0.64, 0.80)
	hemi.ground_color = Color(0.30, 0.26, 0.20)
	add_child(hemi)


func _create_material() -> void:
	terrain_material = StandardMaterial3D.new()
	terrain_material.albedo = Color(1.0, 1.0, 1.0)
	terrain_material.vertex_color_use_as_albedo = true
	terrain_material.vertex_color_mix = 1.0
	terrain_material.roughness = 1.0
	terrain_material.metalness = 0.0


## 确定性占用表填充：高度场 + 中央出生台地 + 边界墙 + 底层基岩。
func _prepare_occupancy() -> void:
	for x in range(SIZE_X):
		for z in range(SIZE_Z):
			var height := _surface_height(x, z)
			for y in range(SIZE_Y):
				if y <= height or _is_boundary(x, z) or y <= 0:
					_set_occupancy(x, y, z, true)


func _is_boundary(x: int, z: int) -> bool:
	return x <= 1 or x >= SIZE_X - 2 or z <= 1 or z >= SIZE_Z - 2


## 地形高度场：分形值噪声 + 中央平坦台地。确定性、与帧率/时间无关。
func _surface_height(x: int, z: int) -> int:
	var n := _fbm(float(x), float(z))
	var h := 13.0 + n * 7.0
	var center := Vector2(47.5, 47.5)
	var dist := Vector2(float(x) + 0.5, float(z) + 0.5).distance_to(center)
	var plateau := smoothstep(18.0, 8.0, dist)
	h = lerp(h, 17.0, plateau)
	return clampi(int(floor(h)), 4, 26)


## 2D 整数哈希，返回 [0, 0x7fffffff]。种子 20261219 参与哈希，保证确定性。
func _hash2(ix: int, iz: int) -> int:
	var h := (ix * 374761393 + iz * 668265263) ^ SEED
	h = (h ^ (h >> 13)) * 1274126177
	h = h ^ (h >> 16)
	return h & 0x7fffffff


## 平滑插值。
func _smooth(t: float) -> float:
	return t * t * (3.0 - 2.0 * t)


## 二维值噪声，输出 [0, 1]。
func _value_noise(px: float, pz: float) -> float:
	var x0 := floori(px)
	var z0 := floori(pz)
	var xf := px - float(x0)
	var zf := pz - float(z0)
	var sx := _smooth(xf)
	var sz := _smooth(zf)
	var v00 := _hash2(x0, z0) / float(0x7fffffff)
	var v10 := _hash2(x0 + 1, z0) / float(0x7fffffff)
	var v01 := _hash2(x0, z0 + 1) / float(0x7fffffff)
	var v11 := _hash2(x0 + 1, z0 + 1) / float(0x7fffffff)
	return lerp(lerp(v00, v10, sx), lerp(v01, v11, sx), sz)


## 分形布朗运动，输出 [0, 1]。
func _fbm(px: float, pz: float) -> float:
	var total := 0.0
	var amp := 1.0
	var freq := 1.0
	var max_sum := 0.0
	for i in 4:
		total += _value_noise(px * freq, pz * freq) * amp
		max_sum += amp
		amp *= 0.5
		freq *= 2.0
	return total / max_sum


## 创建并构建全部区块。
func _build_all_chunks() -> void:
	for cx in range(SIZE_X / CHUNK):
		for cy in range(SIZE_Y / CHUNK):
			for cz in range(SIZE_Z / CHUNK):
				_create_chunk(cx, cy, cz)


func _create_chunk(cx: int, cy: int, cz: int) -> void:
	var chunk := VoxelChunk.new()
	chunk.name = "chunk_%d_%d_%d" % [cx, cy, cz]
	chunk.cx = cx
	chunk.cy = cy
	chunk.cz = cz
	chunk.world = self
	add_child(chunk)
	_chunks[Vector3i(cx, cy, cz)] = chunk
	chunk.rebuild()


## 获取区块（可能为 null）。
func get_chunk(cx: int, cy: int, cz: int) -> VoxelChunk:
	return _chunks.get(Vector3i(cx, cy, cz), null)


## 重建指定区块集合（去重），用于破坏后局部更新。
func _rebuild_chunks(dirty: Dictionary) -> void:
	for key in dirty.keys():
		var chunk: VoxelChunk = _chunks.get(key, null)
		if chunk != null:
			chunk.rebuild()


## 索引计算。
func _index(x: int, y: int, z: int) -> int:
	return (y * SIZE_Z + z) * SIZE_X + x


func _set_occupancy(x: int, y: int, z: int, solid: bool) -> void:
	_occupancy.set_u8(_index(x, y, z), 1 if solid else 0)


## 读取方块是否实心。越界视为空。
func is_solid(x: int, y: int, z: int) -> bool:
	if x < 0 or x >= SIZE_X or y < 0 or y >= SIZE_Y or z < 0 or z >= SIZE_Z:
		return false
	return _occupancy.get_u8(_index(x, y, z)) == 1


## 公共方块查询（测试/调试用）。
func get_block(x: int, y: int, z: int) -> bool:
	return is_solid(x, y, z)


## 公共方块写入（测试/调试用）。主机上会同步给客户端。
func set_block(x: int, y: int, z: int, solid: bool) -> void:
	if x < 0 or x >= SIZE_X or y < 0 or y >= SIZE_Y or z < 0 or z >= SIZE_Z:
		return
	_set_occupancy(x, y, z, solid)
	_rebuild_chunk(Vector3i(x / CHUNK, y / CHUNK, z / CHUNK))
	if _is_host_authority() and get_multiplayer().get_peers().size() > 0:
		rpc("set_block_remote", x, y, z, solid)


## 客户端接收方块写入（不做主机校验）。
func set_block_remote(x: int, y: int, z: int, solid: bool) -> void:
	if x < 0 or x >= SIZE_X or y < 0 or y >= SIZE_Y or z < 0 or z >= SIZE_Z:
		return
	_set_occupancy(x, y, z, solid)
	_rebuild_chunk(Vector3i(x / CHUNK, y / CHUNK, z / CHUNK))


func _rebuild_chunk(key: Vector3i) -> void:
	var chunk: VoxelChunk = _chunks.get(key, null)
	if chunk != null:
		chunk.rebuild()


## 是否受保护（不可破坏）：边界墙与底层基岩。
func _is_protected(x: int, y: int, z: int) -> bool:
	return y <= 0 or _is_boundary(x, z)


## 契约接口：球形坑洞破坏。仅主机生效，客户端调用直接忽略。
func apply_impact_damage(global_pos: Vector3, radius: float) -> void:
	if not _is_host_authority():
		return
	var r := clamp(radius, 0.5, 3.0)
	var dirty := _carve(global_pos, r)
	_rebuild_chunks(dirty)
	if get_multiplayer().get_peers().size() > 0:
		rpc("apply_impact_remote", global_pos, r)


## 客户端接收破坏数据并本地应用。
func apply_impact_remote(global_pos: Vector3, radius: float) -> void:
	var r := clamp(radius, 0.5, 3.0)
	var dirty := _carve(global_pos, r)
	_rebuild_chunks(dirty)


## 球形挖空。返回受影响的区块 key 集合。
func _carve(center: Vector3, radius: float) -> Dictionary:
	var dirty := {}
	var min_x := clampi(int(floor(center.x - radius)), 0, SIZE_X - 1)
	var max_x := clampi(int(floor(center.x + radius)), 0, SIZE_X - 1)
	var min_y := clampi(int(floor(center.y - radius)), 0, SIZE_Y - 1)
	var max_y := clampi(int(floor(center.y + radius)), 0, SIZE_Y - 1)
	var min_z := clampi(int(floor(center.z - radius)), 0, SIZE_Z - 1)
	var max_z := clampi(int(floor(center.z + radius)), 0, SIZE_Z - 1)
	var r2 := radius * radius
	for x in range(min_x, max_x + 1):
		var dx := float(x) + 0.5 - center.x
		for y in range(min_y, max_y + 1):
			var dy := float(y) + 0.5 - center.y
			var dy2 := dy * dy
			for z in range(min_z, max_z + 1):
				var dz := float(z) + 0.5 - center.z
				if dx * dx + dy2 + dz * dz <= r2:
					if is_solid(x, y, z) and not _is_protected(x, y, z):
						_set_occupancy(x, y, z, false)
						dirty[Vector3i(x / CHUNK, y / CHUNK, z / CHUNK)] = true
	return dirty


## 契约接口：玩家出生点。返回至少 count 个地面 Transform3D，Y 朝上、脚底贴地、彼此间隔。
func get_player_spawn_points(count: int) -> Array:
	var candidates: Array = []
	var center := Vector2(47.5, 47.5)
	for gx in range(-2, 3):
		for gz in range(-2, 3):
			var x := 47.5 + float(gx) * 7.0
			var z := 47.5 + float(gz) * 7.0
			if Vector2(x, z).distance_to(center) <= 16.0:
				candidates.append(Vector2(x, z))
	var result: Array = []
	for i in range(min(count, candidates.size())):
		var p: Vector2 = candidates[i]
		var x := int(floor(p.x))
		var z := int(floor(p.y))
		var h := _surface_height(x, z)
		var transform := Transform3D()
		# 方块 (x, h, z) 占据 [h, h+1)，地表可行走面在 h+1，脚底贴地。
		transform.origin = Vector3(p.x, float(h) + 1.0, p.y)
		result.append(transform)
	return result


## 契约接口：敌人出生点。至少 8 个地面/可站立点，分布场地外围与中部。
func get_enemy_spawn_points() -> Array:
	var result: Array = []
	var ring := [30.0, 36.0, 22.0]
	var angles := [0.0, PI / 4, PI / 2, 3.0 * PI / 4, PI, 5.0 * PI / 4, 3.0 * PI / 2, 7.0 * PI / 4]
	for r in ring:
		for a in angles:
			var x := 47.5 + r * cos(a)
			var z := 47.5 + r * sin(a)
			if x < 4.0 or x > 91.0 or z < 4.0 or z > 91.0:
				continue
			var ix := int(floor(x))
			var iz := int(floor(z))
			if _is_boundary(ix, iz):
				continue
			var h := _surface_height(ix, iz)
			result.append(Vector3(x, float(h) + 1.0, z))
	return result


## 地形高度查询（公开，便于其他模块/测试使用）。返回可行走地表 Y。
func get_height_at(x: float, z: float) -> float:
	return float(_surface_height(int(floor(x)), int(floor(z)))) + 1.0


## 全图确定性校验和（测试用：验证不同实例生成一致地形）。
func compute_checksum() -> int:
	var hash := 0x811c9dc5
	for x in range(SIZE_X):
		for y in range(SIZE_Y):
			for z in range(SIZE_Z):
				var v := 1 if is_solid(x, y, z) else 0
				hash = (hash ^ (v * (x + 1) * (y + 1) * (z + 1))) * 16777619
	return hash


## 区块数量（测试用）。
func get_chunk_count() -> int:
	return _chunks.size()
