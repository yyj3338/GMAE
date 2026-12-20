extends Node
## 第 3 路：真实 NetService 多进程联调 —— 编排器。
## 运行：godot --headless --path . res://tests/mission/run_net_mission_sync.tscn
##
## 场景：host 进程（tests/mission/net_mission_host.tscn）+ client 进程
##       （tests/mission/net_mission_client.tscn），端口 17791。
## 两个子进程退出码都为 0 才算通过。
##
## 与 tests/net/run_net_smoke（端口 17777/17778）互不冲突；请勿与其他占用
## 17791 的测试并发运行。

const HOST_SCENE := "res://tests/mission/net_mission_host.tscn"
const CLIENT_SCENE := "res://tests/mission/net_mission_client.tscn"
const HOST_STARTUP_WAIT_SEC := 2.0
const HOST_FINISH_TIMEOUT_SEC := 100.0
const CLIENT_FINISH_TIMEOUT_SEC := 100.0

var _start_ms: int = 0


func _ready() -> void:
	_start_ms = Time.get_ticks_msec()
	await get_tree().process_frame
	print("[NET MISSION SYNC] === host + client 真实 NetService 任务同步（端口 17791）===")
	var host_pid := _spawn(HOST_SCENE)
	if host_pid <= 0:
		printerr("[NET MISSION SYNC] FAILED：无法启动 host 进程")
		get_tree().quit(1)
		return
	await get_tree().create_timer(HOST_STARTUP_WAIT_SEC).timeout
	var client := await _run_and_wait(CLIENT_SCENE, CLIENT_FINISH_TIMEOUT_SEC)
	var client_code := int(client.get("code", -1))
	print("[NET MISSION SYNC] client exit=%d" % client_code)
	if client_code != 0:
		print("--- client 输出 ---")
		print(str(client.get("output", "")))
	var host_code := await _wait_pid(host_pid, HOST_FINISH_TIMEOUT_SEC)
	print("[NET MISSION SYNC] host exit=%d" % host_code)
	var ok: bool = client_code == 0 and host_code == 0
	if ok:
		print("[NET MISSION SYNC] PASS（耗时约 %.1fs）" % ((Time.get_ticks_msec() - _start_ms) / 1000.0))
		get_tree().quit(0)
	else:
		printerr("[NET MISSION SYNC] FAILED（host=%d client=%d）" % [host_code, client_code])
		get_tree().quit(1)


func _spawn(scene: String) -> int:
	var godot := OS.get_executable_path()
	var project_dir := ProjectSettings.globalize_path("res://")
	var args := PackedStringArray(["--headless", "--path", project_dir, scene])
	var pid := OS.create_process(godot, args)
	if pid <= 0:
		printerr("[NET MISSION SYNC] 无法启动进程：%s" % scene)
	return pid


func _run_and_wait(scene: String, timeout_sec: float) -> Dictionary:
	var godot := OS.get_executable_path()
	var project_dir := ProjectSettings.globalize_path("res://")
	var args := PackedStringArray(["--headless", "--path", project_dir, scene])
	var out: Array = []
	var start := Time.get_ticks_msec()
	var code := OS.execute(godot, args, out, true)
	var elapsed := (Time.get_ticks_msec() - start) / 1000.0
	var lines := PackedStringArray()
	for line in out:
		lines.append(str(line))
	if elapsed > timeout_sec:
		printerr("[NET MISSION SYNC] client 超时（%.1fs > %.0fs）" % [elapsed, timeout_sec])
		return {"code": 124, "output": "\n".join(lines)}
	return {"code": code, "output": "\n".join(lines)}


func _wait_pid(pid: int, timeout_sec: float) -> int:
	var deadline := Time.get_ticks_msec() + int(timeout_sec * 1000.0)
	while OS.is_process_running(pid) and Time.get_ticks_msec() < deadline:
		await get_tree().create_timer(0.25).timeout
	if OS.is_process_running(pid):
		printerr("[NET MISSION SYNC] host 进程超时，强制结束")
		OS.kill(pid)
		return 124
	return OS.get_process_exit_code(pid)
