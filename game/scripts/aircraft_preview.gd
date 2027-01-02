class_name AircraftPreview
extends SubViewportContainer
## The chosen aircraft on a turntable, seen in turn from above and from below.

const TURN_SPEED := 0.5  # rad/s
const TILT_SPEED := 0.45  # rad/s
const HIGHEST_VIEW := deg_to_rad(42.0)

var folder := ""

var _viewport := SubViewport.new()
var _eye := Camera3D.new()
var _aircraft: AircraftView
var _center := Vector3.ZERO
var _distance := 1.0
var _time := 0.0


func _init() -> void:
	stretch = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_viewport.own_world_3d = true
	_viewport.msaa_3d = Viewport.MSAA_4X
	add_child(_viewport)
	_eye.fov = 30.0
	_viewport.add_child(_eye)
	var surroundings := WorldEnvironment.new()
	surroundings.environment = Environment.new()
	surroundings.environment.background_mode = Environment.BG_COLOR
	surroundings.environment.background_color = Color(0.42, 0.56, 0.7)
	surroundings.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	surroundings.environment.ambient_light_color = Color(0.9, 0.95, 1.0)
	surroundings.environment.ambient_light_energy = 0.75
	_viewport.add_child(surroundings)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(deg_to_rad(-50.0), deg_to_rad(35.0), 0.0)
	_viewport.add_child(sun)


func show_aircraft(next_folder: String) -> void:
	if next_folder == folder:
		return
	folder = next_folder
	if _aircraft:
		_aircraft.free()
	_aircraft = AircraftView.new()
	_viewport.add_child(_aircraft)
	if _aircraft.load_from(folder) != "":
		_aircraft.free()
		_aircraft = null
		return
	var box := _aircraft.extent()
	_center = box.get_center()
	_distance = box.size.length() * 0.5 / sin(deg_to_rad(_eye.fov * 0.5)) * 0.8
	_time = 0.0
	_place_eye()


func _process(delta: float) -> void:
	if is_visible_in_tree():
		_time += delta
		_place_eye()


## Starts in front of the left wing and above it.
func _place_eye() -> void:
	var height := HIGHEST_VIEW * cos(_time * TILT_SPEED)
	var direction := Vector3(0, 0, -1).rotated(Vector3.RIGHT, height).rotated(Vector3.UP, 0.65 + _time * TURN_SPEED)
	_eye.position = _center + direction * _distance
	_eye.basis = Basis.looking_at(-direction)
