## run_mech_tests
## 第 2 路（机甲与驾驶舱）headless 综合测试。
##
## 覆盖：部件库加载、默认 ID、每槽≥2、非法 loadout 回退、属性随装配变化、
## 默认/重甲/高机动数值差异、左右臂武器数据、headless 生成机甲可加载且移动/飞行不报错、
## 主机射线命中 / 弱点倍率 / 弹药装填 / 地形冲击、死亡后 apply_damage 失效且输入禁用、
## GarageScreen 可 headless 实例化。
##
## 成功退出码 0，失败打印原因并 get_tree().quit(1)。

extends Node

var failures := 0
var checks := 0
## 事件计数（成员变量，避免 GDScript lambda 闭包捕获局部变量不回写）。
var _status_events := 0
var _died_events := 0
var _hit_cb_count := 0
## 测试地面（移动测试用，用后释放以免遮挡地形射线测试）。
var _floor: StaticBody3D = null

## 假世界，记录 apply_impact_damage 调用。
class FakeWorld extends Node:
	var impact_calls := []
	func apply_impact_damage(pos: Vector3, radius: float) -> void:
		impact_calls.append([pos, radius])
	func get_player_spawn_points(_n: int) -> Array:
		return [Vector3(0.0, 0.0, 0.0)]

## 假敌人：组 enemy / damageable，apply_damage 返回是否击杀。
class FakeEnemy extends StaticBody3D:
	var hp := 100.0
	var kills := 0
	func _ready() -> void:
		add_to_group("enemy")
		add_to_group("damageable")
	func apply_damage(amount: float, _hit_position: Vector3, _hit_normal: Vector3,
		_source_peer_id: int = 0, _is_weakpoint: bool = false) -> bool:
		hp -= amount
		if hp <= 0.0:
			kills += 1
			return true
		return false
	func get_damageable() -> Object:
		return self


## 假世界，按契约返回 Transform3D 出生点（测试 _fetch_spawn_points 的 Transform3D 支持）。
class TransformWorld extends Node:
	func get_player_spawn_points(_n: int) -> Array:
		var a := Transform3D()
		a.origin = Vector3(33.5, 18.0, 40.5)
		var b := Transform3D()
		b.origin = Vector3(30.0, 17.0, 42.0)
		return [a, b]


## 假 net，只暴露契约方法（没有 get_unique_id），用于本地玩家 id / 所有权测试。
class FakeNet extends Node:
	signal peer_left(peer_id: int)
	var _local_id := 1
	var _players: Array = []
	func set_local_id(id: int) -> void:
		_local_id = id
	func get_local_id() -> int:
		return _local_id
	func get_players() -> Array:
		return _players
	func set_loadout(_loadout: Dictionary) -> void:
		pass


func _ready() -> void:
	await run_all()


func run_all() -> void:
	_test_part_library()
	_test_loadout_validation_and_stats()
	_test_weapon_data()
	await _test_mech_load_and_move()
	await _test_damage_and_death()
	await _test_weapon_shots()
	await _test_transform_spawn_points()
	await _test_local_peer_ownership()
	await _test_garage()
	_test_shoulder_and_aim()
	if failures > 0:
		print("MECH_TESTS_FAIL=", failures)
		get_tree().quit(1)
	else:
		print("MECH_TESTS_OK checks=%d" % checks)
		get_tree().quit(0)


## 检查并记录结果。
func _check(cond: bool, name: String) -> void:
	checks += 1
	if cond:
		print("  PASS ", name)
	else:
		print("  FAIL ", name)
		failures += 1


