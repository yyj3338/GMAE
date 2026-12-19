## MechManager
## 机甲生命周期与移动 / 简易飞行控制（第 2 路拥有）。
##
## 职责：
## - MISSION 阶段按 Game.net.get_players() 生成全部玩家机甲（无网络时生成本地 id=1）；
## - 从 Game.world.get_player_spawn_points(n) 取出生点，world 不可用时等待 / 重试不崩溃；
## - 校验配装（非法回退默认）、compute_stats、命名 Mech_<peer_id>、加组 / meta；
## - 本机拥有者做输入与物理，非拥有者禁用输入与本地物理、做位置 / 朝向插值；
## - 控制：WASD 相对朝向移动、Shift 冲刺、Space 跳跃、F 切飞行，
##   飞行时 Space 升、Ctrl 降、Shift 加速；燃料按部件消耗 / 恢复，耗尽退出飞行；
## - 监听 Game.net.peer_left 移除机甲，离开 / 离开 MISSION 清理。
##
## 本脚本不依赖第 3 路内部实现，只通过组与 Game 契约交互。

class_name MechManager

extends Node

## 机甲场景资源。
const MECH_TSCN := "res://src/mech/mech.tscn"
## 出生点等待 / 重试上限。
const SPAWN_RETRY_MAX := 10
## 出生点等待间隔（秒）。
const SPAWN_RETRY_INTERVAL := 0.1
## 远端变换同步最小间隔（秒）。
const SYNC_INTERVAL := 0.05

## peer_id -> Mech。
var mechs := {}
## 本机 peer id（无网络时为 1，即主机）。
var local_peer_id: int = 1
## 出生点缓存。
var _spawn_points: Array = []
## 是否已生成。
var _spawned := false
## 远端同步计时累加。
var _sync_acc: float = 0.0
## 按键边沿检测缓存。
var _prev_keys := {}


func _ready() -> void:
	if not is_instance_valid(Game):
		return
	_resolve_local_peer_id()
	_connect_net_signals()
	Game.phase_changed.connect(_on_phase_changed)
	_on_phase_changed(Game.phase)


func _resolve_local_peer_id() -> void:
	var net = Game.net
	if net != null and net.has_method("get_unique_id"):
		local_peer_id = int(net.get_unique_id())
	else:
		local_peer_id = 1


func _on_phase_changed(phase: int) -> void:
	if phase == Game.Phase.MISSION:
		if not _spawned:
			spawn_all()
	else:
		clear_all()


## 生成全部玩家机甲。
func spawn_all() -> void:
	if _spawned:
		return
	var players: Array = _collect_players()
	_spawn_points.clear()
	for i in SPAWN_RETRY_MAX:
		var pts: Array = _fetch_spawn_points(players.size())
		if not pts.is_empty():
			_spawn_points = pts
			break
		await get_tree().create_timer(SPAWN_RETRY_INTERVAL).timeout
	if _spawn_points.is_empty():
		push_warning("MechManager: 出生点不可用，使用默认出生点")
		_spawn_points = _default_spawn_points(players.size())
	_spawn_players(players)
	_spawned = true
	_set_mouse_captured(true)


## 收集玩家列表。无网络时返回单个本地玩家。
func _collect_players() -> Array:
	var result: Array = []
	var net = Game.net
	if net != null and net.has_method("get_players"):
		var raw = net.get_players()
		if typeof(raw) == TYPE_ARRAY:
			for entry in raw:
				if typeof(entry) == TYPE_DICTIONARY:
					result.append(entry)
	if result.is_empty():
		result.append({"id": 1, "loadout": PartLibrary.get_default_loadout()})
	return result


## 从 Game.world 取出生点；不可用返回空数组。
func _fetch_spawn_points(count: int) -> Array:
	var world = Game.world
	if world == null or not world.has_method("get_player_spawn_points"):
		return []
	var raw = world.get_player_spawn_points(count)
	if typeof(raw) != TYPE_ARRAY:
		return []
	var pts: Array = []
	for p in raw:
		if typeof(p) == TYPE_VECTOR3:
			pts.append(p)
	return pts


## 默认出生点（网格，兜底）。
func _default_spawn_points(count: int) -> Array:
	var pts: Array = []
	for i in count:
		pts.append(Vector3(i * 5.0 - count * 2.5, 0.0, 0.0))
	return pts


## 生成单个机甲。
func _spawn_players(players: Array) -> void:
	for i in players.size():
		var entry: Dictionary = players[i]
		var pid: int = _entry_peer_id(entry)
		if pid <= 0:
			pid = i + 1
		if mechs.has(pid):
			continue
		var loadout: Dictionary = PartLibrary.validate_loadout(_entry_loadout(entry))
		var mech: Mech = preload(MECH_TSCN).instantiate()
		mech.set_peer_id(pid)
		mech.name = "Mech_%d" % pid
		mech.set_loadout(loadout)
		var owned := pid == local_peer_id
		mech.set_locally_owned(owned)
		add_child(mech)
		mech.global_position = _spawn_point_for(i)
		if owned:
			mech.set_active(true)
		else:
			mech.set_active(false)
			mech.set_process_physics(false)
			mech.set_process_input(false)
		mechs[pid] = mech


