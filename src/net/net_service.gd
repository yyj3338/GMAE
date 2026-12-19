extends Node
## GMAE 联机会话服务（第 4 路：联机与界面）。
##
## 由第 1 路的 Game 自动挂载为 /root/Game/Net（不是 autoload，禁止另行注册）。
## 只负责：会话 / 传输 / 阶段 / roster / 房间码。
## 战斗结算、敌人与玩家实体同步由第 2/3 路自己在域内 RPC 完成。
##
## 主机权威：客户端只能提交自己的 profile / ready / loadout；
## 开始任务、切阶段、踢人、结算阶段切换都只由主机执行并广播。

signal roster_changed(players: Array)
signal peer_left(peer_id: int)
signal connection_failed(reason: String)
signal disconnected(reason: String)
signal room_code_changed(code: String)

const PROTOCOL_VERSION := 1
const DEFAULT_PORT := 7777
const MAX_PLAYERS := 4
const MAX_REMOTE_CLIENTS := 3
const HOST_PEER_ID := 1
const NAME_MAX_LEN := 16
const DEFAULT_NAME := "Pilot"
const LOADOUT_MAX_ENTRIES := 16
const CONNECT_TIMEOUT_SEC := 10.0
const HANDSHAKE_TIMEOUT_SEC := 6.0
const PENDING_TIMEOUT_MS := 8000
## 拒绝握手后先发 _rpc_reject，再延迟断开，确保中文原因能可靠送达客户端。
const REJECT_DISCONNECT_DELAY_MS := 350
const MISSION_END_DELAY_SEC := 0.3
const HOST_CLOSE_FLUSH_SEC := 0.25
const B32_ALPHABET := "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"
const ROOM_CODE_PREFIX := "GMAE-"
const ROOM_CODE_VERSION := 1

enum Mode { NONE, SOLO, HOST, CLIENT }

## 房间码（主机/客户端在 LOBBY 中可复制）；单人模式为空。
var room_code: String = ""
## 主机可被访问的地址与端口（主机=广告地址；客户端=实际用于连接的地址）。
var host_address: String = ""
var host_port: int = 0
## 契约之外的易读字段：最近一次同步/异步错误与断开原因。
var last_error: String = ""
var last_disconnect_reason: String = ""

var _mode: int = Mode.NONE
## id(int) -> {"id": int, "name": String, "ready": bool, "loadout": Dictionary}
var _roster: Dictionary = {}
## 已连接但尚未完成 profile 握手的 peer id -> 连接时刻（毫秒）
var _pending: Dictionary = {}
## 已发送 _rpc_reject、等待延迟断开的 peer id -> 发送时刻（毫秒）
var _rejecting: Dictionary = {}
var _local_profile: Dictionary = {}
var _local_id: int = 0
var _joined: bool = false
var _ready_done: bool = false

var _connect_timer: Timer = null
var _handshake_timer: Timer = null
var _result_timer: Timer = null
var _close_timer: Timer = null
var _pending_close_peer: MultiplayerPeer = null


func _ready() -> void:
	if _ready_done:
		return
	_ready_done = true
	set_process(true)
	_connect_timer = _make_timer(CONNECT_TIMEOUT_SEC, _on_connect_timer_timeout)
	_handshake_timer = _make_timer(HANDSHAKE_TIMEOUT_SEC, _on_handshake_timer_timeout)
	_result_timer = _make_timer(MISSION_END_DELAY_SEC, _on_result_timer_timeout)
	_close_timer = _make_timer(HOST_CLOSE_FLUSH_SEC, _on_close_timer_timeout)
	_connect_mp_signals()
	_setup_hud_feed()
	# Game 是 autoload，_ready 一定晚于其声明；主机端监听结算以切 RESULT。
	if not Game.mission_ended.is_connected(_on_mission_ended):
		Game.mission_ended.connect(_on_mission_ended)


## 第 4 路内部辅助：缓存 HUD 需要的 Game 信号，避免 HUD 晚挂载丢初始状态。
## 与联机会话无关，不参与任何 RPC；Game.net 为 null 时 HUD 会自动忽略它。
func _setup_hud_feed() -> void:
	if get_node_or_null("HudFeed") != null:
		return
	var path := "res://src/ui/hud_feed.gd"
	if not ResourceLoader.exists(path):
		return
	var scr = load(path)
	if scr == null or not (scr is Script):
		return
	var feed := Node.new()
	feed.name = "HudFeed"
	feed.set_script(scr)
	add_child(feed)


func _exit_tree() -> void:
	if _ready_done:
		if Game.mission_ended.is_connected(_on_mission_ended):
			Game.mission_ended.disconnect(_on_mission_ended)


# ---------------------------------------------------------------------------
# 公开契约
# ---------------------------------------------------------------------------

