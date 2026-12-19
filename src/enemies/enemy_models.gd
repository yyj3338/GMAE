class_name EnemyModels
extends RefCounted
## Procedural enemy silhouettes built from plain boxes and cylinders.
##
## No external meshes, textures, fonts or audio: every part is a primitive with
## a solid-colour StandardMaterial3D. Shapes are deliberately original
## bio-mechanical carapace creatures (leg-less blobs, spitters, walkers) and
## share no silhouette with any protected design.
##
## Each build_* function returns an EnemyRig dictionary:
##   {
##     "root": Node3D,             # container added under the enemy body
##     "torso": Node3D,            # parts that lean/bob with movement
##     "head": Node3D,             # aimable head/face pivot (may equal torso)
##     "muzzle": Node3D,           # projectile spawn / attack origin
##     "weakpoint_markers": Array, # [Node3D] children, positions of weakpoints
##     "materials": Array,         # [StandardMaterial3D] tweakable on hit
##     "size": Vector3,            # loose bounding size, for cameras/LOD
##   }

const Catalog = preload("res://src/enemies/enemy_catalog.gd")

const SHELL := Color(0.87, 0.85, 0.76)
const SHELL_DARK := Color(0.55, 0.53, 0.47)
const FLESH := Color(0.36, 0.09, 0.10)
const FLESH_DARK := Color(0.20, 0.05, 0.06)
const WEAK := Color(0.55, 0.98, 0.35)
const CLAW := Color(0.10, 0.10, 0.11)


static func build(enemy_type: String) -> Dictionary:
	match enemy_type:
		Catalog.TYPE_SCUTTLER:
			return build_scuttler()
		Catalog.TYPE_CARAPACE:
			return build_carapace()
		Catalog.TYPE_COLOSSUS:
			return build_colossus()
	return _empty_rig()


# --- shared helpers -----------------------------------------------------------

static func _empty_rig() -> Dictionary:
	return {
		"root": null, "torso": null, "head": null, "muzzle": null,
		"weakpoint_markers": [], "materials": [], "size": Vector3.ONE,
	}


static func make_material(color: Color, roughness: float = 0.75,
		glow: float = 0.0) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = roughness
	mat.metallic = 0.0
	if glow > 0.0:
		mat.emission_enabled = true
		mat.emission = color
		mat.emission_energy_multiplier = glow
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	return mat


static func _box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material,
		rot_deg: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot_deg
	parent.add_child(mi)
	return mi


static func _cyl(parent: Node3D, radius: float, height: float, pos: Vector3,
		mat: Material, rot_deg: Vector3 = Vector3.ZERO, segments: int = 8) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = segments
	mesh.rings = 1
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot_deg
	parent.add_child(mi)
	return mi


static func _marker(parent: Node3D, pos: Vector3, radius: float, mat: Material) -> Node3D:
	var pivot := Node3D.new()
	pivot.name = "WeakMarker"
	pivot.position = pos
	parent.add_child(pivot)
	var orb := SphereMesh.new()
	orb.radius = radius
	orb.height = radius * 2.0
	orb.radial_segments = 10
	orb.rings = 5
	var mi := MeshInstance3D.new()
	mi.mesh = orb
	mi.material_override = mat
	pivot.add_child(mi)
	return pivot


# --- scuttler: low, wide, six-legged crawler ---------------------------------

