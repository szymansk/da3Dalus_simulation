class_name SlopeCourse
extends Node3D
## Speed course along the edge of a slope between Base A and Base B, with flags and a safety line.

const FLAG_HEIGHT := 3.2

var length := 100.0
var start := Vector3.ZERO  # ground where the pilot stands, in the middle of the course
var along := Vector3(0, 0, -1)  # from Base A to Base B
var to_valley := Vector3(-1, 0, 0)
var safety_distance := 4.0  # from the pilot back to the safety plane


## Where a point is: x metres from Base A towards Base B, y metres above the starting area, z metres beyond the safety plane.
func place(point: Vector3) -> Vector3:
	var from_start := point - start
	return Vector3(from_start.dot(along) + length / 2.0, from_start.y, -from_start.dot(to_valley) - safety_distance)


## As the pilot sees it, looking over the valley.
func is_base_b_on_the_right() -> bool:
	return to_valley.cross(Vector3.UP).dot(along) > 0.0


## Places of the outermost points of an aircraft.
func places_of(contacts: Array, pose: Transform3D) -> PackedVector3Array:
	var places := PackedVector3Array()
	for contact: Dictionary in contacts:
		places.append(place(pose * AircraftView.from_body(contact.position_m)))
	return places


## Foot of the flag of a base: 0 is A, 1 is B.
func base(index: int) -> Vector3:
	return start + along * length * (index - 0.5)


func build(arena: Arena, course_length: float) -> void:
	length = course_length
	along = arena.slope_course.along
	to_valley = arena.slope_course.to_valley
	safety_distance = arena.slope_course.safety_distance
	start = Vector3(arena.pilot_position.x, arena.height_at(arena.pilot_position.x, arena.pilot_position.z), arena.pilot_position.z)
	for child in get_children():
		child.free()
	var builder := MeshBuilder.new()
	for index in 2:
		var color: Color = [Color(0.9, 0.12, 0.1), Color(0.1, 0.3, 0.85)][index]
		# One flag at the edge and one at the safety line: sighting over both shows the turning plane.
		for back: float in [0.0, safety_distance]:
			var foot := _on_ground(arena, base(index) - to_valley * back)
			builder.tube(foot - Vector3(0, 0.3, 0), foot + Vector3(0, FLAG_HEIGHT, 0), 0.03, 0.03, 6, Color(0.9, 0.9, 0.88))
			builder.box(foot + Vector3(0, FLAG_HEIGHT - 0.4, 0) - to_valley * 0.6, Vector3(1.1, 0.75, 0.02), 0.0 if absf(to_valley.x) > 0.5 else PI / 2, color)
	var posts := int(length / 10.0)
	var last := Vector3.INF
	for i in posts + 1:
		var foot := _on_ground(arena, base(0) + along * length * i / posts - to_valley * safety_distance)
		builder.tube(foot - Vector3(0, 0.2, 0), foot + Vector3(0, 0.8, 0), 0.025, 0.025, 5, Color(0.95, 0.6, 0.1))
		if last.is_finite():
			builder.tube(last + Vector3(0, 0.75, 0), foot + Vector3(0, 0.75, 0), 0.015, 0.015, 4, Color(0.95, 0.2, 0.15))
		last = foot
	builder.add_to(self, MeshBuilder.vertex_color_material(true))


func _on_ground(arena: Arena, point: Vector3) -> Vector3:
	return Vector3(point.x, arena.height_at(point.x, point.z), point.z)
