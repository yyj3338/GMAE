class_name EnemyManager
extends Node3D
## Mission director for the GMAE vertical slice (part 3).
##
## Loaded by the phase-1 Main when Game.phase becomes MISSION (after World and
## MechManager, before the HUD). It owns:
##   * spawning the three enemy species on the world's enemy spawn points,
##   * the three-wave state machine (MissionState) and mission notices,
##   * victory (all 3 waves cleared) / defeat (all players dead or gone),
##   * kill/armor/time statistics and the single Game.finish_mission() call,
##   * host -> client enemy sync (spawn / 12 Hz poses / death / events / finish).
##
## Only the host runs AI, damage and wave logic. Clients receive reliable
## spawn/remove/wave/finish RPCs and unreliable pose/telegraph RPCs, and never
## apply damage or advance the wave state on their own.
##
## Node path stability: all RPCs are declared on this node, so the node must
## exist under the same absolute scene-tree path on every peer for the duration
## of the mission (phase-1 Main loads res://src/enemies/enemy_manager.tscn on
## every peer when the phase becomes MISSION).
##
## Standalone/testing entry points: assign game_override / world_override /
## options_override BEFORE add_child(). With no Game autoload and no overrides,
## the module behaves as a solo host with player id 1, like the contract asks.

signal wave_state_changed(wave_index: int, total_waves: int, state: String)
signal enemy_counts_changed(alive: int, remaining: int)
signal enemy_spawned(enemy_id: int, enemy_type: String)
signal enemy_removed(enemy_id: int)
signal notice_sent(text: String, severity: int)
signal mission_started()
signal mission_completed(result: String, stats: Dictionary)

const Catalog = preload("res://src/enemies/enemy_catalog.gd")
const StateScript = preload("res://src/mission/mission_state.gd")
const StatsScript = preload("res://src/mission/mission_stats.gd")
const EnemyScript = preload("res://src/enemies/enemy_base.gd")
const ProjectileScript = preload("res://src/enemies/enemy_projectile.gd")

const WAVE_DEFS_PATH := "res://src/mission/wave_defs.json"
const DEFAULT_WAVES: Array = [
	{"scuttler": 8},
	{"scuttler": 6, "carapace": 2},
	{"colossus": 1, "scuttler": 4},
]
const DEFAULT_EXTRA_SCUTTLERS: Array = [2, 1, 1]

## Wait before the first wave so clients can bring the manager into the tree
## before the first reliable RPCs arrive (only when remote peers exist).
const NET_READY_GRACE := 0.75
## Time between "clients received finish" and the host calling
## Game.finish_mission, so clients store last_result before the RESULT switch.
const FINISH_CONVERGENCE_DELAY := 0.25
const STATE_NET_INTERVAL := 1.0 / 12.0
const ENEMY_CORPSE_TIME := 0.9
const ENEMY_CORPSE_TIME_CLIENT := 1.0
const MAX_EXTRA_PLAYERS := 3
const PLAYER_GROUP := "player_mech"

# --- injection points (tests / integration) -----------------------------------
var game_override: Node = null
var world_override: Node = null
var host_override: int = -1          # -1 auto, 0 force client, 1 force host
var options_override: Dictionary = {}

# --- resolved refs ------------------------------------------------------------
var _game: Node = null
var _net: Node = null
var _world: Node = null
var _is_host: bool = true
var _initialized: bool = false

# --- mission state -------------------------------------------------------------
var _state: Variant = null
var _stats: Variant = null
var _roster_ids: Array = []
var _player_alive: Dictionary = {}     # peer_id -> bool (still fighting)
var _waves: Array = []
var _hp_scale: float = 1.0

var _enemies: Dictionary = {}          # enemy_id (int) -> EnemyBody node
var _next_enemy_id: int = 1
var _spawn_cursor: int = 0
var _spawn_fail_count: int = 0
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()

var _removals: Array = []              # [{"node": Node, "left": float}]
var _projectiles: Array = []
var _cleanup_timer: float = 0.0

var _mission_begun: bool = false
var _begin_grace_left: float = 0.0
var _mission_elapsed: float = 0.0
var _start_delay: float = 3.0
var _wave_gap: float = 5.0
var _spawn_interval: float = 0.45
var _max_concurrent: int = 30
var _state_net_interval: float = STATE_NET_INTERVAL
var _state_net_accum: float = 0.0

