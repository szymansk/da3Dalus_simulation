class_name MeshBuilder
extends RefCounted
## Collects coloured triangles for buildings, trees and small objects.

var _vertices := PackedVector3Array()
var _normals := PackedVector3Array()
var _colors := PackedColorArray()
var _uvs := PackedVector2Array()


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
	arrays[Mesh.ARRAY_TEX_UV] = _uvs
	var result := ArrayMesh.new()
	result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return result


func add_to(parent: Node3D, material: Material = null) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	instance.mesh = mesh()
	instance.material_override = material if material else vertex_color_material(true)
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


## Textured quad with one normal for all corners. right and up are half extents.
func card(center: Vector3, right: Vector3, up: Vector3, normal: Vector3, color: Color) -> void:
	var corners := [center - right - up, center + right - up, center + right + up, center - right + up]
	var uvs := [Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)]
	for index: int in [0, 2, 1, 0, 3, 2]:
		_corner(corners[index], normal, color, uvs[index])


func blade(left: Vector3, right: Vector3, tip: Vector3) -> void:
	_corner(left, Vector3.UP, Color.WHITE, Vector2(0, 0))
	_corner(right, Vector3.UP, Color.WHITE, Vector2(1, 0))
	_corner(tip, Vector3.UP, Color.WHITE, Vector2(0.5, 1))


func _smooth_triangle(a: Vector3, b: Vector3, c: Vector3, na: Vector3, nb: Vector3, nc: Vector3, color: Color) -> void:
	_corner(a, na, color)
	_corner(b, nb, color)
	_corner(c, nc, color)


func _corner(at: Vector3, normal: Vector3, color: Color, uv := Vector2.ZERO) -> void:
	_vertices.append(at)
	_normals.append(normal)
	_colors.append(color)
	_uvs.append(uv)
