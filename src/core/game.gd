## game.gd
## GMAE 核心自动加载（第 1 路拥有，其他三路只读、只调用）。
## 只负责阶段状态、任务结果、共享信号与 NetService 的固定挂载。
## 不包含任何玩法逻辑（机甲、敌人、UI 由对应模块实现）。
extends Node

## 阶段枚举：MENU / LOBBY / MISSION / RESULT。
enum Phase { MENU, LOBBY, MISSION, RESULT }

## 默认装配，七槽位（新增左右肩部装备），与共享契约一致。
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

## 当前阶段（Phase 枚举值）。
var phase: int = Phase.MENU
## 任务世界节点（由 Main 在 MISSION 阶段赋入，离开时清空）。
var world: Node = null
## NetService 节点（若 res://src/net/net_service.gd 存在则自动挂载为子节点 "Net"）。
var net: Node = null
## 最近一次任务结果：{"result": String, "stats": Dictionary}。
var last_result: Dictionary = {}

## 任务波数（第 3 路刷新时同步，供 HUD 等只读使用）。
const TOTAL_WAVES := 3


func _ready() -> void:
	# 按固定路径加载本机存在的 NetService。加载失败只让 net = null，绝不崩溃。
	_load_net_service()


func _load_net_service() -> void:
	const NET_PATH := "res://src/net/net_service.gd"
	if not ResourceLoader.exists(NET_PATH):
		net = null
		print("[Game] NetService 不存在，以离线单人模式运行（net = null）。")
		return
	var script: Script = load(NET_PATH)
	if script == null or not script.can_instantiate():
		net = null
		push_warning("[Game] NetService 脚本无法实例化，以离线单人模式运行。")
		return
	# 先实例化并赋值，再 add_child，保证 NetService._ready() 内能通过 Game.net 访问自身。
	var service: Node = script.new()
	service.name = "Net"
	net = service
	add_child(service)
	print("[Game] NetService 已挂载为 Game.net。")


## 切换阶段。进入 MISSION 时清空 last_result，避免上一局结果残留。
func set_phase(new_phase: int) -> void:
	if new_phase == phase:
		return
	phase = new_phase
	if phase == Phase.MISSION:
		last_result = {}
	emit_signal("phase_changed", phase)


## 任务结束。只应由任务系统（第 3 路 / 主机端）调用一次。
func finish_mission(result: String, stats: Dictionary) -> void:
	last_result = {"result": result, "stats": stats}
	emit_signal("mission_ended", result, stats)


## 深拷贝默认配装，供大厅/网络层初始化使用。
static func default_loadout() -> Dictionary:
	return DEFAULT_LOADOUT.duplicate(true)