func start_solo(profile: Dictionary = {}) -> Error:
	if _mode != Mode.NONE:
		return _sync_error("已在房间中，请先离开当前房间", ERR_ALREADY_IN_USE)
	if Game.phase != Game.Phase.MENU:
		return _sync_error("当前不在主菜单，无法开始单人游戏", ERR_UNAVAILABLE)
	_begin_fresh_session()
	_local_profile = _sanitize_profile(profile)
	_local_id = HOST_PEER_ID
	_mode = Mode.SOLO
	_joined = true
	_roster[HOST_PEER_ID] = _make_entry(HOST_PEER_ID, _local_profile, true)
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	_emit_roster()
	Game.set_phase(Game.Phase.LOBBY)
	return OK


func host_game(profile: Dictionary = {}, port: int = DEFAULT_PORT, advertised_address: String = "") -> Error:
	if _mode != Mode.NONE:
		return _sync_error("已在房间中，请先离开当前房间", ERR_ALREADY_IN_USE)
	if Game.phase != Game.Phase.MENU:
		return _sync_error("当前不在主菜单，无法创建房间", ERR_UNAVAILABLE)
	if not _is_valid_port(port):
		return _sync_error("端口必须是 1 到 65535 之间的整数", ERR_INVALID_PARAMETER)
	var adv := advertised_address.strip_edges()
	if adv != "" and not _is_valid_address(adv):
		return _sync_error("对外地址格式无效（请填写 IPv4 地址或域名）", ERR_INVALID_PARAMETER)
	# 先清理旧会话：上一位主机离开后 ENet peer 会延迟约 0.25s 关闭以便 flush，
	# 若此时立刻重新建房，必须先把旧 peer 关掉，否则同一端口会被自己占住。
	_begin_fresh_session()
	var resolved := adv if adv != "" else _pick_lan_ipv4()
	var code := encode_room_code(resolved, port)
	if code == "":
		var code_err := last_error if last_error != "" else "无法生成房间码"
		return _sync_error("无法生成房间码：%s" % code_err, ERR_INVALID_PARAMETER)
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(port, MAX_REMOTE_CLIENTS)
	if err != OK:
		return _sync_error("无法创建房间：端口 %d 可能已被占用、没有权限或被系统限制（%s）" % [port, error_string(err)], err)
	_local_profile = _sanitize_profile(profile)
	_local_id = HOST_PEER_ID
	_mode = Mode.HOST
	_joined = true
	_roster[HOST_PEER_ID] = _make_entry(HOST_PEER_ID, _local_profile, true)
	host_address = resolved
	host_port = port
	multiplayer.multiplayer_peer = peer
	_set_room_code(code)
	_emit_roster()
	Game.set_phase(Game.Phase.LOBBY)
	return OK


func join_game(address: String, port: int = DEFAULT_PORT, profile: Dictionary = {}) -> Error:
	if _mode != Mode.NONE:
		return _sync_error("已在房间中，请先离开当前房间", ERR_ALREADY_IN_USE)
	if Game.phase != Game.Phase.MENU:
		return _sync_error("当前不在主菜单，无法加入房间", ERR_UNAVAILABLE)
	var addr := address.strip_edges()
	if addr == "":
		return _sync_error("主机地址不能为空", ERR_INVALID_PARAMETER)
	if not _is_valid_address(addr):
		return _sync_error("主机地址格式无效（请输入 IPv4 地址或域名）", ERR_INVALID_PARAMETER)
	if not _is_valid_port(port):
		return _sync_error("端口必须是 1 到 65535 之间的整数", ERR_INVALID_PARAMETER)
	_begin_fresh_session()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(addr, port)
	if err != OK:
		multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
		return _sync_error("无法发起连接：%s" % error_string(err), err)
	_local_profile = _sanitize_profile(profile)
	_mode = Mode.CLIENT
	_joined = false
	_local_id = 0
	host_address = addr
	host_port = port
	multiplayer.multiplayer_peer = peer
	if _connect_timer != null:
		_connect_timer.start(CONNECT_TIMEOUT_SEC)
	return OK


func join_by_code(code: String, profile: Dictionary = {}) -> Error:
	var decoded := decode_room_code(code)
	if not bool(decoded.get("ok", false)):
		var reason := str(decoded.get("error", "房间码无效"))
		if reason == "":
			reason = "房间码无效"
		last_error = reason
		connection_failed.emit(reason)
		return ERR_INVALID_PARAMETER
	return join_game(str(decoded.get("address", "")), int(decoded.get("port", 0)), profile)


