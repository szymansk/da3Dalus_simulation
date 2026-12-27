class_name RacePanel
extends PanelContainer
## Contest display at the lower edge: task and time, after the flight the scores.

var _title := Label.new()
var _text := Label.new()


func _ready() -> void:
	var style := Menu.panel_style()
	style.bg_color.a = 0.6
	style.set_content_margin_all(12)
	add_theme_stylebox_override("panel", style)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var column := VBoxContainer.new()
	add_child(column)
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Menlo", "Monaco", "monospace"])
	for label: Label in [_title, _text]:
		label.add_theme_font_override("font", font)
		column.add_child(label)
	_title.add_theme_font_size_override("font_size", 24)
	_text.add_theme_font_size_override("font_size", 15)
	set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	position += Vector2(0, -24)
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BEGIN


func show_state(state: Dictionary) -> void:
	_title.text = state.title
	_text.text = state.text
	_text.visible = state.text != ""
	reset_size()