var _finished: bool = false
var _result: String = ""
var _last_emitted_counts: Vector2i = Vector2i(-1, -1)
var _local_finish_committed: bool = false
var _pending_finish_delay: float = -1.0
var _pending_finish_result: String = ""
var _pending_finish_stats: Dictionary = {}


func _ready() -> void:
	add_to_group("enemy_manager")
	_init_mission()


# =============================================================================
# Initialization
# =============================================================================

func _init_mission() -> void:
	if _initialized:
		return
	_game = _pick_override(game_override)
	if _game == null:
		_game = get_node_or_null("/root/Game")
	if _game != null:
		var n: Variant = _game.get("net")
		if n is Node and is_instance_valid(n):
			_net = n

	_is_host = _determine_host()
	_world = _resolve_world_direct()
	_rng.seed = 20261219
	_next_enemy_id = 1
	_spawn_cursor = 0
	_spawn_fail_count = 0
	_enemies.clear()
	_removals.clear()
	_projectiles.clear()
	_finished = false
	_result = ""
	_mission_begun = false
	_mission_elapsed = 0.0
	_last_emitted_counts = Vector2i(-1, -1)
	_local_finish_committed = false
	_pending_finish_delay = -1.0
	_roster_ids = _read_roster()
	_player_alive.clear()
	for pid in _roster_ids:
		_player_alive[int(pid)] = true
	_stats = StatsScript.new()
	_stats.register_players(_roster_ids)
	_hp_scale = Catalog.hp_scale_for_player_count(_roster_ids.size())

	var cfg: Dictionary = _load_wave_config()
	_start_delay = float(cfg.get("start_delay", 3.0))
	_wave_gap = float(cfg.get("wave_gap", 5.0))
	_spawn_interval = float(cfg.get("spawn_interval", 0.45))
	_max_concurrent = maxi(1, int(cfg.get("max_concurrent", 30)))
	_state_net_interval = maxf(0.02, float(cfg.get("net_state_interval", STATE_NET_INTERVAL)))
	_waves = _build_waves(cfg)

	var start_grace: float = 0.0
	if _is_host and _has_clients():
		start_grace = NET_READY_GRACE
	_begin_grace_left = float(cfg.get("start_grace", start_grace))

	if _is_host:
		_state = StateScript.new()
		_state.setup(_waves, {
			"start_delay": _start_delay,
			"wave_gap": _wave_gap,
			"spawn_interval": _spawn_interval,
			"max_concurrent": _max_concurrent,
		})
		_state.wave_changed.connect(_on_state_wave)
		_state.notice_requested.connect(_on_state_notice)
	else:
		_state = null

	_connect_signals()
	_initialized = true


func _connect_signals() -> void:
	if _game != null and _game.has_signal("player_died"):
		var cb: Callable = Callable(self, "_on_player_died")
		if not _game.is_connected("player_died", cb):
			_game.connect("player_died", cb)
	if _net != null and _net.has_signal("peer_left"):
		var cb2: Callable = Callable(self, "_on_peer_left")
		if not _net.is_connected("peer_left", cb2):
			_net.connect("peer_left", cb2)


func _pick_override(node: Node) -> Node:
	if node != null and is_instance_valid(node):
		return node
	return null


func _determine_host() -> bool:
	if host_override >= 0:
		return host_override == 1
	if _net == null:
		# Contract: Game.net == null means standalone solo play = local host.
		return true
	# NetService mode: "" = Mode.NONE (no session: the phase was switched
	# directly, e.g. an integration test calling Game.set_phase(MISSION)).
	# With no session there is nobody to be a client of, so run as the
	# standalone host. With a real session (solo / host / client) the
	# NetService verdict is authoritative. Only the documented get_mode()
	# accessor is used; a net without get_mode() falls through to is_host().
	if _net.has_method("get_mode"):
		var mode_val: Variant = _net.call("get_mode")
		if typeof(mode_val) == TYPE_STRING and String(mode_val) == "":
			return true
	if _net.has_method("is_host"):
		return bool(_net.call("is_host"))
	if is_inside_tree():
		return multiplayer.is_server()
	return true


func _resolve_world_direct() -> Node:
	if world_override != null and is_instance_valid(world_override):
		return world_override
	if _game != null:
		var w: Variant = _game.get("world")
		if w is Node and is_instance_valid(w):
			return w
	if is_inside_tree():
		var n: Node = get_tree().get_first_node_in_group("voxel_world")
		if n != null:
			return n
	return null


