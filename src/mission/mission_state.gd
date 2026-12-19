class_name MissionState
extends RefCounted
## Pure three-wave mission state machine (no nodes, no timers, no I/O).

const Catalog = preload("res://src/enemies/enemy_catalog.gd")
## The director (src/mission/enemy_manager.gd) drives this object with delta
## time, feeds spawn confirmations/deaths back in, and forwards its signals to
## Game. Keeping the sequencing here makes the wave rules testable headless
## without spawning a world.
##
## Phases:
##   IDLE        - nothing scheduled yet (no enemy may spawn)
##   PREPARING   - countdown before the first wave (~3 s)
##   ACTIVE      - current wave is being spawned / fought
##   WAVE_GAP    - current wave cleared, short pause before the next one (~5 s)
##   RELAXING    - last wave cleared, short grace so late deaths land
##   FINISHED    - finished, no further spawns or events
##
## Wave event sequence (wave_changed(state) is emitted exactly once per edge):
##   (1,"preparing") -> (1,"active") -> (1,"cleared")
##   -> (2,"preparing") -> (2,"active") -> (2,"cleared")
##   -> (3,"preparing") -> (3,"active") -> (3,"cleared")
##
## Counters:
##   alive      = enemies currently on the field
##   remaining  = alive + every enemy not yet spawned in THIS and FUTURE waves
##                (mission-wide; reaches 0 only when the last wave is dead)
##
## Spawn handshake: step() asks for at most one spawn per interval and marks it
## "in flight". The director must call report_enemy_spawned(type) after the
## enemy really entered the tree, or report_spawn_failed() to retry later. An
## unconfirmed spawn never counts as alive and never blocks wave clearing.

signal wave_changed(wave_index: int, total_waves: int, state: String)
signal notice_requested(text: String, severity: int)

const PHASE_IDLE := "idle"
const PHASE_PREPARING := "preparing"
const PHASE_ACTIVE := "active"
const PHASE_WAVE_GAP := "wave_gap"
const PHASE_RELAXING := "relaxing"
const PHASE_FINISHED := "finished"

const STATE_PREPARING := "preparing"
const STATE_ACTIVE := "active"
const STATE_CLEARED := "cleared"

const SEVERITY_INFO := 0
const SEVERITY_WARN := 1
const SEVERITY_SUCCESS := 2

## Highest number of enemies the director may keep alive at once.
const DEFAULT_MAX_CONCURRENT := 30
## Grace after the last wave is cleared before the mission is declared won.
const RELAX_TIME := 0.15

var total_waves: int = 0
var start_delay: float = 3.0
var wave_gap: float = 5.0
var spawn_interval: float = 0.45
var max_concurrent: int = DEFAULT_MAX_CONCURRENT

var phase: String = PHASE_IDLE
var wave_index: int = 0                  # 1-based upcoming/current wave, 0 before begin()
var waves_cleared: int = 0
var elapsed: float = 0.0
var last_spawn_time: float = -999.0

var _phase_time: float = 0.0
var _wave_state: String = ""
## raw wave definitions passed to setup()
var _waves: Array = []
## [{type: String, count: int}] - still not yet spawned for the current wave
var _pending: Array = []
## type of the spawn request currently waiting for confirmation ("" = none)
var _spawn_in_flight: String = ""
## enemy type strings currently alive
var _alive_types: Array = []


func setup(waves: Array, opts: Dictionary = {}) -> void:
	_waves = waves
	total_waves = waves.size()
	start_delay = float(opts.get("start_delay", start_delay))
	wave_gap = float(opts.get("wave_gap", wave_gap))
	spawn_interval = float(opts.get("spawn_interval", spawn_interval))
	max_concurrent = maxi(1, int(opts.get("max_concurrent", max_concurrent)))
	_phase_time = 0.0
	elapsed = 0.0
	last_spawn_time = -999.0
	_phase_time = 0.0
	_pending = []
	_spawn_in_flight = ""
	_alive_types = []
	waves_cleared = 0
	wave_index = 0
	_wave_state = ""
	phase = PHASE_IDLE


