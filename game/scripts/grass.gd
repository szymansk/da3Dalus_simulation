class_name Grass
extends MultiMeshInstance3D
## Blades of grass around the camera. The shader places them, so they cost no time on the processor.

const TUFTS := 60000
const PATCH_SIZE := 40.0
const HIGHEST_EYE := 25.0

var _material := ShaderMaterial.new()


func setup(heights: PackedFloat32Array, noise_texture: Texture2D, lawn_texture: Texture2D, cloud_shadow: Texture2D) -> void:
	var size := Arena.CELLS + 1
	var image := Image.create_from_data(size, size, false, Image.FORMAT_RF, heights.to_byte_array())
	_material.shader = load("res://shaders/grass.gdshader")
	_material.set_shader_parameter("height_map", ImageTexture.create_from_image(image))
	_material.set_shader_parameter("height_map_half", Arena.HALF)
	_material.set_shader_parameter("height_map_cell", Arena.CELL)
	_material.set_shader_parameter("noise_texture", noise_texture)
	_material.set_shader_parameter("lawn_texture", lawn_texture)
	_material.set_shader_parameter("cloud_shadow", cloud_shadow)
	_material.set_shader_parameter("runway_half_size", Vector2(Arena.RUNWAY_LENGTH, Arena.RUNWAY_WIDTH) / 2.0)
	_material.set_shader_parameter("village", Arena.VILLAGE)
	_material.set_shader_parameter("patch_size", PATCH_SIZE)
	var random := RandomNumberGenerator.new()
	random.seed = 8
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = Foliage.grass_tuft(6)
	multimesh.instance_count = TUFTS
	for i in TUFTS:
		multimesh.set_instance_transform(i, Transform3D.IDENTITY)
		multimesh.set_instance_custom_data(i, Color(random.randf(), random.randf(), random.randf(), random.randf()))
	material_override = _material
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	custom_aabb = AABB(Vector3(-Arena.HALF, -200, -Arena.HALF), Vector3(2 * Arena.HALF, 2000, 2 * Arena.HALF))


func follow(camera: Camera3D, height_above_ground: float) -> void:
	visible = height_above_ground < HIGHEST_EYE
	# Put the patch in front of the camera; what lies behind it is not seen.
	var ahead := -camera.global_basis.z * Vector3(1, 0, 1)
	_material.set_shader_parameter("eye", camera.global_position + ahead.normalized() * PATCH_SIZE * 0.36)


func set_wind(wind: Vector2) -> void:
	_material.set_shader_parameter("wind", wind)
