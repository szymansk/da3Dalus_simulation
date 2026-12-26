class_name AircraftView
extends Node3D
## The aircraft on screen: loaded model, moving control surfaces, propeller and wheels.

const BLUR_FROM := 60.0  # rad/s
const RUDDER_SLOP := 0.01

var data: Dictionary
var span := 1.0
var is_broken := false

var _controls: Array[Dictionary] = []
var _propeller: Node3D
var _blades: MeshInstance3D
var _disc: MeshInstance3D
var _disc_material: ShaderMaterial
var _wheels: Array[Node3D] = []
var _model: Node3D
var _debris: Array[Debris] = []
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
	_model = model
	_cover_with_film()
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
	for part in _debris:
		part.advance(delta)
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


## Wings and tail break off in a hard impact; the fuselage keeps following the simulation.
func break_apart(arena: Arena, velocity: Vector3) -> void:
	if velocity.length() < 6.0:
		return
	for part: String in ["main_wing_right", "main_wing_left", "horizontal_tail_right", "horizontal_tail_left", "vertical_tail", "canopy", "spinner"]:
		if velocity.length() > 11.0 or part.begins_with("main_wing"):
			_break_off(part, arena, velocity * randf_range(0.2, 0.5) + Vector3(randfn(0, 1.5), randf_range(1.0, 3.5), randfn(0, 1.5)))
	if _propeller:
		_propeller.visible = false


func lose_wing(arena: Arena, side: float, velocity: Vector3) -> void:
	_break_off("main_wing_right" if side > 0 else "main_wing_left", arena, velocity + Vector3(0, 3, 0))


func _exit_tree() -> void:
	for part in _debris:
		part.queue_free()


func _break_off(prefix: String, arena: Arena, velocity: Vector3) -> void:
	var parts := _model.get_children().filter(func(node: Node) -> bool: return node.name.begins_with(prefix))
	if parts.is_empty():
		return
	is_broken = true
	var center := Vector3.ZERO
	for part: MeshInstance3D in parts:
		center += (part.global_transform * part.get_aabb().get_center()) / parts.size()
	var debris := Debris.new()
	get_parent().add_child(debris)
	debris.global_position = center
	for part: Node3D in parts:
		part.reparent(debris)
	debris.setup(arena, velocity, Vector3(randfn(0, 6), randfn(0, 6), randfn(0, 6)))
	_debris.append(debris)


## Wings and tail get a covering that lets the ribs show through.
func _cover_with_film() -> void:
	for node: Node in _model.get_children():
		var part := node as MeshInstance3D
		if part == null or not (part.name.contains("wing") or part.name.contains("tail")):
			continue
		for surface in part.mesh.get_surface_count():
			var plain := part.mesh.surface_get_material(surface) as BaseMaterial3D
			var film := ShaderMaterial.new()
			film.shader = load("res://shaders/covering_film.gdshader")
			film.set_shader_parameter("base_color", plain.albedo_color)
			film.set_shader_parameter("span_axis", Vector3.UP if part.name.contains("vertical") else Vector3.RIGHT)
			film.set_shader_parameter("rib_spacing", clampf(span / 24.0, 0.035, 0.08))
			part.set_surface_override_material(surface, film)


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