func leave_game() -> void:
	var mode_before := _mode
	if mode_before == Mode.NONE:
		_close_current_peer()
		if Game.phase != Game.Phase.MENU:
			Game.set_phase(Game.Phase.MENU)
		return
	var old_peer: MultiplayerPeer = multiplayer.multiplayer_peer
	if mode_before == Mode.HOST:
		# 先尽力把"房主离开"告知所有已连接 peer（含未完成握手的），再延迟关闭以便 flush。
		var reason := "房主已离开房间"
		for pid in multiplayer.get_peers():
			rpc_id(pid, "_rpc_session_closed", reason)
	_clear_session_fields()
	if Game.phase != Game.Phase.MENU:
		Game.set_phase(Game.Phase.MENU)
	if mode_before == Mode.HOST:
		_schedule_peer_close(old_peer)
	else:
		_close_current_peer()


func is_host() -> bool:
	return _mode == Mode.HOST or _mode == Mode.SOLO


func is_solo() -> bool:
	return _mode == Mode.SOLO


func get_local_id() -> int:
	if _mode == Mode.HOST or _mode == Mode.SOLO:
		return HOST_PEER_ID
	if _mode == Mode.CLIENT:
		return _local_id
	return 0


func get_players() -> Array:
	var ids := _roster.keys()
	ids.sort()
	var out: Array = []
	for id in ids:
		out.append((_roster[id] as Dictionary).duplicate(true))
	return out


func set_ready(ready: bool) -> void:
	# 主机（含单人）恒为 ready，不提供切换。
	if _mode == Mode.HOST or _mode == Mode.SOLO:
		return
	if _mode == Mode.CLIENT and _joined:
		rpc_id(HOST_PEER_ID, "_rpc_client_set_ready", ready)


func set_loadout(loadout: Dictionary) -> void:
	var clean := _sanitize_loadout(loadout)
	if _mode == Mode.HOST or _mode == Mode.SOLO:
		if not _roster.has(HOST_PEER_ID):
			return
		var entry: Dictionary = _roster[HOST_PEER_ID]
		if entry.get("loadout", {}) == clean:
			return
		entry["loadout"] = clean
		_local_profile["loadout"] = clean.duplicate(true)
		_emit_roster()
		_send_session_state_to_clients()
	elif _mode == Mode.CLIENT and _joined:
		rpc_id(HOST_PEER_ID, "_rpc_client_set_loadout", clean)


func request_start_mission() -> bool:
	if _mode != Mode.HOST and _mode != Mode.SOLO:
		last_error = "只有房主可以开始任务"
		return false
	if Game.phase != Game.Phase.LOBBY:
		last_error = "当前不在大厅阶段，无法开始任务"
		return false
	if _roster.is_empty():
		last_error = "房间中没有玩家"
		return false
	for id in _roster.keys():
		if int(id) == HOST_PEER_ID:
			continue
		if not bool((_roster[id] as Dictionary).get("ready", false)):
			last_error = "还有玩家未准备，无法开始任务"
			return false
	# 开始后拒绝新连接：把已连接但未完成握手/不在 roster 的 peer 全部请走。
	if _mode == Mode.HOST:
		var to_reject: Array = []
		for pid in multiplayer.get_peers():
			if not _roster.has(pid):
				to_reject.append(pid)
		for pid in to_reject:
			_reject_peer(int(pid), "任务已开始，无法加入，请等待本局结束")
		for pid in multiplayer.get_peers():
			if _roster.has(pid):
				rpc_id(pid, "_rpc_phase", Game.Phase.MISSION, "", {})
	Game.set_phase(Game.Phase.MISSION)
	last_error = ""
	return true


func return_to_lobby() -> void:
	if _mode != Mode.HOST and _mode != Mode.SOLO:
		last_error = "只有房主可以返回大厅"
		return
	if Game.phase != Game.Phase.RESULT:
		last_error = "当前不在结算阶段，无法返回大厅"
		return
	for id in _roster.keys():
		var entry: Dictionary = _roster[id]
		entry["ready"] = int(id) == HOST_PEER_ID
	_emit_roster()
	_send_session_state_to_clients()
	Game.set_phase(Game.Phase.LOBBY)
	if _mode == Mode.HOST:
		for pid in multiplayer.get_peers():
			if _roster.has(pid):
				rpc_id(pid, "_rpc_phase", Game.Phase.LOBBY, "", {})
	last_error = ""


# ---------------------------------------------------------------------------
# 房间码（只编码 主机地址 + 端口，无中继/穿透/匹配）
# 格式：GMAE-XXXX-XXXX-...  （Base32，含版本与 16 位校验）
# ---------------------------------------------------------------------------

