class_name YawString
extends Node3D
## A thread in front of the FPV camera, as on the canopy of a glider. It streams with the air at its place:
## straight back in clean flight, to one side while the aircraft slips.

const CHOICE_FILE := "yaw_string.json"
const SEGMENTS := 8
const LENGTH := 0.05  # m
const THICKNESS := 0.001  # m
const AHEAD := 0.1  # m from the lens to the knot
const LARGEST_DROP := 0.035  # m from the lens down to the knot
const LAG_LENGTH := 0.06  # m of air that pass until a segment has followed the one before it
const FLUTTER_DEG := 2.5
const LIMP_BELOW := 2.0  # m/s

var is_on := true
var angle_deg := 0.0  # of the air at the knot, positive: the thread streams to the right

var _angles := PackedFloat32Array()  # rad, one for each segment
var _segments: Array[MeshInstance3D] = []
var _flutter_phase := 0.0


func _ready() -> void:
	var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string(UserFiles.path(CHOICE_FILE))) if FileAccess.file_exists(UserFiles.path(CHOICE_FILE)) else null
	is_on = saved.get("is_on", true) if saved is Dictionary else true
	_angles.resize(SEGMENTS)
	visible = false
	# The straight wire shows where the thread lies in clean flight.
	var wire := _rod(LENGTH * 1.15, 0.0005, Color(0.08, 0.08, 0.09), 1)
	wire.position.z = LENGTH * 0.5
	var knot := MeshInstance3D.new()
	var ball := SphereMesh.new()
	ball.radius = THICKNESS
	ball.height = 2.0 * THICKNESS
	ball.material = _material(Color(0.08, 0.08, 0.09), 3)
	knot.mesh = ball
	add_child(knot)
	for i in SEGMENTS:
		_segments.append(_rod(LENGTH / SEGMENTS + THICKNESS, 0.5 * THICKNESS, Color(0.95, 0.07, 0.05), 2))


func toggle() -> void:
	is_on = not is_on
	var file := FileAccess.open(UserFiles.path(CHOICE_FILE), FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify({"is_on": is_on}))


## airframe: pose of the aircraft. mount: the camera, whose own turning does not move the thread.
func update(airframe: Transform3D, mount: FpvMount, telemetry: Dictionary, is_fpv: bool, delta: float) -> void:
	visible = is_on and is_fpv
	if not visible or not telemetry.has("sideslip_deg"):
		return
	var place := mount.straight_lens_pose() * Transform3D(Basis.IDENTITY, Vector3(0, -_drop(mount.values.field_of_view_deg), -AHEAD))
	global_transform = airframe * place
	if delta <= 0.0:
		return
	# Air velocity at the knot in body axes (x forward, y right, z down), turning of the aircraft included.
	var alpha := deg_to_rad(telemetry.angle_of_attack_deg)
	var beta := deg_to_rad(telemetry.sideslip_deg)
	var knot := Vector3(-place.origin.z, place.origin.x, -place.origin.y)
	var rates: Vector3 = telemetry.body_rates_deg_s * (PI / 180.0)
	var through_air: Vector3 = telemetry.airspeed * Vector3(cos(alpha) * cos(beta), sin(beta), sin(alpha) * cos(beta)) + rates.cross(knot)
	var speed := Vector2(through_air.x, through_air.y).length()
	if speed > 0.3:
		angle_deg = rad_to_deg(atan2(-through_air.y, through_air.x))
	_flutter_phase = fposmod(_flutter_phase + minf(3.0 * speed, 55.0) * delta, TAU)
	var share := 1.0 - exp(-delta * speed / LAG_LENGTH)
	var leader := deg_to_rad(angle_deg)
	for i in SEGMENTS:
		_angles[i] = lerp_angle(_angles[i], leader, share)
		leader = _angles[i]
	_lay_out(deg_to_rad(FLUTTER_DEG) * clampf(speed / LIMP_BELOW - 1.0, 0.0, 1.0))


## Free end of the thread in the world.
func tip() -> Vector3:
	return _segments[-1].global_transform * Vector3(0, 0, 0.5 * LENGTH / SEGMENTS)


func _lay_out(flutter: float) -> void:
	var at := Vector3.ZERO
	for i in SEGMENTS:
		var angle := _angles[i] + flutter * (i + 1) / SEGMENTS * sin(_flutter_phase - 0.9 * i)
		var direction := Vector3(sin(angle), 0, cos(angle))
		_segments[i].transform = Transform3D(Basis(Vector3.UP, angle), at + direction * 0.5 * LENGTH / SEGMENTS)
		at += direction * LENGTH / SEGMENTS


## Keeps the thread in the lower half of the picture for every lens.
func _drop(field_of_view_deg: float) -> float:
	var picture := get_viewport().get_visible_rect().size
	return minf(AHEAD * tan(deg_to_rad(0.5 * field_of_view_deg)) * picture.y / picture.x * 0.32, LARGEST_DROP)


## A rod along z.
func _rod(length: float, radius: float, color: Color, priority: int) -> MeshInstance3D:
	var shape := CylinderMesh.new()
	shape.top_radius = radius
	shape.bottom_radius = radius
	shape.height = length
	shape.radial_segments = 8
	shape.rings = 0
	var holder := MeshInstance3D.new()
	var turned := ArrayMesh.new()
	var tool := SurfaceTool.new()
	tool.append_from(shape, 0, Transform3D(Basis(Vector3.RIGHT, PI / 2.0), Vector3.ZERO))
	tool.commit(turned)
	holder.mesh = turned
	holder.material_override = _material(color, priority)
	add_child(holder)
	return holder


## Drawn over the aircraft, because the thread lies on it wherever the camera is mounted.
func _material(color: Color, priority: int) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.9
	material.no_depth_test = true
	material.render_priority = priority
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.emission_enabled = true  # stays readable in the shade
	material.emission = color * 0.35
	return material
