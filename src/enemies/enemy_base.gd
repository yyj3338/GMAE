class_name EnemyBody
extends CharacterBody3D
## One enemy hull (scuttler / carapace / colossus).
##
## Contract surface (see the shared spec):
##   layer 3, mask 1|2, groups "damageable" + "enemy", meta "enemy_id".
##   is_alive() -> bool
##   apply_damage(amount, hit_position, hit_normal, source_peer_id, is_weakpoint) -> bool
## Every weakpoint Area3D is layer 4, group "weakpoint", meta "damage_multiplier",
## and exposes get_damageable() -> enemy root.
##
## Authority:
##   * Host: runs AI, moves, attacks, applies damage to mechs, decides death.
##   * Client: never runs AI and never applies damage; it interpolates poses
##     received from the host and plays cosmetic feedback.
##
## Routing to the mission director is done through the "enemy_manager" group /
## a direct reference (never by node path), so the hull works with any director
## placement. Friendly fire is impossible: enemy attacks only touch nodes in the
## "player_mech" group, projectiles only raycast layers 1|2.
##
## Collision layers are bit values: layer 3 = 4, layer 4 = 8, masks 1|2 = 3.

signal died(enemy_id: int, enemy_type: String, killer_peer_id: int)
signal damaged(enemy_id: int, amount: float, source_peer_id: int, is_weakpoint: bool, killed: bool)
signal attack_started(enemy_id: int, kind: String, windup: float)
signal attack_executed(enemy_id: int, kind: String, origin: Vector3, dir: Vector3, radius: float)

const Catalog = preload("res://src/enemies/enemy_catalog.gd")
const Models = preload("res://src/enemies/enemy_models.gd")
const WeakpointScript = preload("res://src/enemies/weakpoint.gd")
const ProjectileScript = preload("res://src/enemies/enemy_projectile.gd")

const PLAYER_GROUP := "player_mech"
const ENEMY_GROUP := "enemy"
const GROUP_DAMAGEABLE := "damageable"
const DIRECTOR_GROUP := "enemy_manager"

const STATE_IDLE := 0
const STATE_CHASE := 1
const STATE_ATTACK := 2

const TELEGRAPH_COLOR := Color(0.98, 0.45, 0.12)
const HURT_COLOR := Color(1.0, 0.92, 0.85)
const DEATH_TIME := 0.6

# --- identity / contract ------------------------------------------------------

var enemy_id: int = -1
var enemy_type: String = Catalog.TYPE_SCUTTLER
var type_def: Dictionary = {}
var max_hp: float = 45.0
var hp: float = 45.0
var alive: bool = true
var is_host_authority: bool = true
var ai_enabled: bool = true
var hp_scale: float = 1.0
var director: Node = null
var spawn_home: Vector3 = Vector3.ZERO

# --- AI state -----------------------------------------------------------------

var ai_state: int = STATE_IDLE
var target: Node3D = null
var interest_point: Vector3 = Vector3.ZERO
var last_attack_time: float = -999.0
var _windup_left: float = 0.0
var pending_attack: String = ""
var stuck_time: float = 0.0
var ai_accum: float = 0.0
var attack_cooldown_scale: float = 1.0

# --- network interpolation (clients) ------------------------------------------

var net_target_position: Vector3 = Vector3.ZERO
var net_target_yaw: float = 0.0
var net_interp_speed: float = 14.0

# --- internals ----------------------------------------------------------------

var _built: bool = false
var _rig: Dictionary = {}
var _model: Node3D = null
var _torso: Node3D = null
var _head: Node3D = null
var _muzzle: Node3D = null
var _materials: Array = []
var _emission_bases: Array = []
var _emission_lit: bool = false
var _weakpoints: Array = []
var _collision: CollisionShape3D = null
var _world_cache: Node = null

var _clock: float = 0.0
var _anim_time: float = 0.0
var _bob_phase: float = 0.0
var _bob_amp: float = 0.03
var _torso_base_y: float = 0.0
var _target_refresh_left: float = 0.0

var _telegraph_left: float = 0.0
var _telegraph_kind: String = ""
var _hurt_left: float = 0.0
var _last_attacker_peer: int = 0
var _last_hit_position: Vector3 = Vector3.ZERO

var _desired_dir: Vector3 = Vector3.ZERO
var _desired_speed_scale: float = 0.0
var _wants_move: bool = false
var _facing_dir: Vector3 = Vector3.ZERO
var _strafe_sign: float = 1.0
var _strafe_timer: float = 0.0
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()

var _recovery_left: float = 0.0
var _recovery_dir: Vector3 = Vector3.ZERO
var _stuck_recoveries: int = 0
var _climb_cd: float = 0.0

var _last_slam_time: float = -999.0
var _last_volley_time: float = -999.0
var _volley_left: int = 0
var _volley_timer: float = 0.0
var _volley_spread: float = 0.0

var _death_time: float = 0.0
var _client_speed: float = 0.0
var _prev_client_pos: Vector3 = Vector3.ZERO


# =============================================================================
# Setup
# =============================================================================

