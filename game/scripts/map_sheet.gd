class_name MapSheet
extends Control
## Drawing of a map, north up: aerial photo or painted land, names, markers, pilot, aircraft with its track, scale.
## Places are given as x east and y south in metres.

const WIDTHS := [500.0, 1000.0, 2500.0, 5000.0, 10000.0]  # m from the left to the right edge; then the whole site
const MARKER_COLOR := Color(1.0, 0.45, 0.9)

var arena: Arena
var width := 2500.0
var middle := Vector2.ZERO
var pilot := Vector2.ZERO
var shows_aircraft := true
var aircraft := Vector2.ZERO
var heading := 0.0  # clockwise from north
var track := PackedVector2Array()
var selected_marker := -1

var _painted := {}  # Arena -> ImageTexture, for sites without a photo
var _painting := {}  # Arena -> task id
var _pictures := {}  # Arena -> Image, handed over by the worker


func _init() -> void:
	clip_contents = true


func _exit_tree() -> void:
	for task: int in _painting.values():
		WorkerThreadPool.wait_for_task_completion(task)
	_painting.clear()


func refresh() -> void:
	if arena and is_visible_in_tree():
		_paint_site()
		queue_redraw()


## The last one shows the whole site.
func widths() -> Array:
	var land := arena.map_size()
	var whole := maxf(land.x, land.y * size.x / maxf(size.y, 1.0))
	return WIDTHS.filter(func(value: float) -> bool: return value < whole * 0.8) + [whole]


## steps: 1 shows more land, -1 more detail.
func change_scale(steps: int) -> void:
	var choice := widths()
	width = choice[clampi(_nearest_width(choice) + steps, 0, choice.size() - 1)]


func shown_width() -> float:
	var choice := widths()
	return choice[_nearest_width(choice)]


func to_sheet(at: Vector2) -> Vector2:
	return (at - _view_middle()) * size.x / shown_width() + size / 2.0


func to_land(point: Vector2) -> Vector2:
	return (point - size / 2.0) * shown_width() / size.x + _view_middle()


## The view stays on the site as far as it can.
func _view_middle() -> Vector2:
	var view := size * shown_width() / size.x
	var free := ((arena.map_size() - view) / 2.0).max(Vector2.ZERO)
	return middle.clamp(-free, free)


func _nearest_width(choice: Array) -> int:
	var best := 0
	for i in choice.size():
		if absf(log(choice[i] / width)) < absf(log(choice[best] / width)):
			best = i
	return best


## Sites without an aerial photo get a painted map, once and in the background.
func _paint_site() -> void:
	if _painting.has(arena):
		if WorkerThreadPool.is_task_completed(_painting[arena]):
			WorkerThreadPool.wait_for_task_completion(_painting[arena])
			_painting.erase(arena)
			_painted[arena] = ImageTexture.create_from_image(_pictures[arena])
			_pictures.erase(arena)
	elif not _painted.has(arena) and arena.map_layers(width).is_empty():
		var site := arena
		_pictures[site] = null
		_painting[site] = WorkerThreadPool.add_task(func() -> void: _pictures[site] = site.paint_map())


func _draw() -> void:
	if arena == null:
		return
	var land := arena.map_size()
	var shown := shown_width()
	var magnification := size.x / shown
	var whole := Rect2(Vector2.ZERO, size)
	draw_rect(whole, Color(0.1, 0.13, 0.12, 0.85))
	var layers := arena.map_layers(shown)
	if _painted.has(arena):
		layers = [[_painted[arena], Rect2(-land / 2.0, land)]]
	for layer: Array in layers:
		var area: Rect2 = layer[1]
		var place := Rect2(to_sheet(area.position), area.size * magnification)
		if place.intersects(whole):
			draw_texture_rect(layer[0], place, false)
	_draw_names(to_sheet, 11 if shown / size.x > 24.0 else 13)
	if shows_aircraft and track.size() > 1:
		var points := PackedVector2Array()
		for at in track:
			points.append(to_sheet(at))
		draw_polyline(points, Color(0, 0, 0, 0.5), 4.0, true)
		draw_polyline(points, Color(1.0, 0.8, 0.2), 2.0, true)
	_draw_markers()
	_draw_pilot(to_sheet(pilot))
	if shows_aircraft:
		_draw_arrow(to_sheet(aircraft), heading, 11.0, Color(1.0, 0.25, 0.15))
	_draw_scale(magnification)
	draw_rect(whole, Color(1, 1, 1, 0.55), false, 2.0)


