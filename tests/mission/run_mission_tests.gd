extends Node
## Headless test suite for the mission director (part 3).
##
## Run:
##   godot --headless --path . res://tests/mission/run_mission_tests.tscn
## Exit code 0 = all checks passed; 1 = at least one failure (also printed).
##
## Covers the pure MissionState machine, the EnemyManager integration (spawn,
## wave sequencing, victory/defeat, stats, single finish), client RPC handling
## and the edge cases (no world, no players, peer left).

const Catalog = preload("res://src/enemies/enemy_catalog.gd")
const StateScript = preload("res://src/mission/mission_state.gd")
const ManagerScript = preload("res://src/mission/enemy_manager.gd")
const EnemyScript = preload("res://src/enemies/enemy_base.gd")
const Fakes = preload("res://tests/enemies/fakes.gd")

const FASTEST_OPTIONS: Dictionary = {
	"start_delay": 0.02,
	"wave_gap": 0.02,
	"spawn_interval": 0.005,
	"max_concurrent": 60,
	"start_grace": 0.0,
}

var _passed: int = 0
var _failed: int = 0
var _fail_lines: Array = []
var _rig: Node3D = null
var _next_id: int = 500


func _ready() -> void:
	await _run_all()
	print("")
	print("==== MISSION TESTS: %d passed, %d failed ====" % [_passed, _failed])
	for line in _fail_lines:
		printerr("FAILED: " + line)
	if _failed > 0:
		get_tree().quit(1)
	else:
		get_tree().quit(0)


func _run_all() -> void:
	_rig = Node3D.new()
	_rig.name = "MissionTestRig"
	add_child(_rig)

	_test_state_wave_sequence()
	_test_state_counts_and_in_flight()
	_test_state_empty_waves()
	await _test_state_integration()
	await _test_manager_roster_and_scaling()
	await _test_manager_no_session_fallback()
	await _test_manager_session_host_and_client()
	await _test_manager_strict_contract_net()
	await _test_manager_spawn_point_retry()
	await _test_manager_victory()
	await _test_manager_defeat_all_dead()
	await _test_manager_defeat_peer_left()
	await _test_client_manager_rpc()
	await _teardown()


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


func _spawn_mech(peer_id: int, pos: Vector3, armor: float = 100.0) -> Variant:
	var m: Variant = Fakes.FakeMech.new()
	m.peer_id = peer_id
	_rig.add_child(m)
	# FakeMech._ready() resets armor to max_armor, so set both afterwards.
	m.max_armor = armor
	m.armor = armor
	m.global_position = pos
	return m


func _make_env(player_ids: Array = [1], host: bool = true, solo: bool = false) -> Dictionary:
	var game: Variant = Fakes.FakeGame.new()
	game.phase = Fakes.FakeGame.Phase.MISSION
	var net: Variant = Fakes.FakeNet.new()
	net.host = host
	net.solo = solo
	# An actual NetService session: mode is "solo"/"host" for hosts, "client"
	# for clients (the no-session "" fallback is covered by its own tests).
	net.mode = "client" if not host else ("solo" if solo else "host")
	net.local_id = 1 if host else 2
	net.players = []
	for pid in player_ids:
		net.players.append({"id": int(pid), "name": "p%d" % int(pid), "ready": true, "loadout": {}})
	game.add_child(net)
	game.net = net
	var world: Variant = Fakes.FakeWorld.new()
	world.spawn_points = _ring_points()
	world.build_floor(120.0)
	game.add_child(world)
	game.world = world
	_rig.add_child(game)
	return {"game": game, "net": net, "world": world}


func _ring_points() -> Array:
	var points: Array = []
	for i in 8:
		var ang := TAU * float(i) / 8.0
		points.append(Vector3(cos(ang) * 28.0, 0.0, sin(ang) * 28.0))
	return points


func _make_manager(env: Dictionary, host_override: int = -1) -> Variant:
	var mgr: Variant = ManagerScript.new()
	mgr.game_override = env["game"]
	mgr.world_override = env["world"]
	mgr.host_override = host_override
	mgr.options_override = FASTEST_OPTIONS.duplicate(true)
	_rig.add_child(mgr)
	return mgr


