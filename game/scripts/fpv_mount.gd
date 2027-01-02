class_name FpvMount
extends RefCounted
## Where the FPV camera sits in an aircraft and how far its pan and tilt servos turn it.

const FILE := "fpv_cameras.json"
## name, label, unit, lowest, highest, step
const SETTINGS := [
	["forward_mm", "Drehpunkt vor dem Schwerpunkt", "mm", -600.0, 800.0, 5.0],
	["up_mm", "Drehpunkt über dem Schwerpunkt", "mm", -200.0, 400.0, 5.0],
	["right_mm", "Drehpunkt rechts der Mitte", "mm", -300.0, 300.0, 5.0],
	["lens_mm", "Linse vor dem Drehpunkt", "mm", 0.0, 80.0, 1.0],
	["uptilt_deg", "Einbauwinkel nach oben", "°", -20.0, 60.0, 1.0],
	["field_of_view_deg", "Bildwinkel waagerecht", "°", 60.0, 150.0, 1.0],
	["degrees_at_full_channel", "Drehung bei 100 % Kanal", "°", 30.0, 180.0, 5.0],
	["left_limit_deg", "Anschlag links", "°", 0.0, 180.0, 5.0],
	["right_limit_deg", "Anschlag rechts", "°", 0.0, 180.0, 5.0],
	["up_limit_deg", "Anschlag oben", "°", 0.0, 90.0, 5.0],
	["down_limit_deg", "Anschlag unten", "°", 0.0, 90.0, 5.0],
	["servo_speed_deg_s", "Servotempo", "°/s", 50.0, 1000.0, 50.0],
]

var values := {}
var pan_deg := 0.0   # to the right
var tilt_deg := 0.0  # up

var _aircraft_name := ""


## Settings saved for this aircraft, otherwise a camera just above the canopy.
func load_for(aircraft: Dictionary) -> void:
	_aircraft_name = aircraft.name
	pan_deg = 0.0
	tilt_deg = 0.0
	values = defaults(aircraft)
	var saved: Variant = _read_file().get(_aircraft_name)
	if saved is Dictionary:
		for entry: Array in SETTINGS:
			if saved.has(entry[0]):
				values[entry[0]] = clampf(float(saved[entry[0]]), entry[3], entry[4])


static func defaults(aircraft: Dictionary) -> Dictionary:
	var top := Vector2(0.0, 0.05)  # forward, up
	var nose := 0.2
	for contact: Dictionary in aircraft.contacts:
		if contact.name == "canopy":
			top = Vector2(contact.position_m[0], -contact.position_m[2])
		elif contact.name == "fuselage nose":
			nose = contact.position_m[0]
	return {
		"forward_mm": snappedf((top.x + 0.1 * (nose - top.x)) * 1000.0, 5.0), "up_mm": snappedf(top.y * 1000.0 + 30.0, 5.0), "right_mm": 0.0,
		"lens_mm": 15.0, "uptilt_deg": 0.0, "field_of_view_deg": 100.0, "degrees_at_full_channel": 90.0,
		"left_limit_deg": 90.0, "right_limit_deg": 90.0, "up_limit_deg": 45.0, "down_limit_deg": 45.0, "servo_speed_deg_s": 400.0,
	}


func save() -> void:
	var all := _read_file()
	all[_aircraft_name] = values
	var file := FileAccess.open(UserFiles.path(FILE), FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(all, "\t"))
	else:
		push_error("FPV-Kamera nicht gespeichert: %s" % error_string(FileAccess.get_open_error()))


## Turns the servos towards the wanted head position (-1..1 per channel), no farther than their stops.
func turn(head_pan: float, head_tilt: float, delta: float) -> void:
	var full: float = values.degrees_at_full_channel
	var step: float = values.servo_speed_deg_s * delta
	pan_deg = move_toward(pan_deg, clampf(head_pan * full, -values.left_limit_deg, values.right_limit_deg), step)
	tilt_deg = move_toward(tilt_deg, clampf(head_tilt * full, -values.down_limit_deg, values.up_limit_deg), step)


## Pose of the lens before pan and tilt turn it.
func straight_lens_pose() -> Transform3D:
	var base := Basis(Vector3.RIGHT, deg_to_rad(values.uptilt_deg))
	return Transform3D(base, Vector3(values.right_mm, values.up_mm, -values.forward_mm) / 1000.0 + base * Vector3(0, 0, -values.lens_mm / 1000.0))


## Pose of the lens in the model: x right, y up, z back, origin at the centre of gravity.
func lens_pose() -> Transform3D:
	var pivot := Vector3(values.right_mm, values.up_mm, -values.forward_mm) / 1000.0
	var base := Basis(Vector3.RIGHT, deg_to_rad(values.uptilt_deg))
	var head := base * Basis(Vector3.UP, deg_to_rad(-pan_deg)) * Basis(Vector3.RIGHT, deg_to_rad(tilt_deg))
	return Transform3D(head, pivot + head * Vector3(0, 0, -values.lens_mm / 1000.0))


static func _read_file() -> Dictionary:
	if not FileAccess.file_exists(UserFiles.path(FILE)):
		return {}
	var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string(UserFiles.path(FILE)))
	return saved if saved is Dictionary else {}
