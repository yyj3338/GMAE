## cockpit_hud_panel.gd
## 机甲第一人称座舱平显 HUD（第 2 路拥有）。
##
## 写实军用航电风格：绿色细线符号投射在座舱平显玻璃上，含航向刻度、俯仰梯、
## 速度/高度、姿态/燃料、武器状态、自瞄锁定框；线条带轻微发光，叠加一层随视角
## 轻微移动的玻璃反光（非科幻全息）。绘制于挂在相机下的 CanvasLayer 内的全屏
## Control，只显示在本地拥有者、相机激活的机甲上。

class_name CockpitHudPanel

extends Control

## 所属机甲（数据与瞄准来源）。
var mech: Mech = null
## 当前锁定目标的屏幕坐标（空表示未锁定）。
var _locked_screen: Vector2 = Vector2.ZERO
## 当前锁定目标对象。
var _locked_target: Object = null
## 自瞄开关（按 Q 切换）。
var _aim_enabled := false
## 上一帧 aim_lock 是否按下，用于边沿检测。
var _prev_aim_held := false
## 上次武器状态，用于变化时重绘。
var _last_weapon_text := ""
## 上次锁定状态，用于变化时重绘。
var _last_locked := false
## 任务信息（来自 Game 信号）。
var _wave_index: int = 1
var _total_waves: int = 3
var _wave_state: String = ""
var _enemies_alive: int = 0
var _enemies_remaining: int = 0
var _mission_time: float = 0.0
## 当前通知文本与剩余显示秒数。
var _notice_text: String = ""
var _notice_time: float = 0.0
## 结算 / 损毁横幅文本与颜色。
var _banner_text: String = ""
var _banner_color: Color = Color(0.72, 1.0, 0.78, 0.98)

## 绿色 HUD 主题色（军用航电绿）。
const COL_HUD := Color(0.42, 1.0, 0.5, 0.92)
## 弱化绿色（辅助线）。
const COL_HUD_DIM := Color(0.36, 0.9, 0.46, 0.42)
## 高亮绿色（锁定 / 关键值）。
const COL_HUD_BRIGHT := Color(0.72, 1.0, 0.78, 0.98)
## 告警琥珀色（装填 / 低燃料）。
const COL_HUD_WARN := Color(1.0, 0.75, 0.28, 0.95)
## 俯仰梯每度像素。
const PX_PER_DEG := 8.0
## 航向刻度每度像素。
const TAPE_PX_PER_DEG := 4.0
## 自瞄候选锥角（相机前方向外 ±60°，包含屏幕外目标）。
const AUTO_AIM_CONE_DEG := 60.0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(true)
	# 订阅任务信息信号（Game 自动加载）。
	if is_instance_valid(Game):
		if not Game.wave_changed.is_connected(_on_wave_changed):
			Game.wave_changed.connect(_on_wave_changed)
		if not Game.enemy_count_changed.is_connected(_on_enemy_count_changed):
			Game.enemy_count_changed.connect(_on_enemy_count_changed)
		if not Game.mission_notice.is_connected(_on_mission_notice):
			Game.mission_notice.connect(_on_mission_notice)
		if not Game.mission_ended.is_connected(_on_mission_ended):
			Game.mission_ended.connect(_on_mission_ended)


func _exit_tree() -> void:
	if is_instance_valid(Game):
		if Game.wave_changed.is_connected(_on_wave_changed):
			Game.wave_changed.disconnect(_on_wave_changed)
		if Game.enemy_count_changed.is_connected(_on_enemy_count_changed):
			Game.enemy_count_changed.disconnect(_on_enemy_count_changed)
		if Game.mission_notice.is_connected(_on_mission_notice):
			Game.mission_notice.disconnect(_on_mission_notice)
		if Game.mission_ended.is_connected(_on_mission_ended):
			Game.mission_ended.disconnect(_on_mission_ended)


