## frame_library.gd
## 机体预设库（第 2 路拥有）。
##
## “机体”= 一套完整预设配装（5 个槽位），在车库顶部可选择；
## 选中后可继续逐槽位微调零件。外观差异由所选零件的 visual 字段驱动
## （例如 frame_style=gundam 会渲染高达风格的天线、绿色荧光眼、背部机械锤等）。

class_name FrameLibrary

## 预设机体列表（顺序即界面顺序）。
const FRAMES := [
	{
		"id": "ranger",
		"name": "游骑兵",
		"description": "均衡型默认机体，军绿涂装，双自动机炮。",
		"loadout": {
			"torso": "torso_ranger",
			"left_arm": "arm_autocannon",
			"right_arm": "arm_autocannon",
			"legs": "legs_biped",
			"backpack": "pack_thruster",
			"left_shoulder": "shoulder_empty",
			"right_shoulder": "shoulder_empty",
		},
	},
	{
		"id": "bulwark",
		"name": "堡垒",
		"description": "重甲双炮机体，装甲极厚、机动较慢。",
		"loadout": {
			"torso": "torso_bulwark",
			"left_arm": "arm_cannon",
			"right_arm": "arm_cannon",
			"legs": "legs_biped",
			"backpack": "pack_ammo",
			"left_shoulder": "shoulder_cannon",
			"right_shoulder": "shoulder_cannon",
		},
	},
	{
		"id": "gundam",
		"name": "蓝白高达",
		"description": "修长腰身、厚重肩甲、蓝色天线与绿色发光眼，背部黑色机械锤，双手光束步枪，左肩多联火箭炮、右肩重型肩炮。",
		"loadout": {
			"torso": "torso_gundam",
			"left_arm": "arm_gundam",
			"right_arm": "arm_gundam",
			"legs": "legs_gundam",
			"backpack": "pack_gundam",
			"left_shoulder": "shoulder_rockets",
			"right_shoulder": "shoulder_cannon",
		},
	},
]


## 全部预设。
static func get_frames() -> Array:
	return FRAMES


## 按 id 取预设，不存在返回空字典。
static func get_frame(id: String) -> Dictionary:
	for f in FRAMES:
		if str(f.get("id", "")) == id:
			return f
	return {}
