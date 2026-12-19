extends Node
## HUD 数据缓存（第 4 路内部辅助节点，由 NetService 挂为子节点 "HudFeed"）。
##
## 目的：第 1 路在 MISSION 阶段先挂 MechManager / EnemyManager、最后才挂 HUD，
## 初始的 player_status_changed / wave_changed / enemy_count_changed / mission_notice
## 可能早于 HUD 创建而丢失。这里只读 Game 信号并缓存最近值，HUD 创建时读取一次即可。
## 不做任何战斗结算、敌人同步或阶段切换。
##
## 说明：不是 autoload，不注册到 project.godot；Game.net 为 null 时 HUD 会自动跳过它。

var statuses: Dictionary = {}      # peer_id -> status（深拷贝）
var dead: Dictionary = {}          # peer_id -> true
var wave: Dictionary = {}          # {"wave_index", "total_waves", "state"}
var enemy: Dictionary = {}         # {"alive", "remaining"}
var last_notice: Dictionary = {}   # {"text", "severity", "time_msec"}
var has_wave: bool = false
var has_enemy: bool = false


func _ready() -> void:
	if not Game.player_status_changed.is_connected(_on_player_status_changed):
		Game.player_status_changed.connect(_on_player_status_changed)
	if not Game.player_died.is_connected(_on_player_died):
		Game.player_died.connect(_on_player_died)
	if not Game.wave_changed.is_connected(_on_wave_changed):
		Game.wave_changed.connect(_on_wave_changed)
	if not Game.enemy_count_changed.is_connected(_on_enemy_count_changed):
		Game.enemy_count_changed.connect(_on_enemy_count_changed)
	if not Game.mission_notice.is_connected(_on_mission_notice):
		Game.mission_notice.connect(_on_mission_notice)
	if not Game.phase_changed.is_connected(_on_phase_changed):
		Game.phase_changed.connect(_on_phase_changed)


func _on_phase_changed(phase: int) -> void:
	if phase == Game.Phase.MISSION or phase == Game.Phase.MENU:
		clear()


func clear() -> void:
	statuses.clear()
	dead.clear()
	wave.clear()
	enemy.clear()
	last_notice.clear()
	has_wave = false
	has_enemy = false


func get_status(peer_id: int) -> Dictionary:
	if statuses.has(peer_id):
		return (statuses[peer_id] as Dictionary).duplicate(true)
	return {}


func is_dead(peer_id: int) -> bool:
	return dead.has(peer_id)


func _on_player_status_changed(peer_id: int, status: Dictionary) -> void:
	statuses[peer_id] = status.duplicate(true)
	if status.has("alive") and not bool(status["alive"]):
		dead[peer_id] = true


func _on_player_died(peer_id: int) -> void:
	dead[peer_id] = true


func _on_wave_changed(wave_index: int, total_waves: int, state: String) -> void:
	wave = {"wave_index": wave_index, "total_waves": total_waves, "state": state}
	has_wave = true


func _on_enemy_count_changed(alive: int, remaining: int) -> void:
	enemy = {"alive": alive, "remaining": remaining}
	has_enemy = true


func _on_mission_notice(text: String, severity: int) -> void:
	last_notice = {"text": text, "severity": severity, "time_msec": Time.get_ticks_msec()}