## ---- 部件库 ----
func _test_part_library() -> void:
	print("[part_library]")
	var parts := PartLibrary.load_parts()
	_check(parts.size() == 15, "load 15 parts")
	for slot in PartLibrary.SLOTS:
		var list: Array = PartLibrary.get_slot_parts(slot)
		_check(list.size() >= 2, "slot %s has >= 2 parts" % slot)
	var def: Dictionary = PartLibrary.get_default_loadout()
	_check(def.size() == 7, "default loadout has 7 slots")
	for slot in PartLibrary.SLOTS:
		_check(PartLibrary.get_part(def[slot]) != null, "default id valid for %s" % slot)
	_check(PartLibrary.get_part("torso_ranger") != null, "default torso exists")
	_check(PartLibrary.get_part("arm_autocannon") != null, "default arm exists")
	# 机体预设（含蓝白高达新机体）。
	var frames: Array = FrameLibrary.get_frames()
	_check(frames.size() >= 3, "frame presets >= 3")
	var gundam := FrameLibrary.get_frame("gundam")
	_check(not gundam.is_empty(), "gundam frame exists")
	var g_loadout: Dictionary = gundam.get("loadout", {})
	_check(PartLibrary.validate_loadout(g_loadout) == g_loadout, "gundam loadout valid")
	var g_body: Node3D = MechVisual.build_mech(g_loadout, {})
	_check(g_body.get_node_or_null("Antenna") != null, "gundam body has antenna")
	_check(g_body.get_node_or_null("ChestGlow") != null, "gundam chest glow")
	_check(g_body.get_node_or_null("HammerHead") != null, "gundam back hammer")
	_check(g_body.get_node_or_null("Eye") != null, "gundam glowing eyes")
	g_body.free()
	var g_stats: Dictionary = PartLibrary.compute_stats(g_loadout)
	_check(str(g_stats.get("left_weapon", {}).get("weapon_name", "")) == "光束步枪",
		"gundam left weapon is beam rifle")
	_check(str(g_stats.get("right_weapon", {}).get("weapon_name", "")) == "光束步枪",
		"gundam right weapon is beam rifle")


## ---- 非法 loadout 回退与属性 ----
func _test_loadout_validation_and_stats() -> void:
	print("[loadout_stats]")
	var bad := {
		"torso": "not_a_part", "left_arm": "arm_cannon", "right_arm": "arm_cannon",
		"legs": "legs_racer", "backpack": "pack_ammo",
	}
	var fixed: Dictionary = PartLibrary.validate_loadout(bad)
	_check(fixed["torso"] == "torso_ranger", "illegal torso falls back to default")
	_check(fixed["left_arm"] == "arm_cannon", "legal arm kept")

	var def_stats: Dictionary = PartLibrary.compute_stats(PartLibrary.get_default_loadout())
	var heavy_loadout := {
		"torso": "torso_bulwark", "left_arm": "arm_cannon", "right_arm": "arm_cannon",
		"legs": "legs_biped", "backpack": "pack_thruster",
	}
	var hm_loadout := {
		"torso": "torso_ranger", "left_arm": "arm_autocannon", "right_arm": "arm_autocannon",
		"legs": "legs_racer", "backpack": "pack_thruster",
	}
	var heavy_stats: Dictionary = PartLibrary.compute_stats(heavy_loadout)
	var hm_stats: Dictionary = PartLibrary.compute_stats(hm_loadout)
	_check(float(heavy_stats.get("armor_max", 0.0)) > float(def_stats.get("armor_max", 0.0)),
		"heavy armor > default armor")
	_check(float(hm_stats.get("walk_speed", 0.0)) > float(def_stats.get("walk_speed", 0.0)),
		"high-mobility walk > default walk")
	_check(float(hm_stats.get("jump_velocity", 0.0)) > float(def_stats.get("jump_velocity", 0.0)),
		"high-mobility jump > default jump")
	_check(float(heavy_stats.get("armor_max", 0.0)) != float(hm_stats.get("armor_max", 0.0)),
		"heavy and high-mobility armor differ")


## ---- 左右臂武器数据 ----
func _test_weapon_data() -> void:
	print("[weapon_data]")
	var stats: Dictionary = PartLibrary.compute_stats(PartLibrary.get_default_loadout())
	var lw: Dictionary = stats.get("left_weapon", {})
	var rw: Dictionary = stats.get("right_weapon", {})
	_check(float(lw.get("damage", 0.0)) > 0.0, "left weapon damage > 0")
	_check(float(rw.get("damage", 0.0)) > 0.0, "right weapon damage > 0")
	_check(int(lw.get("mag_size", 0)) > 0, "left weapon mag > 0")
	_check(float(lw.get("fire_interval", 0.0)) > 0.0, "left weapon fire_interval > 0")
	_check(str(lw.get("weapon_name", "")) != "", "left weapon has name")


