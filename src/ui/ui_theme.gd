extends RefCounted
## GMAE 共享 UI 主题与控件工厂（第 4 路）。
## 全部为代码生成：不引入外部字体/图片/主题文件。
## 使用方式：各 UI 脚本 `const UI := preload("res://src/ui/ui_theme.gd")`，
## 根节点设置 `theme = UI.make_theme()`，用 UI.label()/UI.button()/UI.panel() 造控件。

const FONT_FAMILIES := ["Microsoft YaHei UI", "Microsoft YaHei", "Noto Sans CJK SC", "sans-serif"]

const COL_BG := Color(0.063, 0.075, 0.086)
const COL_BG_SOFT := Color(0.09, 0.106, 0.122)
const COL_PANEL := Color(0.106, 0.125, 0.145, 0.97)
const COL_PANEL_2 := Color(0.137, 0.161, 0.184, 0.97)
const COL_BORDER := Color(0.231, 0.267, 0.298)
const COL_BORDER_SOFT := Color(0.17, 0.2, 0.227)
const COL_TEXT := Color(0.925, 0.906, 0.855)
const COL_TEXT_DIM := Color(0.6, 0.64, 0.667)
const COL_SAND := Color(0.847, 0.698, 0.361)
const COL_ORANGE := Color(0.878, 0.478, 0.184)
const COL_DANGER := Color(0.851, 0.333, 0.298)
const COL_OK := Color(0.498, 0.69, 0.412)
const COL_INFO := Color(0.435, 0.659, 0.863)
const COL_ARMOR := Color(0.56, 0.75, 0.42)
const COL_FUEL := Color(0.373, 0.659, 0.827)
const COL_AMMO := Color(0.91, 0.784, 0.447)
const COL_WEAKPOINT := Color(1.0, 0.824, 0.29)

static func _make_font(weight: int) -> SystemFont:
	var f := SystemFont.new()
	f.font_names = PackedStringArray(FONT_FAMILIES)
	f.font_weight = weight
	f.allow_system_fallback = true
	f.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
	return f


static func flat_box(bg: Color, border: Color = Color(0, 0, 0, 0), border_width: int = 0, radius: int = 4, margin_h: int = 10, margin_v: int = 8) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_width)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = float(margin_h)
	sb.content_margin_right = float(margin_h)
	sb.content_margin_top = float(margin_v)
	sb.content_margin_bottom = float(margin_v)
	return sb


