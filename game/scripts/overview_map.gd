class_name OverviewMap
extends VBoxContainer
## Map in the upper right corner, north up: aircraft with its track, pilot, place names and a scale.
## M shows or hides it, + and − or the mouse wheel change the scale.

const CHOICES_FILE := "map.json"
const MAP_SIZE := Vector2(330, 250)
const WIDTHS := [500.0, 1000.0, 2500.0, 5000.0, 10000.0]  # m from the left to the right edge; then the whole site
const TRACK_STEP := 8.0
const TRACK_LENGTH := 700
const LONGEST_JUMP := 200.0  # m between two frames: a new start, so the track begins again

var is_shown := true
var width := 2500.0

var _sheet := Control.new()
var _scale_buttons := HBoxContainer.new()
var _switch := Button.new()
var _arena: Arena
var _painted := {}  # Arena -> ImageTexture, for sites without a photo
var _painting := {}  # Arena -> task id
var _pictures := {}  # Arena -> Image, handed over by the worker
var _aircraft := Vector2.ZERO  # x east, y south
var _heading := 0.0  # clockwise from north
var _pilot := Vector2.ZERO
var _track := PackedVector2Array()


func _ready() -> void:
	var file := UserFiles.path(CHOICES_FILE)
	var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string(file)) if FileAccess.file_exists(file) else null
	if saved is Dictionary:
		is_shown = saved.get("is_shown", is_shown)
		width = saved.get("width", width)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var header := HBoxContainer.new()
	header.alignment = BoxContainer.ALIGNMENT_END
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(header)
	header.add_child(_scale_buttons)
	_add_button(_scale_buttons, "−", func() -> void: change_scale(1))
	_add_button(_scale_buttons, "+", func() -> void: change_scale(-1))
	_add_button(header, "", toggle, _switch)
	_sheet.custom_minimum_size = MAP_SIZE
	_sheet.clip_contents = true
	_sheet.draw.connect(_draw_sheet)
	_sheet.gui_input.connect(_on_input)
	add_child(_sheet)
	_show_choice()


func _exit_tree() -> void:
	for task: int in _painting.values():
		WorkerThreadPool.wait_for_task_completion(task)
	_painting.clear()


func toggle() -> void:
	is_shown = not is_shown
	_keep_choice()


## steps: 1 shows more land, -1 more detail.
func change_scale(steps: int) -> void:
	if _arena == null or not is_shown:
		return
	var widths := _widths()
	width = widths[clampi(_nearest_width(widths) + steps, 0, widths.size() - 1)]
	_keep_choice()


## Place on the screen that is taken, for INAV's display.
func covered_area() -> Rect2:
	return get_global_rect() if is_visible_in_tree() and is_shown else Rect2()


func show_position(arena: Arena, pose: Transform3D, pilot: Vector3) -> void:
	var at := Vector2(pose.origin.x, pose.origin.z)
	if arena != _arena or at.distance_to(_aircraft) > LONGEST_JUMP:
		_track.clear()
	_arena = arena
	_aircraft = at
	_pilot = Vector2(pilot.x, pilot.z)
	_heading = atan2(-pose.basis.z.x, pose.basis.z.z)
	if _track.is_empty() or _track[-1].distance_to(at) > TRACK_STEP:
		_track.append(at)
		if _track.size() > TRACK_LENGTH:
			_track.remove_at(0)
	if is_shown and is_visible_in_tree():
		_paint_site()
		_sheet.queue_redraw()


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
		file.store_string(JSON.stringify({"is_shown": is_shown, "width": width}, "\t"))


func _show_choice() -> void:
	_sheet.visible = is_shown
	_scale_buttons.visible = is_shown
	_switch.text = "Karte aus (M)" if is_shown else "Karte (M)"
	reset_size.call_deferred()


## The last one shows the whole site.
func _widths() -> Array:
	var land := _arena.map_size()
	var whole := maxf(land.x, land.y * MAP_SIZE.x / MAP_SIZE.y)
	return WIDTHS.filter(func(value: float) -> bool: return value < whole * 0.8) + [whole]


func _nearest_width(widths: Array) -> int:
	var best := 0
	for i in widths.size():
		if absf(log(widths[i] / width)) < absf(log(widths[best] / width)):
			best = i
	return best


## Sites without an aerial photo get a painted map, once and in the background.
func _paint_site() -> void:
	if _painting.has(_arena):
		if WorkerThreadPool.is_task_completed(_painting[_arena]):
			WorkerThreadPool.wait_for_task_completion(_painting[_arena])
			_painting.erase(_arena)
			_painted[_arena] = ImageTexture.create_from_image(_pictures[_arena])
			_pictures.erase(_arena)
	elif not _painted.has(_arena) and _arena.map_layers(width).is_empty():
		var arena := _arena
		_pictures[arena] = null
		_painting[arena] = WorkerThreadPool.add_task(func() -> void: _pictures[arena] = arena.paint_map())


