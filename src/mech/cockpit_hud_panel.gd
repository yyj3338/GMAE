## cockpit_hud_panel.gd
## 机甲第一人称战斗机风格驾驶舱 HUD（第 2 路拥有）。
##
## 淡蓝色主题，绘制于挂在相机下的 CanvasLayer 内的全屏 Control，
## 覆盖：中心准星、自瞄锁定框、姿态仪（俯仰梯）、飞行数据、武器状态。
## 只显示在本地拥有者、相机激活的机甲上。

class_name CockpitHudPanel

extends Control

## 所属机甲（数据与瞄准来源）。
var mech: Mech = null
## 当前锁定目标的屏幕坐标（空表示未锁定）。
var _locked_screen: Vector2 = Vector2.ZERO
## 当前锁定目标对象。
var _locked_target: Object = null
## 上次武器状态，用于变化时重绘。
var _last_weapon_text := ""
## 上次锁定状态，用于变化时重绘。
var _last_locked := false

## 淡蓝主题色。
const COL_HUD := Color(0.55, 0.82, 1.0, 0.92)
## 淡蓝弱化色（辅助线 / 背景）。
const COL_HUD_DIM := Color(0.55, 0.82, 1.0, 0.4)
## 锁定/警告强调色。
const COL_HUD_ACCENT := Color(1.0, 0.55, 0.4, 0.95)
## 姿态仪底色。
const COL_HUD_BG := Color(0.05, 0.08, 0.12, 0.55)


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(true)


func _process(_delta: float) -> void:
	if mech == null or not is_instance_valid(mech):
		queue_redraw()
		return
	# 锁定目标每帧重新计算（敌人会移动）。
	var locked := _update_lock()
	if locked != _last_locked:
		_last_locked = locked
		queue_redraw()
	var txt := _weapon_text()
	if txt != _last_weapon_text:
		_last_weapon_text = txt
		queue_redraw()
	queue_redraw()


## 计算自瞄锁定目标：按住 aim_lock 时，取屏幕中心最近的敌人。
## 返回是否处于锁定状态（有有效目标）。
func _update_lock() -> bool:
	if not InputMap.has_action("aim_lock"):
		_locked_target = null
		return false
	if not Input.is_action_pressed("aim_lock"):
		_locked_target = null
		return false
	var center := size * 0.5
	var best: Object = null
	var best_dist: float = 1e18
	var tree := get_tree()
	if tree == null:
		return false
	for node in tree.get_nodes_in_group("enemy"):
		if node == null or not is_instance_valid(node) or not (node is Node3D):
			continue
		var n3: Node3D = node
		var world := n3.global_position
		# 敌人需在相机前方，并投影到屏幕。
		var screen: Vector2 = Vector2.ZERO
		var cam := _camera()
		if cam == null:
			continue
		var to_cam := world - cam.global_position
		if to_cam.dot(_cam_forward()) <= 0.0:
			continue
		screen = cam.unproject_position(world)
		if screen.x < 0.0 or screen.y < 0.0 or screen.x > size.x or screen.y > size.y:
			continue
		var d: float = screen.distance_to(center)
		if d < best_dist:
			best_dist = d
			best = node
	if best == null:
		_locked_target = null
		return false
	_locked_target = best
	var cam_best := _camera()
	if cam_best != null:
		_locked_screen = cam_best.unproject_position(best.global_position)
	return true


## 取机甲相机（用于前方判断）。
func _camera() -> Camera3D:
	if mech != null and mech._camera != null and is_instance_valid(mech._camera):
		return mech._camera
	return null


## 相机前方方向。
func _cam_forward() -> Vector3:
	var cam := _camera()
	if cam != null:
		return -cam.global_transform.basis.z
	if mech != null:
		return mech.get_aim_direction()
	return -Vector3.ZERO


## 武器状态文本（左右武器名 / 弹药 / 冷却）。
func _weapon_text() -> String:
	if mech == null:
		return ""
	var left := mech.get_weapon_status("left")
	var right := mech.get_weapon_status("right")
	return "%s|%d/%d|%s  %s|%d/%d|%s" % [
		str(left.get("name", "")), int(left.get("ammo", 0)), int(left.get("mag_size", 0)),
		("装填" if bool(left.get("reloading", false)) else "就绪"),
		str(right.get("name", "")), int(right.get("ammo", 0)), int(right.get("mag_size", 0)),
		("装填" if bool(right.get("reloading", false)) else "就绪"),
	]


func _draw() -> void:
	if mech == null or not is_instance_valid(mech):
		return
	var cx := size.x * 0.5
	var cy := size.y * 0.5
	# 准星。
	_draw_crosshair(cx, cy)
	# 自瞄锁定框 + 连线。
	if _locked_target != null and is_instance_valid(_locked_target):
		_draw_lock(cx, cy)
	# 姿态仪（左下）。
	_draw_attitude(46.0, size.y - 46.0, 34.0)
	# 飞行数据（右下）。
	_draw_flight_data(size.x - 16.0, size.y - 16.0)
	# 武器状态（左上 / 右上）。
	_draw_weapon_status()


