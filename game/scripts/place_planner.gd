class_name PlacePlanner
extends CanvasLayer
## Large map beside the menu: a click chooses the start or sets a marker, dragging moves the map.
## Start and markers of every site are kept for the next time.

signal start_chosen(at: Vector2)

enum Tool { START, MARKER }

const FILE := "places.json"
const SHEET_SIZE := Vector2(900, 670)
const CLICK_SLOP := 5.0  # pixels the mouse may move in a click
const MARKER_REACH := 16.0  # pixels

var sheet := MapSheet.new()
var tool := Tool.START

var _panel := PanelContainer.new()
var _tools: Array[Button] = []
var _hint := Label.new()
var _name := LineEdit.new()
var _delete := Button.new()
var _pressed_at := Vector2.ZERO
var _is_dragging := false


func _ready() -> void:
	layer = 6
	visible = false
	_panel.add_theme_stylebox_override("panel", Menu.panel_style())
	add_child(_panel)
	_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT)
	_panel.position += Vector2(-24, 0)
	_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 9)
	_panel.add_child(column)
	var row := HBoxContainer.new()
	column.add_child(row)
	var group := ButtonGroup.new()
	for text: String in ["Startpunkt wählen", "Markierung setzen"]:
		var button := _button(row, text, choose_tool.bind(_tools.size() as Tool))
		button.toggle_mode = true
		button.button_group = group
		_tools.append(button)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(gap)
	_button(row, "−", change_scale.bind(1)).custom_minimum_size.x = 36
	_button(row, "+", change_scale.bind(-1)).custom_minimum_size.x = 36
	_button(row, "Fertig", close)
	sheet.custom_minimum_size = SHEET_SIZE
	sheet.shows_aircraft = false
	sheet.gui_input.connect(_on_input)
	column.add_child(sheet)
	var foot := HBoxContainer.new()
	column.add_child(foot)
	_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	foot.add_child(_hint)
	_name.custom_minimum_size = Vector2(230, 0)
	_name.max_length = 30
	_name.text_changed.connect(_rename)
	_name.text_submitted.connect(func(_text: String) -> void: _name.release_focus())
	foot.add_child(_name)
	_delete.text = "Löschen"
	_delete.pressed.connect(delete_marker)
	foot.add_child(_delete)
	choose_tool(Tool.START)


func _process(_delta: float) -> void:
	if visible:
		sheet.pilot = Vector2(sheet.arena.pilot_position.x, sheet.arena.pilot_position.z)
		sheet.refresh()


func open(arena: Arena) -> void:
	show_arena(arena)
	choose_tool(Tool.START)
	sheet.width = sheet.widths()[-1]  # the whole site first
	visible = true


func show_arena(arena: Arena) -> void:
	sheet.arena = arena
	sheet.middle = Vector2.ZERO
	_select(-1)


func close() -> void:
	_name.release_focus()
	visible = false


func choose_tool(next: Tool) -> void:
	tool = next
	_tools[tool].button_pressed = true
	_select(-1)


func change_scale(steps: int) -> void:
	sheet.change_scale(steps)


## point: on the sheet.
func click(point: Vector2) -> void:
	var at := sheet.to_land(point)
	var land := sheet.arena.map_size() / 2.0 - Vector2(30, 30)
	if absf(at.x) > land.x or absf(at.y) > land.y:
		_hint.text = "Bitte innerhalb des Gebiets klicken"
		return
	if tool == Tool.START:
		if sheet.arena.is_water(at.x, at.y):
			_hint.text = "Auf dem Wasser kannst du nicht starten"
			return
		start_chosen.emit(at)
		return
	var markers: Array = sheet.arena.markers
	for i in markers.size():
		if sheet.to_sheet(Vector2(markers[i].at[0], markers[i].at[1])).distance_to(point + Vector2(0, 8)) < MARKER_REACH:
			_select(i)
			return
	markers.append({"name": _free_name(), "at": [snappedf(at.x, 0.1), snappedf(at.y, 0.1)]})
	_select(markers.size() - 1)
	save(sheet.arena)


func delete_marker() -> void:
	sheet.arena.markers.remove_at(sheet.selected_marker)
	_select(-1)
	save(sheet.arena)


func show_hint(text: String) -> void:
	_hint.text = text


static func load_for(arena: Arena) -> void:
	var saved: Dictionary = _read_file().get(arena.title, {})
	arena.markers = saved.get("markers", [])
	arena.own_start = Vector2(saved.start[0], saved.start[1]) if saved.get("start") else Vector2.INF


static func save(arena: Arena) -> void:
	var all := _read_file()
	all[arena.title] = {"markers": arena.markers, "start": [arena.own_start.x, arena.own_start.y] if arena.own_start.is_finite() else null}
	var file := FileAccess.open(UserFiles.path(FILE), FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(all, "\t"))


static func _read_file() -> Dictionary:
	var path := UserFiles.path(FILE)
	var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else null
	return saved if saved is Dictionary else {}


func _button(row: Container, text: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.pressed.connect(action)
	row.add_child(button)
	return button


func _free_name() -> String:
	var number := 1
	while sheet.arena.markers.any(func(marker: Dictionary) -> bool: return marker.name == "Markierung %d" % number):
		number += 1
	return "Markierung %d" % number


func _select(index: int) -> void:
	sheet.selected_marker = index
	_name.visible = index >= 0
	_delete.visible = index >= 0
	if index >= 0:
		_name.text = sheet.arena.markers[index].name
		_hint.text = "Name der Markierung:"
	else:
		_hint.text = "Klick setzt den Startpunkt. Ziehen verschiebt die Karte, das Mausrad zoomt." if tool == Tool.START else "Klick setzt eine Markierung oder wählt eine vorhandene zum Umbenennen und Löschen."


func _rename(text: String) -> void:
	if text.strip_edges() != "":
		sheet.arena.markers[sheet.selected_marker].name = text.strip_edges()
		save(sheet.arena)


func _on_input(event: InputEvent) -> void:
	var button := event as InputEventMouseButton
	var motion := event as InputEventMouseMotion
	if button and button.button_index == MOUSE_BUTTON_LEFT:
		if button.pressed:
			_name.release_focus()
			_pressed_at = button.position
			_is_dragging = false
		elif not _is_dragging:
			click(button.position)
	elif button and button.pressed and button.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		# The place under the mouse stays where it is.
		var under := sheet.to_land(button.position)
		change_scale(-1 if button.button_index == MOUSE_BUTTON_WHEEL_UP else 1)
		sheet.middle += under - sheet.to_land(button.position)
	elif motion and motion.button_mask & MOUSE_BUTTON_MASK_LEFT:
		_is_dragging = _is_dragging or motion.position.distance_to(_pressed_at) > CLICK_SLOP
		if _is_dragging:
			sheet.middle = sheet._view_middle() - motion.relative * sheet.shown_width() / sheet.size.x
