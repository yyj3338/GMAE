## flat_test_world.gd
## 超平坦测试地图（世界契约的测试变体，第 1 路）。
##
## 与 VoxelWorld 共用环境、占用表、出生点与破坏接口契约，但地形高度场
## 覆盖为常数，得到一整片平整地面，用于在可预测的平地上验证机甲移动、
## 战斗与地形破坏，避免起伏地形干扰。
##
## 与体素主地图的关键差异：碰撞体不用逐区块的 ConcavePolygonShape3D
## （CharacterBody3D 的胶囊在凹面体上 move_and_slide 会卡死、不设 on_floor），
## 改为一整块凸面体 BoxShape3D 地面，保证机甲落地与移动可靠。
extends VoxelWorld
class_name FlatTestWorld

## 超平坦地表高度（方块层索引）。地表可行走面 = FLAT_HEIGHT + 1。
const FLAT_HEIGHT := 4

## 覆盖高度场：整片平地，无起伏，无台地。
func _surface_height(_x: int, _z: int) -> int:
	return FLAT_HEIGHT


## 构建超平坦地面：一块覆盖全图的凸面体 + 盒体网格。
func _build_all_chunks() -> void:
	var top_y := float(FLAT_HEIGHT) + 1.0
	var center := Vector3(SIZE_X / 2.0, top_y * 0.5, SIZE_Z / 2.0)

	# 凸面体碰撞：整块地面，CharacterBody3D 在其上可可靠落地与滑动。
	var body := StaticBody3D.new()
	body.name = "Terrain"
	body.collision_layer = 1
	body.collision_mask = 0
	body.add_to_group(GROUP_TERRAIN)
	add_child(body)
	var shape := CollisionShape3D.new()
	shape.name = "CollisionShape"
	var box := BoxShape3D.new()
	box.size = Vector3(float(SIZE_X), top_y, float(SIZE_Z))
	shape.shape = box
	shape.position = center
	body.add_child(shape)

	# 视觉：盒体网格，顶面即地表可行走面。
	var mesh_inst := MeshInstance3D.new()
	mesh_inst.name = "Mesh"
	var box_mesh := BoxMesh.new()
	box_mesh.size = Vector3(float(SIZE_X), top_y, float(SIZE_Z))
	mesh_inst.mesh = box_mesh
	mesh_inst.position = center
	mesh_inst.material_override = terrain_material
	add_child(mesh_inst)

	print("[FlatTestWorld] 超平坦地面构建完成：%dx%d，顶面 y=%.1f" % [SIZE_X, SIZE_Z, top_y])
