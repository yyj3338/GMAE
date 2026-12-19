class_name EnemyCatalog
extends RefCounted
## Data table for the three original GMAE enemy species.
##
## Pure data: no node access, no randomness, no external assets. Enemy bodies
## (src/enemies/enemy_base.gd) and the mission director
## (src/mission/enemy_manager.gd) read from this table.
##
## Original species design (no protected names, no third-party artwork):
##   scuttler 蚀足虫  - ~1.2 m, fast swarming biter, no weakpoint, cheap HP.
##   carapace 甲壳兽  - ~4 m, heavy multi-legged spitter, glowing back core.
##   colossus 巨像兽  - ~10 m boss, multi-legged, ground slam + volley, two
##                      glowing cores on the neck and the rear back.
##
## NOTE ON LAYERS: the shared contract numbers physics layers 1..4. The engine
## uses bit values, so `COLLISION_LAYER_ENEMY` is 4 (layer 3) and the weakpoint
## Area3D uses 8 (layer 4). Masks are ORs of those values (terrain 1, mech 2).

const TYPE_SCUTTLER := "scuttler"
const TYPE_CARAPACE := "carapace"
const TYPE_COLOSSUS := "colossus"

const ALL_TYPES: Array[String] = [TYPE_SCUTTLER, TYPE_CARAPACE, TYPE_COLOSSUS]

## Contract defaults.
const DEFAULT_WEAKPOINT_MULTIPLIER := 2.0

## Collision bits.
const COLLISION_LAYER_ENEMY := 4          # physics layer 3
const COLLISION_LAYER_WEAKPOINT := 8      # physics layer 4
const COLLISION_MASK_ENEMY := 1 | 2       # terrain + mechs, never other enemies

## Palette (procedural, plain colours only).
const COLOR_SHELL := Color(0.87, 0.85, 0.76)       # bone white armor
const COLOR_SHELL_DARK := Color(0.55, 0.53, 0.47)
const COLOR_FLESH := Color(0.36, 0.09, 0.10)       # dark red tissue
const COLOR_FLESH_DARK := Color(0.20, 0.05, 0.06)
const COLOR_WEAK := Color(0.55, 0.98, 0.35)        # sickly green weakpoint
const COLOR_CLAW := Color(0.10, 0.10, 0.11)

const DEFINITIONS := {
	TYPE_SCUTTLER: {
		"id": TYPE_SCUTTLER,
		"display_name": "蚀足虫",
		"height": 1.2,
		"radius": 0.55,
		"collider_radius": 0.45,
		"collider_height": 0.95,
		"max_hp": 45.0,
		"move_speed": 7.0,
		"acceleration": 28.0,
		"turn_speed": 9.0,
		"gravity": 26.0,
		"step_height": 1.05,
		"jump_speed": 7.5,
		"ai_interval": 0.1,
		"target_refresh": 0.6,
		"separate_radius": 1.1,
		"attack_kind": "melee",
		"attack_range": 2.2,
		"stop_range": 1.5,
		"attack_cooldown": 1.0,
		"attack_windup": 0.28,
		"attack_damage": 8.0,
		"attack_radius": 1.6,
		"attack_arc_deg": 70.0,
		"pack_bonus_max": 4,          # extra flat damage when swarming
		"pack_bonus_damage": 1.5,
		"pack_bonus_radius": 4.0,
		"weakpoints": [],
	}, 
	TYPE_CARAPACE: {
		"id": TYPE_CARAPACE,
		"display_name": "甲壳兽",
		"height": 4.0,
		"radius": 1.6,
		"collider_radius": 1.5,
		"collider_height": 3.6,
		"max_hp": 280.0,
		"move_speed": 3.0,
		"acceleration": 10.0,
		"turn_speed": 2.6,
		"gravity": 24.0,
		"step_height": 1.3,
		"jump_speed": 6.0,
		"ai_interval": 0.15,
		"target_refresh": 0.8,
		"separate_radius": 3.4,
		"attack_kind": "ranged",
		"attack_range": 30.0,
		"preferred_range": 16.0,
		"too_close_range": 8.0,
		"retreat_speed_scale": 0.8,
		"attack_cooldown": 2.2,
		"attack_windup": 0.7,
		"attack_damage": 20.0,
		"projectile_speed": 46.0,
		"projectile_radius": 0.35,
		"projectile_life": 2.2,
		"melee_range": 4.5,
		"melee_windup": 0.4,
		"melee_damage": 14.0,
		"melee_radius": 3.0,
		"weakpoints": [
			{"offset": Vector3(0.0, 3.15, -1.75), "radius": 0.8, "multiplier": 2.0},
		],
	},
	TYPE_COLOSSUS: {
		"id": TYPE_COLOSSUS,
		"display_name": "巨像兽",
		"height": 10.0,
		"radius": 3.6,
		"collider_radius": 3.2,
		"collider_height": 9.6,
		"max_hp": 2600.0,
		"move_speed": 2.0,
		"acceleration": 6.0,
		"turn_speed": 1.1,
		"gravity": 28.0,
		"step_height": 2.2,
		"jump_speed": 6.0,
		"ai_interval": 0.2,
		"target_refresh": 1.0,
		"separate_radius": 8.0,
		"attack_kind": "boss",
		"attack_range": 60.0,
		"slam_range": 15.0,
		"slam_approach_range": 7.5,
		"slam_radius": 6.0,
		"slam_damage": 55.0,
		"slam_forward": 2.0,
		"volley_range": 55.0,
		"volley_salvo": 5,
		"volley_interval": 0.18,
		"volley_spread_deg": 3.0,
		"volley_damage": 12.0,
		"projectile_speed": 38.0,
		"projectile_radius": 0.6,
		"projectile_life": 3.0,
		"slam_cooldown": 6.0,
		"volley_cooldown": 7.5,
		"attack_windup": 1.1,
		"slam_windup": 1.4,
		"volley_windup": 0.9,
		"terrain_slam_radius": 2.5,
		"weakpoints": [
			{"offset": Vector3(0.0, 7.6, 3.6), "radius": 1.15, "multiplier": 2.0},
			{"offset": Vector3(0.0, 7.0, -4.3), "radius": 1.35, "multiplier": 2.0},
		],
	},
}

const _EMPTY: Dictionary = {}


static func is_valid_type(enemy_type: String) -> bool:
	return DEFINITIONS.has(enemy_type)


static func get_def(enemy_type: String) -> Dictionary:
	if not DEFINITIONS.has(enemy_type):
		return _EMPTY
	return DEFINITIONS[enemy_type]


static func display_name(enemy_type: String) -> String:
	var def := get_def(enemy_type)
	return String(def.get("display_name", enemy_type))


static func max_hp(enemy_type: String) -> float:
	return float(get_def(enemy_type).get("max_hp", 1.0))


static func has_weakpoint(enemy_type: String) -> bool:
	var weakpoints: Array = get_def(enemy_type).get("weakpoints", [])
	return not weakpoints.is_empty()


## Multi-player HP scaling from the shared contract: x(1 + 0.25 * (players-1)).
static func hp_scale_for_player_count(player_count: int) -> float:
	var count: int = maxi(1, player_count)
	return 1.0 + 0.25 * float(count - 1)