## 取第 i 个出生点，越界时沿 X 展开。
func _spawn_point_for(i: int) -> Vector3:
	if i < _spawn_points.size():
		return _spawn_points[i]
	return Vector3(i * 5.0, 0.0, 0.0)


## 从玩家条目解析 peer id。
func _entry_peer_id(entry: Dictionary) -> int:
	var id = entry.get("id", entry.get("peer_id", entry.get("local_id", entry.get("unique_id", 0))))
	return int(id)


## 从玩家条目解析配装。
func _entry_loadout(entry: Dictionary) -> Dictionary:
	var loadout = entry.get("loadout", PartLibrary.get_default_loadout())
	if typeof(loadout) != TYPE_DICTIONARY:
		return PartLibrary.get_default_loadout()
	return loadout


## 清理全部机甲（离开 MISSION / 退出时）。
func clear_all() -> void:
	_set_mouse_captured(false)
	for pid in mechs.keys().duplicate():
		var mech: Mech = mechs[pid]
		if is_instance_valid(mech):
			if mech.is_active():
				mech.set_active(false)
			mech.free()
	mechs.clear()
	_spawned = false
	_spawn_points.clear()


## peer 离开时移除对应机甲。
func _on_peer_left(peer_id: int) -> void:
	if not mechs.has(peer_id):
		return
	var mech: Mech = mechs[peer_id]
	mechs.erase(peer_id)
	if is_instance_valid(mech):
		if mech.is_active():
			mech.set_active(false)
		mech.free()


## 连接网络信号（在生成机甲前调用）。
func _connect_net_signals() -> void:
	var net = Game.net
	if net == null or not net.has_signal("peer_left"):
		return
	net.peer_left.connect(_on_peer_left)


func _physics_process(delta: float) -> void:
	if not _spawned:
		return
	for pid in mechs.keys().duplicate():
		var mech: Mech = mechs[pid]
		if not is_instance_valid(mech):
			mechs.erase(pid)
			continue
		if mech.is_locally_owned():
			_control_local(mech, delta)
		else:
			_interpolate_remote(mech, delta)


## 本机拥有者输入与物理意图。
func _control_local(mech: Mech, delta: float) -> void:
	if not mech.can_receive_input():
		return
	# 飞行切换（F 边沿触发）。
	if _key_just_pressed(KEY_F):
		mech.set_flying(not mech.flying)
	# 水平移动意图（相对机甲朝向）。
	mech.set_sprint(Input.is_key_pressed(KEY_SHIFT))
	mech.set_wish(_move_wish())
	if mech.flying:
		var up := 1.0 if Input.is_key_pressed(KEY_SPACE) else 0.0
		var down := 1.0 if Input.is_key_pressed(KEY_CTRL) else 0.0
		mech.set_fly_thrust(up - down)
	else:
		mech.set_fly_thrust(0.0)
		if _key_just_pressed(KEY_SPACE):
			mech.request_jump()
	# 远端变换同步（拥有者 -> 所有端）。
	_sync_acc += delta
	if _sync_acc >= SYNC_INTERVAL:
		_sync_acc = 0.0
		mech.sync_transform(mech.global_position,
			mech.global_transform.basis.get_rotation_quaternion())


## 按键边沿检测（Godot 4.8 Input 无 is_key_just_pressed）。
## 本帧是否刚按下（上一次为 false、当前为 true），并刷新缓存。
func _key_just_pressed(code: int) -> bool:
	var now := Input.is_key_pressed(code)
	var prev: bool = _prev_keys.get(code, false)
	_prev_keys[code] = now
	return now and not prev


## 由输入得到机甲本地空间移动意图（x = 左右、y = 前后）。
## 优先使用游戏动作，缺失时回退到 UI 方向动作，避免 InputMap 报错。
func _move_wish() -> Vector2:
	var x := 0.0
	var y := 0.0
	var has_game_actions := InputMap.has_action("move_left")
	if has_game_actions:
		if Input.is_action_pressed("move_left"):
			x -= 1.0
		if Input.is_action_pressed("move_right"):
			x += 1.0
		if Input.is_action_pressed("move_up"):
			y -= 1.0
		if Input.is_action_pressed("move_down"):
			y += 1.0
	if x == 0.0 and y == 0.0:
		if Input.is_action_pressed("ui_left"):
			x -= 1.0
		if Input.is_action_pressed("ui_right"):
			x += 1.0
		if Input.is_action_pressed("ui_up"):
			y -= 1.0
		if Input.is_action_pressed("ui_down"):
			y += 1.0
	return Vector2(x, y)


## 非拥有者位置 / 朝向插值。
func _interpolate_remote(mech: Mech, delta: float) -> void:
	if not mech.is_alive() or not mech.has_remote_transform():
		return
	var pos := mech.global_position.lerp(mech.remote_position, 0.2)
	var gt := mech.global_transform
	var rot := gt.basis.get_rotation_quaternion().slerp(mech.remote_rotation, 0.2)
	gt.basis = Basis(rot)
	gt.origin = pos
	mech.global_transform = gt


## 设置鼠标捕获 / 释放（无头环境跳过）。
static func _set_mouse_captured(captured: bool) -> void:
	if Mech.is_headless_display():
		return
	if captured:
		DisplayServer.mouse_set_mode(DisplayServer.MOUSE_MODE_CAPTURED)
	else:
		DisplayServer.mouse_set_mode(DisplayServer.MOUSE_MODE_VISIBLE)