func encode_room_code(address: String, port: int) -> String:
	var addr := address.strip_edges()
	if addr == "":
		last_error = "主机地址不能为空"
		return ""
	if not _is_valid_address(addr):
		last_error = "主机地址格式无效（请输入 IPv4 地址或域名）"
		return ""
	if not _is_valid_port(port):
		last_error = "端口必须是 1 到 65535 之间的整数"
		return ""
	var body := PackedByteArray()
	body.append(ROOM_CODE_VERSION)
	if _is_ipv4_literal(addr):
		body.append(0)
		var parts := addr.split(".")
		for part in parts:
			body.append(int(part))
	else:
		var hostname := addr.to_ascii_buffer()
		if hostname.is_empty() or hostname.size() > 253:
			last_error = "主机地址过长或为空，无法生成房间码"
			return ""
		body.append(1)
		body.append(hostname.size())
		body.append_array(hostname)
	body.append((port >> 8) & 0xFF)
	body.append(port & 0xFF)
	var cs := _checksum16(body)
	body.append((cs >> 8) & 0xFF)
	body.append(cs & 0xFF)
	var encoded := _b32_encode(body)
	var groups := PackedStringArray()
	var i := 0
	while i < encoded.length():
		groups.append(encoded.substr(i, 4))
		i += 4
	return ROOM_CODE_PREFIX + "-".join(groups)


func decode_room_code(code: String) -> Dictionary:
	var s := code.strip_edges().to_upper()
	s = s.replace(" ", "").replace("\t", "").replace("\n", "").replace("\r", "")
	if s == "":
		return _code_error("房间码不能为空")
	if not s.begins_with(ROOM_CODE_PREFIX):
		return _code_error("房间码格式不正确：应以 GMAE- 开头")
	s = s.substr(ROOM_CODE_PREFIX.length()).replace("-", "")
	if s.length() < 8:
		return _code_error("房间码长度不正确")
	for i in s.length():
		if B32_ALPHABET.find(s[i]) < 0:
			return _code_error("房间码含有无效字符")
	var raw := _b32_decode(s)
	if raw.size() < 8:
		return _code_error("房间码长度不正确")
	var body := raw.slice(0, raw.size() - 2)
	var given := (int(raw[raw.size() - 2]) << 8) | int(raw[raw.size() - 1])
	if _checksum16(body) != given:
		return _code_error("房间码校验失败：请确认已完整复制")
	if body.size() < 3:
		return _code_error("房间码数据不完整")
	if int(body[0]) != ROOM_CODE_VERSION:
		return _code_error("房间码版本不受支持，请更新游戏")
	var kind := int(body[1])
	var address := ""
	var port := 0
	if kind == 0:
		if body.size() != 8:
			return _code_error("房间码数据不完整")
		address = "%d.%d.%d.%d" % [int(body[2]), int(body[3]), int(body[4]), int(body[5])]
		port = (int(body[6]) << 8) | int(body[7])
	elif kind == 1:
		if body.size() < 5:
			return _code_error("房间码数据不完整")
		var name_len := int(body[2])
		if name_len <= 0 or body.size() != 3 + name_len + 2:
			return _code_error("房间码数据不完整")
		var host_bytes := body.slice(3, 3 + name_len)
		address = host_bytes.get_string_from_ascii()
		port = (int(body[3 + name_len]) << 8) | int(body[4 + name_len])
	else:
		return _code_error("房间码类型不受支持")
	if not _is_valid_address(address):
		return _code_error("房间码内地址无效")
	if not _is_valid_port(port):
		return _code_error("房间码内端口无效")
	return {"ok": true, "address": address, "port": port, "error": ""}


# ---------------------------------------------------------------------------
# 额外辅助（契约外，可供 UI 使用）
# ---------------------------------------------------------------------------

## "solo" / "host" / "client" / ""（当前会话模式）。
func get_mode() -> String:
	match _mode:
		Mode.SOLO:
			return "solo"
		Mode.HOST:
			return "host"
		Mode.CLIENT:
			return "client"
	return ""


## 取出并清空"主机断开"原因，供新建的 MainMenu 显示一次。
func take_disconnect_reason() -> String:
	var reason := last_disconnect_reason
	last_disconnect_reason = ""
	return reason


## 当前主机可用的局域网 IPv4（找不到时回退 127.0.0.1）。
func get_local_lan_ipv4() -> String:
	return _pick_lan_ipv4()


# ---------------------------------------------------------------------------
# 内部：会话状态
# ---------------------------------------------------------------------------

func _begin_fresh_session() -> void:
	_clear_session_fields()
	_close_current_peer()


func _clear_session_fields() -> void:
	var had_code := room_code
	_stop_all_timers()
	_mode = Mode.NONE
	_joined = false
	_roster.clear()
	_pending.clear()
	_rejecting.clear()
	_local_profile = {}
	_local_id = 0
	room_code = ""
	host_address = ""
	host_port = 0
	last_error = ""
	last_disconnect_reason = ""
	if had_code != "":
		room_code_changed.emit("")


func _stop_all_timers() -> void:
	for t in [_connect_timer, _handshake_timer, _result_timer, _close_timer]:
		if t != null:
			(t as Timer).stop()


