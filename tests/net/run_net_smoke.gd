extends Node
## 多进程 headless 联机冒烟测试 —— 编排器。
## 运行：godot --headless --path . res://tests/net/run_net_smoke.tscn
##
## 场景 1（端口 17777，三进程）：
##   host：host_game → 等客户端加入并 ready → MISSION → 拒绝任务中晚加入 → finish_mission
##         → RESULT → 返回 LOBBY（ready 重置）→ 等客户端离开 → 离开
##   client：join → LOBBY → ready → MISSION → 启动晚加入子进程验证被拒 → RESULT/结算数据
##         → 主机返回 LOBBY → 离开
## 场景 2（端口 17778，四进程）：
##   host + 客户端A：MISSION 中 A 主动离开 → 主机 peer_left、阶段仍 MISSION、继续 finish → RESULT → LOBBY
##   host + 客户端B：B 在 LOBBY 加入并 ready → 主机离开 → B 收到 disconnected + 中文原因 → MENU
##
## 每个子进程退出码 0 才算通过；任一非 0 或超时则整体退出码 1。
## 仅测试使用：端口 17777/17778 不是游戏默认 7777。

const HOST_SCENE := "res://tests/net/net_smoke_host.tscn"
const CLIENT_SCENE := "res://tests/net/net_smoke_client.tscn"
const EXTRA_HOST_SCENE := "res://tests/net/net_smoke_extra_host.tscn"
const EXTRA_CLIENT_SCENE := "res://tests/net/net_smoke_extra_client.tscn"
const HOST_STARTUP_WAIT_SEC := 2.0
const HOST_FINISH_TIMEOUT_SEC := 45.0
const BETWEEN_EXTRA_CLIENTS_SEC := 1.5

var _start_ms: int = 0
var _anything_failed: bool = false


func _ready() -> void:
	_start_ms = Time.get_ticks_msec()
	await get_tree().process_frame
	print("[NET SMOKE] === 场景 1：host + client 全流程（含任务中拒绝加入）===")
	var main_ok: bool = await _run_main_scenario()
	print("[NET SMOKE] === 场景 2：任务中客户端掉线 / 主机离开提示 ===")
	var extra_ok: bool = await _run_extra_scenario()
	if main_ok and extra_ok:
		print("[NET SMOKE] PASS 全部场景（总耗时约 %.1fs）" % ((Time.get_ticks_msec() - _start_ms) / 1000.0))
		get_tree().quit(0)
	else:
		printerr("[NET SMOKE] FAILED（场景1=%s 场景2=%s）" % ["PASS" if main_ok else "FAIL", "PASS" if extra_ok else "FAIL"])
		get_tree().quit(1)


# ---------------------------------------------------------------------------
# 场景 1
# ---------------------------------------------------------------------------

func _run_main_scenario() -> bool:
	var host_pid := _start_host(HOST_SCENE)
	if host_pid <= 0:
		return false
	await get_tree().create_timer(HOST_STARTUP_WAIT_SEC).timeout
	var c := _run_client(CLIENT_SCENE, [])
	_report_child("client(场景1)", c)
	var host_code := await _wait_host(host_pid)
	print("[NET SMOKE] 场景1 host exit=%d" % host_code)
	var ok: bool = int(c.get("code", -1)) == 0 and host_code == 0
	print("[NET SMOKE] 场景1 %s" % ("PASS" if ok else "FAIL"))
	return ok


# ---------------------------------------------------------------------------
# 场景 2
# ---------------------------------------------------------------------------

func _run_extra_scenario() -> bool:
	var host_pid := _start_host(EXTRA_HOST_SCENE)
	if host_pid <= 0:
		return false
	await get_tree().create_timer(HOST_STARTUP_WAIT_SEC).timeout
	var a := _run_client(EXTRA_CLIENT_SCENE, ["--", "a"])
	_report_child("clientA(场景2)", a)
	await get_tree().create_timer(BETWEEN_EXTRA_CLIENTS_SEC).timeout
	var b := _run_client(EXTRA_CLIENT_SCENE, ["--", "b"])
	_report_child("clientB(场景2)", b)
	var host_code := await _wait_host(host_pid)
	print("[NET SMOKE] 场景2 host exit=%d" % host_code)
	var ok: bool = int(a.get("code", -1)) == 0 and int(b.get("code", -1)) == 0 and host_code == 0
	print("[NET SMOKE] 场景2 %s" % ("PASS" if ok else "FAIL"))
	return ok


# ---------------------------------------------------------------------------
# 子进程工具
# ---------------------------------------------------------------------------

func _start_host(scene: String) -> int:
	var godot := OS.get_executable_path()
	var project_dir := ProjectSettings.globalize_path("res://")
	var args := PackedStringArray(["--headless", "--path", project_dir, scene])
	var pid := OS.create_process(godot, args)
	if pid <= 0:
		printerr("[NET SMOKE] 无法启动 host 进程（scene=%s）" % scene)
		_anything_failed = true
		return -1
	print("[NET SMOKE] host 进程已启动 pid=%d（%s），等待 %.1fs…" % [pid, scene, HOST_STARTUP_WAIT_SEC])
	return pid


func _run_client(scene: String, extra_args: Array) -> Dictionary:
	var godot := OS.get_executable_path()
	var project_dir := ProjectSettings.globalize_path("res://")
	var args := PackedStringArray(["--headless", "--path", project_dir, scene])
	for a in extra_args:
		args.append(str(a))
	var out: Array = []
	var code := OS.execute(godot, args, out, true)
	var lines: PackedStringArray = []
	for line in out:
		lines.append(str(line))
	return {"code": code, "output": "\n".join(lines)}


func _report_child(label: String, result: Dictionary) -> void:
	var code := int(result.get("code", -1))
	print("[NET SMOKE] %s exit=%d" % [label, code])
	if code != 0:
		# 子进程输出在 Windows 上可能因系统代码页出现乱码；保留用于定位。
		print("--- %s 输出 ---" % label)
		print(str(result.get("output", "")))
		_anything_failed = true


func _wait_host(pid: int) -> int:
	var deadline := Time.get_ticks_msec() + int(HOST_FINISH_TIMEOUT_SEC * 1000.0)
	while OS.is_process_running(pid) and Time.get_ticks_msec() < deadline:
		await get_tree().create_timer(0.25).timeout
	if OS.is_process_running(pid):
		printerr("[NET SMOKE] host 进程超时，强制结束")
		OS.kill(pid)
		_anything_failed = true
		return 124
	return OS.get_process_exit_code(pid)
