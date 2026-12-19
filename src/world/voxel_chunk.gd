## voxel_chunk.gd
## 单个 16×16×16 体素区块：可见面网格 + 简化凹面碰撞体。
## 破坏后由 VoxelWorld 调用 rebuild() 局部重建，不重建全图。
extends Node3D
class_name VoxelChunk

## 所属世界（由 VoxelWorld 在 add_child 前赋值）。
var world: VoxelWorld
## 区块索引（单位：区块）。
var cx: int = 0
var cy: int = 0
var cz: int = 0

var mesh_inst: MeshInstance3D
var body: StaticBody3D
var shape_node: CollisionShape3D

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
	shape_node = CollisionShape3D.new()
	shape_node.name = "CollisionShape"
	body.add_child(shape_node)


## 重建本区块的网格与碰撞体。
func rebuild() -> void:
	if world == null:
		return
	var x0 := cx * VoxelWorld.CHUNK
	var y0 := cy * VoxelWorld.CHUNK
	var z0 := cz * VoxelWorld.CHUNK
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var triangles := PackedVector3Array()
	var base := 0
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
					base = _append_face(face, x, y, z, tool, triangles, base)
	tool.generate_normals()
	var mesh := ArrayMesh.new()
	tool.commit(mesh)
	mesh_inst.mesh = mesh
	mesh_inst.material_override = world.terrain_material
	# 碰撞：用同一组三角形构建凹面体，挂到 CollisionShape3D（Godot 4 的挂载方式）。
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(triangles)
	shape_node.shape = shape


## 追加一个面（两个三角形）到网格构建器与碰撞三角形数组。
## 返回追加后的下一个顶点索引（base + 4）。
func _append_face(
	face: Dictionary,
	x: int,
	y: int,
	z: int,
	tool: SurfaceTool,
	triangles: PackedVector3Array,
	base: int,
) -> int:
	var corners: Array = face["corners"]
	var pts := PackedVector3Array()
	for c in corners:
		pts.append(Vector3(float(x) + c.x, float(y) + c.y, float(z) + c.z))
	tool.add_vertex(pts[0])
	tool.add_vertex(pts[1])
	tool.add_vertex(pts[2])
	tool.add_vertex(pts[3])
	# 网格索引：四边形拆成 (0,1,2) 与 (0,2,3) 两个三角形。
	tool.add_index(base)
	tool.add_index(base + 1)
	tool.add_index(base + 2)
	tool.add_index(base)
	tool.add_index(base + 2)
	tool.add_index(base + 3)
	# 碰撞用三角形顶点（同一顺序）。
	triangles.append(pts[0])
	triangles.append(pts[1])
	triangles.append(pts[2])
	triangles.append(pts[0])
	triangles.append(pts[2])
	triangles.append(pts[3])
	return base + 4