func _on_wave_changed(wave_index: int, total_waves: int, state: String) -> void:
	_wave_index = maxi(1, wave_index)
	_total_waves = maxi(1, total_waves)
	_wave_state = state
	queue_redraw()


func _on_enemy_count_changed(alive: int, remaining: int) -> void:
	_enemies_alive = alive
	_enemies_remaining = remaining
	queue_redraw()


func _on_mission_notice(text: String, _severity: int) -> void:
	_notice_text = text
	_notice_time = 3.0
	queue_redraw()


func _on_mission_ended(result: String, _stats: Dictionary) -> void:
	if result == "victory":
		_banner_text = "任务完成"
		_banner_color = COL_HUD_BRIGHT
	else:
		_banner_text = "任务失败"
		_banner_color = COL_HUD_WARN
	queue_redraw()


func _process(delta: float) -> void:
	if mech == null or not is_instance_valid(mech):
		queue_redraw()
		return
	_mission_time += delta
	if _notice_time > 0.0:
		_notice_time = maxf(0.0, _notice_time - delta)
	# 自瞄开关：按一下 aim_lock 切换开/关（不是按住）。
	_update_aim_toggle()
	# 锁定目标每帧重新计算（敌人会移动）。
	var locked := _update_lock()
	# 把自瞄状态写入机甲：开启自瞄后子弹朝锁定目标集中。
	mech.set_auto_aim(_aim_enabled, _locked_target)
	if locked != _last_locked:
		_last_locked = locked
		queue_redraw()
	var txt := _weapon_text()
	if txt != _last_weapon_text:
		_last_weapon_text = txt
		queue_redraw()
	queue_redraw()


## 检测 aim_lock 的按下边沿，切换自瞄开/关（Q 按一下切换）。
func _update_aim_toggle() -> void:
	if not InputMap.has_action("aim_lock"):
		return
	var held := Input.is_action_pressed("aim_lock")
	if held and not _prev_aim_held:
		_aim_enabled = not _aim_enabled
	_prev_aim_held = held


## 计算自瞄锁定目标：自瞄开启时，在相机前方 ±60° 锥内取屏幕中心最近的敌人。
## 返回是否处于锁定状态（有有效目标）。
func _update_lock() -> bool:
	if not _aim_enabled:
		_locked_target = null
		return false
	var center := size * 0.5
	var best: Object = null
	var best_dist: float = 1e18
	var tree := get_tree()
	if tree == null:
		return false
	var cam := _camera()
	if cam == null:
		_locked_target = null
		return false
	var forward := _cam_forward()
	for node in tree.get_nodes_in_group("enemy"):
		if node == null or not is_instance_valid(node) or not (node is Node3D):
			continue
		var n3: Node3D = node
		var world := n3.global_position
		# 候选范围：相机前方 ±60° 锥（可包含屏幕外目标，扩大自瞄范围）。
		var to_cam := world - cam.global_position
		if to_cam.length_squared() < 0.01:
			continue
		if forward.angle_to(to_cam.normalized()) > deg_to_rad(AUTO_AIM_CONE_DEG):
			continue
		var screen: Vector2 = cam.unproject_position(world)
		var d: float = screen.distance_to(center)
		if d < best_dist:
			best_dist = d
			best = node
	if best == null:
		_locked_target = null
		return false
	_locked_target = best
	# 目标可能在屏幕外：锁定框坐标夹到屏幕内，保证仍可见。
	var raw: Vector2 = cam.unproject_position((best as Node3D).global_position)
	_locked_screen = Vector2(
		clampf(raw.x, 28.0, size.x - 28.0),
		clampf(raw.y, 28.0, size.y - 28.0))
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
	# 直接读取相机实际俯仰（视角变化立即反映到俯仰梯）。
	var pitch_deg := _camera_pitch_deg()
	var heading := _heading_deg()
	# 顶部/底部细遮罩（提高绿色文字在浅色天空/地面上的可读性）。
	_draw_masks()
	# 俯仰梯（中心视野）。
	_draw_pitch_ladder(cx, cy, pitch_deg)
	# 航向刻度（顶部）。
	_draw_heading_tape(cx, heading)
	# 速度 / 高度（左右两侧）。
	_draw_speed_altitude(cx, cy)
	# 中心准星。
	_draw_crosshair(cx, cy)
	# 自瞄开关状态提示。
	if _aim_enabled:
		var afont := get_theme_default_font()
		_gtext(afont, Vector2(cx + 34.0, cy - 20.0), "AIM ON", 12, COL_HUD_BRIGHT)
	# 自瞄锁定框。
	if _locked_target != null and is_instance_valid(_locked_target):
		_draw_lock(cx, cy)
	# 肩部多重锁定红色方框（带武器名与锁定进度）。
	_draw_shoulder_locks()
	# 燃料（底部中央）。
	_draw_fuel(cx)
	# 武器状态（底部左右）。
	_draw_weapon_status()
	# 任务信息（顶部波次/剩余/时间）。
	_draw_mission_info()
	# 通知（中上）。
	_draw_notice(cx, cy)
	# 结算 / 损毁横幅（中上）。
	_draw_banner(cx)
	# 玻璃反光（最上层，随视角轻微移动）。
	_draw_glass_reflection(heading, pitch_deg)


