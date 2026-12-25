class_name MeshBuilder
extends RefCounted
## Collects coloured triangles for buildings, trees and small objects.

var _vertices := PackedVector3Array()
var _normals := PackedVector3Array()
var _colors := PackedColorArray()


static func vertex_color_material(two_sided := false) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.vertex_color_is_srgb = true
	material.roughness = 0.85
	if two_sided:
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
	return material


func mesh() -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = _vertices
	arrays[Mesh.ARRAY_NORMAL] = _normals
	arrays[Mesh.ARRAY_COLOR] = _colors
	var result := ArrayMesh.new()
	result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return result


func add_to(parent: Node3D) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	instance.mesh = mesh()
	instance.material_override = vertex_color_material(true)
	parent.add_child(instance)
	return instance


## Corners counter-clockwise seen from outside; flip turns the face around.
func triangle(a: Vector3, b: Vector3, c: Vector3, color: Color, flip := false) -> void:
	var normal := (b - a).cross(c - a).normalized()
	if flip:
		normal = -normal
		_corner(a, normal, color); _corner(b, normal, color); _corner(c, normal, color)
	else:
		_corner(a, normal, color); _corner(c, normal, color); _corner(b, normal, color)


func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color, flip := false) -> void:
	triangle(a, b, c, color, flip)
	triangle(a, c, d, color, flip)


func box(center: Vector3, size: Vector3, yaw: float, color: Color) -> void:
	var turn := Basis(Vector3.UP, yaw)
	var h := size / 2
	for axis in 3:
		for side: float in [-1.0, 1.0]:
			var normal := Vector3.ZERO
			normal[axis] = side
			var u := Vector3.ZERO
			u[(axis + 1) % 3] = h[(axis + 1) % 3]
			var v := Vector3.ZERO
			v[(axis + 2) % 3] = h[(axis + 2) % 3]
			var middle := normal * h[axis]
			quad(center + turn * (middle - u - v), center + turn * (middle + u - v), center + turn * (middle + u + v), center + turn * (middle - u + v), color, side < 0)


func tube(from: Vector3, to: Vector3, radius_from: float, radius_to: float, sides: int, color: Color) -> void:
	var axis := (to - from).normalized()
	var u := axis.cross(Vector3.RIGHT if absf(axis.x) < 0.9 else Vector3.UP).normalized()
	var v := axis.cross(u)
	for i in sides:
		var a := TAU * i / sides
		var b := TAU * (i + 1) / sides
		var da := u * cos(a) + v * sin(a)
		var db := u * cos(b) + v * sin(b)
		_smooth_triangle(from + da * radius_from, from + db * radius_from, to + db * radius_to, da, db, db, color)
		_smooth_triangle(from + da * radius_from, to + db * radius_to, to + da * radius_to, da, db, da, color)


func cone(base: Vector3, tip: Vector3, radius: float, sides: int, twist: float, color: Color) -> void:
	for i in sides:
		var a := twist + TAU * i / sides
		var b := twist + TAU * (i + 1) / sides
		var middle := (a + b) / 2
		var pa := base + Vector3(cos(a), 0, sin(a)) * radius
		var pb := base + Vector3(cos(b), 0, sin(b)) * radius
		var pm := base + Vector3(cos(middle), 0.12, sin(middle)) * radius * 0.72
		var up := Vector3(0, 0.6, 0)
		_shaded_triangle(tip, pm, pa, Vector3(cos(middle), 0, sin(middle)) + up, color.lightened(0.05), color.darkened(0.35))
		_shaded_triangle(tip, pb, pm, Vector3(cos(middle), 0, sin(middle)) + up, color.lightened(0.05), color.darkened(0.35))


func blob(center: Vector3, radius: float, detail: int, roughness: float, random: RandomNumberGenerator, color: Color) -> void:
	var faces := _icosahedron(detail)
	var offsets := {}
	for i in faces.size() / 3:
		var corners: Array[Vector3] = []
		for k in 3:
			var direction := faces[3 * i + k]
			var key := direction.snapped(Vector3.ONE * 0.001)
			if not offsets.has(key):
				offsets[key] = 1.0 + random.randf_range(-roughness, roughness)
			corners.append(center + direction * radius * offsets[key] * Vector3(1, 0.85, 1))
		var shade := func(p: Vector3) -> Color: return color.darkened(clampf(0.75 - p.y * 0.85, 0.0, 0.6))
		var normals: Array[Vector3] = []
		for corner in corners:
			normals.append((corner - center + (corner - Vector3(0, 0.5, 0)) * 0.6).normalized())
		_corner(corners[0], normals[0], shade.call(corners[0]))
		_corner(corners[2], normals[2], shade.call(corners[2]))
		_corner(corners[1], normals[1], shade.call(corners[1]))


func _icosahedron(detail: int) -> PackedVector3Array:
	var t := (1.0 + sqrt(5.0)) / 2.0
	var p := [Vector3(-1, t, 0), Vector3(1, t, 0), Vector3(-1, -t, 0), Vector3(1, -t, 0), Vector3(0, -1, t), Vector3(0, 1, t),
			Vector3(0, -1, -t), Vector3(0, 1, -t), Vector3(t, 0, -1), Vector3(t, 0, 1), Vector3(-t, 0, -1), Vector3(-t, 0, 1)]
	var order := [0, 11, 5, 0, 5, 1, 0, 1, 7, 0, 7, 10, 0, 10, 11, 1, 5, 9, 5, 11, 4, 11, 10, 2, 10, 7, 6, 7, 1, 8,
			3, 9, 4, 3, 4, 2, 3, 2, 6, 3, 6, 8, 3, 8, 9, 4, 9, 5, 2, 4, 11, 6, 2, 10, 8, 6, 7, 9, 8, 1]
	var faces := PackedVector3Array()
	for index: int in order:
		faces.append((p[index] as Vector3).normalized())
	for level in detail:
		var finer := PackedVector3Array()
		for i in faces.size() / 3:
			var a := faces[3 * i]
			var b := faces[3 * i + 1]
			var c := faces[3 * i + 2]
			var ab := (a + b).normalized()
			var bc := (b + c).normalized()
			var ca := (c + a).normalized()
			finer.append_array([a, ab, ca, ab, b, bc, ca, bc, c, ab, bc, ca])
		faces = finer
	return faces


func _smooth_triangle(a: Vector3, b: Vector3, c: Vector3, na: Vector3, nb: Vector3, nc: Vector3, color: Color) -> void:
	_corner(a, na, color)
	_corner(b, nb, color)
	_corner(c, nc, color)


func _shaded_triangle(tip: Vector3, b: Vector3, c: Vector3, normal: Vector3, tip_color: Color, base_color: Color) -> void:
	var n := normal.normalized()
	_corner(tip, n, tip_color)
	_corner(c, n, base_color)
	_corner(b, n, base_color)


func _corner(at: Vector3, normal: Vector3, color: Color) -> void:
	_vertices.append(at)
	_normals.append(normal)
	_colors.append(color)
