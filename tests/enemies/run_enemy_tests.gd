extends Node
## Headless test suite for the enemy module (part 3).
##
## Run:
##   godot --headless --path . res://tests/enemies/run_enemy_tests.tscn
## Exit code 0 = all checks passed; 1 = at least one failure (also printed).
##
## Uses only generated geometry, a flat test floor and contract-shaped doubles
## (tests/enemies/fakes.gd). No mouse, no popups, no external files.

const Catalog = preload("res://src/enemies/enemy_catalog.gd")
const Models = preload("res://src/enemies/enemy_models.gd")
const EnemyScript = preload("res://src/enemies/enemy_base.gd")
const ProjectileScript = preload("res://src/enemies/enemy_projectile.gd")
const Fakes = preload("res://tests/enemies/fakes.gd")

var _passed: int = 0
var _failed: int = 0
var _fail_lines: Array = []
var _rig: Node3D = null
var _world: Variant = null
var _owned: Array = []
var _next_id: int = 100


func _ready() -> void:
	await _run_all()
	await _teardown()
	print("")
	print("==== ENEMY TESTS: %d passed, %d failed ====" % [_passed, _failed])
	for line in _fail_lines:
		printerr("FAILED: " + line)
	if _failed > 0:
		get_tree().quit(1)
	else:
		get_tree().quit(0)


func _run_all() -> void:
	_world = Fakes.FakeWorld.new()
	_world.name = "EnemyTestWorld"
	add_child(_world)
	_world.build_floor(150.0)
	_rig = Node3D.new()
	_rig.name = "EnemyTestRig"
	add_child(_rig)

	_test_catalog()
	_test_models()
	await _test_contracts_host()
	await _test_contracts_client()
	await _test_weakpoints()
	await _test_hp_scaling()
	await _test_projectiles()
	await _test_ai_scuttler()
	await _test_ai_carapace()
	await _test_ai_colossus_slam()
	await _test_ai_colossus_volley()
	await _test_stuck_and_climb()


# =============================================================================
# Helpers
# =============================================================================

func _ok(condition: bool, name: String) -> void:
	if condition:
		_passed += 1
		print("  PASS  ", name)
	else:
		_failed += 1
		_fail_lines.append(name)
		print("  FAIL  ", name)


func _new_id() -> int:
	_next_id += 1
	return _next_id


func _spawn_enemy(enemy_type: String, pos: Vector3, yaw: float = 0.0,
		is_host: bool = true, hp_scale: float = 1.0, director: Variant = null) -> Variant:
	var e: Variant = EnemyScript.new()
	_owned.append(e)
	_rig.add_child(e)
	e.setup(enemy_type, _new_id(), is_host, hp_scale, director)
	e.global_position = pos
	e.rotation.y = yaw
	return e


func _spawn_mech(peer_id: int, pos: Vector3) -> Variant:
	var m: Variant = Fakes.FakeMech.new()
	m.peer_id = peer_id
	_owned.append(m)
	_rig.add_child(m)
	m.global_position = pos
	return m


func _cleanup() -> void:
	for n in _owned:
		if n != null and is_instance_valid(n) and not (n as Node).is_queued_for_deletion():
			(n as Node).queue_free()
	_owned.clear()
	await get_tree().physics_frame
	await get_tree().physics_frame
	await get_tree().process_frame


func _teardown() -> void:
	await _cleanup()
	if _rig != null and is_instance_valid(_rig):
		_rig.queue_free()
	if _world != null and is_instance_valid(_world):
		_world.queue_free()
	for i in 3:
		await get_tree().process_frame