func _clear_env(env: Dictionary, mgr: Variant) -> void:
	if mgr != null and is_instance_valid(mgr):
		(mgr as Node).queue_free()
	if env != null:
		var game: Variant = env["game"]
		if game != null and is_instance_valid(game):
			(game as Node).queue_free()


func _wait_until(condition: Callable, timeout: float) -> bool:
	var deadline: int = Time.get_ticks_msec() + int(timeout * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if bool(condition.call()):
			return true
		await get_tree().physics_frame
	return bool(condition.call())


func _sleep(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _kill_all(mgr: Variant) -> void:
	for e in mgr.get_alive_enemies():
		(e as Node3D).apply_damage(999999.0, (e as Node3D).global_position, Vector3.UP, 1, false)


func _run_to_finish(mgr: Variant, env: Dictionary, timeout: float = 8.0) -> bool:
	var deadline: int = Time.get_ticks_msec() + int(timeout * 1000.0)
	while Time.get_ticks_msec() < deadline:
		_kill_all(mgr)
		if mgr.is_finished():
			# Let the delayed host finish commit land.
			var settle: bool = await _wait_until(
					func() -> bool: return env["game"].finish_calls.size() >= 1, 0.4)
			return settle
		await get_tree().physics_frame
	_kill_all(mgr)
	await get_tree().physics_frame
	return env["game"].finish_calls.size() >= 1


# =============================================================================
# MissionState (pure)
# =============================================================================

func _test_state_wave_sequence() -> void:
	print("-- MissionState wave sequence")
	var st: Variant = StateScript.new()
	st.setup([{"scuttler": 2}, {"carapace": 1, "scuttler": 2}, {"colossus": 1}],
			{"start_delay": 0.0, "wave_gap": 0.0, "spawn_interval": 0.0})
	var events: Array = []
	st.wave_changed.connect(func(wave: int, total: int, state: String) -> void:
		events.append([wave, total, state]))
	st.begin()

	# Drain the whole mission with immediate confirmations.
	var finished: bool = false
	for i in 200:
		var spawns: Array = st.step(0.05)
		for req in spawns:
			st.report_enemy_spawned(String(req["type"]))
			st.report_enemy_removed(String(req["type"]))
		if st.is_finished():
			finished = true
			break

	var expected: Array = [
		[1, 3, "preparing"], [1, 3, "active"], [1, 3, "cleared"],
		[2, 3, "preparing"], [2, 3, "active"], [2, 3, "cleared"],
		[3, 3, "preparing"], [3, 3, "active"], [3, 3, "cleared"],
	]
	_ok(finished, "MissionState completes a 3-wave mission")
	_ok(events.size() == expected.size(), "exactly 9 wave events were emitted (got %d)" % events.size())
	var sequence_ok: bool = true
	for i in min(events.size(), expected.size()):
		if [int(events[i][0]), int(events[i][1]), String(events[i][2])] != [int(expected[i][0]), int(expected[i][1]), String(expected[i][2])]:
			sequence_ok = false
	_ok(sequence_ok, "wave events follow preparing -> active -> cleared in order")
	_ok(st.waves_cleared == 3, "all three waves counted as cleared")
	_ok(st.all_waves_cleared(), "all_waves_cleared() is true")
	_ok(not st.spawn_allowed(), "no spawns are allowed after the mission finished")
	_ok(int(st.remaining_count()) == 0, "remaining_count() is 0 after the mission")


func _test_state_counts_and_in_flight() -> void:
	print("-- MissionState counters and spawn handshake")
	var st: Variant = StateScript.new()
	st.setup([{"scuttler": 3}, {"colossus": 1}],
			{"start_delay": 0.0, "wave_gap": 0.0, "spawn_interval": 0.0})
	st.begin()
	_ok(int(st.remaining_count()) == 4, "remaining counts the upcoming waves (4)")
	var step1: Array = st.step(0.05)
	_ok(step1.size() == 1, "first step requests one spawn (no burst)")
	_ok(int(st.remaining_count()) == 4, "an in-flight spawn keeps the count unchanged")
	_ok(st.alive_count() == 0, "an in-flight spawn does not count as alive yet")
	var step2: Array = st.step(0.05)
	_ok(step2.is_empty(), "no second spawn while the first is in flight")
	st.report_spawn_failed()
	var step3: Array = st.step(0.05)
	_ok(step3.size() == 1, "a failed spawn is retried on the next interval")
	st.report_enemy_spawned(Catalog.TYPE_SCUTTLER)
	_ok(st.alive_count() == 1, "confirmed spawn counts as alive")
	_ok(int(st.remaining_count()) == 4, "remaining stays alive + pending + future waves")
	st.report_enemy_removed(Catalog.TYPE_SCUTTLER)
	_ok(int(st.remaining_count()) == 3, "a death lowers the mission remaining")

	# Finish the two waves.
	for i in 200:
		var spawns2: Array = st.step(0.05)
		for req in spawns2:
			st.report_enemy_spawned(String(req["type"]))
			st.report_enemy_removed(String(req["type"]))
		if st.is_finished():
			break
	_ok(st.all_waves_cleared() and st.is_finished(), "the 2-wave mission ends with both waves cleared")


func _test_state_empty_waves() -> void:
	print("-- MissionState degenerate waves")
	var st: Variant = StateScript.new()
	st.setup([{"scuttler": 2}, {}, {"scuttler": 1}],
			{"start_delay": 0.0, "wave_gap": 0.0, "spawn_interval": 0.0})
	st.begin()
	var finished: bool = false
	for i in 200:
		var spawns: Array = st.step(0.05)
		for req in spawns:
			st.report_enemy_spawned(String(req["type"]))
			st.report_enemy_removed(String(req["type"]))
		if st.is_finished():
			finished = true
			break
	_ok(finished, "an empty wave definition never stalls the mission")
	_ok(st.waves_cleared == 3, "empty waves are still counted as cleared")
	_ok(st.total_waves == 3, "total_waves is 3")


func _test_state_integration() -> void:
	print("-- MissionState + stats builder")
	var st: Variant = StateScript.new()
	st.setup([{"scuttler": 2}], {"start_delay": 0.0, "wave_gap": 0.0, "spawn_interval": 0.0})
	st.begin()
	var spawns: Array = st.step(0.05)
	for req in spawns:
		st.report_enemy_spawned(String(req["type"]))
	st.report_enemy_removed(Catalog.TYPE_SCUTTLER)
	for req in spawns:
		st.report_enemy_spawned(String(req["type"]))
	st.report_enemy_removed(Catalog.TYPE_SCUTTLER)
	for i in 40:
		if st.is_finished():
			break
		st.step(0.05)
	_ok(st.is_finished(), "a single-wave mission finishes")
	_ok(int(st.waves_cleared) == 1, "one wave was cleared")
	var stats: Variant = preload("res://src/mission/mission_stats.gd").new()
	stats.register_players([1, 2])
	stats.register_kill(1, Catalog.TYPE_SCUTTLER)
	stats.register_kill(0, Catalog.TYPE_SCUTTLER)
	stats.register_kill(2, Catalog.TYPE_SCUTTLER)
	stats.waves_cleared = int(st.waves_cleared)
	stats.started_at = 42.5
	var built: Dictionary = stats.build({1: 30.0, 2: 0.0})
	_ok(int(built["kills"]) == 3, "stats total kills counts all killers")
	_ok(is_equal_approx(float(built["time_seconds"]), 42.5), "stats time_seconds is exported")
	_ok(int(built["waves_cleared"]) == 1, "stats waves_cleared is exported")
	_ok(int((built["players"][1] as Dictionary)["kills"]) == 1, "stats counts per-peer kills")
	_ok(int((built["players"][2] as Dictionary)["kills"]) == 1, "stats counts the second peer's kills")
	_ok(is_equal_approx(float((built["players"][1] as Dictionary)["armor"]), 30.0), "stats carries the mech armor value")
	_ok(is_equal_approx(float((built["players"][2] as Dictionary)["armor"]), 0.0), "missing armor reports 0.0")


# =============================================================================
# EnemyManager integration
# =============================================================================

func _test_manager_roster_and_scaling() -> void:
	print("-- manager roster / wave scaling")
	var env: Dictionary = _make_env([1, 2, 3, 4], true)
	var mgr: Variant = _make_manager(env)
	_ok(mgr.is_host(), "host_override auto-detects a host when net.is_host() is true")
	_ok(mgr.get_roster_ids().size() == 4, "roster contains the four connected players")
	var state: Variant = mgr.get_state()
	_ok(state != null, "host manager owns a live MissionState")
	_ok(int(state.planned_count(1)) == 14, "wave 1 gets +2 scuttlers per extra player (8 -> 14)")
	_ok(int(state.planned_count(2)) == 11, "wave 2 gets +1 scuttler per extra player (6+2 -> 11)")
	_ok(int(state.planned_count(3)) == 8, "wave 3 gets +1 scuttler per extra player (4+1 -> 8)")
	_clear_env(env, mgr)
	await get_tree().process_frame

	var env2: Dictionary = _make_env([1], true)
	var mgr2: Variant = _make_manager(env2)
	var state2: Variant = mgr2.get_state()
	_ok(int(state2.planned_count(1)) == 8, "a single player gets the base 8 scuttlers")
	_ok(mgr2.get_roster_ids()[0] == 1, "solo roster falls back to the local id")
	_clear_env(env2, mgr2)
	await get_tree().process_frame

	# No Game.net at all: the contract asks for one solo player.
	var game3: Variant = Fakes.FakeGame.new()
	_rig.add_child(game3)
	var world3: Variant = Fakes.FakeWorld.new()
	world3.spawn_points = _ring_points()
	_rig.add_child(world3)
	game3.world = world3
	var mgr3: Variant = ManagerScript.new()
	mgr3.game_override = game3
	mgr3.world_override = world3
	mgr3.options_override = FASTEST_OPTIONS.duplicate(true)
	_rig.add_child(mgr3)
	_ok(mgr3.is_host(), "no net means local host")
	_ok(mgr3.get_roster_ids().size() == 1, "no net means a single solo player")
	_clear_env({"game": game3, "world": world3, "net": null}, mgr3)
	await get_tree().process_frame


func _test_manager_no_session_fallback() -> void:
	print("-- manager no-session (standalone) fallback")
	# NetService present but in Mode.NONE: get_mode() == "", is_host() == false,
	# get_players() == [] and get_local_id() == 0 (this is what the E2E test
	# sees when it calls Game.set_phase(MISSION) directly, bypassing NetService).
	var game: Variant = Fakes.FakeGame.new()
	game.phase = Fakes.FakeGame.Phase.MISSION
	var net: Variant = Fakes.FakeNet.new()
	net.mode = ""
	net.host = false
	net.solo = false
	net.local_id = 0
	net.players = []
	game.add_child(net)
	game.net = net
	var world: Variant = Fakes.FakeWorld.new()
	world.spawn_points = _ring_points()
	world.build_floor(120.0)
	game.add_child(world)
	game.world = world
	_rig.add_child(game)
	var mgr: Variant = ManagerScript.new()
	mgr.game_override = game
	mgr.world_override = world
	mgr.options_override = FASTEST_OPTIONS.duplicate(true)
	_rig.add_child(mgr)

	_ok(mgr.is_host() == true, "no-session net (get_mode()=='') is treated as standalone host")
	_ok(mgr.get_state() != null, "no-session host has a live MissionState")
	_ok(mgr.get_roster_ids() == [1], "no-session roster falls back to player id 1 (got %s)" % str(mgr.get_roster_ids()))
	var spawned: bool = await _wait_until(func() -> bool: return mgr.get_enemies().size() >= 1, 2.0)
	_ok(spawned, "no-session host spawns enemies")
	_ok(game.wave_log.size() >= 1, "no-session host emits wave_changed to the Game")
	var counts_ok: bool = await _wait_until(func() -> bool: return game.count_log.size() >= 1, 1.0)
	_ok(counts_ok, "no-session host emits enemy_count_changed to the Game")
	_ok(game.notice_log.size() >= 1, "no-session host emits mission_notice to the Game")
	_clear_env({"game": game, "world": world, "net": net}, mgr)
	await get_tree().process_frame


func _test_manager_session_host_and_client() -> void:
	print("-- manager with real session (host vs client)")
	# Host with a session: host flag comes from NetService.is_host().
	var env_h: Dictionary = _make_env([1, 2], true)
	var mgr_h: Variant = _make_manager(env_h)
	_ok(mgr_h.is_host() == true, "session host (net.is_host()==true) stays host")
	_ok(mgr_h.get_state() != null, "session host has a MissionState")
	_ok(mgr_h.get_roster_ids().size() == 2, "session host uses net.get_players() as the roster")
	_clear_env(env_h, mgr_h)
	await get_tree().process_frame

	# Client with a session: never a host, no local wave machine, no local spawn.
	var env_c: Dictionary = _make_env([1, 2], false)
	env_c["net"].local_id = 2
	var mgr_c: Variant = _make_manager(env_c)
	_ok(mgr_c.is_host() == false, "session client (net.is_host()==false, local_id>1) is a client")
	_ok(mgr_c.get_state() == null, "session client has no local MissionState")
	_ok(mgr_c.get_enemies().size() == 0, "session client never spawns enemies locally")
	_ok(env_c["game"].finish_calls.is_empty(), "session client never finishes the mission locally")
	_clear_env(env_c, mgr_c)
	await get_tree().process_frame


func _test_manager_strict_contract_net() -> void:
	print("-- manager with a strict-contract net (no get_mode/get_unique_id)")
	# Only the documented NetService methods exist on this double. A regression
	# in EnemyManager calling a non-contract method would fail here.
	var game: Variant = Fakes.FakeGame.new()
	game.phase = Fakes.FakeGame.Phase.MISSION
	var net: Variant = Fakes.StrictContractNet.new()
	net.host = true
	net.solo = false
	net.local_id = 1
	net.players = [{"id": 1, "name": "h", "ready": true, "loadout": {}},
			{"id": 2, "name": "c", "ready": true, "loadout": {}}]
	game.add_child(net)
	game.net = net
	var world: Variant = Fakes.FakeWorld.new()
	world.spawn_points = _ring_points()
	world.build_floor(120.0)
	game.add_child(world)
	game.world = world
	_rig.add_child(game)
	var mgr: Variant = ManagerScript.new()
	mgr.game_override = game
	mgr.world_override = world
	mgr.options_override = FASTEST_OPTIONS.duplicate(true)
	_rig.add_child(mgr)
	_ok(net.has_method("get_mode") == false, "strict-contract net exposes no get_mode()")
	_ok(mgr.is_host() == true, "strict-contract net falls back to is_host()")
	_ok(mgr.get_state() != null, "strict-contract host has a MissionState")
	_ok(mgr.get_roster_ids() == [1, 2], "strict-contract roster uses get_players()")
	var spawned: bool = await _wait_until(func() -> bool: return mgr.get_enemies().size() >= 1, 2.0)
	_ok(spawned, "strict-contract host spawns enemies")
	_clear_env({"game": game, "world": world, "net": net}, mgr)
	await get_tree().process_frame

	# Same strict contract, but as a client: is_host()==false must win.
	var game2: Variant = Fakes.FakeGame.new()
	game2.phase = Fakes.FakeGame.Phase.MISSION
	var net2: Variant = Fakes.StrictContractNet.new()
	net2.host = false
	net2.local_id = 2
	net2.players = [{"id": 1, "name": "h", "ready": true, "loadout": {}},
			{"id": 2, "name": "c", "ready": true, "loadout": {}}]
	game2.add_child(net2)
	game2.net = net2
	var world2: Variant = Fakes.FakeWorld.new()
	world2.spawn_points = _ring_points()
	game2.add_child(world2)
	game2.world = world2
	_rig.add_child(game2)
	var mgr2: Variant = ManagerScript.new()
	mgr2.game_override = game2
	mgr2.world_override = world2
	mgr2.options_override = FASTEST_OPTIONS.duplicate(true)
	_rig.add_child(mgr2)
	_ok(mgr2.is_host() == false, "strict-contract client (is_host()==false) is a client")
	_ok(mgr2.get_state() == null, "strict-contract client has no MissionState")
	mgr2._net_wave(1, 3, "active")
	_ok(game2.wave_log.size() == 1, "strict-contract client still forwards RPC events")
	_clear_env({"game": game2, "world": world2, "net": net2}, mgr2)
	await get_tree().process_frame


func _test_manager_spawn_point_retry() -> void:
	print("-- manager spawn-point retry")
	var env: Dictionary = _make_env([1], true)
	env["world"].spawn_points = []
	var mgr: Variant = _make_manager(env)
	_ok(mgr.get_enemies().size() == 0, "no enemy spawns while the world has no spawn points")
	await _sleep(0.25)
	_ok(mgr.get_enemies().size() == 0, "the director keeps waiting instead of spawning at a bad spot")
	_ok(mgr.is_finished() == false, "a missing spawn-point list never silently wins the mission")
	env["world"].spawn_points = _ring_points()
	var spawned: bool = await _wait_until(func() -> bool: return mgr.get_enemies().size() >= 1, 2.0)
	_ok(spawned, "enemies spawn once the world exposes spawn points")
	_clear_env(env, mgr)
	await get_tree().process_frame


func _test_manager_victory() -> void:
	print("-- manager victory")
	var env: Dictionary = _make_env([1], true)
	# A mech with a very large armor pool: enemies attack it during the run, but
	# the pool must still survive so the armor check is deterministic.
	_spawn_mech(1, Vector3.ZERO, 100000.0)
	var mgr: Variant = _make_manager(env)
	var finished: bool = await _run_to_finish(mgr, env)
	_ok(finished, "a cleared mission reaches Game.finish_mission")
	var game: Variant = env["game"]
	_ok(game.finish_calls.size() == 1, "finish_mission is called exactly once")
	var call: Dictionary = game.finish_calls[0]
	_ok(String(call["result"]) == "victory", "the result is victory")
	_ok(int(call["stats"]["waves_cleared"]) == 3, "stats report all 3 waves cleared")
	_ok(int(call["stats"]["kills"]) == 21, "stats count every killed enemy (8 + 8 + 5 = 21)")
	_ok(String(game.last_result["result"]) == "victory", "Game.last_result stores the result for the result screen")
	var players: Dictionary = call["stats"]["players"]
	_ok(players.has(1), "stats include the player roster")
	_ok(int(players[1]["kills"]) == int(call["stats"]["kills"]), "all kills are attributed to the player")
	var armor_value: float = float(players[1]["armor"])
	_ok(armor_value > 99000.0 and armor_value <= 100000.0,
			"stats read the mech armor value at finish (%.1f)" % armor_value)
	_ok(absf(float(call["stats"]["time_seconds"]) - float(mgr.get_mission_elapsed())) < 0.5,
			"stats time_seconds matches the mission clock")

	# wave events: the manager forwards all three waves to the Game.
	var waves_ok: bool = true
	var wanted: Array = [
		[1, "preparing"], [1, "active"], [1, "cleared"],
		[2, "preparing"], [2, "active"], [2, "cleared"],
		[3, "preparing"], [3, "active"], [3, "cleared"],
	]
	_ok(game.wave_log.size() == wanted.size(), "the Game received 9 wave events (got %d)" % game.wave_log.size())
	if game.wave_log.size() == wanted.size():
		for i in wanted.size():
			var logged: Array = game.wave_log[i]
			if int(logged[0]) != int(wanted[i][0]) or String(logged[2]) != String(wanted[i][1]):
				waves_ok = false
	_ok(waves_ok, "wave events arrive in order with the right states")

	# notices + counts.
	_ok(game.notice_log.size() >= 4, "mission notices were emitted to the Game")
	_ok(game.count_log.size() >= 2, "enemy counts were emitted to the Game")
	var last_count: Array = game.count_log[game.count_log.size() - 1]
	_ok(int(last_count[0]) == 0 and int(last_count[1]) == 0, "the final count event reports 0 / 0")
	var has_pending_count: bool = false
	for entry in game.count_log:
		if int(entry[1]) > int(entry[0]) and int(entry[0]) >= 1:
			has_pending_count = true
	_ok(has_pending_count, "some count events show pending enemies (remaining > alive)")

	# No duplicate finishes after the mission stays for a while.
	await _sleep(0.4)
	_ok(game.finish_calls.size() == 1, "finish_mission is not repeated while the mission persists")
	_ok(mgr.is_finished(), "the manager reports finished")
	_clear_env(env, mgr)
	await get_tree().process_frame


func _test_manager_defeat_all_dead() -> void:
	print("-- manager defeat (all players dead)")
	var env: Dictionary = _make_env([1, 2], true)
	var mgr: Variant = _make_manager(env)
	var game: Variant = env["game"]
	var net: Variant = env["net"]
	var enemies_spawned: bool = await _wait_until(func() -> bool: return mgr.get_enemies().size() >= 1, 3.0)
	_ok(enemies_spawned, "enemies spawn before the defeat path is tested")
	game.player_died.emit(1)
	_ok(mgr.is_finished() == false, "one dead player does not end a 2-player mission")
	_ok(mgr.get_player_alive_map().get(1, true) == false, "the dead player is recorded")
	game.player_died.emit(2)
	var finished: bool = await _wait_until(func() -> bool: return game.finish_calls.size() >= 1, 1.0)
	_ok(finished, "all players dead ends the mission")
	_ok(game.finish_calls.size() == 1, "defeat calls finish_mission exactly once")
	_ok(String(game.finish_calls[0]["result"]) == "defeat", "the result is defeat")
	_ok(String(game.last_result["result"]) == "defeat", "Game.last_result stores defeat")
	_ok(int(game.finish_calls[0]["stats"]["waves_cleared"]) <= 2, "defeat stops the wave machine (waves_cleared <= 2)")
	var frozen: bool = true
	for e in mgr.get_alive_enemies():
		if bool(e.ai_enabled):
			frozen = false
	_ok(frozen, "defeat freezes every surviving enemy's AI")
	_clear_env(env, mgr)
	await get_tree().process_frame


func _test_manager_defeat_peer_left() -> void:
	print("-- manager defeat (peer_left)")
	var env: Dictionary = _make_env([1, 2], true)
	var mgr: Variant = _make_manager(env)
	var game: Variant = env["game"]
	var net: Variant = env["net"]
	await _wait_until(func() -> bool: return mgr.get_enemies().size() >= 1, 3.0)
	game.player_died.emit(1)
	_ok(mgr.is_finished() == false, "one dead player is not a full wipe when another is alive")
	net.peer_left.emit(2)
	var finished: bool = await _wait_until(func() -> bool: return game.finish_calls.size() >= 1, 1.0)
	_ok(finished, "a disconnected player counts as a casualty for the wipe rule")
	_ok(String(game.finish_calls[0]["result"]) == "defeat", "the peer_left wipe resolves as defeat")
	_ok(game.finish_calls.size() == 1, "defeat is reported once")
	_clear_env(env, mgr)
	await get_tree().process_frame


func _test_client_manager_rpc() -> void:
	print("-- client manager RPC path")
	var env: Dictionary = _make_env([1, 2], false)
	var mgr: Variant = _make_manager(env, 0)
	var game: Variant = env["game"]
	var net: Variant = env["net"]
	_ok(mgr.is_host() == false, "client manager does not own AI or waves")
	_ok(mgr.get_state() == null, "client manager has no local MissionState")

	# Wave / notice / count RPCs update the Game signal bus only.
	mgr._net_wave(2, 3, "active")
	_ok(game.wave_log.size() == 1 and int(game.wave_log[0][0]) == 2
			and String(game.wave_log[0][2]) == "active", "client forwards wave_changed to the Game")
	mgr._net_notice("第 2 波来袭", 0)
	_ok(game.notice_log.size() == 1 and String(game.notice_log[0][0]) == "第 2 波来袭",
			"client forwards mission_notice to the Game")
	mgr._net_counts(4, 9)
	_ok(game.count_log.size() == 1 and int(game.count_log[0][0]) == 4 and int(game.count_log[0][1]) == 9,
			"client forwards enemy_count_changed to the Game")

	# Spawn RPC creates a display-only enemy.
	mgr._net_spawn(801, Catalog.TYPE_COLOSSUS, Vector3(10.0, 0.1, 10.0), 0.5, 2600.0, 2600.0)
	await get_tree().physics_frame
	var enemy: Variant = mgr.get_enemy(801)
	_ok(enemy != null, "client creates the enemy from the host spawn RPC")
	_ok(enemy.is_alive(), "client enemy starts alive")
	_ok(enemy.is_host_authority == false, "client enemy never runs AI")
	_ok(enemy.collision_layer == 0, "client enemy does not block local physics")
	_ok(bool(enemy.apply_damage(999.0, Vector3.ZERO, Vector3.UP, 5, false)) == false
			and is_equal_approx(float(enemy.hp), 2600.0), "client enemy ignores damage from any source")

	# Host poses interpolate the client enemy.
	enemy.apply_net_state(Vector3(11.0, 0.1, 10.0), 1.2, 2600.0)
	var moved: bool = await _wait_until(
			func() -> bool: return (enemy as Node3D).global_position.distance_to(Vector3(11.0, 0.1, 10.0)) < 0.15, 0.8)
	_ok(moved, "client enemy interpolates host poses")

	# State RPC applies to a second enemy without touching the first.
	mgr._net_spawn(802, Catalog.TYPE_SCUTTLER, Vector3(20.0, 0.1, 20.0), 0.0, 45.0, 45.0)
	await get_tree().physics_frame
	var ids: PackedInt32Array = PackedInt32Array([801, 802])
	var positions: PackedVector3Array = PackedVector3Array([Vector3(11.0, 0.1, 10.0), Vector3(21.0, 0.1, 20.0)])
	var yaws: PackedFloat32Array = PackedFloat32Array([1.2, 0.0])
	var hps: PackedFloat32Array = PackedFloat32Array([2600.0, 45.0])
	mgr._net_states(ids, positions, yaws, hps)
	await get_tree().physics_frame
	_ok(is_equal_approx(float(mgr.get_enemy(802).hp), 45.0), "client applies per-enemy HP from state RPCs")

	# Attack / hit / projectile cosmetics reach the client enemy.
	mgr._net_attack_fx(801, "slam", 1.4)
	mgr._net_hit_fx(802, true, false)
	mgr._net_projectile_fx(Vector3(0, 2.4, 10), Vector3(0, 0, -1), 40.0, 0.4, 2.0, "volley")
	_ok(mgr.get_enemy(801).is_alive() and mgr.get_enemy(802).is_alive(),
			"cosmetic RPCs never damage client enemies")

	# Removal + finish.
	var removed_enemy: Variant = mgr.get_enemy(801)
	mgr._net_remove(801, 1)
	_ok(mgr.get_enemy(801) == null, "client removes the enemy and forgets its id")
	_ok(removed_enemy != null and removed_enemy.is_alive() == false,
			"client marks the removed enemy as dead")
	_ok(mgr.get_enemy(802) != null and mgr.get_enemy(802).is_alive(),
			"removing one enemy leaves the other untouched")
	mgr._net_finish("victory", {"kills": 1, "waves_cleared": 3})
	_ok(game.finish_calls.size() == 1, "client calls Game.finish_mission exactly once from the RPC")
	_ok(String(game.last_result["result"]) == "victory", "client Game.last_result is populated from the RPC")
	_ok(mgr.is_finished(), "client manager reports finished after the RPC")
	_clear_env(env, mgr)
	await get_tree().process_frame


func _teardown() -> void:
	await _sleep(0.05)
	if _rig != null and is_instance_valid(_rig):
		_rig.queue_free()
	for i in 4:
		await get_tree().process_frame