func _resolve_world() -> Node:
	if _world != null and is_instance_valid(_world):
		return _world
	_world = _resolve_world_direct()
	return _world


func _read_roster() -> Array:
	var ids: Array = []
	if _net != null and _net.has_method("get_players"):
		var players: Variant = _net.call("get_players")
		if players is Array:
			for entry in (players as Array):
				if entry is Dictionary and (entry as Dictionary).has("id"):
					var pid: int = int((entry as Dictionary)["id"])
					if not ids.has(pid):
						ids.append(pid)
	if ids.is_empty():
		# No roster: either there is no NetService session (get_players() is
		# empty in Mode.NONE) or it is still booting. The local player is the
		# host; get_local_id() is 0 in Mode.NONE, so fall back to 1.
		var local_id: int = 1
		if _net != null and _net.has_method("get_local_id"):
			local_id = int(_net.call("get_local_id"))
		ids = [local_id if local_id > 0 else 1]
	return ids


func _load_wave_config() -> Dictionary:
	var cfg: Dictionary = {}
	var f: FileAccess = FileAccess.open(WAVE_DEFS_PATH, FileAccess.READ)
	if f != null:
		var text: String = f.get_as_text()
		f.close()
		var parsed: Variant = JSON.parse_string(text)
		if parsed is Dictionary:
			cfg = parsed
		else:
			push_warning("EnemyManager: wave_defs.json 解析失败，使用内置波次")
	else:
		push_warning("EnemyManager: 无法读取 %s，使用内置波次" % WAVE_DEFS_PATH)
	if not cfg.has("waves"):
		cfg["waves"] = DEFAULT_WAVES
	for key in options_override.keys():
		cfg[key] = options_override[key]
	return cfg


func _build_waves(cfg: Dictionary) -> Array:
	var waves: Array = []
	var raw: Variant = cfg.get("waves", DEFAULT_WAVES)
	if not (raw is Array):
		raw = DEFAULT_WAVES
	var extras: Variant = cfg.get("per_extra_player_scuttlers", DEFAULT_EXTRA_SCUTTLERS)
	if not (extras is Array):
		extras = DEFAULT_EXTRA_SCUTTLERS
	var extra_players: int = clampi(_roster_ids.size() - 1, 0, MAX_EXTRA_PLAYERS)
	for i in (raw as Array).size():
		var entry: Variant = (raw as Array)[i]
		var wave_copy: Dictionary = {}
		if entry is Dictionary:
			for key in (entry as Dictionary).keys():
				var count: int = int((entry as Dictionary)[key])
				if count > 0:
					wave_copy[String(key)] = count
			var per_extra: int = 0
			if i < (extras as Array).size():
				per_extra = int((extras as Array)[i])
			if per_extra > 0 and extra_players > 0:
				wave_copy["scuttler"] = int(wave_copy.get("scuttler", 0)) + per_extra * extra_players
		if not wave_copy.is_empty():
			waves.append(wave_copy)
	if waves.is_empty():
		waves = (DEFAULT_WAVES as Array).duplicate(true)
	return waves


# =============================================================================
# Per-frame mission loop (host only; clients are RPC driven)
# =============================================================================

func _process(delta: float) -> void:
	if not _initialized:
		return
	# Delayed host-side finish commit (after clients got the finish RPC).
	if _pending_finish_delay >= 0.0:
		_pending_finish_delay -= delta
		if _pending_finish_delay <= 0.0:
			_pending_finish_delay = -1.0
			_commit_local_finish()
	_tick_removals(delta)
	_cleanup_timer -= delta
	if _cleanup_timer <= 0.0:
		_cleanup_timer = 1.0
		_cleanup_projectiles()
	if _finished or not _is_host or _state == null:
		return

	# Countdown before the very first wave (network grace + mission countdown).
	if not _mission_begun:
		_begin_grace_left -= delta
		if _begin_grace_left > 0.0:
			return
		_state.begin()
		_mission_begun = true
		mission_started.emit()

	var spawns: Array = _state.step(delta)
	for req in spawns:
		_handle_spawn_request(req)
	_mission_elapsed += delta
	if _stats != null:
		_stats.waves_cleared = int(_state.waves_cleared)
	_emit_counts_if_changed()

	# ~12 Hz pose snapshot for clients (unreliable, ordered).
	_state_net_accum += delta
	if _state_net_accum >= _state_net_interval:
		_state_net_accum = 0.0
		_broadcast_enemy_states()

	# Defeat first (all players dead / gone wins over a simultaneous clear).
	_check_defeat()
	if _finished:
		return
	# Victory: 3 waves cleared and the field is empty.
	if _state.is_finished() and _state.all_waves_cleared():
		_finish("victory")