## Build the hull. `p_is_host` decides whether AI/damage run locally.
func setup(p_enemy_type: String, p_enemy_id: int, p_is_host: bool,
		p_hp_scale: float = 1.0, p_director: Node = null) -> void:
	if _built:
		return
	enemy_type = p_enemy_type if Catalog.is_valid_type(p_enemy_type) else Catalog.TYPE_SCUTTLER
	enemy_id = p_enemy_id
	is_host_authority = p_is_host
	hp_scale = maxf(1.0, p_hp_scale)
	director = p_director
	type_def = Catalog.get_def(enemy_type)
	max_hp = float(type_def.get("max_hp", 10.0)) * hp_scale
	hp = max_hp
	alive = true
	name = "Enemy_%d" % enemy_id

	add_to_group(ENEMY_GROUP)
	add_to_group(GROUP_DAMAGEABLE)
	set_meta("enemy_id", enemy_id)
	set_meta("enemy_type", enemy_type)

	collision_layer = Catalog.COLLISION_LAYER_ENEMY
	collision_mask = Catalog.COLLISION_MASK_ENEMY
	floor_max_angle = deg_to_rad(58.0)
	floor_snap_length = 0.9
	floor_stop_on_slope = true
	motion_mode = CharacterBody3D.MOTION_MODE_GROUNDED
	wall_min_slide_angle = deg_to_rad(8.0)

	_rng.seed = 20261219 + enemy_id * 7919
	_build_visuals()
	_build_collision()
	_build_weakpoints()

	_built = true
	net_target_position = global_position
	net_target_yaw = rotation.y
	_prev_client_pos = global_position

	if not is_host_authority:
		# Client copies are pure visuals: never block locally simulated mechs
		# and never report hits (weapons resolve hits on the host only).
		ai_enabled = false
		collision_layer = 0
		collision_mask = 0
		if _collision != null:
			_collision.disabled = true
		for wp in _weakpoints:
			if is_instance_valid(wp) and wp.has_method("disable_weakpoint"):
				wp.disable_weakpoint()


func _build_visuals() -> void:
	_rig = Models.build(enemy_type)
	_model = _rig.get("root")
	_torso = _rig.get("torso")
	_head = _rig.get("head")
	_muzzle = _rig.get("muzzle")
	var mats: Variant = _rig.get("materials", [])
	if mats is Array:
		_materials = mats
	_emission_bases.clear()
	for mat in _materials:
		if mat is StandardMaterial3D:
			_emission_bases.append({
				"enabled": (mat as StandardMaterial3D).emission_enabled,
				"color": (mat as StandardMaterial3D).emission,
				"energy": (mat as StandardMaterial3D).emission_energy_multiplier,
			})
	if _model != null:
		_model.name = "Model"
		add_child(_model)
	if _torso != null:
		_torso_base_y = _torso.position.y
	match enemy_type:
		Catalog.TYPE_SCUTTLER:
			_bob_amp = 0.035
		Catalog.TYPE_CARAPACE:
			_bob_amp = 0.07
		_:
			_bob_amp = 0.12


func _build_collision() -> void:
	var radius: float = float(type_def.get("collider_radius", 0.45))
	var height: float = maxf(float(type_def.get("collider_height", 0.95)), radius * 2.0 + 0.1)
	var shape := CapsuleShape3D.new()
	shape.radius = radius
	shape.height = height
	_collision = CollisionShape3D.new()
	_collision.name = "BodyShape"
	_collision.shape = shape
	_collision.position = Vector3(0.0, height * 0.5, 0.0)
	add_child(_collision)


func _build_weakpoints() -> void:
	var weakpoints: Array = type_def.get("weakpoints", [])
	var index: int = 0
	for wp in weakpoints:
		var area: Variant = WeakpointScript.new()
		area.name = "Weakpoint_%d" % index
		add_child(area)
		area.setup(self, index, float(wp.get("multiplier", Catalog.DEFAULT_WEAKPOINT_MULTIPLIER)),
				float(wp.get("radius", 0.5)), wp.get("offset", Vector3.ZERO))
		_weakpoints.append(area)
		index += 1


# =============================================================================
# Contract methods
# =============================================================================

func is_alive() -> bool:
	return alive


## Host-only damage entry point. Returns true only when this hit killed the
## enemy. Never frees the node synchronously, so callers always get the return
## value; the director removes the hull a short time later.
func apply_damage(amount: float, hit_position: Vector3, hit_normal: Vector3,
		source_peer_id: int = 0, is_weakpoint: bool = false) -> bool:
	if not is_host_authority:
		return false
	if not alive:
		return false
	var dmg: float = maxf(amount, 0.0)
	if dmg <= 0.0:
		return false
	hp = maxf(hp - dmg, 0.0)
	_last_attacker_peer = source_peer_id
	_last_hit_position = hit_position
	_hurt_left = 0.14
	var killed: bool = hp <= 0.0
	damaged.emit(enemy_id, dmg, source_peer_id, is_weakpoint, killed)
	if killed:
		_die(source_peer_id)
	return killed


func get_weakpoints() -> Array:
	return _weakpoints


func get_last_attacker_peer_id() -> int:
	return _last_attacker_peer