## Begin the mission countdown. Calling twice is a no-op.
func begin() -> void:
	if phase != PHASE_IDLE:
		return
	if total_waves <= 0:
		_finish()
		return
	wave_index = 1
	phase = PHASE_PREPARING
	_phase_time = 0.0
	_set_wave_state(STATE_PREPARING, 1)
	notice_requested.emit("任务开始：准备迎战", SEVERITY_INFO)


## Advance timers. Returns the list of spawn requests for this step:
##   [{"type": String, "wave_index": int}]
func step(delta: float) -> Array:
	var spawns: Array = []
	if phase == PHASE_IDLE or phase == PHASE_FINISHED:
		return spawns
	var dt: float = maxf(delta, 0.0)
	elapsed += dt
	_phase_time += dt

	match phase:
		PHASE_PREPARING:
			if _phase_time >= start_delay:
				_start_wave(wave_index)
				# A zero-length countdown must not burn the first spawn tick:
				# hand out the first enemy right away when the wave starts.
				if phase == PHASE_ACTIVE and spawn_allowed():
					spawns = _take_spawn_batch()
		PHASE_ACTIVE:
			if _wave_cleared():
				_on_wave_cleared()
			elif spawn_allowed():
				spawns = _take_spawn_batch()
		PHASE_WAVE_GAP:
			if _phase_time >= wave_gap:
				_start_wave(wave_index)
				if phase == PHASE_ACTIVE and spawn_allowed():
					spawns = _take_spawn_batch()
		PHASE_RELAXING:
			if _phase_time >= RELAX_TIME:
				_finish()
	return spawns


func spawn_allowed() -> bool:
	return phase == PHASE_ACTIVE and _spawn_in_flight == "" \
		and not _pending.is_empty() and _alive_types.size() < max_concurrent \
		and elapsed - last_spawn_time >= spawn_interval


# --- director callbacks -------------------------------------------------------

## Confirm that the requested spawn now exists. Consumes one unit of the plan.
func report_enemy_spawned(enemy_type: String) -> void:
	_spawn_in_flight = ""
	_alive_types.append(enemy_type)
	if not _pending.is_empty():
		var entry: Dictionary = _pending[0]
		if String(entry.get("type", "")) == enemy_type:
			entry["count"] = int(entry["count"]) - 1
			if int(entry["count"]) <= 0:
				_pending.pop_front()
	# A spawn in the very last microsecond of a wave may clear it immediately.
	if phase == PHASE_ACTIVE and _wave_cleared():
		_on_wave_cleared()


## The requested spawn could not be placed (e.g. no world/spawn points yet).
## The same request will be retried after the next spawn interval.
func report_spawn_failed() -> void:
	_spawn_in_flight = ""


## Report that a spawned enemy died / was removed.
func report_enemy_removed(enemy_type: String) -> void:
	var idx := _alive_types.find(enemy_type)
	if idx != -1:
		_alive_types.remove_at(idx)
	if phase == PHASE_ACTIVE and _wave_cleared():
		_on_wave_cleared()


# --- queries ------------------------------------------------------------------

func alive_count() -> int:
	return _alive_types.size()


## Current wave's enemies still waiting to spawn (includes the one in flight).
func pending_count() -> int:
	var sum := 0
	for entry in _pending:
		sum += int(entry["count"])
	return sum


## Mission-wide remaining: alive + current-wave pending + all future waves.
## Returns 0 before begin() and after the mission finished.
func remaining_count() -> int:
	if phase == PHASE_IDLE or phase == PHASE_FINISHED:
		return 0
	var total: int = alive_count() + pending_count()
	if phase == PHASE_PREPARING or phase == PHASE_WAVE_GAP:
		total += planned_count(wave_index)
	for w in range(wave_index + 1, total_waves + 1):
		total += planned_count(w)
	return total


