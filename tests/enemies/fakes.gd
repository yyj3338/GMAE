extends RefCounted
## Shared test doubles for the part 3 headless tests.
##
## They mirror the subset of the shared contract that the enemy/mission modules
## are allowed to use:
##   FakeGame  - the Game autoload surface (signals, world/net, finish_mission)
##   FakeNet   - the NetService surface (players, host/solo, peer_left)
##   FakeWorld - voxel world surface (spawn points, impact damage) + a flat
##               physics floor so enemies can actually walk in tests.
##
## Usage: const Fakes = preload("res://tests/enemies/fakes.gd")

class FakeGame extends Node:
	enum Phase { MENU, LOBBY, MISSION, RESULT }
	const DEFAULT_LOADOUT := {
		"torso": "torso_ranger",
		"left_arm": "arm_autocannon",
		"right_arm": "arm_autocannon",
		"legs": "legs_biped",
		"backpack": "pack_thruster",
		"left_shoulder": "shoulder_empty",
		"right_shoulder": "shoulder_empty",
	}

	signal phase_changed(phase: int)
	signal mission_ended(result: String, stats: Dictionary)
	signal player_status_changed(peer_id: int, status: Dictionary)
	signal player_died(peer_id: int)
	signal hit_confirmed(peer_id: int, weakpoint: bool, killed: bool, world_position: Vector3)
	signal damage_taken(peer_id: int, amount: float, from_direction: Vector3)
	signal enemy_count_changed(alive: int, remaining: int)
	signal wave_changed(wave_index: int, total_waves: int, state: String)
	signal mission_notice(text: String, severity: int)

	var phase: int = Phase.MISSION
	var world: Node = null
	var net: Node = null
	var last_result: Dictionary = {}

	var finish_calls: Array = []
	var wave_log: Array = []
	var count_log: Array = []
	var notice_log: Array = []
	var mission_ended_count: int = 0

	func _ready() -> void:
		wave_changed.connect(_on_wave_changed)
		enemy_count_changed.connect(_on_enemy_count_changed)
		mission_notice.connect(_on_mission_notice)
		mission_ended.connect(_on_mission_ended)

	func _on_wave_changed(wave_index: int, total_waves: int, state: String) -> void:
		wave_log.append([wave_index, total_waves, state])

	func _on_enemy_count_changed(alive: int, remaining: int) -> void:
		count_log.append([alive, remaining])

	func _on_mission_notice(text: String, severity: int) -> void:
		notice_log.append([text, severity])

	func _on_mission_ended(result: String, stats: Dictionary) -> void:
		mission_ended_count += 1

	func set_phase(new_phase: int) -> void:
		phase = new_phase
		phase_changed.emit(new_phase)

	func finish_mission(result: String, stats: Dictionary) -> void:
		finish_calls.append({"result": result, "stats": stats.duplicate(true)})
		last_result = {"result": result, "stats": stats.duplicate(true)}
		mission_ended.emit(result, stats)


class FakeNet extends Node:
	signal roster_changed(players: Array)
	signal peer_left(peer_id: int)
	signal disconnected(reason: String)
	signal connection_failed(reason: String)

	var room_code: String = "TEST"
	var players: Array = []
	var host: bool = true
	var solo: bool = true
	var local_id: int = 1
	## NetService.get_mode(): "" (Mode.NONE / no session), "solo", "host", "client".
	## Left empty by default is NOT what production nets do, so tests set it
	## explicitly when they exercise the no-session fallback.
	var mode: String = ""

	func get_mode() -> String:
		return mode

	func is_host() -> bool:
		return host

	func is_solo() -> bool:
		return solo

	func get_local_id() -> int:
		return local_id

	func get_players() -> Array:
		return players

	func leave_game() -> void:
		pass


## A strict-contract net: only the methods listed in the shared NetService
## contract, deliberately NO get_mode()/get_unique_id()/etc. EnemyManager must
## only call contract methods on it (regression guard for non-contract calls).
class StrictContractNet extends Node:
	signal roster_changed(players: Array)
	signal peer_left(peer_id: int)
	signal disconnected(reason: String)
	signal connection_failed(reason: String)

	var room_code: String = "STRICT"
	var players: Array = []
	var host: bool = true
	var solo: bool = false
	var local_id: int = 1

	func is_host() -> bool:
		return host

	func is_solo() -> bool:
		return solo

	func get_local_id() -> int:
		return local_id

	func get_players() -> Array:
		return players

	func leave_game() -> void:
		pass


class FakeWorld extends Node3D:
	var spawn_points: Array = []
	var impact_calls: Array = []
	var floor_built: bool = false

	func _ready() -> void:
		add_to_group("voxel_world")

	func get_enemy_spawn_points() -> Array:
		return spawn_points

	func apply_impact_damage(global_pos: Vector3, radius: float) -> void:
		impact_calls.append({"position": global_pos, "radius": radius})

	## Flat static floor whose top surface sits at y = 0.
	func build_floor(half_extent: float = 80.0) -> void:
		if floor_built:
			return
		floor_built = true
		var body := StaticBody3D.new()
		body.name = "TestFloor"
		body.collision_layer = 1
		body.collision_mask = 0
		var shape := BoxShape3D.new()
		shape.size = Vector3(half_extent * 2.0, 1.0, half_extent * 2.0)
		var cs := CollisionShape3D.new()
		cs.shape = shape
		body.add_child(cs)
		body.position = Vector3(0.0, -0.5, 0.0)
		add_child(body)


## Player-mech contract double; extends Node3D so it has a world position and
## can be found through get_tree().get_nodes_in_group("player_mech").
class FakeMech extends CharacterBody3D:
	const GROUP_PLAYER := "player_mech"
	const GROUP_DAMAGEABLE := "damageable"

	signal damaged(amount: float, from_position: Vector3, attacker_id: int)

	var peer_id: int = 1
	var max_armor: float = 100.0
	var armor: float = 100.0
	var alive: bool = true
	var damage_events: Array = []

	func _ready() -> void:
		add_to_group(GROUP_PLAYER)
		add_to_group(GROUP_DAMAGEABLE)
		set_meta("peer_id", peer_id)
		collision_layer = 2
		collision_mask = 1 | 2 | 3
		armor = max_armor
		var shape := CapsuleShape3D.new()
		shape.radius = 0.9
		shape.height = 5.2
		var cs := CollisionShape3D.new()
		cs.shape = shape
		cs.position = Vector3(0.0, 2.6, 0.0)
		add_child(cs)

	func get_peer_id() -> int:
		return peer_id

	func is_alive() -> bool:
		return alive

	func get_aim_point() -> Vector3:
		return global_position + Vector3(0.0, 2.4, 0.0)

	func apply_damage(amount: float, hit_position: Vector3, hit_normal: Vector3,
			source_peer_id: int = 0, is_weakpoint: bool = false) -> bool:
		damage_events.append({
			"amount": amount,
			"hit_position": hit_position,
			"hit_normal": hit_normal,
			"source_peer_id": source_peer_id,
			"is_weakpoint": is_weakpoint,
		})
		emit_signal("damaged", amount, hit_position, source_peer_id)
		if not alive:
			return false
		armor = maxf(armor - amount, 0.0)
		if armor <= 0.0:
			alive = false
			return true
		return false

	func total_damage() -> float:
		var total: float = 0.0
		for entry in damage_events:
			total += float(entry["amount"])
		return total

	func reset_damage_log() -> void:
		damage_events.clear()