func set_ai_enabled(enabled: bool) -> void:
	ai_enabled = enabled


func get_muzzle_position() -> Vector3:
	return _muzzle_world()


func get_target_peer_id() -> int:
	if not _target_valid():
		return 0
	if target.has_method("get_peer_id"):
		return int(target.get_peer_id())
	return 0


# =============================================================================
# Death
# =============================================================================

func _die(killer_peer_id: int) -> void:
	if not alive:
		return
	_begin_death_common()
	died.emit(enemy_id, enemy_type, killer_peer_id)


func _begin_death_common() -> void:
	alive = false
	_windup_left = 0.0
	pending_attack = ""
	_volley_left = 0
	_telegraph_left = 0.0
	_hurt_left = 0.0
	target = null
	_desired_dir = Vector3.ZERO
	_desired_speed_scale = 0.0
	_wants_move = false
	collision_layer = 0
	collision_mask = 0
	if _collision != null:
		_collision.set_deferred("disabled", true)
	remove_from_group(ENEMY_GROUP)
	remove_from_group(GROUP_DAMAGEABLE)
	for wp in _weakpoints:
		if is_instance_valid(wp) and wp.has_method("disable_weakpoint"):
			wp.disable_weakpoint()
	_set_emission_lit(false, Color.WHITE, 0.0)
	_death_time = 0.0


func _update_death(delta: float) -> void:
	_death_time += delta
	if _model == null:
		return
	var t: float = clampf(_death_time / DEATH_TIME, 0.0, 1.0)
	_model.scale = Vector3.ONE.lerp(Vector3(0.35, 0.16, 0.35), t)
	_model.position.y = -0.25 * t
	_model.rotation_degrees.z = lerpf(0.0, 24.0, t)


# =============================================================================
# Network entry points (called by the director)
# =============================================================================

func apply_net_state(pos: Vector3, yaw: float, p_hp: float) -> void:
	if is_host_authority or not alive:
		return
	net_target_position = pos
	net_target_yaw = yaw
	if p_hp > 0.0:
		hp = p_hp


func apply_net_removed() -> void:
	if is_host_authority or not alive:
		return
	_begin_death_common()


## Cosmetic telegraph on clients (host plays it through _begin_attack).
func play_telegraph(kind: String, windup: float) -> void:
	if is_host_authority or not alive:
		return
	_telegraph_kind = kind
	_telegraph_left = maxf(windup, 0.05)


func play_hit_fx(weakpoint: bool) -> void:
	if not alive:
		return
	_hurt_left = 0.16
	if weakpoint:
		_hurt_left = 0.22


func _client_tick(delta: float) -> void:
	var k: float = 1.0 - exp(-net_interp_speed * delta)
	global_position = global_position.lerp(net_target_position, k)
	rotation.y = lerp_angle(rotation.y, net_target_yaw, k)
	if delta > 0.0001:
		_client_speed = _prev_client_pos.distance_to(global_position) / delta
		_prev_client_pos = global_position


# =============================================================================
# Physics
# =============================================================================

func _physics_process(delta: float) -> void:
	if not _built:
		return
	_clock += delta
	_anim_time += delta
	if not alive:
		_update_death(delta)
		_update_cosmetics(delta)
		return
	if is_host_authority:
		if ai_enabled:
			_host_tick(delta)
		else:
			_gravity_only_tick(delta)
	else:
		_client_tick(delta)
	_update_cosmetics(delta)


func _gravity_only_tick(delta: float) -> void:
	var accel: float = float(type_def.get("acceleration", 10.0))
	velocity.x = move_toward(velocity.x, 0.0, accel * delta)
	velocity.z = move_toward(velocity.z, 0.0, accel * delta)
	if not is_on_floor():
		velocity.y -= float(type_def.get("gravity", 24.0)) * delta
	else:
		velocity.y = 0.0
	move_and_slide()


func _host_tick(delta: float) -> void:
	# --- target upkeep -------------------------------------------------------
	_target_refresh_left -= delta
	if _target_refresh_left <= 0.0 or not _target_valid():
		_target_refresh_left = float(type_def.get("target_refresh", 0.8))
		_refresh_target()

	# --- windup completion ---------------------------------------------------
	if _windup_left > 0.0:
		_windup_left -= delta
		if _windup_left <= 0.0:
			_windup_left = 0.0
			_execute_attack()

	# --- volley bursts continue independently of the windup ------------------
	_tick_volley(delta)

	# --- AI decisions at the species interval --------------------------------
	var interval: float = float(type_def.get("ai_interval", 0.15))
	ai_accum += delta
	var guard: int = 0
	while ai_accum >= interval and guard < 4:
		ai_accum -= interval
		_think(float(interval))
		guard += 1

	# --- movement ------------------------------------------------------------
	_apply_movement(delta)


