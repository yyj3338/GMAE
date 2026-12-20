## cockpit_hud.gd
## 机甲第一人称战斗机风格 HUD 容器（第 2 路拥有）。
##
## 作为 CanvasLayer 挂在机甲的 CockpitCamera 下，随相机视角移动；
## 内部承载全屏 Control 面板（CockpitHudPanel），只对本地拥有者显示。

class_name CockpitHud

extends CanvasLayer

## 内部面板。
var panel: CockpitHudPanel = null


func _ready() -> void:
	layer = 20
	panel = CockpitHudPanel.new()
	panel.name = "Panel"
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(panel)


## 绑定机甲（面板数据来源）。
func set_mech(m: Mech) -> void:
	panel.mech = m


## 是否显示：仅本地拥有者且相机激活的机甲。
func is_visible_for(m: Mech) -> bool:
	return m != null and is_instance_valid(m) and m._locally_owned and m._active
