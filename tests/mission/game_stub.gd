extends Node
## Contract-shaped stand-in for the shared Game autoload (part 1 owns the real
## res://src/core/game.gd). Used ONLY when running the part 3 test bed in a
## checkout that does not yet contain the part 1 baseline: the local, untracked
## project.godot registers this script as the Game autoload. The real project
## will register src/core/game.gd instead; tests inject their own fakes via
## EnemyManager.game_override, so they do not depend on either.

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

var phase: int = Phase.MENU
var world: Node = null
var net: Node = null
var last_result: Dictionary = {}


func set_phase(new_phase: int) -> void:
	phase = new_phase
	phase_changed.emit(new_phase)


func finish_mission(result: String, stats: Dictionary) -> void:
	last_result = {"result": result, "stats": stats}
	mission_ended.emit(result, stats)