func _check_defeat() -> void:
	if _finished or not _is_host:
		return
	if _player_alive.is_empty():
		_finish("defeat")
		return
	for pid in _player_alive.keys():
		if bool(_player_alive[pid]):
			return
	_finish("defeat")


# =============================================================================
# Spawning
# =============================================================================

func _handle_spawn_request(req: Dictionary) -> void:
	var enemy_type: String = String(req.get("type", Catalog.TYPE_SCUTTLER))
	if not Catalog.is_valid_type(enemy_type):
		enemy_type = Catalog.TYPE_SCUTTLER
	var points: Array = _get_spawn_points()
	if points.is_empty():
		# World not ready yet or no spawn points: retry after the next interval.
		_state.report_spawn_failed()
		_spawn_fail_count += 1
		if _spawn_fail_count == 1 or _spawn_fail_count % 40 == 0:
			push_warning("EnemyManager: 暂无可用敌人出生点，稍后重试 (#%d)" % _spawn_fail_count)
		return
	if _enemies.size() >= _max_concurrent:
		_state.report_spawn_failed()
		return
	var pos: Vector3 = _pick_spawn_position(enemy_type, points)
	var yaw: float = _facing_yaw_for(pos)
	var eid: int = _next_enemy_id
	_next_enemy_id += 1

	var enemy: Variant = EnemyScript.new()
	add_child(enemy)
	enemy.setup(enemy_type, eid, true, _hp_scale, self)
	enemy.global_position = pos
	enemy.rotation.y = yaw
	enemy.spawn_home = pos
	enemy.net_target_position = pos
	enemy.net_target_yaw = yaw
	enemy.connect("died", _on_enemy_died.bind(enemy))
	enemy.connect("damaged", _on_enemy_damaged.bind(enemy))
	enemy.connect("attack_started", _on_enemy_attack_started.bind(enemy))
	enemy.connect("attack_executed", _on_enemy_attack_executed.bind(enemy))
	_enemies[eid] = enemy
	_state.report_enemy_spawned(enemy_type)
	_spawn_fail_count = 0
	enemy_spawned.emit(eid, enemy_type)
	if _has_clients():
		_net_spawn.rpc(eid, enemy_type, pos, yaw, enemy.hp, enemy.max_hp)
	_emit_counts_if_changed()


func _get_spawn_points() -> Array:
	var world: Node = _resolve_world()
	if world == null or not world.has_method("get_enemy_spawn_points"):
		return []
	var raw: Variant = world.call("get_enemy_spawn_points")
	if not (raw is Array):
		return []
	var out: Array = []
	for p in (raw as Array):
		if p is Vector3:
			out.append(p)
	return out


func _pick_spawn_position(enemy_type: String, points: Array) -> Vector3:
	var avoid_radius: float = 2.4
	var probe_radius: float = 2.2
	if enemy_type == Catalog.TYPE_CARAPACE:
		avoid_radius = 4.6
		probe_radius = 4.0
	elif enemy_type == Catalog.TYPE_COLOSSUS:
		avoid_radius = 11.0
		probe_radius = 9.0

	var best: Vector3 = points[0]
	var best_score: float = -INF
	var count: int = points.size()
	for i in count:
		var p: Vector3 = points[i]
		var player_dist: float = _nearest_player_distance(p)
		var enemy_dist: float = _nearest_enemy_distance(p, 14.0)
		var score: float = minf(player_dist, 40.0) + minf(enemy_dist, 12.0)
		# Spread ties deterministically so scuttler packs use different corners.
		var order_bias: float = float(posmod(i - _spawn_cursor + count, count)) * 0.01
		score += order_bias
		if score > best_score:
			best_score = score
			best = p
	_spawn_cursor += 1

	if _nearest_enemy_distance(best, avoid_radius) < probe_radius and _enemies.size() > 0:
		var angle: float = _rng.randf_range(0.0, TAU)
		var offset: float = avoid_radius * _rng.randf_range(0.7, 1.1)
		best += Vector3(cos(angle), 0.0, sin(angle)) * offset
	return best + Vector3(0.0, 0.15, 0.0)