## ---- 机甲可加载、移动 / 飞行不报错 ----
func _test_mech_load_and_move() -> void:
	print("[mech_load_move]")
	# 地面。
	_floor = StaticBody3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(200.0, 0.2, 200.0)
	var col := CollisionShape3D.new()
	col.shape = shape
	col.position = Vector3(0.0, -0.1, 0.0)
	_floor.add_child(col)
	_floor.collision_layer = 1
	_floor.collision_mask = 0
	add_child(_floor)

	var fake_world := FakeWorld.new()
	add_child(fake_world)
	Game.world = fake_world

	Game.set_phase(Game.Phase.MISSION)
	var manager := preload("res://src/mech/mech_manager.tscn").instantiate()
	add_child(manager)
	await get_tree().create_timer(1.0).timeout

	_check(manager.mechs.size() == 1, "manager spawns one local mech")
	var mech: Mech = manager.mechs.get(1)
	if mech == null:
		print("  FAIL mech missing, abort move/flight")
		failures += 1
		return
	_check(mech.is_in_group("damageable"), "mech in damageable group")
	_check(mech.is_in_group("player_mech"), "mech in player_mech group")
	_check(mech.get_meta("peer_id", -1) == 1, "mech meta peer_id")
	_check(mech.armor_max > 0.0, "mech armor_max > 0")
	_check(mech.stats.get("walk_speed", 0.0) > 0.0, "mech has walk speed")

	# 让引擎物理落地。
	await get_tree().create_timer(0.4).timeout
	_check(mech.is_on_floor(), "mech rests on floor")
	_check(absf(mech.global_position.y) < 0.1, "mech feet at y~0")

	# 地面移动（带惯性：加速度逼近目标速度）。
	mech.set_flying(false)
	mech.set_wish(Vector2(0.0, -1.0))
	var start := mech.global_position
	for i in 60:
		mech._physics_process(0.016)
	var moved := mech.global_position - start
	_check(moved.z < -0.5, "mech moves forward (-Z)")

	# 长按空格起飞（消耗燃料），空中松开则下落。
	mech.global_position = Vector3(0.0, 0.0, 0.0)
	mech.velocity = Vector3.ZERO
	mech.fuel = mech.fuel_max
	mech.set_wish(Vector2.ZERO)
	mech.set_jump_held(true)
	var fstart := mech.global_position.y
	for i in 60:
		mech._physics_process(0.016)
	_check(mech.global_position.y - fstart > 0.5, "long-press jump lifts off")
	_check(mech.fuel < mech.fuel_max, "takeoff consumes fuel")
	_check(mech.flying, "airborne while flying")
	# 空中不回复燃料。
	var fuel_air := mech.fuel
	mech.set_jump_held(false)
	for i in 30:
		mech._physics_process(0.016)
	_check(mech.fuel <= fuel_air + 0.001, "fuel does not regenerate in the air")
	# 燃料耗尽后无法继续上升（下落）。
	mech.fuel = 0.0
	mech.velocity = Vector3.ZERO
	mech.global_position = Vector3(0.0, 6.0, 0.0)
	mech.set_jump_held(true)
	var y0 := mech.global_position.y
	for i in 20:
		mech._physics_process(0.016)
	_check(mech.global_position.y < y0, "no fuel -> falls instead of ascending")
	mech.set_jump_held(false)

	# 落地后燃料回复。
	mech.global_position = Vector3(0.0, 0.0, 0.0)
	mech.velocity = Vector3.ZERO
	mech.fuel = 0.0
	for i in 20:
		mech._physics_process(0.016)
	_check(mech.fuel > 0.0, "fuel regenerates after landing")

	# 更高重力：自由下落速度快速变大。
	mech.global_position = Vector3(0.0, 20.0, 0.0)
	mech.velocity = Vector3.ZERO
	mech.set_wish(Vector2.ZERO)
	for i in 30:
		mech._physics_process(0.016)
	_check(mech.velocity.y < -5.0, "higher gravity accelerates falling (vy=%.2f)" % mech.velocity.y)

	# 冲刺消耗 20 点燃料。
	mech.global_position = Vector3(0.0, 0.0, 0.0)
	mech.velocity = Vector3.ZERO
	mech.fuel = 100.0
	mech._dash_cooldown = 0.0
	mech.set_wish(Vector2(0.0, -1.0))
	mech.set_sprint(true)
	mech._physics_process(0.016)
	_check(mech.fuel <= 82.0 and mech.fuel >= 79.0,
		"dash consumes 20 fuel (fuel=%.1f)" % mech.fuel)
	_check(mech._dash_time > 0.0, "dash triggered")
	mech.set_sprint(false)
	mech.set_wish(Vector2.ZERO)

	manager.clear_all()
	_check(manager.mechs.size() == 0, "manager clears mechs")
	# 释放测试地面，避免遮挡后续地形射线测试。
	if _floor != null and is_instance_valid(_floor):
		_floor.free()
	_floor = null


