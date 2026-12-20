## MechManager
## 机甲生命周期与移动 / 简易飞行控制（第 2 路拥有）。
##
## 职责：
## - MISSION 阶段按 Game.net.get_players() 生成全部玩家机甲（无网络时生成本地 id=1）；
## - 从 Game.world.get_player_spawn_points(n) 取出生点，world 不可用时等待 / 重试不崩溃；
## - 校验配装（非法回退默认）、compute_stats、命名 Mech_<peer_id>、加组 / meta；
## - 本机拥有者做输入与物理，非拥有者禁用输入与本地物理、做位置 / 朝向插值；
## - 控制：契约动作 move_left/right/forward/back 相对朝向移动、sprint_boost 冲刺、
##   jump 跳跃 / 飞行上升、descend 下降、fly_toggle 切飞行；燃料按部件消耗 / 恢复，耗尽退出飞行；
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
## 出生点缓存（世界契约可能返回 Vector3 或 Transform3D，统一存原点）。
var _spawn_points: Array = []
## 与 _spawn_points 对应的朝向缓存（Transform3D 的旋转，Vector3 为恒等）。
var _spawn_rots: Array = []
## 是否已生成。
var _spawned := false
## 远端同步计时累加。
var _sync_acc: float = 0.0
## 动作边沿检测缓存。
var _prev_actions := {}


func _ready() -> void:
	if not is_instance_valid(Game):
		return
	_resolve_local_peer_id()
	_connect_net_signals()
	Game.phase_changed.connect(_on_phase_changed)
	_on_phase_changed(Game.phase)


func _resolve_local_peer_id() -> void:
	var net = Game.net
	# 契约：NetService 只提供 get_local_id()，没有 get_unique_id()。
	if net != null and net.has_method("get_local_id"):
		local_peer_id = int(net.get_local_id())
	# 无会话 / 直连阶段 get_local_id() <= 0 时回退 1，兼容无网络测试。
	if local_peer_id <= 0:
		local_peer_id = 1


func _on_phase_changed(phase: int) -> void:
	if phase == Game.Phase.MISSION:
		if not _spawned:
			spawn_all()
	else:
		clear_all()


## 生成全部玩家机甲。
func spawn_all() -> void:
	if _spawned or not is_inside_tree():
		return
	var players: Array = _collect_players()
	_spawn_points.clear()
	_spawn_rots.clear()
	var tree = get_tree()
	for i in SPAWN_RETRY_MAX:
		# 管理节点在等待期间可能被移除 / 释放，每轮重试前先检查。
		if not is_inside_tree() or tree == null:
			return
		var pts: Array = _fetch_spawn_points(players.size())
		if not pts.is_empty():
			_spawn_points = pts
			break
		await tree.create_timer(SPAWN_RETRY_INTERVAL).timeout
		# await 返回后节点可能已不在树中，静默返回，不再生成。
		if not is_inside_tree():
			return
	if not is_inside_tree():
		return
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
## 契约返回 Array[Transform3D]（origin = 脚底坐标、basis 朝向）；
## 兼容只返回 Vector3 的世界。统一归一化为原点 Vector3，并把旋转存到 _spawn_rots。
func _fetch_spawn_points(count: int) -> Array:
	var world = Game.world
	if world == null or not world.has_method("get_player_spawn_points"):
		return []
	var raw = world.get_player_spawn_points(count)
	if typeof(raw) != TYPE_ARRAY:
		return []
	var pts: Array = []
	_spawn_rots.clear()
	for p in raw:
		if typeof(p) == TYPE_VECTOR3:
			pts.append(p)
			_spawn_rots.append(Quaternion.IDENTITY)
		elif p is Transform3D:
			pts.append(p.origin)
			_spawn_rots.append(p.basis.get_rotation_quaternion())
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
		# 主机（本机 local_peer_id == 1）对全部机甲结算；客户端不是权威。
		mech.is_authority = local_peer_id == 1
		add_child(mech)
		mech.global_position = _spawn_point_for(i)
		# 用旋转四元数设置朝向（Node3D.rotation 是欧拉角，需经 basis 应用）。
		var rot := _spawn_rotation_for(i)
		var gt := mech.global_transform
		gt.basis = Basis(rot)
		mech.global_transform = gt
		if owned:
			mech.set_active(true)
		else:
			mech.set_active(false)
			mech.set_physics_process(false)
			mech.set_process_input(false)
		mechs[pid] = mech
		_emit_status(mech)