func _nearest_player_distance(pos: Vector3) -> float:
	var best: float = 1000.0
	if not is_inside_tree():
		return best
	for node in get_tree().get_nodes_in_group(PLAYER_GROUP):
		if not (node is Node3D):
			continue
		if node.has_method("is_alive") and not bool(node.call("is_alive")):
			continue
		var d: float = (node as Node3D).global_position.distance_to(pos)
		if d < best:
			best = d
	return best


func _nearest_enemy_distance(pos: Vector3, limit: float = 1000.0) -> float:
	var best: float = limit
	for eid in _enemies.keys():
		var e: Variant = _enemies[eid]
		if not is_instance_valid(e) or not (e is Node3D):
			continue
		if e.has_method("is_alive") and not bool(e.call("is_alive")):
			continue
		var d: float = (e as Node3D).global_position.distance_to(pos)
		if d < best:
			best = d
	return best


func _facing_yaw_for(pos: Vector3) -> float:
	var nearest: Node3D = null
	var best: float = INF
	if is_inside_tree():
		for node in get_tree().get_nodes_in_group(PLAYER_GROUP):
			if not (node is Node3D):
				continue
			if node.has_method("is_alive") and not bool(node.call("is_alive")):
				continue
			var d: float = (node as Node3D).global_position.distance_squared_to(pos)
			if d < best:
				best = d
				nearest = node
	if nearest != null:
		var dir: Vector3 = nearest.global_position - pos
		if dir.x * dir.x + dir.z * dir.z > 0.0001:
			return atan2(dir.x, dir.z)
	return _rng.randf_range(-PI, PI)


# =============================================================================
# Enemy callbacks (host)
# =============================================================================

func _on_enemy_damaged(enemy_id: int, amount: float, _source_peer_id: int,
		is_weakpoint: bool, killed: bool, _enemy_node: Node) -> void:
	if _stats != null:
		_stats.register_damage(amount)
	if _has_clients() and not _finished:
		_net_hit_fx.rpc(enemy_id, is_weakpoint, killed)


func _on_enemy_attack_started(enemy_id: int, kind: String, windup: float,
		_enemy_node: Node) -> void:
	if _has_clients() and not _finished:
		_net_attack_fx.rpc(enemy_id, kind, windup)


func _on_enemy_attack_executed(_enemy_id: int, kind: String, origin: Vector3,
		_dir: Vector3, radius: float, _enemy_node: Node) -> void:
	if kind == "slam":
		_spawn_ground_ring(origin, radius)
		if _has_clients() and not _finished:
			_net_slam_fx.rpc(origin, radius)


func _on_enemy_died(enemy_id: int, enemy_type: String, killer_peer_id: int,
		enemy_node: Node) -> void:
	_enemies.erase(int(enemy_id))
	if _state != null:
		_state.report_enemy_removed(enemy_type)
	if _stats != null:
		_stats.register_kill(int(killer_peer_id), enemy_type)
	if not _finished:
		enemy_removed.emit(int(enemy_id))
		if _has_clients():
			_net_remove.rpc(int(enemy_id), int(killer_peer_id))
	_schedule_removal(enemy_node, ENEMY_CORPSE_TIME)
	_emit_counts_if_changed()



# --- player lifecycle ---------------------------------------------------------

func _on_player_died(peer_id: int) -> void:
	if not _is_host or _finished:
		return
	var pid: int = int(peer_id)
	if _player_alive.has(pid):
		_player_alive[pid] = false
	_check_defeat()


func _on_peer_left(peer_id: int) -> void:
	if not _is_host or _finished:
		return
	var pid: int = int(peer_id)
	if _player_alive.has(pid):
		_player_alive.erase(pid)
		_check_defeat()


# =============================================================================
# Wave / notice / count events (host local + RPC to clients)
# =============================================================================

func _on_state_wave(wave_index: int, total_waves: int, state: String) -> void:
	_emit_wave(wave_index, total_waves, state)
	if _has_clients():
		_net_wave.rpc(wave_index, total_waves, state)


func _on_state_notice(text: String, severity: int) -> void:
	_emit_notice(text, severity)
	if _has_clients():
		_net_notice.rpc(text, severity)


