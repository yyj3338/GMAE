## PartLibrary
## 装配零件库与装配逻辑（第 2 路拥有）。
##
## 负责：
## - 从 res://src/mech/data/parts.json 加载零件定义；
## - 提供默认配装、非法配装回退（回退值与 Game.DEFAULT_LOADOUT 完全一致）；
## - 由 5 个槽位零件合成完整机体属性（护甲 / 速度 / 燃料 / 武器）；
## - 读写 user://loadout.json 本地偏好。
##
## 本脚本不依赖第 3/4 路内部实现，也不修改共享的 Game 自动加载。

class_name PartLibrary

## 零件数据文件路径。
const PARTS_PATH := "res://src/mech/data/parts.json"
## 本地偏好保存路径。
const SAVE_PATH := "user://loadout.json"

## 固定槽位顺序。
const SLOTS := ["torso", "left_arm", "right_arm", "legs", "backpack", "left_shoulder", "right_shoulder"]
## 使用臂部零件池的槽位。
const ARM_SLOTS := ["left_arm", "right_arm"]
## 使用肩部零件池的槽位。
const SHOULDER_SLOTS := ["left_shoulder", "right_shoulder"]

## 与 Game.DEFAULT_LOADOUT 完全一致的默认配装（本地回退值）。
const DEFAULT_LOADOUT := {
	"torso": "torso_ranger",
	"left_arm": "arm_autocannon",
	"right_arm": "arm_autocannon",
	"legs": "legs_biped",
	"backpack": "pack_thruster",
	"left_shoulder": "shoulder_empty",
	"right_shoulder": "shoulder_empty",
}

## 零件缓存：id -> 零件字典。
static var _parts_cache := {}
## 零件是否已尝试加载。
static var _loaded := false


## 加载全部零件，返回 id -> 零件字典。失败时返回空字典（不崩溃）。
static func load_parts() -> Dictionary:
	if _loaded:
		return _parts_cache
	_loaded = true
	var result := {}
	var file := FileAccess.open(PARTS_PATH, FileAccess.READ)
	if file == null:
		push_error("PartLibrary: 无法读取零件数据 %s" % PARTS_PATH)
		return result
	var text := file.get_as_text()
	file.close()
	var parsed = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("PartLibrary: 零件数据格式非法（应为对象）")
		return result
	var list = parsed.get("parts", [])
	if typeof(list) != TYPE_ARRAY:
		push_error("PartLibrary: 零件数据缺少 parts 数组")
		return result
	for part in list:
		if typeof(part) != TYPE_DICTIONARY:
			continue
		var pid: String = part.get("id", "")
		if pid == "":
			continue
		_parts_cache[pid] = part
	return _parts_cache


## 获取单个零件定义，不存在返回 null。
static func get_part(id: String) -> Dictionary:
	return load_parts().get(id)


## 获取某槽位可选零件列表（臂部槽位共用 "arm" 零件池，肩部槽位共用 "shoulder" 零件池）。
static func get_slot_parts(slot: String) -> Array:
	var parts := load_parts()
	var result := []
	var want := "arm" if slot in ARM_SLOTS else ("shoulder" if slot in SHOULDER_SLOTS else slot)
	for part in parts.values():
		if part.get("slot", "") == want:
			result.append(part)
	result.sort_custom(func(a, b): return a.get("id", "") < b.get("id", ""))
	return result


## 获取默认配装（深拷贝）。
static func get_default_loadout() -> Dictionary:
	return DEFAULT_LOADOUT.duplicate(true)


## 校验并补全配装。非法 / 缺失的槽位回退到默认值，返回新的合法配装。
static func validate_loadout(loadout: Dictionary) -> Dictionary:
	var parts := load_parts()
	var result := {}
	for slot in SLOTS:
		var pid: String = loadout.get(slot, "")
		var valid := _is_valid_part(parts, pid, slot)
		result[slot] = pid if valid else DEFAULT_LOADOUT[slot]
	return result