## ---- 受击 / 死亡 ----
func _test_damage_and_death() -> void:
	print("[damage_death]")
	var mech = _make_mech(1)
	if mech == null:
		print("  FAIL mech missing")
		failures += 1
		return
	# 状态事件。
	_status_events = 0
	_died_events = 0
	var status_cb = func(_peer: int, _status: Dictionary) -> void:
		_status_events += 1
	var died_cb = func(_peer: int) -> void:
		_died_events += 1
	Game.player_status_changed.connect(status_cb)
	Game.player_died.connect(died_cb)

	var armor_max: float = mech.armor_max
	mech.apply_damage(10.0, Vector3.ZERO, Vector3.UP)
	_check(mech.armor == armor_max - 10.0, "armor reduced by damage")
	_check(mech.is_alive(), "still alive below lethal")

	# 用当前护甲 + 1 的伤害确保扣到 0 以下致死。
	mech.apply_damage(mech.armor + 1.0, Vector3.ZERO, Vector3.UP)
	_check(not mech.is_alive(), "dies when armor <= 0")
	_check(_died_events > 0, "player_died emitted on death")
	_check(_status_events > 0, "player_status_changed emitted")
	_check(not mech.can_receive_input(), "input disabled after death")
	_check(mech.apply_damage(10.0, Vector3.ZERO, Vector3.UP) == false,
		"apply_damage ineffective after death")
	Game.player_status_changed.disconnect(status_cb)
	Game.player_died.disconnect(died_cb)
	mech.free()


