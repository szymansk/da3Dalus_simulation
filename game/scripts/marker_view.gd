class_name MarkerView
extends Control
## Markers in the landscape: a line from the ground upwards with name and distance, always readable.

const LINE_HEIGHT := 45.0  # m

var _camera: Camera3D
var _arena: Arena
var _from := Vector3.ZERO


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## from: the aircraft, to which distances are measured.
func show_markers(camera: Camera3D, arena: Arena, from: Vector3) -> void:
	_camera = camera
	_arena = arena
	_from = from
	queue_redraw()


static func distance_text(distance: float) -> String:
	return "%.0f m" % distance if distance < 1000.0 else ("%.1f km" % (distance / 1000.0)).replace(".", ",")


func _draw() -> void:
	if _arena == null:
		return
	var font := get_theme_default_font()
	for marker: Dictionary in _arena.markers:
		var foot := Vector3(marker.at[0], _arena.height_at(marker.at[0], marker.at[1]), marker.at[1])
		var top := foot + Vector3(0, LINE_HEIGHT, 0)
		if _camera.is_position_behind(top) or _camera.is_position_behind(foot):
			continue
		var low := _camera.unproject_position(foot)
		var high := _camera.unproject_position(top)
		if high.distance_to(low) < 26.0:
			high = low - Vector2(0, 26)
		if not Rect2(Vector2.ZERO, size).grow(40.0).has_point(high):
			continue
		draw_line(low, high, Color(0, 0, 0, 0.45), 4.0, true)
		draw_line(low, high, MapSheet.MARKER_COLOR, 2.0, true)
		draw_colored_polygon(PackedVector2Array([high + Vector2(0, 7), high + Vector2(7, 0), high + Vector2(0, -7), high + Vector2(-7, 0)]), MapSheet.MARKER_COLOR)
		var text := "%s  %s" % [marker.name, distance_text(Vector2(foot.x - _from.x, foot.z - _from.z).length())]
		var at := high + Vector2(-font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x / 2.0, -13)
		draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, 5, Color(0, 0, 0, 0.75))
		draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(1, 0.88, 0.98))