func _apply_movement(delta: float) -> void:
	var dir: Vector3 = _desired_dir
	var speed_scale: float = _desired_speed_scale
	if _recovery_left > 0.0:
		_recovery_left -= delta
		# Recover by sidestepping (mostly sideways, a little toward the target).
		dir = _recovery_dir * 0.85 + dir * 0.3
		if dir.length_squared() > 0.0001:
			dir = dir.normalized()
		speed_scale = maxf(speed_scale, 0.8)
		if _recovery_left <= 0.0:
			_recovery_dir = Vector3.ZERO
	if _windup_left > 0.0:
		# Brace while winding up: little or no travel.
		speed_scale = minf(speed_scale, 0.12)
	if _volley_left > 0:
		dir = Vector3.ZERO
		speed_scale = 0.0

	if _facing_dir.length_squared() > 0.0001:
		var target_yaw: float = atan2(_facing_dir.x, _facing_dir.z)
		var turn_speed: float = float(type_def.get("turn_speed", 2.5))
		rotation.y = lerp_angle(rotation.y, target_yaw, clampf(turn_speed * delta, 0.0, 1.0))

	var max_speed: float = float(type_def.get("move_speed", 3.0)) * speed_scale
	var accel: float = float(type_def.get("acceleration", 10.0))
	velocity.x = move_toward(velocity.x, dir.x * max_speed, accel * delta)
	velocity.z = move_toward(velocity.z, dir.z * max_speed, accel * delta)
	if not is_on_floor():
		velocity.y -= float(type_def.get("gravity", 24.0)) * delta
	elif velocity.y < 0.0:
		velocity.y = 0.0

	var before: Vector3 = global_position
	move_and_slide()

	# --- stuck detection / traversal recovery --------------------------------
	var moved: float = Vector2(global_position.x - before.x, global_position.z - before.z).length()
	var expected: float = max_speed * delta
	if _wants_move and _windup_left <= 0.0 and _volley_left <= 0 and expected > 0.0002:
		if moved < expected * 0.25:
			stuck_time += delta
		else:
			stuck_time = maxf(stuck_time - delta * 2.0, 0.0)
	else:
		stuck_time = maxf(stuck_time - delta * 2.0, 0.0)

	_climb_cd = maxf(_climb_cd - delta, 0.0)
	if stuck_time > 0.5 and _climb_cd <= 0.0 and _wants_move and _windup_left <= 0.0:
		_climb_cd = 0.3
		_try_climb()
	if stuck_time > 2.0:
		_start_recovery()
	if global_position.y < -25.0:
		_relocate_to_home()


# =============================================================================
# AI
# =============================================================================

func _think(interval: float) -> void:
	if not _target_valid():
		_desired_dir = Vector3.ZERO
		_desired_speed_scale = 0.0
		_wants_move = false
		_facing_dir = Vector3.ZERO
		ai_state = STATE_IDLE
		return

	var aim: Vector3 = _aim_point()
	var flat: Vector3 = Vector3(aim.x - global_position.x, 0.0, aim.z - global_position.z)
	var dist: float = flat.length()
	var dir: Vector3
	if dist > 0.02:
		dir = flat / dist
	else:
		dir = Vector3(sin(rotation.y), 0.0, cos(rotation.y))
	_facing_dir = dir

	# --- attack decisions ------------------------------------------------------
	if _windup_left <= 0.0 and _volley_left <= 0:
		_try_begin_attack(dist, aim)

	# --- movement decision -----------------------------------------------------
	var sep: Vector3 = _separation_vector()
	var desired: Vector3 = Vector3.ZERO
	var speed_scale: float = 0.0
	var wants: bool = false

	if enemy_type == Catalog.TYPE_SCUTTLER:
		var stop_range: float = float(type_def.get("stop_range", 1.5))
		if dist > stop_range:
			desired = dir + sep * 1.1
			speed_scale = 1.0
			wants = true
		else:
			desired = sep * 0.6
			speed_scale = 0.3 if sep.length_squared() > 0.01 else 0.0
			wants = false
		ai_state = STATE_ATTACK if _windup_left > 0.0 else (STATE_CHASE if wants else STATE_IDLE)

	elif enemy_type == Catalog.TYPE_CARAPACE:
		_strafe_timer -= interval
		if _strafe_timer <= 0.0:
			_strafe_sign = 1.0 if _rng.randf() < 0.5 else -1.0
			_strafe_timer = _rng.randf_range(2.2, 4.2)
		var preferred: float = float(type_def.get("preferred_range", 16.0))
		var too_close: float = float(type_def.get("too_close_range", 8.0))
		if dist > preferred + 2.0:
			desired = dir + sep * 1.4
			speed_scale = 1.0
			wants = true
		elif dist < too_close:
			desired = -dir + sep * 0.8
			speed_scale = float(type_def.get("retreat_speed_scale", 0.8))
			wants = true
		else:
			var tangent: Vector3 = Vector3(-dir.z, 0.0, dir.x) * _strafe_sign
			desired = tangent + sep * 0.5
			speed_scale = 0.42
			wants = desired.length_squared() > 0.02
		ai_state = STATE_ATTACK if _windup_left > 0.0 else (STATE_CHASE if wants else STATE_IDLE)

	else:  # colossus
		var slam_approach: float = float(type_def.get("slam_approach_range", 7.5))
		if dist > slam_approach:
			desired = dir + sep * 1.2
			speed_scale = 1.0
			wants = true
		else:
			desired = Vector3.ZERO
			speed_scale = 0.0
			wants = false
		ai_state = STATE_ATTACK if _windup_left > 0.0 else (STATE_CHASE if wants else STATE_IDLE)

	if wants:
		desired = _avoid_terrain(desired)
		if desired.length_squared() > 0.0001:
			desired = desired.normalized()
	_desired_dir = desired
	_desired_speed_scale = speed_scale
	_wants_move = wants