## 判断零件 id 是否存在且槽位合法。
static func _is_valid_part(parts: Dictionary, id: String, slot: String) -> bool:
	if id == "":
		return false
	var part = parts.get(id)
	if part == null:
		return false
	var part_slot: String = part.get("slot", "")
	if slot in ARM_SLOTS:
		return part_slot == "arm"
	if slot in SHOULDER_SLOTS:
		return part_slot == "shoulder"
	return part_slot == slot


## 空武器占位（非法臂部零件时使用）。
static func _empty_weapon() -> Dictionary:
	return {
		"weapon_name": "无",
		"damage": 0.0,
		"fire_interval": 1.0,
		"mag_size": 0,
		"reload_time": 0.0,
		"range": 0.0,
		"impact_radius": 0.0,
		"splash_radius": 0.0,
		"auto_fire": false,
		"lock_on": false,
		"salvo": 0,
	}


## 由 5 个槽位零件合成完整机体属性。
## 聚合规则：护甲 / 速度 / 燃料为各部件贡献之和，加速系数为各部件相乘。
static func compute_stats(loadout: Dictionary) -> Dictionary:
	var valid := validate_loadout(loadout)
	var parts := load_parts()

	var armor_max := 0.0
	var walk_speed := 0.0
	var flight_speed := 0.0
	var fuel_max := 0.0
	var fuel_regen := 0.0
	var fuel_burn := 0.0
	var boost_multiplier := 1.0
	var jump_velocity := 0.0
	var gravity_scale := 0.0

	for slot in SLOTS:
		var part = parts.get(valid[slot])
		if part == null:
			continue
		var st: Dictionary = part.get("stats", {})
		armor_max += st.get("armor_max", 0.0)
		walk_speed += st.get("walk_speed", 0.0)
		flight_speed += st.get("flight_speed", 0.0)
		fuel_max += st.get("fuel_max", 0.0)
		fuel_regen += st.get("fuel_regen", 0.0)
		fuel_burn += st.get("fuel_burn", 0.0)
		boost_multiplier *= st.get("boost_multiplier", 1.0)
		jump_velocity += st.get("jump_velocity", 0.0)
		gravity_scale += st.get("gravity_scale", 0.0)

	if gravity_scale <= 0.0:
		gravity_scale = 1.0

	var left_part = parts.get(valid["left_arm"])
	var right_part = parts.get(valid["right_arm"])

	return {
		"armor_max": armor_max,
		"walk_speed": walk_speed,
		"flight_speed": flight_speed,
		"fuel_max": fuel_max,
		"fuel_regen": fuel_regen,
		"fuel_burn": fuel_burn,
		"boost_multiplier": boost_multiplier,
		"jump_velocity": jump_velocity,
		"gravity_scale": gravity_scale,
		"left_weapon": _weapon_stats(left_part),
		"right_weapon": _weapon_stats(right_part),
		"left_shoulder_weapon": _weapon_stats(parts.get(valid["left_shoulder"])),
		"right_shoulder_weapon": _weapon_stats(parts.get(valid["right_shoulder"])),
		"loadout": valid.duplicate(true),
	}


## 从零件定义提取武器数据。
static func _weapon_stats(part: Dictionary) -> Dictionary:
	if part == null:
		return _empty_weapon()
	var w: Dictionary = part.get("weapon", {})
	if w.is_empty():
		return _empty_weapon()
	return w.duplicate(true)


## 保存配装到 user://loadout.json。失败不崩溃。
static func save_loadout(loadout: Dictionary) -> void:
	var file := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if file == null:
		push_warning("PartLibrary: 无法写入 %s" % SAVE_PATH)
		return
	var text := JSON.stringify(validate_loadout(loadout))
	file.store_string(text)
	file.close()


## 读取本地保存的配装，不存在或非法时回退默认配装。
static func load_saved_loadout() -> Dictionary:
	if not FileAccess.file_exists(SAVE_PATH):
		return get_default_loadout()
	var file := FileAccess.open(SAVE_PATH, FileAccess.READ)
	if file == null:
		return get_default_loadout()
	var text := file.get_as_text()
	file.close()
	var parsed = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return get_default_loadout()
	return validate_loadout(parsed)


## 清空缓存（测试用）。
static func clear_cache() -> void:
	_parts_cache.clear()
	_loaded = false