func _emit_wave(wave_index: int, total_waves: int, state: String) -> void:
	wave_state_changed.emit(wave_index, total_waves, state)
	if _game_signal("wave_changed"):
		_game.emit_signal("wave_changed", wave_index, total_waves, state)


func _emit_notice(text: String, severity: int) -> void:
	notice_sent.emit(text, severity)
	if _game_signal("mission_notice"):
		_game.emit_signal("mission_notice", text, severity)


func _emit_counts_local(alive: int, remaining: int) -> void:
	enemy_counts_changed.emit(alive, remaining)
	if _game_signal("enemy_count_changed"):
		_game.emit_signal("enemy_count_changed", alive, remaining)


func _emit_counts_if_changed() -> void:
	if not _is_host or _state == null or _finished:
		return
	var alive: int = _enemies.size()
	var remaining: int = int(_state.remaining_count())
	if _last_emitted_counts == Vector2i(alive, remaining):
		return
	_last_emitted_counts = Vector2i(alive, remaining)
	_emit_counts_local(alive, remaining)
	if _has_clients():
		_net_counts.rpc(alive, remaining)


func _broadcast_enemy_states() -> void:
	if not _is_host or _enemies.is_empty() or not _has_clients():
		return
	var ids := PackedInt32Array()
	var positions := PackedVector3Array()
	var yaws := PackedFloat32Array()
	var hps := PackedFloat32Array()
	for eid in _enemies.keys():
		var e: Variant = _enemies[eid]
		if not is_instance_valid(e) or not (e is Node3D):
			continue
		if e.has_method("is_alive") and not bool(e.call("is_alive")):
			continue
		ids.append(int(eid))
		positions.append((e as Node3D).global_position)
		yaws.append((e as Node3D).rotation.y)
		hps.append(float(e.get("hp")))
	if ids.is_empty():
		return
	_net_states.rpc(ids, positions, yaws, hps)


# =============================================================================
# Finish
# =============================================================================

func _finish(result: String) -> void:
	if _finished or not _is_host:
		return
	if result != "victory" and result != "defeat":
		result = "defeat"
	_finished = true
	_result = result
	if _state != null:
		_state.abort()
	# Freeze all hostile behaviour and pending shots.
	for eid in _enemies.keys():
		var e: Variant = _enemies[eid]
		if is_instance_valid(e) and e.has_method("set_ai_enabled"):
			e.call("set_ai_enabled", false)
	_clear_projectiles()

	var stats: Dictionary = {}
	if _stats != null:
		if _state != null:
			_stats.waves_cleared = int(_state.waves_cleared)
		_stats.started_at = _mission_elapsed
		stats = _stats.build(_collect_player_armor())
	_finalize_stats(result, stats)

	if _has_clients():
		# Clients store last_result BEFORE the host emits mission_ended (which
		# makes the net layer broadcast the RESULT phase switch to everyone).
		_net_finish.rpc(result, stats)
		_pending_finish_result = result
		_pending_finish_stats = stats
		_pending_finish_delay = FINISH_CONVERGENCE_DELAY
	else:
		_pending_finish_result = result
		_pending_finish_stats = stats
		_commit_local_finish()


func _finalize_stats(result: String, stats: Dictionary) -> void:
	if not stats.has("result"):
		stats["result"] = result


func _commit_local_finish() -> void:
	if _local_finish_committed:
		return
	_local_finish_committed = true
	if _game != null and is_instance_valid(_game) and _game.has_method("finish_mission"):
		_game.call("finish_mission", _pending_finish_result, _pending_finish_stats)
	mission_completed.emit(_pending_finish_result, _pending_finish_stats)


func _collect_player_armor() -> Dictionary:
	var out: Dictionary = {}
	if not is_inside_tree():
		return out
	for mech in get_tree().get_nodes_in_group(PLAYER_GROUP):
		if not (mech is Node3D) or not mech.has_method("get_peer_id"):
			continue
		var pid: int = int(mech.call("get_peer_id"))
		var armor: float = 0.0
		if mech.has_method("get_armor"):
			var v: Variant = mech.call("get_armor")
			if v is float or v is int:
				armor = float(v)
		else:
			var v2: Variant = mech.get("armor")
			if v2 is float or v2 is int:
				armor = float(v2)
		out[pid] = maxf(armor, 0.0)
	return out