func _stop_join_timers() -> void:
	if _connect_timer != null:
		_connect_timer.stop()
	if _handshake_timer != null:
		_handshake_timer.stop()


func _make_timer(wait: float, callback: Callable) -> Timer:
	var t := Timer.new()
	t.name = "Timer_" + str(callback.get_method())
	t.one_shot = true
	t.wait_time = wait
	t.timeout.connect(callback)
	add_child(t)
	return t


func _connect_mp_signals() -> void:
	var mp := multiplayer
	if not mp.peer_connected.is_connected(_on_peer_connected):
		mp.peer_connected.connect(_on_peer_connected)
	if not mp.peer_disconnected.is_connected(_on_peer_disconnected):
		mp.peer_disconnected.connect(_on_peer_disconnected)
	if not mp.connected_to_server.is_connected(_on_connected_to_server):
		mp.connected_to_server.connect(_on_connected_to_server)
	if not mp.connection_failed.is_connected(_on_connection_failed):
		mp.connection_failed.connect(_on_connection_failed)
	if not mp.server_disconnected.is_connected(_on_server_disconnected):
		mp.server_disconnected.connect(_on_server_disconnected)


func _close_current_peer() -> void:
	if _close_timer != null:
		_close_timer.stop()
	_pending_close_peer = null
	var p: MultiplayerPeer = multiplayer.multiplayer_peer
	if p != null and p is ENetMultiplayerPeer:
		(p as ENetMultiplayerPeer).close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()


func _schedule_peer_close(peer: MultiplayerPeer) -> void:
	if peer == null:
		_close_current_peer()
		return
	if not (peer is ENetMultiplayerPeer):
		_close_current_peer()
		return
	_pending_close_peer = peer
	if _close_timer != null:
		_close_timer.start(HOST_CLOSE_FLUSH_SEC)


func _on_close_timer_timeout() -> void:
	var p := _pending_close_peer
	_pending_close_peer = null
	if p == null:
		return
	if multiplayer.multiplayer_peer == p:
		if p is ENetMultiplayerPeer:
			(p as ENetMultiplayerPeer).close()
		multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()


func _set_room_code(code: String) -> void:
	if room_code == code:
		return
	room_code = code
	room_code_changed.emit(code)


func _emit_roster() -> void:
	roster_changed.emit(get_players())


func _send_session_state_to_clients() -> void:
	if _mode != Mode.HOST:
		return
	var players := get_players()
	var code := room_code
	for pid in multiplayer.get_peers():
		if _roster.has(pid):
			rpc_id(int(pid), "_rpc_session_state", players, code)


func _sync_error(reason: String, err: int = ERR_INVALID_PARAMETER) -> Error:
	last_error = reason
	connection_failed.emit(reason)
	return err


# ---------------------------------------------------------------------------
# 主机端：连接管理
# ---------------------------------------------------------------------------

func _process(_delta: float) -> void:
	if _mode != Mode.HOST:
		return
	if not _pending.is_empty():
		var now := Time.get_ticks_msec()
		for pid in _pending.keys():
			if now - int(_pending[pid]) > PENDING_TIMEOUT_MS:
				_reject_peer(int(pid), "握手超时：加入请求未完成")
	if not _rejecting.is_empty():
		var now2 := Time.get_ticks_msec()
		for pid in _rejecting.keys():
			if now2 - int(_rejecting[pid]) >= REJECT_DISCONNECT_DELAY_MS:
				_rejecting.erase(pid)
				if multiplayer.get_peers().has(int(pid)) and multiplayer.multiplayer_peer is ENetMultiplayerPeer:
					(multiplayer.multiplayer_peer as ENetMultiplayerPeer).disconnect_peer(int(pid), true)


func _on_peer_connected(id: int) -> void:
	if _mode != Mode.HOST:
		return
	_pending[id] = Time.get_ticks_msec()


func _on_peer_disconnected(id: int) -> void:
	if _mode != Mode.HOST:
		return
	_pending.erase(id)
	_rejecting.erase(id)
	if not _roster.has(id):
		return
	_roster.erase(id)
	_send_session_state_to_clients()
	_emit_roster()
	# 让其余客户端显式知道是谁离开（它们并不与彼此直连）。
	for pid in multiplayer.get_peers():
		if _roster.has(pid):
			rpc_id(int(pid), "_rpc_peer_left", id)
	peer_left.emit(id)