## 顶部航向带 / 底部武器状态背后各一条低透明暗带，提高文字可读性。
func _draw_masks() -> void:
	draw_rect(Rect2(0.0, 0.0, size.x, 104.0), Color(0.0, 0.02, 0.01, 0.38), true)
	draw_rect(Rect2(0.0, size.y - 46.0, size.x, 46.0), Color(0.0, 0.02, 0.01, 0.45), true)


## 顶部任务信息：波次 / 剩余敌人 / 任务时间（绿色细字，与航向带错开）。
func _draw_mission_info() -> void:
	var font := get_theme_default_font()
	var sec := int(_mission_time)
	var wave_state := "准备中" if _wave_state == "preparing" else ("进行中" if _wave_state == "active" else ("已清空" if _wave_state == "cleared" else ""))
	var wave_line := "WAVE %d/%d %s" % [_wave_index, _total_waves, wave_state]
	var enemy_line := "ENEMY %d" % _enemies_remaining
	var time_line := "TIME %02d:%02d" % [int(sec / 60.0), sec % 60]
	var y := 156.0
	_gtext(font, Vector2(22.0, y), wave_line, 14, COL_HUD)
	_gtext(font, Vector2(22.0, y + 20.0), enemy_line, 14, COL_HUD)
	var tw := font.get_string_size(time_line, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 14).x
	_gtext(font, Vector2(size.x - 22.0 - tw, y), time_line, 14, COL_HUD)


## 通知：航向带下方、带暗带的淡出文本（避开中心俯仰梯）。
func _draw_notice(cx: float, _cy: float) -> void:
	if _notice_time <= 0.0 or _notice_text == "":
		return
	var font := get_theme_default_font()
	var alpha := clampf(_notice_time / 0.6, 0.0, 1.0)
	var col := Color(COL_HUD_BRIGHT.r, COL_HUD_BRIGHT.g, COL_HUD_BRIGHT.b, alpha)
	var fs := 18
	var w := font.get_string_size(_notice_text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs).x
	var y := 118.0
	draw_rect(Rect2(cx - w * 0.5 - 14.0, y - fs - 4.0, w + 28.0, fs + 12.0),
		Color(0.0, 0.02, 0.01, 0.42 * alpha), true)
	_gtext(font, Vector2(cx - w * 0.5, y), _notice_text, fs, col)


## 结算 / 损毁横幅：中上方大字（带暗带）。
func _draw_banner(cx: float) -> void:
	if _banner_text == "":
		return
	var font := get_theme_default_font()
	var fs := 34
	var w := font.get_string_size(_banner_text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs).x
	var y := 230.0
	draw_rect(Rect2(cx - w * 0.5 - 20.0, y - fs - 8.0, w + 40.0, fs + 18.0),
		Color(0.0, 0.02, 0.01, 0.5), true)
	_gtext(font, Vector2(cx - w * 0.5, y), _banner_text, fs, _banner_color)