func _draw_sheet() -> void:
	if _arena == null:
		return
	var land := _arena.map_size()
	var shown: float = _widths()[_nearest_width(_widths())]
	var magnification := MAP_SIZE.x / shown
	var view := MAP_SIZE / magnification
	var free := ((land - view) / 2.0).max(Vector2.ZERO)
	var middle := _aircraft.clamp(-free, free)
	var on_sheet := func(at: Vector2) -> Vector2: return (at - middle) * magnification + MAP_SIZE / 2.0
	_sheet.draw_rect(Rect2(Vector2.ZERO, MAP_SIZE), Color(0.1, 0.13, 0.12, 0.85))
	var layers := _arena.map_layers(shown)
	if _painted.has(_arena):
		layers = [[_painted[_arena], Rect2(-land / 2.0, land)]]
	for layer: Array in layers:
		var area: Rect2 = layer[1]
		if area.intersects(Rect2(middle - view / 2.0, view)):
			_sheet.draw_texture_rect(layer[0], Rect2(on_sheet.call(area.position), area.size * magnification), false)
	_draw_names(on_sheet, 11 if shown > 8000.0 else 13)
	if _track.size() > 1:
		var points := PackedVector2Array()
		for at in _track:
			points.append(on_sheet.call(at))
		_sheet.draw_polyline(points, Color(0, 0, 0, 0.5), 4.0, true)
		_sheet.draw_polyline(points, Color(1.0, 0.8, 0.2), 2.0, true)
	_draw_pilot(on_sheet.call(_pilot))
	_draw_aircraft(on_sheet.call(_aircraft))
	_draw_scale(magnification)
	_sheet.draw_rect(Rect2(Vector2.ZERO, MAP_SIZE), Color(1, 1, 1, 0.55), false, 2.0)


## Important names first; one that would cover another is left out.
func _draw_names(on_sheet: Callable, font_size: int) -> void:
	var font := get_theme_default_font()
	var taken: Array[Rect2] = [Rect2(MAP_SIZE.x - 34, 0, 34, 40), Rect2(0, MAP_SIZE.y - 30, 120, 30)]
	for place: Dictionary in _arena.map_names:
		var at: Vector2 = on_sheet.call(Vector2(place.at[0], place.at[1]))
		var text_size := font.get_string_size(place.name, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
		var area := Rect2(at - Vector2(text_size.x / 2.0, text_size.y / 2.0), text_size)
		if place.is_landmark:
			area.position.y -= 11.0
		if not Rect2(Vector2.ZERO, MAP_SIZE).encloses(area) or taken.any(func(other: Rect2) -> bool: return other.intersects(area)):
			continue
		taken.append(area.grow(3.0))
		if place.is_landmark:
			_sheet.draw_circle(at, 3.0, Color(0, 0, 0, 0.7))
			_sheet.draw_circle(at, 2.0, Color(1, 0.95, 0.7))
		var baseline := area.position + Vector2(0, font.get_ascent(font_size))
		_sheet.draw_string_outline(font, baseline, place.name, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, 5, Color(0, 0, 0, 0.75))
		_sheet.draw_string(font, baseline, place.name, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color(1, 0.95, 0.7) if place.is_landmark else Color.WHITE)


## Outside the map an arrow at its edge points to the pilot.
func _draw_pilot(at: Vector2) -> void:
	var inside := Rect2(Vector2.ZERO, MAP_SIZE).grow(-9.0)
	var color := Color(0.25, 0.6, 1.0)
	if inside.has_point(at):
		_sheet.draw_circle(at, 6.5, Color.WHITE, true, -1.0, true)
		_sheet.draw_circle(at, 4.5, color, true, -1.0, true)
	else:
		_draw_arrow(at.clamp(inside.position, inside.end), (at - MAP_SIZE / 2.0).angle() + PI / 2.0, 7.0, color)


func _draw_aircraft(at: Vector2) -> void:
	_draw_arrow(at, _heading, 11.0, Color(1.0, 0.25, 0.15))


func _draw_arrow(at: Vector2, clockwise: float, length: float, color: Color) -> void:
	var points := PackedVector2Array()
	for corner: Vector2 in [Vector2(0, -1), Vector2(0.72, 0.85), Vector2(0, 0.45), Vector2(-0.72, 0.85)]:
		points.append(at + (corner * length).rotated(clockwise))
	_sheet.draw_colored_polygon(points, color)
	points.append(points[0])
	_sheet.draw_polyline(points, Color.WHITE, 1.5, true)


func _draw_scale(magnification: float) -> void:
	var font := get_theme_default_font()
	var length := 1.0
	for step: float in [50.0, 100.0, 200.0, 500.0, 1000.0, 2000.0, 5000.0]:
		if step * magnification < 95.0:
			length = step
	var left := Vector2(10, MAP_SIZE.y - 9)
	var right := left + Vector2(length * magnification, 0)
	for style: Array in [[Color(0, 0, 0, 0.7), 5.0], [Color.WHITE, 2.0]]:
		_sheet.draw_line(left, right, style[0], style[1])
	var text := "%d m" % length if length < 1000.0 else "%d km" % (length / 1000.0)
	for part: Array in [[text, left + Vector2(0, -6)], ["N", Vector2(MAP_SIZE.x - 21, 34)]]:
		_sheet.draw_string_outline(font, part[1], part[0], HORIZONTAL_ALIGNMENT_LEFT, -1, 13, 5, Color(0, 0, 0, 0.75))
		_sheet.draw_string(font, part[1], part[0], HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color.WHITE)
	_draw_arrow(Vector2(MAP_SIZE.x - 16, 13), 0.0, 8.0, Color(0.2, 0.2, 0.2))
