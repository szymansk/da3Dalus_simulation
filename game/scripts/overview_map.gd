class_name OverviewMap
extends VBoxContainer
## Map in the upper right corner, north up: aircraft with its track, pilot, place names and a scale.
## M shows or hides it, + and − or the mouse wheel change the scale.

const CHOICES_FILE := "map.json"
const MAP_SIZE := Vector2(330, 250)
const TRACK_STEP := 8.0
const TRACK_LENGTH := 700
const LONGEST_JUMP := 200.0  # m between two frames: a new start, so the track begins again

var is_shown := true
var shows_markers := true  # in the landscape

var sheet := MapSheet.new()

var _scale_buttons := HBoxContainer.new()
var _switch := Button.new()


func _ready() -> void:
	var file := UserFiles.path(CHOICES_FILE)
	var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string(file)) if FileAccess.file_exists(file) else null
	if saved is Dictionary:
		is_shown = saved.get("is_shown", is_shown)
		shows_markers = saved.get("shows_markers", shows_markers)
		sheet.width = saved.get("width", sheet.width)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var header := HBoxContainer.new()
	header.alignment = BoxContainer.ALIGNMENT_END
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(header)
	header.add_child(_scale_buttons)
	_add_button(_scale_buttons, "−", func() -> void: change_scale(1))
	_add_button(_scale_buttons, "+", func() -> void: change_scale(-1))
	_add_button(header, "", toggle, _switch)
	sheet.custom_minimum_size = MAP_SIZE
	sheet.gui_input.connect(_on_input)
	add_child(sheet)
	_show_choice()


func toggle() -> void:
	is_shown = not is_shown
	_keep_choice()


func toggle_markers() -> void:
	shows_markers = not shows_markers
	_keep_choice()


## steps: 1 shows more land, -1 more detail.
func change_scale(steps: int) -> void:
	if sheet.arena and is_shown:
		sheet.change_scale(steps)
		_keep_choice()


## Place on the screen that is taken, for INAV's display.
func covered_area() -> Rect2:
	return get_global_rect() if is_visible_in_tree() and is_shown else Rect2()


func show_position(arena: Arena, pose: Transform3D, pilot: Vector3) -> void:
	var at := Vector2(pose.origin.x, pose.origin.z)
	if arena != sheet.arena or at.distance_to(sheet.aircraft) > LONGEST_JUMP:
		sheet.track.clear()
	sheet.arena = arena
	sheet.aircraft = at
	sheet.middle = at
	sheet.pilot = Vector2(pilot.x, pilot.z)
	sheet.heading = atan2(-pose.basis.z.x, pose.basis.z.z)
	if sheet.track.is_empty() or sheet.track[-1].distance_to(at) > TRACK_STEP:
		sheet.track.append(at)
		if sheet.track.size() > TRACK_LENGTH:
			sheet.track.remove_at(0)
	if is_shown:
		sheet.refresh()


func _add_button(row: Container, text: String, action: Callable, button := Button.new()) -> void:
	button.text = text
	button.focus_mode = Control.FOCUS_NONE  # the keyboard flies the aircraft
	button.add_theme_font_size_override("font_size", 14)
	button.pressed.connect(action)
	row.add_child(button)


func _on_input(event: InputEvent) -> void:
	var click := event as InputEventMouseButton
	if click and click.pressed and click.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		change_scale(-1 if click.button_index == MOUSE_BUTTON_WHEEL_UP else 1)


func _keep_choice() -> void:
	_show_choice()
	var file := FileAccess.open(UserFiles.path(CHOICES_FILE), FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify({"is_shown": is_shown, "shows_markers": shows_markers, "width": sheet.width}, "\t"))


func _show_choice() -> void:
	sheet.visible = is_shown
	_scale_buttons.visible = is_shown
	_switch.text = "Karte aus (M)" if is_shown else "Karte (M)"
	reset_size.call_deferred()
