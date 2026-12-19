## run_world_tests.gd
## 体素世界 headless 测试（第 1 路）。
## 验证确定性生成、出生点、网格/碰撞、球形破坏、主机/客户端权限边界与局部重建。
extends Node

var _world: VoxelWorld = null
var _failures: Array = []
var _build_ms: int = 0


func _ready() -> void:
	var t0 := Time.get_ticks_msec()
	_world = load("res://src/world/voxel_world.tscn").instantiate()
	add_child(_world)
	_build_ms = int(Time.get_ticks_msec() - t0)
	await get_tree().process_frame
	await get_tree().process_frame
	_test_build()
	_test_spawn_points()
	_test_mesh_collision()
	_test_impact_host_only()
	_test_impact_remote_client()
	_test_set_block()
	_test_determinism()
	if _failures.is_empty():
		print("[world] 全部体素世界测试通过（构建耗时 %d ms）。" % _build_ms)
		get_tree().quit(0)
	else:
		print("[world] 测试失败，共 %d 项：" % _failures.size())
		for f in _failures:
			print("  - %s" % f)
		get_tree().quit(1)


func _test_build() -> void:
	_check(_world.is_built(), "世界应完成初始构建")
	_check(_world.get_chunk_count() == 6 * 3 * 6, "区块数应为 6×3×6=108，实际 %d" % _world.get_chunk_count())
	_check(_world.is_in_group("voxel_world"), "世界根节点应在组 voxel_world")
	# 地形碰撞体应位于层 1 且组 voxel_terrain。
	var chunk := _world.get_chunk(0, 0, 0)
	_check(chunk != null and chunk.body != null, "应能取得区块及其碰撞体")
	if chunk != null and chunk.body != null:
		_check(chunk.body.collision_layer == 1, "地形碰撞体应位于物理层 1")
		_check(chunk.body.is_in_group("voxel_terrain"), "地形碰撞体应在组 voxel_terrain")
	_check(_world.get_height_at(48.0, 48.0) >= 4.0, "中央台地高度应可站立")


func _test_spawn_points() -> void:
	var players := _world.get_player_spawn_points(4)
	_check(players.size() >= 4, "应至少返回 4 个玩家出生点，实际 %d" % players.size())
	if players.size() >= 4:
		var last := Vector3(-1e9, 0.0, -1e9)
		for t in players:
			_check(t.basis == Transform3D().basis, "玩家出生点应为 Y 朝上的单位基")
			_check(t.origin.y >= 0.0, "玩家出生点 Y 应非负")
			# 脚底贴地：脚下一格应为实心。
			var bx := int(floor(t.origin.x))
			var by := int(floor(t.origin.y)) - 1
			var bz := int(floor(t.origin.z))
			_check(_world.is_solid(bx, by, bz), "玩家出生点脚下应为实心地形")
			var min_sep := 4.0
			_check(t.origin.distance_to(last) >= min_sep or last.x < -1e8, "玩家出生点之间应保持间隔")
			last = t.origin
	var enemies := _world.get_enemy_spawn_points()
	_check(enemies.size() >= 8, "应至少返回 8 个敌人出生点，实际 %d" % enemies.size())
	for p in enemies:
		var ex := int(floor(p.x))
		var ey := int(floor(p.y))
		var ez := int(floor(p.z))
		_check(_world.is_solid(ex, ey, ez), "敌人出生点应位于实心地形上")
		_check(ex >= 2 and ex < 94 and ez >= 2 and ez < 94, "敌人出生点应远离边界墙")


func _test_mesh_collision() -> void:
	var chunk := _world.get_chunk(2, 1, 2)
	_check(chunk != null, "中央区块应存在")
	if chunk != null:
		_check(chunk.mesh_inst != null and chunk.mesh_inst.mesh != null, "区块应有网格")
		if chunk.mesh_inst != null and chunk.mesh_inst.mesh != null:
			_check(chunk.mesh_inst.mesh.get_surface_count() > 0, "中央区块网格应含表面")
		_check(chunk.body != null and chunk.body.get_node_or_null("CollisionShape") != null, "区块应有碰撞形状")


func _test_impact_host_only() -> void:
	# 无 peer 时视为主机，调用应挖出坑洞。
	var center := Vector3(48.0, 15.0, 48.0)
	var before := _world.get_block(48, 15, 48)
	_world.apply_impact_damage(center, 2.0)
	var after := _world.get_block(48, 15, 48)
	_check(before, "测试前目标方块应为实心")
	_check(not after, "主机调用 apply_impact_damage 应挖掉目标方块")
	# 边界墙不可破坏。
	var wall_before := _world.get_block(1, 10, 48)
	_world.apply_impact_damage(Vector3(1.0, 10.0, 48.0), 2.0)
	_check(_world.get_block(1, 10, 48), "边界墙方块不应被破坏")
	# 半径夹紧：0.1 应等价于 0.5，至少挖掉中心方块。
	var c2 := Vector3(44.0, 14.0, 44.0)
	var before2 := _world.get_block(44, 14, 44)
	_world.apply_impact_damage(c2, 0.1)
	_check(before2, "半径夹紧测试前目标应为实心")
	_check(not _world.get_block(44, 14, 44), "极小半径应被夹到 0.5 并挖掉中心方块")


func _test_impact_remote_client() -> void:
	# 模拟客户端：直接调用 apply_impact_remote 应本地应用。
	# 选点刻意远离前面已挖的坑，避免测试顺序耦合。
	var center := Vector3(60.0, 16.0, 60.0)
	var before := _world.get_block(60, 16, 60)
	_world.apply_impact_remote(center, 1.5)
	_check(before, "远程破坏测试前目标应为实心")
	_check(not _world.get_block(60, 16, 60), "apply_impact_remote 应在客户端本地挖洞")


func _test_set_block() -> void:
	# 选点同上，避开前面测试的破坏范围。
	var x := 62
	var y := 15
	var z := 62
	var was := _world.get_block(x, y, z)
	_world.set_block(x, y, z, false)
	_check(not _world.get_block(x, y, z), "set_block(false) 应清除方块")
	_world.set_block(x, y, z, true)
	_check(_world.get_block(x, y, z), "set_block(true) 应恢复方块")
	_check(was == _world.get_block(x, y, z), "恢复后应与初始状态一致")


func _test_determinism() -> void:
	# 生成第二个世界，比较占用校验和，验证确定性。
	var other: VoxelWorld = load("res://src/world/voxel_world.tscn").instantiate()
	add_child(other)
	await get_tree().process_frame
	await get_tree().process_frame
	var same := _world.compute_checksum() == other.compute_checksum()
	_check(same, "两个实例的地形校验和应一致（确定性生成）")
	other.queue_free()


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)