## 发送中文拒绝原因并在 REJECT_DISCONNECT_DELAY_MS 后断开。
## 不立即 disconnect_peer：SceneMultiplayer 可能在本帧稍后才把 RPC 写入 ENet，
## 立刻断开会让客户端只收到 server_disconnected 而收不到具体原因。
func _reject_peer(peer_id: int, reason: String) -> void:
	if peer_id <= HOST_PEER_ID:
		return
	_pending.erase(peer_id)
	if _rejecting.has(peer_id):
		return
	if not (multiplayer.multiplayer_peer is ENetMultiplayerPeer):
		return
	if not multiplayer.get_peers().has(peer_id):
		return
	rpc_id(peer_id, "_rpc_reject", reason)
	_rejecting[peer_id] = Time.get_ticks_msec()


# ---------------------------------------------------------------------------
# 主机端：客户端请求（any_peer，必须校验 sender）
# ---------------------------------------------------------------------------

@rpc("any_peer", "call_remote", "reliable")
func _rpc_submit_profile(profile: Dictionary, protocol_version: int) -> void:
	if _mode != Mode.HOST:
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender <= HOST_PEER_ID:
		return
	if _roster.has(sender):
		return
	if protocol_version != PROTOCOL_VERSION:
		_reject_peer(sender, "版本不匹配：请使用相同版本的 Godot 与游戏文件")
		return
	if Game.phase != Game.Phase.LOBBY:
		_reject_peer(sender, "任务已开始，无法加入，请等待本局结束")
		return
	if _roster.size() >= MAX_PLAYERS:
		_reject_peer(sender, "房间已满（最多 4 人）")
		return
	var clean := _sanitize_profile(profile)
	_pending.erase(sender)
	_roster[sender] = _make_entry(sender, clean, false)
	_emit_roster()
	_send_session_state_to_clients()


@rpc("any_peer", "call_remote", "reliable")
func _rpc_client_set_ready(ready: bool) -> void:
	if _mode != Mode.HOST or Game.phase != Game.Phase.LOBBY:
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender <= HOST_PEER_ID or not _roster.has(sender):
		return
	var entry: Dictionary = _roster[sender]
	if bool(entry.get("ready", false)) == ready:
		return
	entry["ready"] = ready
	_emit_roster()
	_send_session_state_to_clients()


@rpc("any_peer", "call_remote", "reliable")
func _rpc_client_set_loadout(loadout: Dictionary) -> void:
	if _mode != Mode.HOST:
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender <= HOST_PEER_ID or not _roster.has(sender):
		return
	var clean := _sanitize_loadout(loadout)
	var entry: Dictionary = _roster[sender]
	if entry.get("loadout", {}) == clean:
		return
	entry["loadout"] = clean
	_emit_roster()
	_send_session_state_to_clients()


# ---------------------------------------------------------------------------
# 主机端 → 客户端广播（authority，只有主机可调用）
# ---------------------------------------------------------------------------

@rpc("authority", "call_remote", "reliable")
func _rpc_session_state(players: Array, code: String) -> void:
	if _mode != Mode.CLIENT:
		return
	if _local_id <= 0:
		return
	var mine := _players_contain_id(players, _local_id)
	if not mine:
		if _joined:
			_handle_client_session_lost("你已被移出房间", false, true)
		return
	var was_joined := _joined
	_apply_roster_array(players)
	_stop_join_timers()
	if not was_joined:
		_joined = true
	_set_room_code(code)
	_emit_roster()
	if not was_joined and Game.phase != Game.Phase.LOBBY:
		Game.set_phase(Game.Phase.LOBBY)


@rpc("authority", "call_remote", "reliable")
func _rpc_phase(target_phase: int, result: String, stats: Dictionary) -> void:
	if _mode != Mode.CLIENT or not _joined:
		return
	match target_phase:
		Game.Phase.LOBBY:
			Game.set_phase(Game.Phase.LOBBY)
		Game.Phase.MISSION:
			Game.set_phase(Game.Phase.MISSION)
		Game.Phase.RESULT:
			# 第 3 路会在客户端通过 RPC 调 Game.finish_mission。
			# 这里仅在客户端还没拿到结果时用主机的 last_result 兜底，避免结算界面空白。
			if Game.last_result.is_empty() and (result == "victory" or result == "defeat"):
				Game.finish_mission(result, stats)
			Game.set_phase(Game.Phase.RESULT)
		_:
			pass


@rpc("authority", "call_remote", "reliable")
func _rpc_peer_left(peer_id: int) -> void:
	if _mode != Mode.CLIENT:
		return
	peer_left.emit(peer_id)


@rpc("authority", "call_remote", "reliable")
func _rpc_reject(reason: String) -> void:
	if _mode != Mode.CLIENT:
		return
	if _joined:
		_handle_client_session_lost(reason, false, true)
	else:
		_handle_client_session_lost(reason, true, false)


@rpc("authority", "call_remote", "reliable")
func _rpc_session_closed(reason: String) -> void:
	if _mode != Mode.CLIENT:
		return
	_handle_client_session_lost(reason, false, true)