static func build_scuttler() -> Dictionary:
	var rig := _empty_rig()
	var root := Node3D.new()
	root.name = "Model"
	var torso := Node3D.new()
	torso.name = "Torso"
	root.add_child(torso)

	var shell := make_material(SHELL, 0.8)
	var shell_dark := make_material(SHELL_DARK, 0.85)
	var flesh := make_material(FLESH, 0.7)
	var claw := make_material(CLAW, 0.4)

	# flattened carapace shield, slightly domed
	_box(torso, Vector3(0.95, 0.28, 1.25), Vector3(0.0, 0.52, 0.0), shell)
	_box(torso, Vector3(0.62, 0.2, 1.0), Vector3(0.0, 0.72, -0.05), shell_dark)
	_box(torso, Vector3(0.55, 0.34, 0.7), Vector3(0.0, 0.3, 0.1), flesh)  # underbelly
	# forward maw/jaw
	var head := Node3D.new()
	head.name = "Head"
	head.position = Vector3(0.0, 0.42, 0.55)
	torso.add_child(head)
	_box(head, Vector3(0.44, 0.26, 0.4), Vector3(0.0, 0.0, 0.12), flesh)
	_box(head, Vector3(0.5, 0.12, 0.26), Vector3(0.0, 0.16, 0.18), shell)
	for side in [-1.0, 1.0]:
		_box(head, Vector3(0.07, 0.07, 0.34), Vector3(side * 0.16, -0.08, 0.32), claw)
	# six angular legs
	for i in 3:
		var z: float = 0.34 - float(i) * 0.36
		for side in [-1.0, 1.0]:
			var hip := Vector3(side * 0.42, 0.4, z)
			_box(torso, Vector3(0.5, 0.1, 0.1), hip + Vector3(side * 0.22, 0.08, 0.0),
					shell_dark, Vector3(0.0, 0.0, side * -32.0))
			_box(torso, Vector3(0.09, 0.42, 0.09), hip + Vector3(side * 0.44, -0.16, 0.0),
					claw, Vector3(0.0, 0.0, side * 12.0))
	# tail spikes
	for i in 2:
		_box(torso, Vector3(0.1, 0.1, 0.3), Vector3(0.0, 0.55, -0.68 - float(i) * 0.2),
				shell_dark, Vector3(-15.0, 0.0, 0.0))

	rig["root"] = root
	rig["torso"] = torso
	rig["head"] = head
	rig["muzzle"] = head
	rig["materials"] = [shell, shell_dark, flesh]
	rig["size"] = Vector3(1.1, 0.9, 1.5)
	return rig


# --- carapace: heavy quadruped spitter with a glowing back core --------------

static func build_carapace() -> Dictionary:
	var rig := _empty_rig()
	var root := Node3D.new()
	root.name = "Model"
	var torso := Node3D.new()
	torso.name = "Torso"
	root.add_child(torso)

	var shell := make_material(SHELL, 0.75)
	var shell_dark := make_material(SHELL_DARK, 0.85)
	var flesh := make_material(FLESH, 0.65)
	var glow := make_material(WEAK, 0.35, 3.0)

	# armoured domed back
	_box(torso, Vector3(2.3, 0.8, 3.0), Vector3(0.0, 2.05, 0.0), shell)
	_box(torso, Vector3(1.7, 0.5, 2.3), Vector3(0.0, 2.55, -0.1), shell_dark)
	_box(torso, Vector3(1.5, 0.9, 2.4), Vector3(0.0, 1.4, 0.0), flesh)
	# ridged spine plates
	for i in 3:
		_box(torso, Vector3(0.35, 0.3, 0.9), Vector3(0.0, 2.75, -0.9 + float(i) * 1.0), shell,
				Vector3(0.0, 0.0, 8.0))
	# forward head with cannon-maw + horns
	var head := Node3D.new()
	head.name = "Head"
	head.position = Vector3(0.0, 2.0, 1.65)
	torso.add_child(head)
	_box(head, Vector3(1.1, 0.75, 1.1), Vector3(0.0, 0.0, 0.25), shell)
	_box(head, Vector3(0.62, 0.42, 0.6), Vector3(0.0, -0.12, 0.85), flesh)
	_box(head, Vector3(0.34, 0.34, 0.4), Vector3(0.0, -0.1, 1.2), make_material(FLESH_DARK, 0.5))
	for side in [-1.0, 1.0]:
		_box(head, Vector3(0.16, 0.16, 0.9), Vector3(side * 0.5, 0.35, 0.5), shell_dark,
				Vector3(-18.0, 0.0, side * 10.0))
	# four thick legs
	for z in [0.95, -0.95]:
		for side in [-1.0, 1.0]:
			_box(torso, Vector3(1.0, 0.32, 0.36), Vector3(side * 1.25, 1.6, z), shell_dark,
					Vector3(0.0, 0.0, side * -38.0))
			_box(torso, Vector3(0.34, 1.5, 0.34), Vector3(side * 1.62, 0.8, z), flesh,
					Vector3(0.0, 0.0, side * 8.0))
	# tail
	_box(torso, Vector3(0.4, 0.4, 1.2), Vector3(0.0, 1.75, -1.85), shell_dark, Vector3(22.0, 0.0, 0.0))

	var markers: Array = []
	var def := Catalog.get_def(Catalog.TYPE_CARAPACE)
	for wp in def.get("weakpoints", []):
		markers.append(_marker(torso, wp["offset"], float(wp["radius"]), glow))

	var muzzle := Node3D.new()
	muzzle.name = "Muzzle"
	muzzle.position = Vector3(0.0, -0.1, 1.45)
	head.add_child(muzzle)

	rig["root"] = root
	rig["torso"] = torso
	rig["head"] = head
	rig["muzzle"] = muzzle
	rig["weakpoint_markers"] = markers
	rig["materials"] = [shell, shell_dark, flesh, glow]
	rig["size"] = Vector3(3.4, 3.2, 4.6)
	return rig