## ---- 武器射线 / 弱点 / 装填 / 地形 ----
func _test_weapon_shots() -> void:
	print("[weapon_shots]")
	var mech = _make_mech(2)
	if mech == null:
		print("  FAIL mech missing")
		failures += 1
		return
	var fake_world: FakeWorld = Game.world
	_hit_cb_count = 0
	var hit_cb = func(_peer: int, _weak: bool, _killed: bool, _pos: Vector3) -> void:
		_hit_cb_count += 1
	Game.hit_confirmed.connect(hit_cb)

	# 假敌人置于机甲前方。
	var enemy := FakeEnemy.new()
	var eb := BoxShape3D.new()
	eb.size = Vector3(2.0, 3.0, 2.0)
	var ecol := CollisionShape3D.new()
	ecol.shape = eb
	enemy.add_child(ecol)
	enemy.collision_layer = 8
	enemy.collision_mask = 0
	enemy.position = Vector3(0.0, 1.5, -18.0)
	add_child(enemy)

	# 瞄准敌人中心。
	var aim_dir := (enemy.global_position + Vector3(0.0, 0.5, 0.0) - mech.get_aim_point()).normalized()

	# 普通命中。
	enemy.hp = 1000.0
	var w := {"damage": 10.0, "range": 100.0, "impact_radius": 0.0, "splash_radius": 0.0}
	var r = mech.resolve_shot(w, mech.get_aim_point(), aim_dir)
	_check(r.get("collider") != null, "shot hits enemy")
	_check(float(r.get("damage", 0.0)) == 10.0, "normal damage = 10")
	_check(enemy.hp == 990.0, "enemy took 10 damage")
	_check(_hit_cb_count > 0, "hit_confirmed emitted")

	# 弱点倍率（给敌人加 weakpoint 组与 damage_multiplier）。
	enemy.add_to_group("weakpoint")
	enemy.set_meta("damage_multiplier", 2.0)
	enemy.hp = 1000.0
	var r2 = mech.resolve_shot(w, mech.get_aim_point(), aim_dir)
	_check(bool(r2.get("weakpoint", false)), "weakpoint flagged")
	_check(float(r2.get("damage", 0.0)) == 20.0, "weakpoint damage = 20")
	_check(enemy.hp == 980.0, "enemy took 20 weakpoint damage")
	enemy.remove_from_group("weakpoint")
	enemy.set_meta("damage_multiplier", 1.0)

	# 弹匣与装填。
	var ws: Dictionary = mech.get_weapon_state("right")
	_check(int(ws.get("ammo", 0)) == 40, "right mag full at start")
	var fired = mech.try_fire("right")
	_check(not fired.is_empty(), "try_fire allowed")
	_check(int(mech.get_weapon_state("right").get("ammo", -1)) == 39, "ammo decremented")
	mech.weapon_state["right"]["ammo"] = 0
	_check(mech.start_reload("right"), "start reload when empty")
	_check(bool(mech.get_weapon_state("right").get("reloading", false)), "reloading flag set")
	mech.tick_weapon(99.0)
	_check(int(mech.get_weapon_state("right").get("ammo", -1)) == 40, "reload refills mag")
	_check(not bool(mech.get_weapon_state("right").get("reloading", true)), "reloading cleared")
	# 打空自动换弹：弹匣为 0 且未在装填时，tick 自动开始装填。
	mech.weapon_state["right"]["ammo"] = 0
	mech.weapon_state["right"]["reloading"] = false
	mech.weapon_state["right"]["reload_remaining"] = 0.0
	mech.tick_weapon(0.016)
	_check(bool(mech.get_weapon_state("right").get("reloading", false)),
		"auto reload starts when mag empty")
	mech.tick_weapon(99.0)
	_check(int(mech.get_weapon_state("right").get("ammo", -1)) == 40,
		"auto reload refills mag")

	# 地形冲击。
	enemy.free()
	var terrain := StaticBody3D.new()
	var tb := BoxShape3D.new()
	tb.size = Vector3(20.0, 0.4, 20.0)
	var tcol := CollisionShape3D.new()
	tcol.shape = tb
	terrain.add_child(tcol)
	terrain.collision_layer = 4
	terrain.collision_mask = 0
	terrain.position = Vector3(0.0, -0.2, -12.0)
	terrain.add_to_group("voxel_terrain")
	add_child(terrain)
	var t_dir := (terrain.global_position + Vector3(0.0, 0.2, 0.0) - mech.get_aim_point()).normalized()
	var before := fake_world.impact_calls.size()
	mech.resolve_shot(w, mech.get_aim_point(), t_dir)
	_check(fake_world.impact_calls.size() > before, "terrain impact recorded")
	terrain.free()

	Game.hit_confirmed.disconnect(hit_cb)
	mech.free()


## ---- Transform3D 出生点（契约类型）----
func _test_transform_spawn_points() -> void:
	print("[transform_spawn]")
	var saved_world := Game.world
	var world := TransformWorld.new()
	add_child(world)
	Game.world = world

	Game.set_phase(Game.Phase.MISSION)
	var manager := preload("res://src/mech/mech_manager.tscn").instantiate()
	add_child(manager)

	_check(not manager._spawn_points.is_empty(), "manager accepts Transform3D spawn points")
	var mech: Mech = manager.mechs.get(1)
	if mech == null:
		print("  FAIL mech missing")
		failures += 1
	else:
		var expected := Vector3(33.5, 18.0, 40.5)
		var d := mech.global_position.distance_to(expected)
		_check(d < 0.1, "mech position equals Transform3D origin (d=%.3f)" % d)

	manager.clear_all()
	if world.is_inside_tree():
		world.free()
	Game.world = saved_world