## 中心准星：十字 + 中心点，锁定时变橙。
func _draw_crosshair(cx: float, cy: float) -> void:
	var col := COL_HUD_ACCENT if _locked_target != null else COL_HUD
	var gap := 6.0
	var arm := 10.0
	draw_line(Vector2(cx - gap, cy), Vector2(cx - gap - arm, cy), col, 2.0)
	draw_line(Vector2(cx + gap, cy), Vector2(cx + gap + arm, cy), col, 2.0)
	draw_line(Vector2(cx, cy - gap), Vector2(cx, cy - gap - arm), col, 2.0)
	draw_line(Vector2(cx, cy + gap), Vector2(cx, cy + gap + arm), col, 2.0)
	draw_circle(Vector2(cx, cy), 2.0, col)


## 锁定框：四角括号 + 中心到目标的连线。
func _draw_lock(cx: float, cy: float) -> void:
	var sx := _locked_screen.x
	var sy := _locked_screen.y
	var col := COL_HUD_ACCENT
	var half := 20.0
	var corners := [
		Vector2(sx - half, sy - half), Vector2(sx + half, sy - half),
		Vector2(sx + half, sy + half), Vector2(sx - half, sy + half),
	]
	var arms := 9.0
	for i in 4:
		var a: Vector2 = corners[i]
		var b: Vector2 = corners[(i + 1) % 4]
		draw_line(a, b, col, 2.0)
		# 每个角向外延伸一小段。
		var dir: Vector2 = (b - a).normalized()
		draw_line(a, a - dir * arms, col, 2.0)
		draw_line(b, b + dir * arms, col, 2.0)
	# 从准星到目标的锁定线。
	draw_line(Vector2(cx, cy), Vector2(sx, sy), COL_HUD_DIM, 1.0)


## 姿态仪：圆形姿态球 + 俯仰梯（用相机俯仰角）。
func _draw_attitude(x: float, y: float, r: float) -> void:
	var pitch := mech._pitch if mech != null else 0.0
	draw_circle(Vector2(x, y), r + 1.0, COL_HUD_DIM)
	draw_circle(Vector2(x, y), r, COL_HUD_BG)
	# 俯仰梯：随俯仰角上下移动的横线与刻度。
	var offset := pitch * 12.0
	var step := 15.0
	var lines := [-3, -2, -1, 0, 1, 2, 3]
	for i in lines:
		var ly := y + offset + float(i) * step
		if ly < y - r + 4.0 or ly > y + r - 4.0:
			continue
		var half := r if i == 0 else (r - absf(float(i)) * 4.0)
		draw_line(Vector2(x - half, ly), Vector2(x + half, ly), COL_HUD, 1.5)
	# 中心飞机标线。
	draw_line(Vector2(x - 7.0, y), Vector2(x - 2.0, y), COL_HUD, 2.0)
	draw_line(Vector2(x + 2.0, y), Vector2(x + 7.0, y), COL_HUD, 2.0)
	draw_line(Vector2(x, y - 2.0), Vector2(x, y + 2.0), COL_HUD, 2.0)


## 飞行数据：高度 / 速度 / 燃料（右下文字 + 燃料条）。
func _draw_flight_data(x: float, y: float) -> void:
	var altitude: float = mech.global_position.y if mech != null else 0.0
	var speed: float = mech.velocity.length() if mech != null else 0.0
	var fuel: float = mech.fuel if mech != null else 0.0
	var fuel_max: float = mech.fuel_max if mech != null else 1.0
	var label := "高度 %.0fm  速度 %.1f  燃料 %.0f/%.0f" % [
		altitude, speed, fuel, fuel_max
	]
	var font := get_theme_default_font()
	var fs := 14.0
	var w := font.get_string_size(label, HORIZONTAL_ALIGNMENT_RIGHT, 0, fs).x
	draw_string(font, Vector2(x - w, y - fs), label, HORIZONTAL_ALIGNMENT_RIGHT,
		-1.0, int(fs), COL_HUD)
	# 燃料条。
	var bar_w := 120.0
	var bar_h := 6.0
	var bx := x - bar_w
	var by := y - fs - 12.0
	draw_rect(Rect2(bx, by, bar_w, bar_h), COL_HUD_DIM, false, 1.0)
	var frac := clampf(fuel / maxf(fuel_max, 1.0), 0.0, 1.0)
	draw_rect(Rect2(bx, by, bar_w * frac, bar_h), COL_HUD, true)


## 武器状态：左上左武器、右上右武器。
func _draw_weapon_status() -> void:
	if mech == null:
		return
	var font := get_theme_default_font()
	var fs := 14.0
	var left := mech.get_weapon_status("left")
	var right := mech.get_weapon_status("right")
	var ltxt := "%s  %d/%d  %s" % [
		str(left.get("name", "")), int(left.get("ammo", 0)), int(left.get("mag_size", 0)),
		("装填" if bool(left.get("reloading", false)) else "就绪"),
	]
	var rtxt := "%s  %d/%d  %s" % [
		str(right.get("name", "")), int(right.get("ammo", 0)), int(right.get("mag_size", 0)),
		("装填" if bool(right.get("reloading", false)) else "就绪"),
	]
	draw_string(font, Vector2(12.0, 12.0), ltxt, HORIZONTAL_ALIGNMENT_LEFT,
		-1.0, int(fs), COL_HUD)
	var rw := font.get_string_size(rtxt, HORIZONTAL_ALIGNMENT_RIGHT, 0, fs).x
	draw_string(font, Vector2(size.x - 12.0 - rw, 12.0), rtxt, HORIZONTAL_ALIGNMENT_RIGHT,
		-1.0, int(fs), COL_HUD)