func _try_begin_attack(dist: float, aim: Vector3) -> void:
	var cooldown: float = float(type_def.get("attack_cooldown", 1.0)) * attack_cooldown_scale
	if enemy_type == Catalog.TYPE_SCUTTLER:
		if dist <= float(type_def.get("attack_range", 2.2)) and _clock - last_attack_time >= cooldown:
			_begin_attack("melee", float(type_def.get("attack_windup", 0.3)))
	elif enemy_type == Catalog.TYPE_CARAPACE:
		if dist <= float(type_def.get("melee_range", 4.5)) and _clock - last_attack_time >= cooldown:
			_begin_attack("carapace_melee", float(type_def.get("melee_windup", 0.4)))
		elif dist <= float(type_def.get("attack_range", 30.0)) and _clock - last_attack_time >= cooldown \
				and _has_line_of_sight(aim):
			_begin_attack("spit", float(type_def.get("attack_windup", 0.7)))
	else:
		var slam_ready: bool = _clock - _last_slam_time >= float(type_def.get("slam_cooldown", 6.0))
		var volley_ready: bool = _clock - _last_volley_time >= float(type_def.get("volley_cooldown", 7.5))
		var slam_reach: float = float(type_def.get("slam_radius", 6.0)) \
				+ float(type_def.get("slam_forward", 2.0))
		if dist <= slam_reach and slam_ready:
			_begin_attack("slam", float(type_def.get("slam_windup", 1.4)))
		elif dist <= float(type_def.get("volley_range", 55.0)) and volley_ready and _has_line_of_sight(aim):
			_begin_attack("volley", float(type_def.get("volley_windup", 0.9)))


func _begin_attack(kind: String, windup: float) -> void:
	pending_attack = kind
	_windup_left = maxf(windup, 0.01)
	_telegraph_left = windup
	_telegraph_kind = kind
	ai_state = STATE_ATTACK
	last_attack_time = _clock
	if kind == "slam":
		_last_slam_time = _clock
	elif kind == "volley":
		_last_volley_time = _clock
	attack_started.emit(enemy_id, kind, windup)


func _execute_attack() -> void:
	var kind: String = pending_attack
	pending_attack = ""
	_telegraph_kind = ""
	if kind == "melee":
		_execute_bite()
	elif kind == "carapace_melee":
		_execute_melee_aoe("carapace_melee")
	elif kind == "spit":
		_execute_spit()
	elif kind == "slam":
		_execute_slam()
	elif kind == "volley":
		_execute_volley()



func _execute_bite() -> void:
	if not _target_valid():
		return
	var aim: Vector3 = _aim_point()
	var flat: Vector3 = Vector3(aim.x - global_position.x, 0.0, aim.z - global_position.z)
	var dist: float = flat.length()
	if dist > float(type_def.get("attack_range", 2.2)) + 0.75:
		return
	var forward: Vector3 = Vector3(sin(rotation.y), 0.0, cos(rotation.y))
	var to_target: Vector3 = flat.normalized() if dist > 0.02 else forward
	if rad_to_deg(forward.angle_to(to_target)) > float(type_def.get("attack_arc_deg", 70.0)) * 0.5:
		return
	var dmg: float = float(type_def.get("attack_damage", 8.0)) + _pack_bonus()
	_damage_mech(target, dmg, aim)
	attack_executed.emit(enemy_id, "melee", _muzzle_world(), to_target,
			float(type_def.get("attack_radius", 1.6)))


func _execute_melee_aoe(kind: String) -> void:
	var radius: float = float(type_def.get("melee_radius", 3.0))
	var damage: float = float(type_def.get("melee_damage", 14.0))
	var center: Vector3 = global_position
	if _target_valid():
		var aim0: Vector3 = _aim_point()
		var d0: float = Vector2(aim0.x - center.x, aim0.z - center.z).length()
		if d0 > radius + 1.5:
			return
	for mech in get_tree().get_nodes_in_group(PLAYER_GROUP):
		if not _is_mech_targetable(mech):
			continue
		var aim: Vector3 = mech.get_aim_point()
		var d: float = Vector2(aim.x - center.x, aim.z - center.z).length()
		if d <= radius and absf(aim.y - center.y) <= 6.0:
			_damage_mech(mech, damage, aim)
	attack_executed.emit(enemy_id, kind, center, Vector3.UP, radius)


func _execute_spit() -> void:
	if not _target_valid():
		return
	var origin: Vector3 = _muzzle_world()
	var aim: Vector3 = _aim_point()
	var dir: Vector3 = aim - origin
	if dir.length_squared() < 0.01:
		return
	dir = dir.normalized()
	_spawn_projectile(origin, dir, float(type_def.get("projectile_speed", 46.0)),
			float(type_def.get("projectile_radius", 0.35)),
			float(type_def.get("attack_damage", 20.0)),
			float(type_def.get("projectile_life", 2.2)), "spit")
	attack_executed.emit(enemy_id, "spit", origin, dir,
			float(type_def.get("projectile_radius", 0.35)))