func planned_count(wave: int) -> int:
	if wave < 1 or wave > total_waves:
		return 0
	var sum := 0
	for entry in _wave_entries(_waves[wave - 1]):
		sum += int(entry["count"])
	return sum


func current_wave_state() -> String:
	return _wave_state


func is_finished() -> bool:
	return phase == PHASE_FINISHED


func all_waves_cleared() -> bool:
	return total_waves > 0 and waves_cleared >= total_waves


## Abort from outside (defeat). Emits nothing, requests nothing afterwards.
func abort() -> void:
	if phase == PHASE_FINISHED:
		return
	phase = PHASE_FINISHED
	_spawn_in_flight = ""


func enemy_type_alive_counts() -> Dictionary:
	var counts: Dictionary = {}
	for t in _alive_types:
		counts[t] = int(counts.get(t, 0)) + 1
	return counts


# --- internals ----------------------------------------------------------------

func _take_spawn_batch() -> Array:
	var spawns: Array = []
	if _pending.is_empty() or _spawn_in_flight != "":
		return spawns
	if _alive_types.size() >= max_concurrent:
		return spawns
	var t: String = String(_pending[0]["type"])
	_spawn_in_flight = t
	last_spawn_time = elapsed
	spawns.append({"type": t, "wave_index": wave_index})
	return spawns


func _start_wave(index: int) -> void:
	wave_index = clampi(index, 1, total_waves)
	phase = PHASE_ACTIVE
	_phase_time = 0.0
	_pending = _wave_entries(_waves[wave_index - 1])
	_spawn_in_flight = ""
	last_spawn_time = -999.0  # first spawn is immediate
	_set_wave_state(STATE_ACTIVE, wave_index)
	notice_requested.emit("第 %d 波来袭" % wave_index, SEVERITY_INFO)
	if _plan_has_type(_pending, Catalog.TYPE_COLOSSUS):
		notice_requested.emit("侦测到巨像兽！", SEVERITY_WARN)
	if _wave_cleared():
		# Degenerate (empty) wave definition must not stall the mission.
		_on_wave_cleared()


func _on_wave_cleared() -> void:
	waves_cleared += 1
	_set_wave_state(STATE_CLEARED, wave_index)
	notice_requested.emit("第 %d 波已清除" % wave_index, SEVERITY_SUCCESS)
	if wave_index >= total_waves:
		phase = PHASE_RELAXING
		_phase_time = 0.0
	else:
		wave_index += 1
		phase = PHASE_WAVE_GAP
		_phase_time = 0.0
		_set_wave_state(STATE_PREPARING, wave_index)
		notice_requested.emit("第 %d 波即将来袭" % wave_index, SEVERITY_WARN)


func _finish() -> void:
	if phase == PHASE_FINISHED:
		return
	phase = PHASE_FINISHED
	_phase_time = 0.0


func _set_wave_state(state: String, index: int) -> void:
	_wave_state = state
	wave_changed.emit(index, total_waves, state)


func _wave_cleared() -> bool:
	return _alive_types.is_empty() and _pending.is_empty() and _spawn_in_flight == ""


# --- helpers ------------------------------------------------------------------

static func _wave_entries(wave: Variant) -> Array:
	var out: Array = []
	if wave == null:
		return out
	if wave is Dictionary:
		for key in (wave as Dictionary).keys():
			var raw := int((wave as Dictionary)[key])
			if raw > 0:
				out.append({"type": String(key), "count": raw})
		return out
	if wave is Array:
		for item in (wave as Array):
			var entry: Dictionary = item
			var count := int(entry.get("count", 1))
			if count > 0:
				out.append({"type": String(entry.get("type", "")), "count": count})
	return out


static func _plan_has_type(plan: Array, enemy_type: String) -> bool:
	for entry in plan:
		if String(entry.get("type", "")) == enemy_type:
			return true
	return false