## 当前航向（度，0 = 世界 -Z 方向，顺时针增加）。
func _heading_deg() -> float:
	if mech == null:
		return 0.0
	var f := mech.get_forward_vector()
	f.y = 0.0
	if f.length_squared() < 0.0001:
		return 0.0
	f = f.normalized()
	return fposmod(rad_to_deg(atan2(f.x, -f.z)), 360.0)


## 带轻微发光的细线（先画一层低透明宽线模拟辉光，再画细亮线）。
func _gline(a: Vector2, b: Vector2, col: Color, width: float = 1.2) -> void:
	draw_line(a, b, Color(col.r, col.g, col.b, col.a * 0.22), width * 3.6, true)
	draw_line(a, b, col, width, true)


## 带轻微辉光的文字。
func _gtext(font: Font, pos: Vector2, text: String, fs: int, col: Color,
	align: int = HORIZONTAL_ALIGNMENT_LEFT) -> void:
	draw_string(font, pos + Vector2(0.0, 1.0), text, align, -1.0, fs,
		Color(col.r, col.g, col.b, col.a * 0.22))
	draw_string(font, pos, text, align, -1.0, fs, col)


## 相机实际俯仰角（度，抬头为正）。
func _camera_pitch_deg() -> float:
	var cam := _camera()
	if cam != null:
		var fwd := -cam.global_transform.basis.z
		return rad_to_deg(asin(clampf(fwd.y, -1.0, 1.0)))
	if mech != null:
		return rad_to_deg(mech._pitch)
	return 0.0


## 俯仰梯：随相机俯仰上下移动的刻度线，带中心缺口与带符号角度标注。
func _draw_pitch_ladder(cx: float, cy: float, pitch_deg: float) -> void:
	var font := get_theme_default_font()
	for p in [-30, -20, -10, 0, 10, 20, 30]:
		var y := cy + (pitch_deg - float(p)) * PX_PER_DEG
		if y < 56.0 or y > size.y - 56.0:
			continue
		var half := 150.0 if p == 0 else (112.0 - absf(float(p)) * 1.4)
		var gap := 46.0
		if p == 0:
			# 地平线：更长更亮。
			_gline(Vector2(cx - half, y), Vector2(cx - gap, y), COL_HUD_BRIGHT, 1.3)
			_gline(Vector2(cx + gap, y), Vector2(cx + half, y), COL_HUD_BRIGHT, 1.3)
		else:
			_gline(Vector2(cx - half, y), Vector2(cx - gap, y), COL_HUD, 1.0)
			_gline(Vector2(cx + gap, y), Vector2(cx + half, y), COL_HUD, 1.0)
		# 两端小刻度。
		_gline(Vector2(cx - half, y), Vector2(cx - half, y + 6.0), COL_HUD, 1.0)
		_gline(Vector2(cx + half, y), Vector2(cx + half, y + 6.0), COL_HUD, 1.0)
		# 带符号角度标注（地平线不标）。
		if p != 0:
			var label := "%+d" % int(p)
			_gtext(font, Vector2(cx + half + 8.0, y + 5.0), label, 12, COL_HUD)
	# 当前俯仰数值（明显随视角变化）。
	_gtext(font, Vector2(22.0, 204.0), "PITCH %+d" % int(round(pitch_deg)), 13, COL_HUD_BRIGHT)