func _execute_slam() -> void:
	var forward: Vector3 = Vector3(sin(rotation.y), 0.0, cos(rotation.y))
	var center: Vector3 = global_position + forward * float(type_def.get("slam_forward", 2.0))
	var radius: float = float(type_def.get("slam_radius", 6.0))
	var damage: float = float(type_def.get("slam_damage", 55.0))
	for mech in get_tree().get_nodes_in_group(PLAYER_GROUP):
		if not _is_mech_targetable(mech):
			continue
		var aim: Vector3 = mech.get_aim_point()
		var flat: float = Vector2(aim.x - center.x, aim.z - center.z).length()
		if flat <= radius and absf(aim.y - center.y) <= 6.0:
			_damage_mech(mech, damage, aim)
	# Optional terrain crater through the shared world interface (host only).
	var world: Node = _get_world()
	if world != null and world.has_method("apply_impact_damage"):
		world.call("apply_impact_damage", center + Vector3.UP * 0.1,
				float(type_def.get("terrain_slam_radius", 2.5)))
	attack_executed.emit(enemy_id, "slam", center, Vector3.UP, radius)


func _execute_volley() -> void:
	_volley_left = int(type_def.get("volley_salvo", 5))
	_volley_spread = float(type_def.get("volley_spread_deg", 6.0))
	_volley_timer = 0.0
	_fire_volley_shot()
	_volley_left -= 1
	_volley_timer = float(type_def.get("volley_interval", 0.18))
	attack_executed.emit(enemy_id, "volley", _muzzle_world(),
			Vector3(sin(rotation.y), 0.0, cos(rotation.y)), _volley_spread)


func _tick_volley(delta: float) -> void:
	if _volley_left <= 0:
		return
	_volley_timer -= delta
	var guard: int = 0
	while _volley_left > 0 and _volley_timer <= 0.0 and guard < 6:
		guard += 1
		_fire_volley_shot()
		_volley_left -= 1
		_volley_timer += float(type_def.get("volley_interval", 0.18))


func _fire_volley_shot() -> void:
	if not _target_valid():
		return
	var origin: Vector3 = _muzzle_world()
	var aim: Vector3 = _aim_point()
	var dir: Vector3 = aim - origin
	if dir.length_squared() < 0.01:
		return
	dir = dir.normalized()
	var yaw_off: float = deg_to_rad(_rng.randf_range(-_volley_spread, _volley_spread))
	var pitch_off: float = deg_to_rad(_rng.randf_range(-_volley_spread * 0.5, _volley_spread * 0.5))
	dir = dir.rotated(Vector3.UP, yaw_off)
	var right: Vector3 = dir.cross(Vector3.UP)
	if right.length_squared() > 0.01:
		dir = dir.rotated(right.normalized(), pitch_off)
	_spawn_projectile(origin, dir, float(type_def.get("projectile_speed", 38.0)),
			float(type_def.get("projectile_radius", 0.6)),
			float(type_def.get("volley_damage", 12.0)),
			float(type_def.get("projectile_life", 3.0)), "volley")


func _pack_bonus() -> float:
	var count: int = 0
	var radius: float = float(type_def.get("pack_bonus_radius", 4.0))
	for other in get_tree().get_nodes_in_group(ENEMY_GROUP):
		if other == self or not (other is Node3D):
			continue
		if other.has_method("is_alive") and not other.is_alive():
			continue
		if String(other.get_meta("enemy_type", "")) != Catalog.TYPE_SCUTTLER:
			continue
		var opos: Vector3 = (other as Node3D).global_position
		var d: float = Vector2(opos.x - global_position.x, opos.z - global_position.z).length()
		if d <= radius:
			count += 1
			if count >= int(type_def.get("pack_bonus_max", 4)):
				break
	return float(count) * float(type_def.get("pack_bonus_damage", 0.0))


# =============================================================================
# Combat helpers
# =============================================================================

func _damage_mech(mech: Node, amount: float, hit_position: Vector3) -> bool:
	if not _is_mech_targetable(mech):
		return false
	var attacker_pos: Vector3 = global_position + Vector3.UP * (float(type_def.get("collider_height", 1.0)) * 0.5)
	var normal: Vector3 = attacker_pos - hit_position
	if normal.length_squared() < 0.0001:
		normal = Vector3.UP
	normal = normal.normalized()
	# source_peer_id is 0 for enemy attacks; the mech module turns the normal
	# into Game.damage_taken(peer_id, amount, from_direction).
	mech.call("apply_damage", amount, hit_position, normal, 0, false)
	return true