## 每次为当前界面新建一份主题资源；随界面节点释放，不使用静态资源缓存
## （静态缓存会在退出时留下字体/主题的 RID 泄漏提示）。
static func make_theme() -> Theme:
	var t := Theme.new()
	var regular := _make_font(400)
	var bold := _make_font(700)
	t.default_font = regular
	t.default_font_size = 16
	# 粗体 Label：通过主题类型变体提供字体，避免每个标签各建一个 SystemFont。
	t.set_type_variation("BoldLabel", "Label")
	t.set_font("font", "BoldLabel", bold)

	# 默认 Label
	t.set_color("font_color", "Label", COL_TEXT)
	t.set_font_size("font_size", "Label", 16)

	# Button
	t.set_stylebox("normal", "Button", flat_box(Color(0.165, 0.196, 0.224), COL_BORDER, 1, 4, 14, 8))
	t.set_stylebox("hover", "Button", flat_box(Color(0.2, 0.251, 0.298), COL_SAND, 1, 4, 14, 8))
	t.set_stylebox("pressed", "Button", flat_box(Color(0.239, 0.188, 0.137), COL_ORANGE, 1, 4, 14, 8))
	t.set_stylebox("disabled", "Button", flat_box(Color(0.122, 0.145, 0.161), COL_BORDER_SOFT, 1, 4, 14, 8))
	t.set_stylebox("focus", "Button", flat_box(Color(0, 0, 0, 0), COL_SAND, 2, 4, 14, 8))
	t.set_color("font_color", "Button", COL_TEXT)
	t.set_color("font_hover_color", "Button", Color(1, 1, 1))
	t.set_color("font_pressed_color", "Button", COL_SAND)
	t.set_color("font_focus_color", "Button", COL_TEXT)
	t.set_color("font_disabled_color", "Button", Color(0.42, 0.46, 0.49))
	t.set_font_size("font_size", "Button", 17)

	# LineEdit
	t.set_stylebox("normal", "LineEdit", flat_box(Color(0.078, 0.094, 0.11), COL_BORDER, 1, 3, 10, 6))
	t.set_stylebox("focus", "LineEdit", flat_box(Color(0.086, 0.106, 0.125), COL_SAND, 2, 3, 10, 6))
	t.set_stylebox("read_only", "LineEdit", flat_box(Color(0.098, 0.118, 0.137), COL_BORDER_SOFT, 1, 3, 10, 6))
	t.set_color("font_color", "LineEdit", COL_TEXT)
	t.set_color("font_placeholder_color", "LineEdit", Color(0.45, 0.49, 0.52))
	t.set_color("font_selected_color", "LineEdit", Color(1, 1, 1))
	t.set_color("caret_color", "LineEdit", COL_SAND)
	t.set_color("selection_color", "LineEdit", Color(0.878, 0.478, 0.184, 0.55))
	t.set_font_size("font_size", "LineEdit", 17)

	# PanelContainer
	t.set_stylebox("panel", "PanelContainer", flat_box(COL_PANEL, COL_BORDER, 1, 6, 14, 12))
	t.set_stylebox("panel", "Panel", flat_box(COL_PANEL, COL_BORDER, 1, 6, 0, 0))

	# ProgressBar
	t.set_stylebox("background", "ProgressBar", flat_box(Color(0.055, 0.066, 0.078), COL_BORDER_SOFT, 1, 2, 0, 0))
	t.set_stylebox("fill", "ProgressBar", flat_box(COL_ARMOR, Color(0, 0, 0, 0), 0, 2, 0, 0))
	t.set_color("font_color", "ProgressBar", COL_TEXT)
	t.set_font_size("font_size", "ProgressBar", 13)

	# ScrollContainer：无滚动条美化，保持默认；不覆盖。
	return t


static func label(text: String, size: int = 16, color: Color = COL_TEXT, bold: bool = false, align: int = HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	if bold:
		l.theme_type_variation = "BoldLabel"
	l.horizontal_alignment = align as HorizontalAlignment
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


static func button(text: String, min_width: float = 160.0, min_height: float = 44.0) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(min_width, min_height)
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	return b


static func panel(bg: Color = COL_PANEL, border: Color = COL_BORDER, margin_h: int = 14, margin_v: int = 12, radius: int = 6) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", flat_box(bg, border, 1, radius, margin_h, margin_v))
	return p


static func bar(fill_color: Color, min_width: float = 220.0, height: float = 14.0) -> ProgressBar:
	var b := ProgressBar.new()
	b.show_percentage = false
	b.min_value = 0.0
	b.max_value = 100.0
	b.value = 100.0
	b.custom_minimum_size = Vector2(min_width, height)
	b.add_theme_stylebox_override("background", flat_box(Color(0.055, 0.066, 0.078), COL_BORDER_SOFT, 1, 2, 0, 0))
	b.add_theme_stylebox_override("fill", flat_box(fill_color, Color(0, 0, 0, 0), 0, 2, 0, 0))
	b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return b


static func background(color: Color = COL_BG) -> ColorRect:
	var r := ColorRect.new()
	r.color = color
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return r


static func spacer(expand_h: bool = false, expand_v: bool = false) -> Control:
	var c := Control.new()
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if expand_h:
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if expand_v:
		c.size_flags_vertical = Control.SIZE_EXPAND_FILL
	return c