# =============================================================================
# Removals / cleanup
# =============================================================================

func _schedule_removal(node: Node, delay: float) -> void:
	if node == null or not is_instance_valid(node):
		return
	_removals.append({"node": node, "left": delay})


func _tick_removals(delta: float) -> void:
	if _removals.is_empty():
		return
	var keep: Array = []
	for entry in _removals:
		var node: Variant = entry.get("node")
		var left: float = float(entry.get("left", 0.0)) - delta
		if node == null or not is_instance_valid(node):
			continue
		if left <= 0.0:
			if not node.is_queued_for_deletion():
				node.queue_free()
			continue
		entry["left"] = left
		keep.append(entry)
	_removals = keep


func _cleanup_projectiles() -> void:
	if _projectiles.is_empty():
		return
	var keep: Array = []
	for p in _projectiles:
		if p != null and is_instance_valid(p) and not p.is_queued_for_deletion():
			keep.append(p)
	_projectiles = keep


func _clear_projectiles() -> void:
	for p in _projectiles:
		if p != null and is_instance_valid(p) and not p.is_queued_for_deletion():
			p.queue_free()
	_projectiles.clear()


func _spawn_ground_ring(center: Vector3, radius: float) -> void:
	if not is_inside_tree():
		return
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.42, 0.1, 0.42)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.no_depth_test = false
	var mesh := CylinderMesh.new()
	mesh.top_radius = 1.0
	mesh.bottom_radius = 1.0
	mesh.height = 0.05
	mesh.radial_segments = 28
	mesh.rings = 1
	var mi := MeshInstance3D.new()
	mi.name = "SlamRingFX"
	mi.mesh = mesh
	mi.material_override = mat
	add_child(mi)
	mi.global_position = Vector3(center.x, center.y + 0.08, center.z)
	mi.scale = Vector3(radius * 0.2, 1.0, radius * 0.2)
	if mi.is_inside_tree():
		var tw: Tween = mi.create_tween()
		tw.tween_property(mi, "scale", Vector3(radius, 1.0, radius), 0.28)
		tw.parallel().tween_property(mat, "albedo_color", Color(1.0, 0.42, 0.1, 0.0), 0.4)
		tw.tween_callback(mi.queue_free)


# =============================================================================
# Host -> client RPCs
# =============================================================================

@rpc("authority", "call_remote", "reliable")
func _net_spawn(enemy_id: int, enemy_type: String, pos: Vector3, yaw: float,
		hp_value: float, max_hp_value: float) -> void:
	if _is_host:
		return
	var eid: int = int(enemy_id)
	if _enemies.has(eid):
		return
	var enemy: Variant = EnemyScript.new()
	add_child(enemy)
	enemy.setup(enemy_type, eid, false, 1.0, self)
	enemy.global_position = pos
	enemy.rotation.y = yaw
	enemy.net_target_position = pos
	enemy.net_target_yaw = yaw
	enemy.hp = hp_value
	enemy.max_hp = max_hp_value
	_enemies[eid] = enemy
	enemy_spawned.emit(eid, enemy_type)


@rpc("authority", "call_remote", "reliable")
func _net_remove(enemy_id: int, _killer_peer_id: int) -> void:
	if _is_host:
		return
	var eid: int = int(enemy_id)
	var enemy: Variant = _enemies.get(eid)
	if enemy == null or not is_instance_valid(enemy):
		_enemies.erase(eid)
		return
	_enemies.erase(eid)
	enemy.apply_net_removed()
	_schedule_removal(enemy, ENEMY_CORPSE_TIME_CLIENT)
	enemy_removed.emit(eid)


@rpc("authority", "call_remote", "unreliable_ordered", 1)
func _net_states(ids: PackedInt32Array, positions: PackedVector3Array,
		yaws: PackedFloat32Array, hps: PackedFloat32Array) -> void:
	if _is_host:
		return
	var count: int = ids.size()
	if positions.size() < count or yaws.size() < count or hps.size() < count:
		return
	for i in count:
		var enemy: Variant = _enemies.get(int(ids[i]))
		if enemy != null and is_instance_valid(enemy):
			enemy.apply_net_state(positions[i], yaws[i], hps[i])