## ---- 本地玩家 id / 所有权 / 权威 ----
func _test_local_peer_ownership() -> void:
	print("[local_peer_ownership]")
	var saved_net := Game.net
	var saved_world := Game.world
	var fake := FakeNet.new()
	add_child(fake)
	Game.net = fake
	# 提供即时出生点，避免走 1s 重试兜底。
	var world := TransformWorld.new()
	add_child(world)
	Game.world = world
	# 关键：FakeNet 没有 get_unique_id，验证不再走非契约方法。
	_check(not fake.has_method("get_unique_id"), "fake net exposes no get_unique_id")

	var host_loadout := PartLibrary.get_default_loadout()
	var self_loadout := PartLibrary.get_default_loadout()
	self_loadout["legs"] = "legs_racer"
	fake._players = [
		{"id": 1, "loadout": host_loadout},
		{"id": 2, "loadout": self_loadout},
	]

	# ---- client 场景：local_id = 2 ----
	fake.set_local_id(2)
	Game.set_phase(Game.Phase.MISSION)
	var manager := preload("res://src/mech/mech_manager.tscn").instantiate()
	add_child(manager)
	await get_tree().create_timer(0.2).timeout

	_check(manager.local_peer_id == 2, "client local_peer_id == 2 (got %d)" % manager.local_peer_id)
	var host_mech: Mech = manager.mechs.get(1)
	var self_mech: Mech = manager.mechs.get(2)
	_check(host_mech != null, "host mech spawned")
	_check(self_mech != null, "self mech spawned")
	if host_mech != null:
		_check(not host_mech.is_locally_owned(), "host mech not locally owned on client")
		_check(host_mech.is_authority == false, "host mech not authority on client")
	if self_mech != null:
		_check(self_mech.is_locally_owned(), "self mech locally owned on client")
		_check(self_mech.is_authority == false, "self mech not authority on client")

	# Garage 在 client 下应读取 self（id2）配装，而不是主机（id1）。
	var screen = preload("res://src/mech/garage/garage_screen.tscn").instantiate()
	add_child(screen)
	await get_tree().create_timer(0.2).timeout
	screen.load_local_loadout()
	_check(screen.loadout.get("legs") == self_loadout["legs"],
		"garage reads self loadout on client (legs=%s)" % str(screen.loadout.get("legs")))
	_check(screen.loadout.get("legs") != host_loadout["legs"],
		"garage does not read host loadout on client")
	screen.free()

	# ---- solo / host 场景：local_id = 1 ----
	manager.clear_all()
	fake.set_local_id(1)
	manager._resolve_local_peer_id()
	Game.set_phase(Game.Phase.LOBBY)
	await get_tree().create_timer(0.05).timeout
	Game.set_phase(Game.Phase.MISSION)
	await get_tree().create_timer(0.2).timeout

	_check(manager.local_peer_id == 1, "host local_peer_id == 1")
	var host_mech2: Mech = manager.mechs.get(1)
	_check(host_mech2 != null, "host mech respawned")
	if host_mech2 != null:
		_check(host_mech2.is_locally_owned(), "host mech locally owned in solo")
		_check(host_mech2.is_authority == true, "host mech is authority in solo")

	manager.clear_all()
	Game.net = saved_net
	if world.is_inside_tree():
		world.free()
	Game.world = saved_world
	if fake.is_inside_tree():
		fake.free()


## ---- GarageScreen headless 实例化 ----
func _test_garage() -> void:
	print("[garage]")
	var screen = preload("res://src/mech/garage/garage_screen.tscn").instantiate()
	add_child(screen)
	await get_tree().create_timer(0.2).timeout
	_check(screen.loadout.size() == 7, "garage loads 7-slot loadout")
	_check(float(screen.stats.get("armor_max", 0.0)) > 0.0, "garage computes stats")
	_check(screen._preview_mech != null, "garage builds preview mech")
	screen.select_slot("legs")
	var list: Array = screen._current_parts
	_check(list.size() >= 2, "garage legs list has >= 2")
	screen.select_part(list[0].get("id", ""))
	_check(screen.loadout.get("legs") == list[0].get("id", ""), "garage selects part")
	# 机体预设：选中蓝白高达后配装整体切换、预览重建。
	screen.apply_frame("gundam")
	_check(screen.loadout.get("torso") == "torso_gundam", "garage gundam frame sets torso")
	_check(screen.loadout.get("left_arm") == "arm_gundam", "garage gundam frame sets arm")
	_check(screen._preview_mech != null, "garage rebuilds preview for gundam")
	_check(screen._frame_buttons.get("gundam", null) != null, "garage has frame buttons")
	screen.free()