# --- colossus: 10 m multi-legged boss with two glowing cores -----------------

static func build_colossus() -> Dictionary:
	var rig := _empty_rig()
	var root := Node3D.new()
	root.name = "Model"
	var torso := Node3D.new()
	torso.name = "Torso"
	root.add_child(torso)

	var shell := make_material(SHELL, 0.7)
	var shell_dark := make_material(SHELL_DARK, 0.85)
	var flesh := make_material(FLESH, 0.6)
	var flesh_dark := make_material(FLESH_DARK, 0.6)
	var glow := make_material(WEAK, 0.3, 3.5)

	# massive barrel thorax
	_box(torso, Vector3(4.6, 2.6, 7.0), Vector3(0.0, 6.4, -0.4), flesh)
	_box(torso, Vector3(5.4, 1.4, 5.4), Vector3(0.0, 7.8, -0.5), shell)
	_box(torso, Vector3(4.0, 1.0, 4.0), Vector3(0.0, 8.5, -0.8), shell_dark)
	# shoulder spines
	for i in 4:
		var z: float = 1.6 - float(i) * 1.6
		for side in [-1.0, 1.0]:
			_box(torso, Vector3(0.5, 1.0, 1.0), Vector3(side * 2.5, 8.3, z), shell_dark,
					Vector3(0.0, 0.0, side * -25.0))
	# neck + sensor head
	var neck := Node3D.new()
	neck.name = "Neck"
	neck.position = Vector3(0.0, 6.8, 2.9)
	torso.add_child(neck)
	_box(neck, Vector3(2.0, 1.6, 2.4), Vector3(0.0, 0.2, 0.6), shell)
	_box(neck, Vector3(1.4, 1.0, 1.4), Vector3(0.0, -0.35, 1.6), flesh)
	_box(neck, Vector3(0.9, 0.6, 0.6), Vector3(0.0, -0.45, 2.4), flesh_dark)
	for side in [-1.0, 1.0]:
		_box(neck, Vector3(0.3, 0.3, 1.6), Vector3(side * 1.1, 0.7, 1.2), shell_dark,
				Vector3(-12.0, 0.0, side * 14.0))
	# eight splayed legs
	for z in [2.1, 0.7, -0.9, -2.3]:
		for side in [-1.0, 1.0]:
			_box(torso, Vector3(2.6, 0.6, 0.7), Vector3(side * 3.2, 6.0, z), shell_dark,
					Vector3(0.0, 0.0, side * -35.0))
			_box(torso, Vector3(0.7, 5.2, 0.7), Vector3(side * 4.3, 3.5, z), flesh,
					Vector3(0.0, 0.0, side * 10.0))
			_box(torso, Vector3(1.4, 0.9, 1.1), Vector3(side * 4.8, 0.45, z), make_material(CLAW, 0.5))
	# rear abdomen
	_box(torso, Vector3(3.4, 2.2, 2.6), Vector3(0.0, 6.0, -3.9), flesh_dark)
	_box(torso, Vector3(1.6, 1.6, 1.2), Vector3(0.0, 5.6, -5.4), shell_dark)

	var markers: Array = []
	var def := Catalog.get_def(Catalog.TYPE_COLOSSUS)
	for wp in def.get("weakpoints", []):
		markers.append(_marker(torso, wp["offset"], float(wp["radius"]), glow))

	var muzzle := Node3D.new()
	muzzle.name = "Muzzle"
	muzzle.position = Vector3(0.0, -0.4, 2.9)
	neck.add_child(muzzle)

	rig["root"] = root
	rig["torso"] = torso
	rig["head"] = neck
	rig["muzzle"] = muzzle
	rig["weakpoint_markers"] = markers
	rig["materials"] = [shell, shell_dark, flesh, flesh_dark, glow]
	rig["size"] = Vector3(9.8, 9.6, 11.0)
	return rig

