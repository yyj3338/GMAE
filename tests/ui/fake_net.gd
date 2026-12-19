extends Node
## tests/ui 专用：可配置的假 NetService，用来在不建立真实网络的情况下
## 覆盖主菜单/大厅/结算/HUD 的客户端、主机、单人分支。
## 只实现 UI 用到的接口；方法与信号名与真实 NetService 保持一致。

signal roster_changed(players: Array)
signal peer_left(peer_id: int)
signal connection_failed(reason: String)
signal disconnected(reason: String)
signal room_code_changed(code: String)

var room_code: String = ""
var host_address: String = ""
var host_port: int = 0
var last_error: String = ""
var last_disconnect_reason: String = ""

var mode: String = "host"      # "solo" / "host" / "client" / ""
var local_id: int = 1
var players: Array = []
var calls: Array = []
var next_start_result: bool = true
var next_start_error: String = ""
var next_return_error: String = ""
var disconnect_reason_to_take: String = ""


func configure(p_mode: String, p_players: Array, p_local_id: int, p_room_code: String = "", p_address: String = "", p_port: int = 0) -> void:
	mode = p_mode
	players = p_players.duplicate(true)
	local_id = p_local_id
	room_code = p_room_code
	host_address = p_address
	host_port = p_port


func reset_calls() -> void:
	calls.clear()


func _record(method: String, extra: Dictionary = {}) -> void:
	var c: Dictionary = {"method": method}
	for k in extra.keys():
		c[k] = extra[k]
	calls.append(c)


func is_host() -> bool:
	return mode == "host" or mode == "solo"


func is_solo() -> bool:
	return mode == "solo"


func get_local_id() -> int:
	return local_id


func get_players() -> Array:
	return players.duplicate(true)


func get_mode() -> String:
	return mode


func set_ready(ready: bool) -> void:
	_record("set_ready", {"ready": ready})


func set_loadout(loadout: Dictionary) -> void:
	_record("set_loadout", {"loadout": loadout.duplicate(true)})


func request_start_mission() -> bool:
	_record("request_start_mission")
	if not next_start_result:
		last_error = next_start_error
		return false
	last_error = ""
	Game.set_phase(Game.Phase.MISSION)
	return true


func return_to_lobby() -> void:
	_record("return_to_lobby")
	last_error = next_return_error
	if next_return_error == "":
		Game.set_phase(Game.Phase.LOBBY)


func leave_game() -> void:
	_record("leave_game")
	Game.set_phase(Game.Phase.MENU)


func start_solo(profile: Dictionary = {}) -> Error:
	_record("start_solo", {"profile": profile.duplicate(true)})
	return OK


func host_game(profile: Dictionary = {}, port: int = 7777, advertised_address: String = "") -> Error:
	_record("host_game", {"profile": profile.duplicate(true), "port": port, "advertised_address": advertised_address})
	return OK


func join_game(address: String, port: int = 7777, profile: Dictionary = {}) -> Error:
	_record("join_game", {"address": address, "port": port, "profile": profile.duplicate(true)})
	return OK


func join_by_code(code: String, profile: Dictionary = {}) -> Error:
	_record("join_by_code", {"code": code, "profile": profile.duplicate(true)})
	return OK


func encode_room_code(address: String, port: int) -> String:
	return "GMAE-TEST"


func decode_room_code(_code: String) -> Dictionary:
	return {"ok": true, "address": "127.0.0.1", "port": 7777, "error": ""}


func get_local_lan_ipv4() -> String:
	return "192.168.1.50"


func take_disconnect_reason() -> String:
	var r := disconnect_reason_to_take
	disconnect_reason_to_take = ""
	return r
