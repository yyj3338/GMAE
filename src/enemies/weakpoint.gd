extends Area3D
## Weakpoint hit area attached to an enemy root (shared contract).
##
## Layer 4 (bit value 8), group "weakpoint", meta "damage_multiplier".
## get_damageable() returns the owning enemy root so a weapon ray that hits the
## area can forward the hit (with the multiplier already applied by the weapon)
## to the enemy's apply_damage(). The multiplier itself is fixed per species in
## src/enemies/enemy_catalog.gd; this node only carries it.

var damage_multiplier: float = 2.0
var weakpoint_index: int = 0
var enemy_ref: Node = null
var enabled: bool = true


func setup(p_enemy: Node, p_index: int, p_multiplier: float, p_radius: float,
		p_offset: Vector3) -> void:
	enemy_ref = p_enemy
	weakpoint_index = p_index
	damage_multiplier = p_multiplier
	position = p_offset
	collision_layer = 8    # physics layer 4 (weakpoint)
	collision_mask = 0
	monitoring = false
	monitorable = true
	add_to_group("weakpoint")
	set_meta("damage_multiplier", damage_multiplier)
	set_meta("weakpoint_index", weakpoint_index)
	set_meta("enemy_id", -1)
	if p_enemy != null and p_enemy.has_meta("enemy_id"):
		set_meta("enemy_id", int(p_enemy.get_meta("enemy_id")))
	var shape := SphereShape3D.new()
	shape.radius = p_radius
	var cs := CollisionShape3D.new()
	cs.name = "Shape"
	cs.shape = shape
	add_child(cs)


## Required by the weapon contract: the node that owns HP/damage rules.
func get_damageable() -> Node:
	if enemy_ref != null and is_instance_valid(enemy_ref):
		return enemy_ref
	return get_parent()


func get_damage_multiplier() -> float:
	return damage_multiplier


func disable_weakpoint() -> void:
	if not enabled:
		return
	enabled = false
	collision_layer = 0
	monitorable = false
	remove_from_group("weakpoint")