# ---------------------------------------------------------------------------
# 客户端：连接/握手/失败处理
# ---------------------------------------------------------------------------

func _on_connected_to_server() -> void:
	if _mode != Mode.CLIENT:
		return
	if _connect_timer != null:
		_connect_timer.stop()
	_local_id = multiplayer.get_unique_id()
	if _handshake_timer != null:
		_handshake_timer.start(HANDSHAKE_TIMEOUT_SEC)
	rpc_id(HOST_PEER_ID, "_rpc_submit_profile", _local_profile, PROTOCOL_VERSION)


func _on_connection_failed() -> void:
	if _mode != Mode.CLIENT:
		return
	var reason := "无法连接到主机 %s:%d（请检查地址和端口、房主是否已创建房间、房间是否已满或防火墙是否放行）" % [host_address, host_port]
	if _joined:
		_handle_client_session_lost(reason, false, true)
	else:
		_handle_client_session_lost(reason, true, false)


func _on_server_disconnected() -> void:
	if _mode != Mode.CLIENT:
		return
	if _joined:
		_handle_client_session_lost("与主机的连接已断开（房主可能已关闭房间）", false, true)
	else:
		_handle_client_session_lost("连接在握手完成前中断（主机可能拒绝加入或已关闭房间）", true, false)


func _on_connect_timer_timeout() -> void:
	if _mode != Mode.CLIENT or _joined:
		return
	_handle_client_session_lost("连接超时：无法连接到主机 %s:%d（请检查地址和端口、局域网/VPN 与防火墙）" % [host_address, host_port], true, false)


func _on_handshake_timer_timeout() -> void:
	if _mode != Mode.CLIENT or _joined:
		return
	_handle_client_session_lost("握手超时：已连接到主机，但未收到大厅名单（版本可能不一致或主机无响应）", true, false)


## 客户端会话丢失/加入失败的统一出口。
## as_failure=true  -> 发 connection_failed（还在主菜单/握手阶段）
## as_failure=false -> 发 disconnected（已经在会话里）
func _handle_client_session_lost(reason: String, as_failure: bool, remember: bool) -> void:
	if _mode != Mode.CLIENT:
		return
	_clear_session_fields()
	_close_current_peer()
	last_error = reason
	if remember:
		last_disconnect_reason = reason
	if as_failure:
		connection_failed.emit(reason)
	else:
		disconnected.emit(reason)
	if Game.phase != Game.Phase.MENU:
		Game.set_phase(Game.Phase.MENU)


# ---------------------------------------------------------------------------
# 主机端：结算 → RESULT
# ---------------------------------------------------------------------------

func _on_mission_ended(_result: String, _stats: Dictionary) -> void:
	if _mode != Mode.HOST and _mode != Mode.SOLO:
		return
	if Game.phase != Game.Phase.MISSION:
		return
	if _result_timer == null or not _result_timer.is_stopped():
		return
	_result_timer.start(MISSION_END_DELAY_SEC)


func _on_result_timer_timeout() -> void:
	if _mode != Mode.HOST and _mode != Mode.SOLO:
		return
	if Game.phase != Game.Phase.MISSION:
		return
	_enter_result_from_host()


func _enter_result_from_host() -> void:
	if _mode != Mode.HOST and _mode != Mode.SOLO:
		return
	if Game.phase != Game.Phase.MISSION:
		return
	var result := ""
	var stats: Dictionary = {}
	var lr = Game.last_result
	if typeof(lr) == TYPE_DICTIONARY:
		var rr = (lr as Dictionary).get("result", "")
		if typeof(rr) == TYPE_STRING:
			result = rr
		var ss = (lr as Dictionary).get("stats", {})
		if typeof(ss) == TYPE_DICTIONARY:
			stats = (ss as Dictionary).duplicate(true)
	Game.set_phase(Game.Phase.RESULT)
	if _mode == Mode.HOST:
		for pid in multiplayer.get_peers():
			if _roster.has(pid):
				rpc_id(int(pid), "_rpc_phase", Game.Phase.RESULT, result, stats)


# ---------------------------------------------------------------------------
# 数据校验 / 房间码工具
# ---------------------------------------------------------------------------

func _players_contain_id(players: Array, id: int) -> bool:
	for p in players:
		if typeof(p) == TYPE_DICTIONARY and int((p as Dictionary).get("id", 0)) == id:
			return true
	return false


func _apply_roster_array(players: Array) -> void:
	var next: Dictionary = {}
	for p in players:
		if typeof(p) != TYPE_DICTIONARY:
			continue
		var d: Dictionary = p
		var idv = d.get("id", 0)
		if typeof(idv) != TYPE_INT and typeof(idv) != TYPE_FLOAT:
			continue
		var id := int(idv)
		if id <= 0:
			continue
		next[id] = _make_entry(id, _sanitize_profile(d), bool(d.get("ready", false)))
	_roster = next