func _spawn_projectile(origin: Vector3, dir: Vector3, speed: float, radius: float,
		damage: float, life: float, kind: String) -> void:
	if director != null and is_instance_valid(director) \
			and director.has_method("spawn_enemy_projectile"):
		director.call("spawn_enemy_projectile", origin, dir, speed, radius, damage,
				life, enemy_id, kind)
		return
	# Director-less fallback (unit tests): spawn the projectile under our parent.
	var parent: Node = get_parent()
	if parent == null:
		return
	var proj: Variant = ProjectileScript.new()
	parent.add_child(proj)
	proj.setup(origin, dir, speed, radius, damage, life, true, self, enemy_id, kind)


func _has_line_of_sight(aim: Vector3) -> bool:
	if not is_inside_tree():
		return false
	var from: Vector3 = _muzzle_world()
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(from, aim, 1)  # terrain only
	query.collide_with_areas = false
	var hit: Dictionary = space.intersect_ray(query)
	return hit.is_empty()


func _avoid_terrain(desired: Vector3) -> Vector3:
	if desired.length_squared() < 0.0001 or not is_inside_tree():
		return desired
	var d: Vector3 = Vector3(desired.x, 0.0, desired.z)
	if d.length_squared() < 0.0001:
		return desired
	d = d.normalized()
	var probe_len: float = 1.6
	if enemy_type == Catalog.TYPE_CARAPACE:
		probe_len = 2.8
	elif enemy_type == Catalog.TYPE_COLOSSUS:
		probe_len = 4.5
	var from: Vector3 = global_position + Vector3.UP * (float(type_def.get("step_height", 1.0)) + 0.35)
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	# Probe above climbable voxel steps, so only tall obstacles trigger steering.
	var angles: Array = [0.0, 30.0, -30.0, 60.0, -60.0]
	for a_deg in angles:
		var cand: Vector3 = d.rotated(Vector3.UP, deg_to_rad(float(a_deg)))
		var query := PhysicsRayQueryParameters3D.create(from, from + cand * probe_len, 1)
		query.collide_with_areas = false
		query.exclude = [get_rid()]
		var hit: Dictionary = space.intersect_ray(query)
		if hit.is_empty():
			return cand
	return desired


func _separation_vector() -> Vector3:
	var sep: Vector3 = Vector3.ZERO
	if not is_inside_tree():
		return sep
	var radius: float = float(type_def.get("separate_radius", 1.5))
	for other in get_tree().get_nodes_in_group(ENEMY_GROUP):
		if other == self or not (other is Node3D):
			continue
		if other.has_method("is_alive") and not other.is_alive():
			continue
		var opos: Vector3 = (other as Node3D).global_position
		var d: Vector3 = Vector3(global_position.x - opos.x, 0.0, global_position.z - opos.z)
		var l: float = d.length()
		if l > 0.0001 and l < radius:
			sep += (d / l) * (1.0 - l / radius)
	var sq: float = sep.length_squared()
	if sq > 1.44:
		sep = sep.normalized() * 1.2
	return sep


func _is_mech_targetable(mech: Variant) -> bool:
	if mech == null or not is_instance_valid(mech):
		return false
	if not (mech is Node3D):
		return false
	var node: Node = mech
	if not node.is_inside_tree():
		return false
	if node.is_queued_for_deletion():
		return false
	if not node.has_method("apply_damage") or not node.has_method("get_aim_point"):
		return false
	if node.has_method("is_alive") and not bool(node.call("is_alive")):
		return false
	return true


func _target_valid() -> bool:
	if target == null or not is_instance_valid(target):
		return false
	if not target.is_inside_tree() or target.is_queued_for_deletion():
		return false
	if target.has_method("is_alive") and not bool(target.call("is_alive")):
		return false
	return true


func _refresh_target() -> void:
	var best: Node3D = null
	var best_dist: float = INF
	for node in get_tree().get_nodes_in_group(PLAYER_GROUP):
		if not _is_mech_targetable(node):
			continue
		var d: float = (node as Node3D).global_position.distance_squared_to(global_position)
		if d < best_dist:
			best_dist = d
			best = node
	target = best


func _aim_point() -> Vector3:
	if _target_valid() and target.has_method("get_aim_point"):
		return target.call("get_aim_point")
	if _target_valid():
		return target.global_position + Vector3.UP * 2.0
	return global_position


func _muzzle_world() -> Vector3:
	if _muzzle != null and is_instance_valid(_muzzle):
		return _muzzle.global_position
	var h: float = float(type_def.get("collider_height", 1.0)) * 0.6
	return global_position + Vector3.UP * h


func _get_world() -> Node:
	if _world_cache != null and is_instance_valid(_world_cache):
		return _world_cache
	var game: Node = get_node_or_null("/root/Game")
	if game != null:
		var w: Variant = game.get("world")
		if w is Node and is_instance_valid(w):
			_world_cache = w
			return w
	if is_inside_tree():
		var n: Node = get_tree().get_first_node_in_group("voxel_world")
		if n != null:
			_world_cache = n
			return n
	return null


# =============================================================================
# Stuck recovery / traversal
# =============================================================================