## 顶部航向刻度带：显示当前航向附近 ±45° 的刻度，中心小三角指示当前航向。
## 按世界方位每 5° 生成刻度（而不是按偏移取整），保证整十度数字始终可见。
func _draw_heading_tape(cx: float, heading: float) -> void:
	var font := get_theme_default_font()
	var y_tape := 58.0
	var half_w := 45.0 * TAPE_PX_PER_DEG
	var base_deg := int(round(heading))
	# 基线。
	_gline(Vector2(cx - half_w, y_tape), Vector2(cx + half_w, y_tape), COL_HUD_DIM, 1.0)
	# 每 5° 一个刻度；每 10° 标注数值；每 90° 加方位字母。
	var cardinal := {0: "N", 90: "E", 180: "S", 270: "W"}
	var first := int(floor((heading - 45.0) / 5.0)) * 5
	for deg in range(first, first + 91, 5):
		var delta := wrapf(float(deg) - heading, -180.0, 180.0)
		if absf(delta) > 45.5:
			continue
		var x := cx + delta * TAPE_PX_PER_DEG
		var norm := posmod(deg, 360)
		var tick_h := 9.0 if norm % 10 == 0 else 5.0
		_gline(Vector2(x, y_tape - tick_h), Vector2(x, y_tape), COL_HUD, 1.0)
		if norm % 10 == 0:
			var label := "%03d" % norm
			_gtext(font, Vector2(x - 14.0, y_tape - 14.0), label, 12, COL_HUD)
			if cardinal.has(norm):
				_gtext(font, Vector2(x - 6.0, y_tape - 30.0), str(cardinal[norm]), 13, COL_HUD_BRIGHT)
	# 中心指示三角 + 当前航向框。
	draw_polygon(PackedVector2Array([
		Vector2(cx - 6.0, y_tape + 4.0), Vector2(cx + 6.0, y_tape + 4.0),
		Vector2(cx, y_tape + 14.0)]), PackedColorArray([COL_HUD_BRIGHT, COL_HUD_BRIGHT, COL_HUD_BRIGHT]))
	var cur := "HDG %03d" % base_deg
	var cw := font.get_string_size(cur, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 13).x
	_gtext(font, Vector2(cx - cw * 0.5, y_tape + 30.0), cur, 13, COL_HUD_BRIGHT)


## 左侧速度 / 右侧高度（带细框与刻度）。
func _draw_speed_altitude(cx: float, cy: float) -> void:
	var font := get_theme_default_font()
	var speed: float = mech.velocity.length() if mech != null else 0.0
	var altitude: float = mech.global_position.y if mech != null else 0.0
	var lx := 88.0
	var rx := size.x - 88.0
	# 速度（左）。
	_gtext(font, Vector2(lx - 44.0, cy - 14.0), "SPD", 12, COL_HUD_DIM)
	_gtext(font, Vector2(lx - 44.0, cy + 12.0), "%.1f" % speed, 22, COL_HUD_BRIGHT)
	_gtext(font, Vector2(lx - 44.0, cy + 28.0), "M/S", 11, COL_HUD_DIM)
	_gline(Vector2(lx - 8.0, cy - 22.0), Vector2(lx - 8.0, cy + 22.0), COL_HUD, 1.0)
	# 高度（右）。
	var alt_txt := "%.0f" % altitude
	var aw := font.get_string_size(alt_txt, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 22).x
	_gtext(font, Vector2(rx + 44.0 - 18.0, cy - 14.0), "ALT", 12, COL_HUD_DIM)
	_gtext(font, Vector2(rx + 44.0 - 18.0 - aw, cy + 12.0), alt_txt, 22, COL_HUD_BRIGHT)
	_gtext(font, Vector2(rx + 44.0 - 18.0, cy + 28.0), "M", 11, COL_HUD_DIM)
	_gline(Vector2(rx + 8.0, cy - 22.0), Vector2(rx + 8.0, cy + 22.0), COL_HUD, 1.0)


## 中心准星：细十字 + 中心点，锁定时更亮。
func _draw_crosshair(cx: float, cy: float) -> void:
	var col := COL_HUD_BRIGHT if _locked_target != null else COL_HUD
	var gap := 7.0
	var arm := 12.0
	_gline(Vector2(cx - gap, cy), Vector2(cx - gap - arm, cy), col, 1.2)
	_gline(Vector2(cx + gap, cy), Vector2(cx + gap + arm, cy), col, 1.2)
	_gline(Vector2(cx, cy - gap), Vector2(cx, cy - gap - arm), col, 1.2)
	_gline(Vector2(cx, cy + gap), Vector2(cx, cy + gap + arm), col, 1.2)
	draw_circle(Vector2(cx, cy), 1.4, col)