## ---- 肩部武器 / 自瞄 / 多重锁定 ----
func _test_shoulder_and_aim() -> void:
	print("[shoulder_aim]")
	var mech = _make_mech(1)
	var gundam_frame := FrameLibrary.get_frame("gundam")
	var gl: Dictionary = gundam_frame.get("loadout", {})
	mech.set_loadout(gl)
	_check(bool(mech.get_shoulder_state("left").get("lock_on", false)),
		"left shoulder rocket pod lock_on")
	_check(str(mech.get_shoulder_state("right").get("weapon_name", "")) == "肩炮",
		"right shoulder has cannon")
	_check(str(mech.get_shoulder_state("left").get("weapon_name", "")) == "火箭炮",
		"left shoulder has rocket launcher")
	# 肩部装备模型节点（火箭巢 / 肩炮 / 枪口标记）。
	_check(mech._body.get_node_or_null("LeftRocketPod") != null, "rocket pod model built")
	_check(mech._body.get_node_or_null("RightShoulderCannonBody") != null, "shoulder cannon model built")
	_check(mech._body.get_node_or_null("LeftShoulderMuzzle") != null, "shoulder muzzle marker built")
	# 自瞄：开启并给目标后，开火方向指向目标。
	var target := FakeEnemy.new()
	add_child(target)
	target.global_position = mech.get_aim_point() + Vector3(3.0, 0.0, -20.0)
	mech.set_auto_aim(false, null)
	var dir_plain := mech.get_fire_direction()
	mech.set_auto_aim(true, target)
	var dir_aim := mech.get_fire_direction()
	var expect := (target.global_position - mech.get_aim_point()).normalized()
	_check(dir_aim.distance_to(expect) < 0.01, "auto-aim directs bullet at locked target")
	_check(dir_plain.distance_to(dir_aim) > 0.01, "auto-aim changes fire direction")
	# 多重锁定：进入锁定模式并推进进度。
	_check(mech.begin_shoulder_lock("left"), "enter multi-lock mode")
	for i in 70:
		mech.update_shoulder_lock(0.016)
	var locked := mech.get_locked_shoulder_targets()
	_check(locked.has(target), "rocket pod locks the target")
	# 齐射 12 枚导弹：消耗 1 次齐射；命中回调造成伤害。
	var hp_before: float = target.hp
	var weapon := mech.try_fire_shoulder("left")
	_check(not weapon.is_empty(), "rocket pod can fire after lock")
	var hits := mech.fire_shoulder_salvo(weapon, "left", locked)
	_check(hits.size() == 12, "salvo fires 12 missiles")
	mech._on_missile_impact(target.global_position, target, 35.0, 2.5)
	_check(target.hp < hp_before, "missile impact damages target")
	mech.cancel_shoulder_lock()
	_check(not mech.is_shoulder_locking(), "lock mode cleared")
	_check(mech.get_locked_shoulder_targets().is_empty(), "locked boxes cleared after salvo")
	# 肩炮：长冷却。
	var w2 := mech.try_fire_shoulder("right")
	_check(not w2.is_empty(), "shoulder cannon can fire")
	mech.tick_weapon(1.0)
	_check(mech.try_fire_shoulder("right").is_empty(), "shoulder cannon blocked by long cooldown")
	mech.tick_weapon(10.0)
	_check(not mech.try_fire_shoulder("right").is_empty(), "shoulder cannon ready after cooldown")
	target.free()
	mech.free()


## 构建一个测试用机甲（无 manager，直接实例化）。
func _make_mech(pid: int) -> Mech:
	var loadout: Dictionary = PartLibrary.get_default_loadout()
	var mech: Mech = preload("res://src/mech/mech.tscn").instantiate()
	mech.loadout = loadout
	mech.peer_id = pid
	add_child(mech)
	mech.set_loadout(loadout)
	mech.is_authority = true
	mech.global_position = Vector3(0.0, 0.0, 0.0)
	return mech