## 取第 i 个出生点，越界时沿 X 展开。
func _spawn_point_for(i: int) -> Vector3:
	if i < _spawn_points.size():
		return _spawn_points[i]
	return Vector3(i * 5.0, 0.0, 0.0)


## 取第 i 个出生点朝向，越界时返回恒等朝向。
func _spawn_rotation_for(i: int) -> Quaternion:
	if i < _spawn_rots.size():
		return _spawn_rots[i]
	return Quaternion.IDENTITY


## 发出 player_status_changed（契约字段，由 Mech 统一构建并发出）。
func _emit_status(mech: Mech) -> void:
	mech.emit_player_status()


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
	_spawn_rots.clear()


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
		# 主机推进武器冷却 / 装填。
		if mech.is_alive() and mech.is_authority:
			if mech.tick_weapon(delta):
				mech.sync_weapon_state()
		# 武器输入（本地拥有者）。
		if mech.is_locally_owned() and mech.is_alive():
			_handle_weapon_input(mech)


## 处理本地武器输入：契约 fire_right（鼠标左键）→ 右臂、
## fire_left（鼠标右键）→ 左臂、reload（R 边沿）→ 双侧装填、
## shoulder_left（1）/ shoulder_right（2）→ 肩部武器（锁定型为切换锁定 / 再按齐射）。
func _handle_weapon_input(mech: Mech) -> void:
	# fire_right / fire_left 是动作（鼠标左 / 右键），避免绕过输入映射。
	if _action_pressed("fire_right"):
		if mech.is_authority:
			fire(mech, "right")
		else:
			_request_fire_remote(mech, "right")
	if _action_pressed("fire_left"):
		if mech.is_authority:
			fire(mech, "left")
		else:
			_request_fire_remote(mech, "left")
	if _action_just_pressed("reload") and mech.is_authority:
		reload(mech, "right")
		reload(mech, "left")
	# 肩部武器：1 = 左肩，2 = 右肩。
	if _action_just_pressed("shoulder_left"):
		_shoulder_press(mech, "left")
	if _action_just_pressed("shoulder_right"):
		_shoulder_press(mech, "right")


## 肩部武器按键处理（主机本地执行 / 客户端转发给主机）。
func _shoulder_press(mech: Mech, side: String) -> void:
	if mech.is_authority:
		_host_shoulder_press(mech, side)
	else:
		_request_shoulder_remote(mech, side)


## 主机端处理肩部开火：锁定型武器第一次按下进入锁定，再次按下齐射；普通肩炮直接开火。
func _host_shoulder_press(mech: Mech, side: String) -> void:
	var st: Dictionary = mech.get_shoulder_state(side)
	if st.is_empty() or int(st.get("mag_size", 0)) <= 0:
		return
	if bool(st.get("lock_on", false)):
		if mech.shoulder_lock_side == side:
			# 再次按下：齐射锁定目标（无锁定则朝准星齐射）。
			var targets: Array = mech.get_locked_shoulder_targets()
			var weapon := mech.try_fire_shoulder(side)
			if weapon.is_empty():
				return
			mech.fire_shoulder_salvo(weapon, side, targets)
			mech.cancel_shoulder_lock()
			mech.sync_weapon_state()
		else:
			mech.begin_shoulder_lock(side)
	else:
		var weapon2 := mech.try_fire_shoulder(side)
		if weapon2.is_empty():
			return
		mech.resolve_shot(weapon2)
		mech.sync_weapon_state()


## 客户端向主机发送肩部开火请求（多重锁定由主机按瞄准方向齐射）。
func _request_shoulder_remote(mech: Mech, side: String) -> void:
	if multiplayer == null or not multiplayer.has_multiplayer_peer():
		return
	if multiplayer.get_peers().size() == 0:
		return
	rpc_id(1, "rpc_shoulder_request", mech.get_peer_id(), side,
		mech.get_aim_point(), mech.get_fire_direction())