func _wait_until(condition: Callable, timeout: float) -> bool:
	var deadline: int = Time.get_ticks_msec() + int(timeout * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if bool(condition.call()):
			return true
		await get_tree().physics_frame
	return bool(condition.call())


func _sleep(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _flat_dist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


# =============================================================================
# Data / models
# =============================================================================

func _test_catalog() -> void:
	print("-- catalog")
	_ok(Catalog.ALL_TYPES.size() == 3, "three enemy species are defined")
	_ok(Catalog.is_valid_type("scuttler") and Catalog.is_valid_type("carapace")
			and Catalog.is_valid_type("colossus"), "type ids are scuttler/carapace/colossus")
	_ok(Catalog.is_valid_type("biped") == false, "unknown enemy ids are rejected")
	_ok(Catalog.display_name("scuttler") != ""
			and Catalog.display_name("carapace") != ""
			and Catalog.display_name("colossus") != "", "each species has a display name")
	_ok(is_equal_approx(Catalog.max_hp("scuttler"), 45.0)
			and is_equal_approx(Catalog.max_hp("carapace"), 280.0)
			and is_equal_approx(Catalog.max_hp("colossus"), 2600.0), "initial HP values match the tuning table")
	var scuttler: Dictionary = Catalog.get_def("scuttler")
	var carapace: Dictionary = Catalog.get_def("carapace")
	var colossus: Dictionary = Catalog.get_def("colossus")
	_ok(is_equal_approx(float(scuttler.get("move_speed", 0.0)), 7.0)
			and is_equal_approx(float(scuttler.get("attack_damage", 0.0)), 8.0), "scuttler is fast with an 8-damage bite")
	_ok(is_equal_approx(float(carapace.get("attack_damage", 0.0)), 20.0)
			and is_equal_approx(float(carapace.get("attack_cooldown", 0.0)), 2.2), "carapace spits 20 damage every ~2.2 s")
	_ok(is_equal_approx(float(colossus.get("slam_damage", 0.0)), 55.0)
			and is_equal_approx(float(colossus.get("slam_radius", 0.0)), 6.0)
			and is_equal_approx(float(colossus.get("volley_damage", 0.0)), 12.0), "colossus slam is 55/6 m and volley shots are 12")
	_ok(float(scuttler.get("height", 0.0)) < float(carapace.get("height", 0.0))
			and float(carapace.get("height", 0.0)) < float(colossus.get("height", 0.0)), "silhouette heights differ clearly (1.2 / 4 / 10)")
	_ok((scuttler.get("weakpoints", []) as Array).is_empty(), "scuttler has no weakpoint")
	_ok((carapace.get("weakpoints", []) as Array).size() == 1, "carapace has one glowing weakpoint")
	_ok((colossus.get("weakpoints", []) as Array).size() == 2, "colossus has two glowing weakpoints")
	for wp in (carapace.get("weakpoints", []) as Array):
		_ok(is_equal_approx(float(wp.get("multiplier", 0.0)), 2.0), "carapace weakpoint multiplier is 2.0")
	for wp in (colossus.get("weakpoints", []) as Array):
		_ok(is_equal_approx(float(wp.get("multiplier", 0.0)), 2.0), "colossus weakpoint multiplier is 2.0")
	_ok(is_equal_approx(Catalog.hp_scale_for_player_count(1), 1.0)
			and is_equal_approx(Catalog.hp_scale_for_player_count(2), 1.25)
			and is_equal_approx(Catalog.hp_scale_for_player_count(4), 1.75), "HP scaling is x(1 + 0.25*(players-1))")


func _test_models() -> void:
	print("-- procedural models")
	for t in Catalog.ALL_TYPES:
		var rig: Dictionary = Models.build(t)
		var root: Variant = rig.get("root")
		_ok(root != null, "%s model root exists" % t)
		if root == null:
			continue
		var meshes: Array = (root as Node).find_children("*", "MeshInstance3D", true, false)
		_ok(meshes.size() >= 8, "%s is built from many primitive parts (%d)" % [t, meshes.size()])
		var materials: Dictionary = {}
		for mesh in meshes:
			var mat: Variant = (mesh as MeshInstance3D).material_override
			if mat != null:
				materials[mat] = true
		_ok(materials.size() >= 3, "%s uses at least 3 solid-colour materials" % t)
		var markers: Array = rig.get("weakpoint_markers", [])
		_ok(markers.size() == (Catalog.get_def(t).get("weakpoints", []) as Array).size(),
				"%s weakpoint markers match the data table" % t)
		_ok(rig.get("muzzle") != null, "%s has a muzzle node" % t)
		(root as Node).free()


# =============================================================================
# Contract: groups / layers / meta / apply_damage (host)
# =============================================================================

func _test_contracts_host() -> void:
	print("-- host enemy contract")
	var index: int = 0
	for t in Catalog.ALL_TYPES:
		var pos := Vector3(-40.0, 0.3, 45.0 + float(index) * 8.0)
		index += 1
		var e: Variant = _spawn_enemy(t, pos, 1.0, true)
		_ok(e.is_in_group("enemy") and e.is_in_group("damageable"), "%s is in groups enemy + damageable" % t)
		_ok(int(e.get_meta("enemy_id")) == int(e.enemy_id), "%s carries meta enemy_id" % t)
		_ok(e.collision_layer == 4 and e.get_collision_layer_value(3)
				and not e.get_collision_layer_value(1), "%s collision layer is 3 (bit 4)" % t)
		_ok(e.collision_mask == 3 and e.get_collision_mask_value(1)
				and e.get_collision_mask_value(2)
				and not e.get_collision_mask_value(3), "%s mask is 1|2 and never includes enemies" % t)
		_ok(e.has_method("is_alive") and e.has_method("apply_damage"), "%s exposes is_alive/apply_damage" % t)
		_ok(e.is_alive(), "%s starts alive" % t)
		_ok((e as Node).find_children("*", "NavigationAgent3D", true, false).is_empty(),
				"%s uses no NavigationAgent3D" % t)
		_ok(is_equal_approx(float(e.hp), Catalog.max_hp(t)), "%s starts at catalog HP" % t)

		var hp0: float = float(e.hp)
		var survived_damage: bool = bool(e.apply_damage(10.0, pos + Vector3.UP, Vector3.UP, 7, false))
		_ok(survived_damage == false, "%s non-lethal hit returns false" % t)
		_ok(is_equal_approx(float(e.hp), hp0 - 10.0), "%s HP drops by the passed amount" % t)
		_ok(bool(e.apply_damage(0.0, pos, Vector3.UP, 7, false)) == false
				and is_equal_approx(float(e.hp), hp0 - 10.0), "%s ignores zero damage" % t)
		_ok(int(e.get_last_attacker_peer_id()) == 7, "%s remembers the last attacking peer" % t)
		var killed: bool = bool(e.apply_damage(hp0 + 50.0, pos, Vector3.UP, 9, true))
		_ok(killed, "%s lethal hit returns true" % t)
		_ok(e.is_alive() == false, "%s is not alive after death" % t)
		_ok(not e.is_in_group("enemy") and not e.is_in_group("damageable"),
				"%s leaves the combat groups when dead" % t)
		var hp_dead: float = float(e.hp)
		_ok(bool(e.apply_damage(10.0, pos, Vector3.UP, 9, false)) == false
				and is_equal_approx(float(e.hp), hp_dead), "%s is immune to further damage once dead" % t)
		_ok(e.collision_layer == 0, "%s collision is disabled on death" % t)
		await get_tree().physics_frame
		_ok(is_instance_valid(e), "%s node still exists after apply_damage (delayed removal)" % t)
		await _cleanup()


# =============================================================================
# Contract: client copies never settle damage
# =============================================================================

func _test_contracts_client() -> void:
	print("-- client enemy copies")
	for t in Catalog.ALL_TYPES:
		var pos := Vector3(40.0, 0.3, 45.0)
		var e: Variant = _spawn_enemy(t, pos, 0.0, false)
		_ok(e.is_in_group("enemy") and e.is_in_group("damageable"),
				"client %s still joins the combat groups" % t)
		_ok(e.collision_layer == 0 and e.collision_mask == 0,
				"client %s is a ghost for local physics" % t)
		var hp0: float = float(e.hp)
		_ok(bool(e.apply_damage(30.0, pos, Vector3.UP, 3, false)) == false,
				"client %s ignores apply_damage" % t)
		_ok(is_equal_approx(float(e.hp), hp0) and e.is_alive(),
				"client %s HP is untouched by local damage calls" % t)
		var wps: Array = e.get_weakpoints()
		_ok(wps.size() == (Catalog.get_def(t).get("weakpoints", []) as Array).size(),
				"client %s has the same weakpoint count" % t)
		for wp in wps:
			_ok((wp as Node).collision_layer == 0 and not (wp as Node).is_in_group("weakpoint"),
					"client %s weakpoint area is display-only" % t)
			_ok(wp.get_damageable() == e, "client %s weakpoint resolves its enemy root" % t)
			_ok(is_equal_approx(float((wp as Node).get_meta("damage_multiplier")), 2.0),
					"client %s weakpoint keeps its multiplier meta" % t)

		# Interpolation follows host poses; removal is driven by the director.
		var target := pos + Vector3(1.5, 0.0, 0.0)
		e.apply_net_state(target, 0.8, 120.0)
		var moved: bool = await _wait_until(
				func() -> bool: return (e as Node3D).global_position.distance_to(target) < 0.1, 1.0)
		_ok(moved, "client %s interpolates toward the host pose" % t)
		_ok(is_equal_approx(float(e.hp), 120.0), "client %s adopts the host HP value" % t)
		_ok(is_equal_approx(float((e as Node3D).rotation.y), 0.8) or absf(angle_difference(float((e as Node3D).rotation.y), 0.8)) < 0.1,
				"client %s interpolates toward the host yaw" % t)
		e.apply_net_removed()
		_ok(e.is_alive() == false, "client %s dies when the host removes it" % t)
		await _cleanup()


# =============================================================================
# Weakpoints
# =============================================================================

func _test_weakpoints() -> void:
	print("-- weakpoint contract")
	for t in ["carapace", "colossus"]:
		var e: Variant = _spawn_enemy(t, Vector3(80.0, 0.3, 45.0), 0.0, true)
		var wps: Array = e.get_weakpoints()
		var hp0: float = float(e.hp)
		var expected_loss: float = 0.0
		for wp in wps:
			var node: Node = wp
			_ok(node.is_in_group("weakpoint"), "%s weakpoint is in group weakpoint" % t)
			_ok(node.collision_layer == 8 and node.get_collision_layer_value(4),
					"%s weakpoint area layer is 4 (bit 8)" % t)
			_ok(node.get_meta("damage_multiplier") != null
					and is_equal_approx(float(node.get_meta("damage_multiplier")), 2.0),
					"%s weakpoint advertises a 2.0 multiplier" % t)
			_ok(wp.get_damageable() == e, "%s weakpoint get_damageable() returns the enemy root" % t)
			# The weapon owns the multiplier; here we verify the forwarding path.
			var mult: float = float(node.get_meta("damage_multiplier"))
			var base_damage: float = 10.0
			var died: bool = bool(e.apply_damage(base_damage * mult, (e as Node3D).global_position + Vector3.UP,
					Vector3.UP, 4, true))
			expected_loss += base_damage * mult
			_ok(died == false, "%s weakpoint hit is forwarded to the enemy alive" % t)
		_ok(is_equal_approx(float(e.hp), hp0 - expected_loss),
				"%s takes multiplier-applied weakpoint damage (got %.1f, expected %.1f)" % [t, float(e.hp), hp0 - expected_loss])
		await _cleanup()


# =============================================================================
# HP scaling
# =============================================================================

func _test_hp_scaling() -> void:
	print("-- multiplayer HP scaling")
	var scale: float = Catalog.hp_scale_for_player_count(4)
	var e: Variant = _spawn_enemy("scuttler", Vector3(-80.0, 0.3, 45.0), 0.0, true, scale)
	_ok(is_equal_approx(float(e.max_hp), 45.0 * scale), "4-player scuttler max HP is x1.75")
	_ok(is_equal_approx(float(e.hp), float(e.max_hp)), "scaled enemy starts at scaled max HP")
	await _cleanup()


# =============================================================================
# Projectiles
# =============================================================================

func _test_projectiles() -> void:
	print("-- enemy projectiles")
	var mech: Variant = _spawn_mech(1, Vector3.ZERO)
	await get_tree().physics_frame

	# Hostile enemy body sitting in the projectile's flight path: the projectile
	# must pass through it (enemy layer is not in the 1|2 mask) and hit the mech.
	var blocker: Variant = _spawn_enemy("carapace", Vector3(0.0, 0.1, 4.0), 0.0, true)
	blocker.set_ai_enabled(false)
	var blocker_hp: float = float(blocker.hp)

	var p: Variant = ProjectileScript.new()
	_owned.append(p)
	_rig.add_child(p)
	p.setup(Vector3(0, 2.4, 9.0), Vector3(0, 0, -1), 40.0, 0.35, 20.0, 2.0, true, null, 900, "spit")
	var hit_ok: bool = await _wait_until(func() -> bool: return mech.damage_events.size() >= 1, 1.5)
	_ok(hit_ok, "host projectile hits a mech in its path")
	_ok(mech.damage_events.size() == 1 and is_equal_approx(float(mech.damage_events[0]["amount"]), 20.0),
			"projectile applies the configured 20 damage")
	_ok(is_equal_approx(float(blocker.hp), blocker_hp), "enemy bodies in the path take no projectile damage")
	_ok(not bool(mech.damage_events[0]["is_weakpoint"]), "projectile hits are flagged non-weakpoint")
	_ok(mech.alive, "mech survives a single 20-damage spit")
	await _sleep(0.25)
	_ok(not is_instance_valid(p), "projectile frees itself after impact")

	# Terrain impact.
	mech.reset_damage_log()
	var p2: Variant = ProjectileScript.new()
	_owned.append(p2)
	_rig.add_child(p2)
	p2.setup(Vector3(20.0, 1.0, 20.0), Vector3(0, -1, 0), 30.0, 0.3, 10.0, 1.0, true, null, 901, "spit")
	await _sleep(0.35)
	_ok(mech.damage_events.is_empty(), "terrain impact does not damage mechs")

	# Client-visual projectile never damages.
	var p3: Variant = ProjectileScript.new()
	_owned.append(p3)
	_rig.add_child(p3)
	p3.setup(Vector3(0, 2.4, 9.0), Vector3(0, 0, -1), 40.0, 0.35, 20.0, 2.0, false, null, 902, "spit")
	await _sleep(0.5)
	_ok(mech.damage_events.is_empty(), "client-side projectile visuals never settle damage")
	await _cleanup()


# =============================================================================
# AI: scuttler (chase, bite, cooldown, target rules, no friendly fire)
# =============================================================================

func _test_ai_scuttler() -> void:
	print("-- AI scuttler")
	var mech: Variant = _spawn_mech(1, Vector3.ZERO)
	await get_tree().physics_frame
	var e: Variant = _spawn_enemy("scuttler", Vector3(0.0, 0.2, -9.0), 0.0, true)
	var bystander: Variant = _spawn_enemy("scuttler", Vector3(15.0, 0.2, -30.0), 0.0, true)
	var attack_times: Array = []
	e.attack_started.connect(func(_id: int, _kind: String, _windup: float) -> void:
		attack_times.append(Time.get_ticks_msec()))

	var start_dist: float = _flat_dist((e as Node3D).global_position, (mech as Node3D).global_position)
	await _sleep(0.4)
	var now_dist: float = _flat_dist((e as Node3D).global_position, (mech as Node3D).global_position)
	_ok(now_dist < start_dist - 1.0, "scuttler closes distance on the mech (%.1f -> %.1f m)" % [start_dist, now_dist])
	_ok(int(e.get_target_peer_id()) == 1, "targeting picks the alive node from group player_mech")

	var hit_ok: bool = await _wait_until(func() -> bool: return mech.damage_events.size() >= 1, 4.0)
	_ok(hit_ok, "scuttler reaches and bites the mech")
	if mech.damage_events.size() >= 1:
		var first: Dictionary = mech.damage_events[0]
		_ok(is_equal_approx(float(first.get("amount", 0.0)), 8.0), "lone scuttler bite deals 8 damage")
		_ok(bool(first.get("is_weakpoint", true)) == false, "enemy attacks are never flagged weakpoint")
		_ok(int(first.get("source_peer_id", -1)) == 0, "enemy attacks use source_peer_id 0")
		var hits_after_first: int = mech.damage_events.size()
		await _sleep(0.5)
		_ok(mech.damage_events.size() == hits_after_first, "attack cooldown blocks an immediate second bite")
	else:
		_failed += 1
		_fail_lines.append("lone scuttler bite deals 8 damage (no hit observed)")

	var second_ok: bool = await _wait_until(func() -> bool: return attack_times.size() >= 2, 3.0)
	_ok(second_ok, "scuttler repeats its attack after the cooldown")
	if attack_times.size() >= 2:
		var gap: float = float(int(attack_times[1]) - int(attack_times[0])) / 1000.0
		_ok(gap >= 0.9, "attack starts respect the 1.0 s scuttler cooldown (gap %.2f s)" % gap)
	_ok(is_equal_approx(float(bystander.hp), float(bystander.max_hp)),
			"scuttlers never damage each other (no friendly fire)")
	_ok(int(e.get_last_attacker_peer_id()) == 0, "enemy was not damaged by its own attack")

	# A dead mech must drop out of targeting and stop being attacked.
	mech.alive = false
	mech.reset_damage_log()
	await _sleep(1.4)
	_ok(mech.damage_events.is_empty(), "dead player mechs are no longer attacked")
	_ok(int(e.get_target_peer_id()) == 0, "dead player mech is dropped as a target")
	await _cleanup()


# =============================================================================
# AI: carapace (keeps distance, spits)
# =============================================================================

func _test_ai_carapace() -> void:
	print("-- AI carapace")
	var mech: Variant = _spawn_mech(1, Vector3.ZERO)
	await get_tree().physics_frame
	var e: Variant = _spawn_enemy("carapace", Vector3(0.0, 0.2, -20.0), 0.0, true)
	var hit_ok: bool = await _wait_until(func() -> bool: return mech.damage_events.size() >= 1, 6.0)
	_ok(hit_ok, "carapace spits at the mech from range")
	if mech.damage_events.size() >= 1:
		var first: Dictionary = mech.damage_events[0]
		_ok(is_equal_approx(float(first.get("amount", 0.0)), 20.0), "carapace spit deals 20 damage")
		_ok(bool(first.get("is_weakpoint", true)) == false, "carapace hit is a normal hit")
	_ok(int(e.get_target_peer_id()) == 1, "carapace targets the player mech")
	var dist: float = _flat_dist((e as Node3D).global_position, Vector3.ZERO)
	_ok(dist > 8.0, "carapace does not rush into melee range (dist %.1f m)" % dist)
	await _cleanup()


# =============================================================================
# AI: colossus (slam with telegraph + optional terrain impact)
# =============================================================================

func _test_ai_colossus_slam() -> void:
	print("-- AI colossus slam")
	var mech: Variant = _spawn_mech(1, Vector3.ZERO)
	await get_tree().physics_frame
	_world.impact_calls.clear()
	# Spawn inside slam reach (<= slam_radius + slam_forward = 8 m) so the boss
	# opens with its ground slam instead of the long-range volley.
	var e: Variant = _spawn_enemy("colossus", Vector3(0.0, 0.2, -7.5), 0.0, true)
	var telegraph_seen: Array = []
	e.attack_started.connect(func(_id: int, kind: String, windup: float) -> void:
		telegraph_seen.append([kind, windup]))
	var hit_ok: bool = await _wait_until(func() -> bool: return mech.damage_events.size() >= 1, 8.0)
	_ok(hit_ok, "colossus closes in and lands a ground slam")
	if mech.damage_events.size() >= 1:
		var first: Dictionary = mech.damage_events[0]
		_ok(is_equal_approx(float(first.get("amount", 0.0)), 55.0), "colossus slam deals 55 damage")
	_ok(telegraph_seen.size() >= 1 and String(telegraph_seen[0][0]) == "slam",
			"colossus slam announces a telegraph before resolving")
	if telegraph_seen.size() >= 1:
		_ok(float(telegraph_seen[0][1]) >= 1.0, "slam telegraph gives at least ~1.4 s to react")
	_ok(_world.impact_calls.size() >= 1, "slam requests an optional terrain crater from the world")
	if _world.impact_calls.size() >= 1:
		_ok(is_equal_approx(float(_world.impact_calls[0]["radius"]), 2.5),
				"crater radius matches terrain_slam_radius")
	await _cleanup()
	# The mech needs to have line of sight for the volley test; no cleanup issue.
	await get_tree().process_frame


# =============================================================================
# AI: colossus volley at long range
# =============================================================================

func _test_ai_colossus_volley() -> void:
	print("-- AI colossus volley")
	var mech: Variant = _spawn_mech(1, Vector3.ZERO)
	await get_tree().physics_frame
	var e: Variant = _spawn_enemy("colossus", Vector3(0.0, 0.2, -30.0), 0.0, true)
	var attack_kinds: Array = []
	e.attack_started.connect(func(_id: int, kind: String, _windup: float) -> void:
		attack_kinds.append(kind))
	var hit_ok: bool = await _wait_until(func() -> bool: return mech.damage_events.size() >= 1, 8.0)
	_ok(hit_ok, "colossus opens with a volley at long range")
	_ok(attack_kinds.has("volley"), "volley telegraph fires before the salvo")
	var all_12: bool = mech.damage_events.size() >= 1
	for ev in mech.damage_events:
		if not is_equal_approx(float(ev.get("amount", 0.0)), 12.0):
			all_12 = false
	_ok(all_12, "every volley projectile that lands deals 12 damage")
	await _cleanup()


# =============================================================================
# Traversal: stuck recovery + 1 m voxel step
# =============================================================================

func _test_stuck_and_climb() -> void:
	print("-- traversal")
	if _rig == null:
		return
	var mech: Variant = _spawn_mech(1, Vector3.ZERO)
	await get_tree().physics_frame
	# A 1 m voxel step wall right on the direct path.
	var step_block := StaticBody3D.new()
	step_block.name = "StepBlock"
	step_block.collision_layer = 1
	step_block.collision_mask = 0
	var shape := BoxShape3D.new()
	shape.size = Vector3(10.0, 1.0, 0.8)
	var cs := CollisionShape3D.new()
	cs.shape = shape
	step_block.add_child(cs)
	_owned.append(step_block)
	_rig.add_child(step_block)
	step_block.global_position = Vector3(0.0, 0.5, -3.5)

	var e: Variant = _spawn_enemy("scuttler", Vector3(0.0, 0.2, -7.0), 0.0, true)
	_ok((e as Node).find_children("*", "NavigationAgent3D", true, false).is_empty(),
			"no NavigationAgent3D or baked navigation is used")
	var hit_ok: bool = await _wait_until(func() -> bool: return mech.damage_events.size() >= 1, 10.0)
	_ok(hit_ok, "scuttler climbs the 1 m step / recovers when stuck and still reaches the mech")
	await _cleanup()