@rpc("authority", "call_remote", "unreliable")
func _net_hit_fx(enemy_id: int, weakpoint: bool, _killed: bool) -> void:
	if _is_host:
		return
	var enemy: Variant = _enemies.get(int(enemy_id))
	if enemy != null and is_instance_valid(enemy):
		enemy.play_hit_fx(weakpoint)


@rpc("authority", "call_remote", "unreliable")
func _net_attack_fx(enemy_id: int, kind: String, windup: float) -> void:
	if _is_host:
		return
	var enemy: Variant = _enemies.get(int(enemy_id))
	if enemy != null and is_instance_valid(enemy):
		enemy.play_telegraph(kind, windup)


@rpc("authority", "call_remote", "unreliable")
func _net_slam_fx(origin: Vector3, radius: float) -> void:
	if _is_host:
		return
	_spawn_ground_ring(origin, radius)


@rpc("authority", "call_remote", "unreliable")
func _net_projectile_fx(origin: Vector3, dir: Vector3, speed: float, radius: float,
		life: float, kind: String) -> void:
	if _is_host:
		return
	if not is_inside_tree():
		return
	var proj: Variant = ProjectileScript.new()
	add_child(proj)
	proj.setup(origin, dir, speed, radius, 0.0, life, false, null, 0, kind)
	_projectiles.append(proj)


@rpc("authority", "call_remote", "reliable")
func _net_wave(wave_index: int, total_waves: int, state: String) -> void:
	if _is_host:
		return
	_emit_wave(wave_index, total_waves, state)


@rpc("authority", "call_remote", "reliable")
func _net_notice(text: String, severity: int) -> void:
	if _is_host:
		return
	_emit_notice(text, severity)


@rpc("authority", "call_remote", "reliable")
func _net_counts(alive: int, remaining: int) -> void:
	if _is_host:
		return
	_last_emitted_counts = Vector2i(alive, remaining)
	_emit_counts_local(alive, remaining)


@rpc("authority", "call_remote", "reliable")
func _net_finish(result: String, stats: Dictionary) -> void:
	if _is_host or _finished:
		return
	_finished = true
	_result = result
	_pending_finish_result = result
	_pending_finish_stats = stats
	for eid in _enemies.keys():
		var e: Variant = _enemies[eid]
		if is_instance_valid(e) and e.has_method("set_ai_enabled"):
			e.call("set_ai_enabled", false)
	_clear_projectiles()
	_commit_local_finish()


# =============================================================================
# Host-side helper used by enemy bodies for spit / volley shots
# =============================================================================

func spawn_enemy_projectile(origin: Vector3, dir: Vector3, speed: float, radius: float,
		damage: float, life: float, owner_enemy_id: int, kind: String = "spit") -> void:
	if not _is_host or _finished:
		return
	if not is_inside_tree():
		return
	var proj: Variant = ProjectileScript.new()
	add_child(proj)
	proj.setup(origin, dir, speed, radius, damage, life, true, null, owner_enemy_id, kind)
	_projectiles.append(proj)
	if _has_clients():
		_net_projectile_fx.rpc(origin, dir, speed, radius, life, kind)


# =============================================================================
# Introspection / integration helpers
# =============================================================================

func is_host() -> bool:
	return _is_host


func is_finished() -> bool:
	return _finished


func get_result() -> String:
	return _result


func get_state() -> Variant:
	return _state


func get_enemies() -> Array:
	return _enemies.values()


func get_enemy_ids() -> Array:
	return _enemies.keys()


func get_enemy(enemy_id: int) -> Node:
	var e: Variant = _enemies.get(int(enemy_id))
	if e != null and is_instance_valid(e):
		return e
	return null


func get_alive_enemies() -> Array:
	var out: Array = []
	for eid in _enemies.keys():
		var e: Variant = _enemies[eid]
		if is_instance_valid(e) and e.has_method("is_alive") and bool(e.call("is_alive")):
			out.append(e)
	return out


func get_roster_ids() -> Array:
	return _roster_ids.duplicate()


func get_stats() -> Variant:
	return _stats


func get_mission_elapsed() -> float:
	return _mission_elapsed


func get_player_alive_map() -> Dictionary:
	return _player_alive.duplicate()


func _has_clients() -> bool:
	if not is_inside_tree():
		return false
	return multiplayer.get_peers().size() > 0


func _game_signal(sig_name: String) -> bool:
	return _game != null and is_instance_valid(_game) and _game.has_signal(sig_name)