func _make_entry(id: int, profile: Dictionary, ready: bool) -> Dictionary:
	var loadout := _default_loadout()
	var ld = profile.get("loadout", null)
	if typeof(ld) == TYPE_DICTIONARY:
		loadout = (ld as Dictionary).duplicate(true)
	return {
		"id": id,
		"name": _sanitize_name(profile.get("name", DEFAULT_NAME)),
		"ready": ready,
		"loadout": loadout,
	}


func _sanitize_profile(profile: Dictionary) -> Dictionary:
	return {
		"name": _sanitize_name(profile.get("name", DEFAULT_NAME)),
		"loadout": _sanitize_loadout(profile.get("loadout", null)),
	}


func _sanitize_name(value) -> String:
	if typeof(value) != TYPE_STRING:
		return DEFAULT_NAME
	var s: String = value
	var out := ""
	for i in s.length():
		var c := s.unicode_at(i)
		# 去掉 C0(0–31)、DEL(127) 与 C1(128–159) 控制字符。
		if c >= 32 and not (c >= 127 and c <= 159):
			out += s.substr(i, 1)
	out = out.strip_edges()
	if out.length() > NAME_MAX_LEN:
		out = out.substr(0, NAME_MAX_LEN)
	out = out.strip_edges()
	if out == "":
		out = DEFAULT_NAME
	return out


func _sanitize_loadout(value) -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY:
		return _default_loadout()
	var d: Dictionary = value
	if d.size() > LOADOUT_MAX_ENTRIES:
		return _default_loadout()
	var out: Dictionary = {}
	for k in d.keys():
		if typeof(k) != TYPE_STRING:
			continue
		var v = d[k]
		if typeof(v) != TYPE_STRING:
			continue
		if (k as String).length() > 64 or (v as String).length() > 64:
			continue
		out[k] = v
	if out.is_empty():
		return _default_loadout()
	return out


func _default_loadout() -> Dictionary:
	var d = Game.DEFAULT_LOADOUT
	if typeof(d) == TYPE_DICTIONARY:
		return (d as Dictionary).duplicate(true)
	return {}


func _is_valid_port(port: int) -> bool:
	return port >= 1 and port <= 65535


func _is_valid_address(addr: String) -> bool:
	if addr == "" or addr.length() > 253:
		return false
	if addr.begins_with(".") or addr.ends_with(".") or addr.contains(".."):
		return false
	for i in addr.length():
		var c := addr.unicode_at(i)
		var ok := (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 45 or c == 46
		if not ok:
			return false
	return true


func _is_ipv4_literal(addr: String) -> bool:
	if not addr.is_valid_ip_address() or addr.contains(":"):
		return false
	var parts := addr.split(".")
	if parts.size() != 4:
		return false
	for p in parts:
		if p == "" or p.length() > 3 or not p.is_valid_int():
			return false
		var v := int(p)
		if v < 0 or v > 255:
			return false
	return true


func _pick_lan_ipv4() -> String:
	var fallback := ""
	for raw in IP.get_local_addresses():
		var addr := str(raw)
		if not _is_ipv4_literal(addr):
			continue
		if addr.begins_with("127.") or addr.begins_with("169.254."):
			continue
		if addr.begins_with("192.168.") or addr.begins_with("10."):
			return addr
		var parts := addr.split(".")
		if parts.size() == 4:
			var second := int(parts[1])
			if second >= 16 and second <= 31:
				return addr
		if fallback == "":
			fallback = addr
	return fallback if fallback != "" else "127.0.0.1"


func _code_error(msg: String) -> Dictionary:
	return {"ok": false, "address": "", "port": 0, "error": msg}


func _checksum16(data: PackedByteArray) -> int:
	var h := 0x811C
	for b in data:
		h = (h ^ int(b)) & 0xFFFF
		h = (h * 0x01000193) & 0xFFFF
	return h


func _b32_encode(bytes: PackedByteArray) -> String:
	var out := ""
	var buffer := 0
	var bits := 0
	for b in bytes:
		buffer = (buffer << 8) | int(b)
		bits += 8
		while bits >= 5:
			bits -= 5
			out += B32_ALPHABET[(buffer >> bits) & 31]
	if bits > 0:
		out += B32_ALPHABET[(buffer << (5 - bits)) & 31]
	return out


func _b32_decode(text: String) -> PackedByteArray:
	var out := PackedByteArray()
	var buffer := 0
	var bits := 0
	for i in text.length():
		var idx := B32_ALPHABET.find(text[i])
		if idx < 0:
			return PackedByteArray()
		buffer = (buffer << 5) | idx
		bits += 5
		if bits >= 8:
			bits -= 8
			out.append((buffer >> bits) & 0xFF)
	return out
