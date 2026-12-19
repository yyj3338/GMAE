class_name EnemyProjectile
extends Node3D
## Enemy spit / volley shot.
##
## Host: advances each physics frame and raycasts the segment against layers
## 1|2 (terrain + mechs). Only nodes in the "player_mech" group that report
## is_alive() are damaged, through their public apply_damage() contract.
## Client: the same node is spawned purely as a visual by the director and
## never damages anything. Enemy shots can never hurt other enemies because
## enemy bodies are layer 3 (bit value 4), which is not in COLLISION_MASK.

signal impacted(position: Vector3, hit_mech: Node, hit_terrain: bool)

const PLAYER_GROUP := "player_mech"
const COLLISION_MASK := 1 | 2   # terrain + mechs

var velocity: Vector3 = Vector3.ZERO
var damage: float = 0.0
var life_left: float = 1.0
var radius: float = 0.35
var projectile_kind: String = "spit"
var is_host_authority: bool = true
var source_enemy: Node = null
var source_enemy_id: int = -1
var _built: bool = false
var _done: bool = false


func setup(origin: Vector3, dir: Vector3, speed: float, p_radius: float,
		p_damage: float, p_life: float, host: bool, owner_enemy: Node,
		owner_enemy_id: int, kind: String = "spit") -> void:
	is_host_authority = host
	source_enemy = owner_enemy
	source_enemy_id = owner_enemy_id
	projectile_kind = kind
	radius = maxf(p_radius, 0.05)
	damage = p_damage
	life_left = maxf(p_life, 0.05)
	var d: Vector3 = dir
	if d.length_squared() < 0.0001:
		d = Vector3.FORWARD
	velocity = d.normalized() * speed
	name = "Projectile_%s_%d" % [kind, owner_enemy_id]
	global_position = origin
	_build_visual()
	_built = true


func _build_visual() -> void:
	var color := Color(0.55, 0.98, 0.35) if projectile_kind == "spit" else Color(1.0, 0.55, 0.2)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.3
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = 3.0
	var orb := SphereMesh.new()
	orb.radius = radius
	orb.height = radius * 2.0
	orb.radial_segments = 8
	orb.rings = 4
	var mi := MeshInstance3D.new()
	mi.mesh = orb
	mi.material_override = mat
	add_child(mi)
	# Short glowing tail so the trajectory reads at a glance.
	var tail_mesh := BoxMesh.new()
	tail_mesh.size = Vector3(radius * 0.8, radius * 0.8, radius * 4.0)
	var tail := MeshInstance3D.new()
	tail.mesh = tail_mesh
	tail.material_override = mat
	tail.position = Vector3(0.0, 0.0, radius * 2.2)
	add_child(tail)
	# Point the tail (+Z) along the velocity so it trails behind.
	if velocity.length_squared() > 0.0001:
		var dir: Vector3 = velocity.normalized()
		if absf(dir.dot(Vector3.UP)) > 0.999:
			look_at(global_position + dir, Vector3.FORWARD)
		else:
			look_at(global_position + dir, Vector3.UP)


func _physics_process(delta: float) -> void:
	if not _built or _done:
		return
	var step: Vector3 = velocity * delta
	if is_host_authority:
		if not is_inside_tree():
			return
		var from: Vector3 = global_position
		var to: Vector3 = from + step
		var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
		var query := PhysicsRayQueryParameters3D.create(from, to, COLLISION_MASK)
		query.collide_with_areas = false
		var hit: Dictionary = space.intersect_ray(query)
		if not hit.is_empty():
			_handle_hit(hit)
			return
		global_position = to
	else:
		global_position += step
	life_left -= delta
	if life_left <= 0.0 and not _done:
		_done = true
		impacted.emit(global_position, null, false)
		queue_free()


func _handle_hit(hit: Dictionary) -> void:
	if _done:
		return
	_done = true
	var collider: Variant = hit.get("collider")
	var pos: Vector3 = hit.get("position", global_position)
	var hit_mech: Node = null
	var hit_terrain: bool = true
	if collider is Node:
		var node: Node = collider
		if node.is_in_group(PLAYER_GROUP) and node.has_method("apply_damage") \
				and node.has_method("is_alive"):
			var still_alive: bool = bool(node.call("is_alive"))
			if still_alive:
				var normal: Vector3 = -velocity.normalized()
				node.call("apply_damage", damage, pos, normal, 0, false)
				hit_mech = node
				hit_terrain = false
	impacted.emit(pos, hit_mech, hit_terrain)
	queue_free()