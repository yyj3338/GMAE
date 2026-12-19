## voxel_chunk.gd
## 单个 16×16×16 体素区块：可见面网格 + 简化凹面碰撞体。
## 破坏后由 VoxelWorld 调用 rebuild() 局部重建，不重建全图。
extends Node3D

## 所属世界（由 VoxelWorld 在 add_child 前赋值）。
var world: VoxelWorld
## 区块索引（单位：区块）。
var cx: int = 0
var cy: int = 0
var cz: int = 0

var mesh_inst: MeshInstance3D
var body: StaticBody3D

## 六个面的法线与四个角点偏移（逆时针，从外侧看），保证正确背面剔除。
const FACES := [
	{
		"normal": Vector3(1, 0, 0),
		"corners": [Vector3(1, 0, 0), Vector3(1, 1, 0), Vector3(1, 1, 1), Vector3(1, 0, 1)],
	},
	{
		"normal": Vector3(-1, 0, 0),
		"corners": [Vector3(0, 0, 0), Vector3(0, 0, 1), Vector3(0, 1, 1), Vector3(0, 1, 0)],
	},
	{
		"normal": Vector3(0, 1, 0),
		"corners": [Vector3(0, 1, 0), Vector3(0, 1, 1), Vector3(1, 1, 1), Vector3(1, 1, 0)],
	},
	{
		"normal": Vector3(0, -1, 0),
		"corners": [Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(1, 0, 1), Vector3(0, 0, 1)],
	},
	{
		"normal": Vector3(0, 0, 1),
		"corners": [Vector3(0, 0, 1), Vector3(1, 0, 1), Vector3(1, 1, 1), Vector3(0, 1, 1)],
	},
	{
		"normal": Vector3(0, 0, -1),
		"corners": [Vector3(0, 0, 0), Vector3(0, 1, 0), Vector3(1, 1, 0), Vector3(1, 0, 0)],
	},
]


func _ready() -> void:
	_setup_nodes()


func _setup_nodes() -> void:
	mesh_inst = MeshInstance3D.new()
	mesh_inst.name = "Mesh"
	add_child(mesh_inst)
	body = StaticBody3D.new()
	body.name = "Terrain"
	body.collision_layer = 1
	body.collision_mask = 0
	body.add_to_group(VoxelWorld.GROUP_TERRAIN)
	add_child(body)


## 重建本区块的网格与碰撞体。
func rebuild() -> void:
	if world == null:
		return
	var x0 := cx * VoxelWorld.CHUNK
	var y0 := cy * VoxelWorld.CHUNK
	var z0 := cz * VoxelWorld.CHUNK
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var colors := PackedByteArray()
	var triangles := PackedVector3Array()
	var indices := PackedInt32Array()
	for x in range(x0, x0 + VoxelWorld.CHUNK):
		for y in range(y0, y0 + VoxelWorld.CHUNK):
			for z in range(z0, z0 + VoxelWorld.CHUNK):
				if not world.is_solid(x, y, z):
					continue
				for face in FACES:
					var normal: Vector3 = face["normal"]
					var neighbor := Vector3i(x, y, z) + Vector3i(normal)
					if world.is_solid(neighbor.x, neighbor.y, neighbor.z):
						continue
					_append_face(face, x, y, z, verts, norms, colors, triangles, indices)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(
		Mesh.ARRAY_VERTEX | Mesh.ARRAY_NORMAL | Mesh.ARRAY_COLOR | Mesh.ARRAY_INDEX,
		[verts, norms, colors, indices],
	)
	mesh_inst.mesh = mesh
	mesh_inst.material = world.terrain_material
	# 碰撞：用同一组三角形构建凹面体。
	var shape := ConcavePolygonShape3D.new()
	shape.create_from_triangle_array(triangles)
	body.shape = shape


## 追加一个面（两个三角形）到各数组。
func _append_face(
	face: Dictionary,
	x: int,
	y: int,
	z: int,
	verts: PackedVector3Array,
	norms: PackedVector3Array,
	colors: PackedByteArray,
	triangles: PackedVector3Array,
	indices: PackedInt32Array,
) -> void:
	var normal: Vector3 = face["normal"]
	var corners: Array = face["corners"]
	var shade := clamp((float(y) - 4.0) / 22.0, 0.0, 1.0)
	var color := Color(0.45, 0.38, 0.28).lerp(Color(0.64, 0.56, 0.43), shade)
	var pts: Array = []
	for c in corners:
		var p := Vector3(float(x) + c.x, float(y) + c.y, float(z) + c.z)
		pts.append(p)
	var base := verts.size()
	verts.append(pts[0], pts[1], pts[2], pts[3])
	norms.append(normal, normal, normal, normal)
	colors.append(color.r8(), color.g8(), color.b8(), 255,
		color.r8(), color.g8(), color.b8(), 255,
		color.r8(), color.g8(), color.b8(), 255,
		color.r8(), color.g8(), color.b8(), 255)
	# 网格索引：四边形拆成 (0,1,2) 与 (0,2,3) 两个三角形。
	indices.append(base, base + 1, base + 2, base, base + 2, base + 3)
	# 碰撞用三角形顶点（同一顺序）。
	triangles.append(pts[0], pts[1], pts[2], pts[0], pts[2], pts[3])