func _try_climb() -> bool:
	if not is_inside_tree():
		return false
	if not is_on_wall():
		return false
	var step_h: float = float(type_def.get("step_height", 1.0))
	var dir_h: Vector3 = Vector3(velocity.x, 0.0, velocity.z)
	if dir_h.length() < 0.4:
		dir_h = _desired_dir
	if dir_h.length_squared() < 0.0001:
		return false
	dir_h = dir_h.normalized()
	# Is there room to rise one voxel and then step forward?
	if test_move(global_transform, Vector3(0.0, step_h, 0.0)):
		return false
	var up_transform := Transform3D(global_transform.basis, global_transform.origin + Vector3(0.0, step_h, 0.0))
	if test_move(up_transform, dir_h * 0.75):
		return false
	global_position += Vector3(0.0, step_h, 0.0)
	velocity.y = 0.0
	return true


func _start_recovery() -> void:
	var base_dir: Vector3 = Vector3.ZERO
	if _target_valid():
		var aim: Vector3 = _aim_point()
		base_dir = Vector3(aim.x - global_position.x, 0.0, aim.z - global_position.z)
	if base_dir.length_squared() < 0.0001:
		base_dir = Vector3(sin(rotation.y), 0.0, cos(rotation.y))
	base_dir = base_dir.normalized()
	var side: float = 1.0 if _rng.randf() < 0.5 else -1.0
	_recovery_dir = base_dir.rotated(Vector3.UP, side * PI * 0.5 + _rng.randf_range(-0.5, 0.5))
	_recovery_left = 1.1
	stuck_time = 0.0
	_stuck_recoveries += 1
	if is_on_floor():
		velocity.y = float(type_def.get("jump_speed", 6.0))
	if _stuck_recoveries >= 3:
		_stuck_recoveries = 0
		_relocate()


## Small collision-checked sidestep when climbing and sidestepping both fail.
func _relocate() -> bool:
	if not is_inside_tree():
		return false
	# Try lateral first, then backward, then diagonals.
	var forward: Vector3 = Vector3(sin(rotation.y), 0.0, cos(rotation.y))
	var right: Vector3 = Vector3(forward.z, 0.0, -forward.x)
	var options: Array = [right * 0.9, -right * 0.9, -forward * 0.9,
		(right + forward).normalized() * 0.9, (-right + forward).normalized() * 0.9,
		(right - forward).normalized() * 0.9, (-right - forward).normalized() * 0.9]
	for off in options:
		var motion: Vector3 = off
		if not test_move(global_transform, motion):
			global_position += motion
			velocity = Vector3.ZERO
			stuck_time = 0.0
			return true
	return false


func _relocate_to_home() -> void:
	var home: Vector3 = spawn_home if spawn_home != Vector3.ZERO else global_position
	global_position = home + Vector3(0.0, 0.3, 0.0)
	velocity = Vector3.ZERO
	stuck_time = 0.0
	_recovery_left = 0.0


# =============================================================================
# Cosmetics
# =============================================================================

func _update_cosmetics(delta: float) -> void:
	if not alive:
		_set_emission_lit(false, Color.WHITE, 0.0)
		return
	# bob
	if _torso != null:
		var speed: float = Vector2(velocity.x, velocity.z).length() if is_host_authority else _client_speed
		var max_speed: float = maxf(0.1, float(type_def.get("move_speed", 3.0)))
		var factor: float = clampf(speed / max_speed, 0.0, 1.0)
		_bob_phase += delta * (5.0 + speed * 1.4)
		_torso.position.y = _torso_base_y + sin(_bob_phase) * _bob_amp * (0.25 + factor)

	# emissive feedback: hurt flash wins over telegraph
	if _telegraph_left > 0.0:
		_telegraph_left -= delta
		var pulse: float = 0.5 + 0.5 * sin(_anim_time * 24.0)
		_set_emission_lit(true, TELEGRAPH_COLOR, 0.9 + 1.7 * pulse)
		if _model != null:
			_model.scale = Vector3(1.0 + 0.03 * pulse, 1.0 + 0.05 * pulse, 1.0 + 0.03 * pulse)
	elif _hurt_left > 0.0:
		_hurt_left -= delta
		_set_emission_lit(true, HURT_COLOR, 2.3)
		if _model != null and _telegraph_left <= 0.0:
			_model.scale = Vector3.ONE
	else:
		_set_emission_lit(false, Color.WHITE, 0.0)
		if _model != null:
			_model.scale = Vector3.ONE


func _set_emission_lit(lit: bool, color: Color, energy: float) -> void:
	if lit:
		for i in _materials.size():
			var mat: Variant = _materials[i]
			if not (mat is StandardMaterial3D):
				continue
			(mat as StandardMaterial3D).emission_enabled = true
			(mat as StandardMaterial3D).emission = color
			(mat as StandardMaterial3D).emission_energy_multiplier = energy
		_emission_lit = true
	elif _emission_lit:
		for i in _materials.size():
			var mat: Variant = _materials[i]
			if not (mat is StandardMaterial3D):
				continue
			if i < _emission_bases.size():
				var base: Dictionary = _emission_bases[i]
				(mat as StandardMaterial3D).emission_enabled = bool(base.get("enabled", false))
				(mat as StandardMaterial3D).emission = base.get("color", Color.BLACK)
				(mat as StandardMaterial3D).emission_energy_multiplier = float(base.get("energy", 1.0))
		_emission_lit = false
