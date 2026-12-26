class_name LoadingScreen
extends CanvasLayer
## Covers the menu while a site is prepared and shows how far it is.

var _title := Label.new()
var _bar := ProgressBar.new()


func _ready() -> void:
	layer = 20
	visible = false
	var shade := ColorRect.new()  # also keeps clicks away from the menu
	shade.color = Color(0.03, 0.05, 0.08, 0.72)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(shade)
	var panel := PanelContainer.new()
	var style := Menu.panel_style()
	style.set_content_margin_all(26)
	panel.add_theme_stylebox_override("panel", style)
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 14)
	panel.add_child(column)
	_title.add_theme_font_size_override("font_size", 22)
	column.add_child(_title)
	_bar.custom_minimum_size = Vector2(460, 26)
	_bar.max_value = 1.0
	_bar.step = 0.001
	var fill := StyleBoxFlat.new()
	fill.bg_color = SettingsPanel.ACTIVE
	fill.set_corner_radius_all(4)
	_bar.add_theme_stylebox_override("fill", fill)
	column.add_child(_bar)


func begin(title: String) -> void:
	_title.text = "%s wird geladen" % title
	_bar.value = 0.0
	visible = true


## share: 0 to 1; the bar never runs backwards.
func advance(share: float) -> void:
	_bar.value = maxf(_bar.value, share)


func finish() -> void:
	visible = false