func _draw_markers() -> void:
	var font := get_theme_default_font()
	for i in arena.markers.size():
		var at := to_sheet(Vector2(arena.markers[i].at[0], arena.markers[i].at[1]))
		var corners := PackedVector2Array([at, at + Vector2(-6, -12), at + Vector2(0, -18), at + Vector2(6, -12)])
		draw_colored_polygon(corners, MARKER_COLOR)
		corners.append(at)
		draw_polyline(corners, Color.WHITE if i != selected_marker else Color(1, 0.9, 0.2), 1.5 if i != selected_marker else 3.0, true)
		var baseline := at + Vector2(9, -8)
		draw_string_outline(font, baseline, arena.markers[i].name, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, 5, Color(0, 0, 0, 0.8))
		draw_string(font, baseline, arena.markers[i].name, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 0.8, 0.97))


## Important names first; one that would cover another is left out.
func _draw_names(on_sheet: Callable, font_size: int) -> void:
	var font := get_theme_default_font()
	var taken: Array[Rect2] = [Rect2(size.x - 34, 0, 34, 40), Rect2(0, size.y - 30, 120, 30)]
	for place: Dictionary in arena.map_names:
		var at: Vector2 = on_sheet.call(Vector2(place.at[0], place.at[1]))
		var text_size := font.get_string_size(place.name, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
		var area := Rect2(at - Vector2(text_size.x / 2.0, text_size.y / 2.0), text_size)
		if place.is_landmark:
			area.position.y -= 11.0
		if not Rect2(Vector2.ZERO, size).encloses(area) or taken.any(func(other: Rect2) -> bool: return other.intersects(area)):
			continue
		taken.append(area.grow(3.0))
		if place.is_landmark:
			draw_circle(at, 3.0, Color(0, 0, 0, 0.7))
			draw_circle(at, 2.0, Color(1, 0.95, 0.7))
		var baseline := area.position + Vector2(0, font.get_ascent(font_size))
		draw_string_outline(font, baseline, place.name, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, 5, Color(0, 0, 0, 0.75))
		draw_string(font, baseline, place.name, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color(1, 0.95, 0.7) if place.is_landmark else Color.WHITE)


## Outside the map an arrow at its edge points to the pilot.
func _draw_pilot(at: Vector2) -> void:
	var inside := Rect2(Vector2.ZERO, size).grow(-9.0)
	var color := Color(0.25, 0.6, 1.0)
	if inside.has_point(at):
		draw_circle(at, 6.5, Color.WHITE, true, -1.0, true)
		draw_circle(at, 4.5, color, true, -1.0, true)
	else:
		_draw_arrow(at.clamp(inside.position, inside.end), (at - size / 2.0).angle() + PI / 2.0, 7.0, color)


func _draw_arrow(at: Vector2, clockwise: float, length: float, color: Color) -> void:
	var points := PackedVector2Array()
	for corner: Vector2 in [Vector2(0, -1), Vector2(0.72, 0.85), Vector2(0, 0.45), Vector2(-0.72, 0.85)]:
		points.append(at + (corner * length).rotated(clockwise))
	draw_colored_polygon(points, color)
	points.append(points[0])
	draw_polyline(points, Color.WHITE, 1.5, true)


func _draw_scale(magnification: float) -> void:
	var font := get_theme_default_font()
	var length := 1.0
	for step: float in [50.0, 100.0, 200.0, 500.0, 1000.0, 2000.0, 5000.0]:
		if step * magnification < 95.0:
			length = step
	var left := Vector2(10, size.y - 9)
	var right := left + Vector2(length * magnification, 0)
	for style: Array in [[Color(0, 0, 0, 0.7), 5.0], [Color.WHITE, 2.0]]:
		draw_line(left, right, style[0], style[1])
	var text := "%d m" % length if length < 1000.0 else "%d km" % (length / 1000.0)
	for part: Array in [[text, left + Vector2(0, -6)], ["N", Vector2(size.x - 21, 34)]]:
		draw_string_outline(font, part[1], part[0], HORIZONTAL_ALIGNMENT_LEFT, -1, 13, 5, Color(0, 0, 0, 0.75))
		draw_string(font, part[1], part[0], HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color.WHITE)
	_draw_arrow(Vector2(size.x - 16, 13), 0.0, 8.0, Color(0.2, 0.2, 0.2))
