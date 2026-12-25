class_name AircraftView
extends Node3D
## The aircraft on screen: loaded model, moving control surfaces, propeller and wheels.

const BLUR_FROM := 60.0  # rad/s
const RUDDER_SLOP := 0.01

var data: Dictionary
var span := 1.0

var _controls: Array[Dictionary] = []
var _propeller: Node3D
var _blades: MeshInstance3D
var _disc: MeshInstance3D
var _disc_material: ShaderMaterial
var _wheels: Array[Node3D] = []
var _propeller_angle := 0.0


## Reads folder/aircraft.json and folder/model.glb. Returns an empty string, or what is wrong.
func load_from(folder: String) -> String:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("aircraft.json")))
	if not parsed is Dictionary:
		return "aircraft.json ist nicht lesbar"
	data = parsed
	span = data.reference.span_m
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	if document.append_from_file(ProjectSettings.globalize_path(folder.path_join("model.glb")), state) != OK:
		return "model.glb ist nicht lesbar"
	var model := document.generate_scene(state) as Node3D
	add_child(model)
	for control: Dictionary in data.controls:
		var node := model.find_child(control.node, true, false) as Node3D
		if node:
			_controls.append({"node": node, "rest": node.transform.basis, "axis": Vector3(control.axis[0], control.axis[1], control.axis[2]).normalized(), "strip": int(control.strip)})
	if data.propulsion:
		_add_propeller(data.propulsion)
	for contact: Dictionary in data.contacts:
		if contact.is_wheel:
			_add_wheel(contact)
	return ""


func update(simulator: FlightSimulator, delta: float) -> void:
	transform = simulator.get_transform()
	var deflections := simulator.get_strip_deflections()
	for control in _controls:
		control.node.transform.basis = Basis(control.axis, deg_to_rad(deflections[control.strip])) * control.rest
	if _propeller:
		var speed := simulator.get_propeller_speed()
		_propeller_angle = fposmod(_propeller_angle - speed * delta * data.propulsion.spin_sign, TAU)
		_blades.rotation.z = _propeller_angle
		var blur := smoothstep(BLUR_FROM, 3.0 * BLUR_FROM, speed)
		_blades.visible = blur < 0.95 and not (data.propulsion.folding and speed < 20.0)
		_disc.visible = blur > 0.02
		_disc_material.set_shader_parameter("strength", blur)


## Body axes (x forward, y right, z down) to model axes.
static func from_body(p: Array) -> Vector3:
	return Vector3(p[1], -p[2], -p[0])


func _add_propeller(propulsion: Dictionary) -> void:
	_propeller = Node3D.new()
	_propeller.position = from_body(propulsion.position_m)
	add_child(_propeller)
	_propeller.basis = Basis(Quaternion(Vector3(0, 0, -1), from_body(propulsion.thrust_dir).normalized()))
	var radius: float = propulsion.diameter_m / 2.0
	var builder := MeshBuilder.new()
	for side: float in [-1.0, 1.0]:
		var stations := 8
		for i in stations:
			var inner := _blade_edge(float(i) / stations, radius, side)
			var outer := _blade_edge(float(i + 1) / stations, radius, side)
			builder.quad(inner[0], outer[0], outer[1], inner[1], Color(0.08, 0.08, 0.09))
	_blades = MeshInstance3D.new()
	_blades.mesh = builder.mesh()
	_blades.material_override = MeshBuilder.vertex_color_material(true)
	_propeller.add_child(_blades)
	_disc = MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * radius * 2.0
	_disc.mesh = quad
	_disc_material = ShaderMaterial.new()
	_disc_material.shader = load("res://shaders/propeller_disc.gdshader")
	_disc.material_override = _disc_material
	_disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_propeller.add_child(_disc)


func _blade_edge(share: float, radius: float, side: float) -> Array[Vector3]:
	var chord := radius * 0.17 * (0.6 + 1.6 * share - 1.7 * share * share)
	var pitch := atan2(0.32, 0.25 + share)
	var middle := Vector3(0, side * radius * (0.05 + 0.95 * share), 0)
	var half := Vector3(cos(pitch) * side, 0, sin(pitch)) * chord / 2.0
	return [middle - half, middle + half]


func _add_wheel(contact: Dictionary) -> void:
	var foot := from_body(contact.position_m)
	var is_main := absf(foot.x) > RUDDER_SLOP or foot.z < 0
	var radius := span * (0.024 if is_main else 0.011)
	var center := foot + Vector3(0, radius, 0)
	var builder := MeshBuilder.new()
	var half_width := radius * 0.35
	builder.tube(center - Vector3(half_width, 0, 0), center + Vector3(half_width, 0, 0), radius, radius, 20, Color(0.05, 0.05, 0.05))
	for side: float in [-1.0, 1.0]:
		var rim := center + Vector3(side * half_width, 0, 0)
		builder.tube(rim, rim + Vector3(side * 0.001, 0, 0), radius, 0.0, 20, Color(0.05, 0.05, 0.05))
		builder.tube(rim + Vector3(side * 0.001, 0, 0), rim + Vector3(side * 0.003, 0, 0), radius * 0.5, 0.0, 14, Color(0.8, 0.8, 0.82))
	var steel := Color(0.55, 0.56, 0.58)
	var hub := Vector3(center.x * 0.22, 0.0, center.z + (0.0 if is_main else -0.03 * span))
	builder.tube(center, hub, span * 0.003, span * 0.003, 6, steel)
	var wheel := builder.add_to(self)
	_wheels.append(wheel)
