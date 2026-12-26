class_name SettingsPanel
extends PanelContainer
## What is switched on right now: one line per setting, the active choice highlighted.

signal changed(text: String)

const ACTIVE := Color(0.18, 0.55, 0.9, 0.95)
const PENDING := Color(0.85, 0.5, 0.1, 0.95)
const INACTIVE := Color(1, 1, 1, 0.08)

var _grid := GridContainer.new()
var _shape := []  # titles and texts of what is on screen; the lines are only rebuilt when these change
var _chips := []
var _states := []


func _ready() -> void:
	var style := Menu.panel_style()
	style.bg_color.a = 0.6
	style.set_content_margin_all(9)
	add_theme_stylebox_override("panel", style)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_grid.columns = 2
	_grid.add_theme_constant_override("h_separation", 12)
	_grid.add_theme_constant_override("v_separation", 5)
	add_child(_grid)
	visibility_changed.connect(func() -> void: reset_size.call_deferred())  # nothing is laid out while hidden


## Each line: {title, choices: [[text, is_on]], is_pending, announce}. "announce" names the setting when it changes.
func show_lines(lines: Array) -> void:
	var shape := lines.map(func(line: Dictionary) -> Array: return [line.title, line.choices.map(func(choice: Array) -> String: return choice[0])])
	var states := lines.map(func(line: Dictionary) -> Array: return [line.get("is_pending", false), line.choices.map(func(choice: Array) -> bool: return choice[1])])
	var is_new := shape != _shape
	if is_new:
		_build(lines)
	elif states == _states:
		return
	else:
		for i in lines.size():
			if lines[i].has("announce") and states[i][1] != _states[i][1]:
				changed.emit(_announcement(lines[i], states[i][1], _states[i][1]))
	_shape = shape
	_states = states
	for i in lines.size():
		for j in lines[i].choices.size():
			_color(_chips[i][j], lines[i].choices[j][1], states[i][0])
	if is_new:
		reset_size()  # only now the chips have their margins


func _announcement(line: Dictionary, now: Array, before: Array) -> String:
	for i in now.size():
		if now[i] and not before[i]:
			return "%s: %s" % [line.announce, line.choices[i][0]]
	for i in now.size():
		if before[i] and not now[i]:
			return "%s: %s aus" % [line.announce, line.choices[i][0]]
	return ""


func _build(lines: Array) -> void:
	for child in _grid.get_children():
		_grid.remove_child(child)
		child.queue_free()
	_chips.clear()
	for line: Dictionary in lines:
		var title := Label.new()
		title.text = line.title
		title.add_theme_font_size_override("font_size", 14)
		title.modulate = Color(1, 1, 1, 0.75)
		_grid.add_child(title)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		_grid.add_child(row)
		var chips := []
		for choice: Array in line.choices:
			var chip := Label.new()
			chip.text = choice[0]
			chip.add_theme_font_size_override("font_size", 14)
			row.add_child(chip)
			chips.append(chip)
		_chips.append(chips)


func _color(chip: Label, is_on: bool, is_pending: bool) -> void:
	var style := StyleBoxFlat.new()
	style.bg_color = (PENDING if is_pending else ACTIVE) if is_on else INACTIVE
	style.set_corner_radius_all(4)
	style.content_margin_left = 7
	style.content_margin_right = 7
	style.content_margin_top = 1
	style.content_margin_bottom = 1
	chip.add_theme_stylebox_override("normal", style)
	chip.add_theme_color_override("font_color", Color.WHITE if is_on else Color(1, 1, 1, 0.6))