## 肩部多重锁定：对候选 / 已锁定敌人画红色方框；方框右下角显示武器名。
func _draw_shoulder_locks() -> void:
	if mech == null or not is_instance_valid(mech):
		return
	if mech.shoulder_lock_side == "" or mech.lock_candidates.is_empty():
		return
	var cam := _camera()
	if cam == null:
		return
	var side: String = str(mech.shoulder_lock_side)
	var st: Dictionary = mech.get_shoulder_state(side)
	var wname: String = str(st.get("weapon_name", ""))
	if wname == "":
		wname = "火箭炮"
	var font := get_theme_default_font()
	var red := Color(1.0, 0.25, 0.2, 0.95)
	var red_dim := Color(1.0, 0.3, 0.25, 0.5)
	for c in mech.lock_candidates:
		var node = c.get("node")
		if node == null or not is_instance_valid(node) or not (node is Node3D):
			continue
		var world: Vector3 = (node as Node3D).global_position
		var scr: Vector2 = cam.unproject_position(world)
		# 已锁定但移出视野的目标也贴在屏幕边缘显示（方框不消失）。
		scr.x = clampf(scr.x, 30.0, size.x - 30.0)
		scr.y = clampf(scr.y, 30.0, size.y - 30.0)
		var locked: bool = bool(c.get("locked", false))
		var progress: float = clampf(float(c.get("progress", 0.0)), 0.0, 1.0)
		var half := 23.0
		var col := red if locked else red_dim
		# 四角方框。
		for corner in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
			var p: Vector2 = scr + corner * half
			_gline(p, p - Vector2(corner.x * 11.0, 0.0), col, 1.4)
			_gline(p, p - Vector2(0.0, corner.y * 11.0), col, 1.4)
		# 锁定进度：底边一条红色进度条。
		var by := scr.y + half + 6.0
		_gline(Vector2(scr.x - half, by), Vector2(scr.x + half, by), red_dim, 1.0)
		if progress > 0.0:
			_gline(Vector2(scr.x - half, by), Vector2(scr.x - half + half * 2.0 * progress, by),
				red, 2.0)
		# 方框右下角小字：武器名。
		_gtext(font, Vector2(scr.x + half - 52.0, scr.y + half + 20.0), wname, 11, col)


## 锁定框：四角括号 + 中心连线 + 距离标注。
func _draw_lock(cx: float, cy: float) -> void:
	var sx := _locked_screen.x
	var sy := _locked_screen.y
	var col := COL_HUD_BRIGHT
	var half := 22.0
	var arms := 12.0
	# 四个角（每角两条短线）。
	for corner in [
		Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
		var p: Vector2 = Vector2(sx, sy) + corner * half
		_gline(p, p - Vector2(corner.x * arms, 0.0), col, 1.4)
		_gline(p, p - Vector2(0.0, corner.y * arms), col, 1.4)
	# 从准星到目标的细锁定线。
	_gline(Vector2(cx, cy), Vector2(sx, sy), COL_HUD_DIM, 1.0)
	# LOCK / 距离。
	var font := get_theme_default_font()
	var dist := 0.0
	var cam := _camera()
	if cam != null and _locked_target != null and is_instance_valid(_locked_target):
		if _locked_target is Node3D:
			dist = cam.global_position.distance_to((_locked_target as Node3D).global_position)
	_gtext(font, Vector2(sx - 22.0, sy - half - 8.0), "LOCK", 12, COL_HUD_BRIGHT)
	_gtext(font, Vector2(sx - 22.0, sy + half + 18.0), "%.0fm" % dist, 12, COL_HUD)


## 底部中央燃料条。
func _draw_fuel(cx: float) -> void:
	var font := get_theme_default_font()
	var fuel: float = mech.fuel if mech != null else 0.0
	var fuel_max: float = mech.fuel_max if mech != null else 1.0
	var frac := clampf(fuel / maxf(fuel_max, 1.0), 0.0, 1.0)
	var bar_w := 190.0
	var bar_h := 5.0
	var bx := cx - bar_w * 0.5
	var by := size.y - 44.0
	_gline(Vector2(bx, by), Vector2(bx + bar_w, by), COL_HUD_DIM, 1.0)
	_gline(Vector2(bx, by + bar_h), Vector2(bx + bar_w, by + bar_h), COL_HUD_DIM, 1.0)
	_gline(Vector2(bx, by), Vector2(bx, by + bar_h), COL_HUD_DIM, 1.0)
	_gline(Vector2(bx + bar_w, by), Vector2(bx + bar_w, by + bar_h), COL_HUD_DIM, 1.0)
	var fill_col := COL_HUD if frac > 0.2 else COL_HUD_WARN
	draw_rect(Rect2(bx, by, bar_w * frac, bar_h), fill_col, true)
	var label := "FUEL %d / %d" % [int(fuel), int(fuel_max)]
	var lw := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12).x
	_gtext(font, Vector2(cx - lw * 0.5, by - 7.0), label, 12, fill_col)