## 主机接收客户端肩部开火请求。
@rpc("any_peer", "call_remote")
func rpc_shoulder_request(_peer_id: int, side: String, origin: Vector3, direction: Vector3) -> void:
	if not mechs.has(_peer_id):
		return
	var mech: Mech = mechs[_peer_id]
	if not is_instance_valid(mech) or not mech.is_authority or not mech.is_alive():
		return
	var st: Dictionary = mech.get_shoulder_state(side)
	if st.is_empty() or int(st.get("mag_size", 0)) <= 0:
		return
	var weapon := mech.try_fire_shoulder(side)
	if weapon.is_empty():
		return
	if bool(st.get("lock_on", false)):
		mech.fire_shoulder_salvo(weapon, side, [], origin, direction)
	else:
		mech.resolve_shot(weapon, origin, direction)
	mech.sync_weapon_state()


## 本地 / 主机端开火（主机权威）。
func fire(mech: Mech, side: String) -> bool:
	if not mech.is_authority or not mech.is_alive():
		return false
	var weapon := mech.try_fire(side)
	if weapon.is_empty():
		return false
	mech.resolve_shot(weapon)
	mech.sync_weapon_state()
	return true


## 本地 / 主机端装填（主机权威）。
func reload(mech: Mech, side: String) -> void:
	if not mech.is_authority or not mech.is_alive():
		return
	if mech.start_reload(side):
		mech.sync_weapon_state()


## 客户端向主机发送开火意图。
func _request_fire_remote(mech: Mech, side: String) -> void:
	if multiplayer == null or not multiplayer.has_multiplayer_peer():
		return
	if multiplayer.get_peers().size() == 0:
		return
	rpc_id(1, "rpc_fire_request", mech.get_peer_id(), side,
		mech.get_aim_point(), mech.get_fire_direction())


## 主机接收客户端开火意图。sender 作为源 peer id 校验。
@rpc("any_peer", "call_remote")
func rpc_fire_request(_peer_id: int, side: String, origin: Vector3, direction: Vector3) -> void:
	if not mechs.has(_peer_id):
		return
	var mech: Mech = mechs[_peer_id]
	if not is_instance_valid(mech) or not mech.is_authority or not mech.is_alive():
		return
	var weapon := mech.try_fire(side)
	if weapon.is_empty():
		return
	mech.resolve_shot(weapon, origin, direction)
	mech.sync_weapon_state()


## 本机拥有者输入与物理意图。
func _control_local(mech: Mech, delta: float) -> void:
	if not mech.can_receive_input():
		# 未捕获鼠标时也不应残留移动输入（避免松开输入仍滑行）。
		return
	# 水平移动意图（相对机甲朝向）。
	mech.set_wish(_move_wish())
	# Shift：冲刺 / 加速（Mech 内部处理惯性、短时冲刺与冷却）。
	mech.set_sprint(_action_pressed("sprint_boost"))
	# 长按空格：消耗燃料上升 / 起飞；按住 Ctrl：空中驻留。
	mech.set_jump_held(_action_pressed("jump"))
	mech.set_hover_held(_action_pressed("descend"))
	# 远端变换同步（拥有者 -> 所有端）。
	_sync_acc += delta
	if _sync_acc >= SYNC_INTERVAL:
		_sync_acc = 0.0
		mech.sync_transform(mech.global_position,
			mech.global_transform.basis.get_rotation_quaternion())


## 动作当前是否按下（动作不存在时返回 false，绝不触发 InputMap 报错）。
func _action_pressed(action: String) -> bool:
	if not InputMap.has_action(action):
		return false
	return Input.is_action_pressed(action)


## 动作边沿检测（Godot 4.8 Input 无 is_action_just_pressed）。
## 本帧是否刚按下（上一次为 false、当前为 true），并刷新缓存。
## 动作不存在时返回 false，且不污染缓存。
func _action_just_pressed(action: String) -> bool:
	if not InputMap.has_action(action):
		return false
	var now := Input.is_action_pressed(action)
	var prev: bool = _prev_actions.get(action, false)
	_prev_actions[action] = now
	return now and not prev


## 由输入得到机甲本地空间移动意图（x = 左右、y = 前后）。
## 使用契约动作 move_left/move_right/move_forward/move_back（不含已删除的 move_up/move_down）。
func _move_wish() -> Vector2:
	var x := 0.0
	var y := 0.0
	if _action_pressed("move_left"):
		x -= 1.0
	if _action_pressed("move_right"):
		x += 1.0
	if _action_pressed("move_forward"):
		y -= 1.0
	if _action_pressed("move_back"):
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