## 武器状态：左下左臂、右下右臂。
func _draw_weapon_status() -> void:
	if mech == null:
		return
	var font := get_theme_default_font()
	var left := mech.get_weapon_status("left")
	var right := mech.get_weapon_status("right")
	var l_reload := bool(left.get("reloading", false))
	var r_reload := bool(right.get("reloading", false))
	var ltxt := "L %s  %d/%d  %s" % [
		str(left.get("name", "")), int(left.get("ammo", 0)), int(left.get("mag_size", 0)),
		("装填" if l_reload else "就绪"),
	]
	var rtxt := "R %s  %d/%d  %s" % [
		str(right.get("name", "")), int(right.get("ammo", 0)), int(right.get("mag_size", 0)),
		("装填" if r_reload else "就绪"),
	]
	var ly := size.y - 16.0
	_gtext(font, Vector2(22.0, ly), ltxt, 14,
		COL_HUD_WARN if l_reload else COL_HUD)
	var rw := font.get_string_size(rtxt, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 14).x
	_gtext(font, Vector2(size.x - 22.0 - rw, ly), rtxt, 14,
		COL_HUD_WARN if r_reload else COL_HUD)


## 座舱玻璃轻微反光：一条随视角平移的斜向柔光带 + 左上角微光。
func _draw_glass_reflection(heading: float, pitch_deg: float) -> void:
	var w := size.x
	var h := size.y
	var shift := fposmod(heading * 2.6 + pitch_deg * 1.6, 900.0)
	var x0 := -300.0 + shift
	var band := Color(1.0, 1.0, 1.0, 0.030)
	draw_polygon(PackedVector2Array([
		Vector2(x0, 0.0), Vector2(x0 + 130.0, 0.0),
		Vector2(x0 + 130.0 + 110.0, h), Vector2(x0 + 110.0, h)]),
		PackedColorArray([band, band, band, band]))
	var band2 := Color(1.0, 1.0, 1.0, 0.016)
	var x1 := x0 + 200.0
	draw_polygon(PackedVector2Array([
		Vector2(x1, 0.0), Vector2(x1 + 46.0, 0.0),
		Vector2(x1 + 46.0 + 110.0, h), Vector2(x1 + 110.0, h)]),
		PackedColorArray([band2, band2, band2, band2]))
	# 左上角微弱面反光。
	var sheen := Color(1.0, 1.0, 1.0, 0.018)
	draw_polygon(PackedVector2Array([
		Vector2(0.0, 0.0), Vector2(w * 0.42, 0.0), Vector2(0.0, h * 0.36)]),
		PackedColorArray([sheen, sheen, sheen]))
