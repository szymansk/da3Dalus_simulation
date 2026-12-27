class_name DuneCoast
extends Arena
## Sandy island: the sea in the west, a beach, one long dune across the west wind, heath and a village behind it.
## The pilot stands on the crest at the origin.

const FOOT := Vector2(-42, 3)  # seaward foot of the dune: distance from the crest, height
const WATERLINE := -100.0
const CREST_HEIGHT := 17.0
const HAMLET := Vector2(400, 230)
const LIGHTHOUSE := Vector2(135, -330)

var _sea_material := ShaderMaterial.new()


func _init() -> void:
	super()
	title = "Düne am Meer"
	map_names = [{"name": "Dorf", "at": [HAMLET.x, HAMLET.y], "is_landmark": false}, {"name": "Leuchtturm", "at": [LIGHTHOUSE.x, LIGHTHOUSE.y], "is_landmark": true}]
	weather_preset = "Seewind"
	cell = 3.0
	far_cell = 20.0
	runway_size = Vector2.ZERO
	landing_spot = Vector3.INF
	pilot_position = Vector3(0, 0, 0)
	home_direction = Vector3(-1, 0.12, 0)
	hand_start = Vector3(-1.5, 0, 0)
	air_start = Vector3(-10, 25, 0)
	windsock_position = Vector3(5, 0, 24)
	has_sea = true
	slope_course = {"along": Vector3(0, 0, -1), "to_valley": Vector3(-1, 0, 0), "safety_distance": 4.0, "is_for_races": true}
	roughness_length = 0.0005  # wind that has crossed water and a beach
	tree_candidates = 9000
	grass_shader = "dune_grass"


func build(cloud_shadow: Texture2D) -> void:
	await super(cloud_shadow)
	_build_sea()


## Crest line of the dune, east of which the land lies.
func _crest_at(z: float) -> float:
	return 60.0 * (_rolling.get_noise_2d(300.0, z) - _rolling.get_noise_2d(300.0, 0.0)) * smoothstep(20.0, 200.0, absf(z))


func shape_height(x: float, z: float) -> float:
	var from_crest := x - _crest_at(z)
	var away := smoothstep(15.0, 70.0, Vector2(x, z).length())
	var crest := CREST_HEIGHT * (1.0 + 0.35 * _detail.get_noise_2d(z * 0.9, 40.0) * away)
	var height := 0.0
	if from_crest < WATERLINE:
		# A sand bar lies in front of the beach.
		var out := WATERLINE - from_crest
		height = maxf(-7.0, -0.022 * out) + 0.7 * exp(-pow((out - 75.0) / 18.0, 2.0))
	elif from_crest < FOOT.x:
		height = FOOT.y * pow((from_crest - WATERLINE) / (FOOT.x - WATERLINE), 1.25)
	elif from_crest < 5.0:
		height = lerpf(FOOT.y, crest, smoothstep(FOOT.x, -3.0, from_crest))
	else:
		var hollow := 5.5 + 9.0 * maxf(0.0, _detail.get_noise_2d(x * 1.6, z * 1.6) + 0.15) * (1.0 - smoothstep(180.0, 420.0, from_crest))
		hollow = lerpf(hollow, 3.2 + 2.0 * _rolling.get_noise_2d(x, z), smoothstep(150.0, 450.0, from_crest))
		height = lerpf(crest, hollow, smoothstep(5.0, 62.0, from_crest))
	if from_crest > FOOT.x:
		height += 1.4 * _detail.get_noise_2d(x * 4.0, z * 4.0) * away * smoothstep(FOOT.x, -20.0, from_crest) * (1.0 - smoothstep(300.0, 450.0, from_crest))
	# The island ends: tidal flats in the east, points in the north and south.
	var end := maxf(smoothstep(1500.0, 1900.0, x), smoothstep(1900.0, 2300.0, absf(z)))
	return lerpf(height, minf(height, -1.5), end)


func _ground_material() -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = load("res://shaders/dune.gdshader")
	material.set_shader_parameter("noise_texture", _noise)
	material.set_shader_parameter("cloud_shadow", _cloud_shadow)
	for surface: String in ["soil", "meadow"]:
		material.set_shader_parameter(surface + "_texture", surface_texture(surface))
	return material


func _map_color(height: float, slope: float) -> Color:
	if height <= 0.0:
		return super(height, slope)
	return Color(0.82, 0.74, 0.54).lerp(Color(0.42, 0.48, 0.28), smoothstep(2.5, 7.0, height) * (1.0 - smoothstep(0.35, 0.6, slope)))


func set_wind(wind: Vector3) -> void:
	super(wind)
	_sea_material.set_shader_parameter("wind_speed", Vector2(wind.x, wind.z).length())


func _build_sea() -> void:
	var size := CELLS + 1
	var bed := Image.create_from_data(size, size, false, Image.FORMAT_RF, _bed.to_byte_array())
	_sea_material.shader = load("res://shaders/sea.gdshader")
	_sea_material.set_shader_parameter("bed_map", ImageTexture.create_from_image(bed))
	_sea_material.set_shader_parameter("bed_map_half", half)
	_sea_material.set_shader_parameter("noise_texture", _noise)
	_sea_material.set_shader_parameter("cloud_shadow", _cloud_shadow)
	# Fine mesh where waves are seen from close by, large tiles out to the horizon.
	var near_west := -704.0
	var near_east := -64.0
	var near_half := 704.0
	_add_sea_tile(Rect2(near_west, -near_half, near_east - near_west, 2.0 * near_half), Vector2i(360, 220))
	var far := 21000.0
	_add_sea_tile(Rect2(-far, -near_half, far + near_west, 2.0 * near_half), Vector2i(1, 1))
	_add_sea_tile(Rect2(near_east, -near_half, far - near_east, 2.0 * near_half), Vector2i(1, 1))
	_add_sea_tile(Rect2(-far, -far, 2.0 * far, far - near_half), Vector2i(1, 1))
	_add_sea_tile(Rect2(-far, near_half, 2.0 * far, far - near_half), Vector2i(1, 1))


func _add_sea_tile(area: Rect2, cells: Vector2i) -> void:
	var plane := PlaneMesh.new()
	plane.size = area.size
	plane.subdivide_width = cells.x - 1
	plane.subdivide_depth = cells.y - 1
	var tile := MeshInstance3D.new()
	tile.mesh = plane
	tile.material_override = _sea_material
	tile.position = Vector3(area.get_center().x, 0, area.get_center().y)
	tile.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	tile.extra_cull_margin = 2.0
	add_child(tile)


func _ground(x: float, z: float) -> Vector3:
	return Vector3(x, height_at(x, z), z)


## Things on the beach and on the dune.
func _build_airfield() -> void:
	var builder := MeshBuilder.new()
	var wood := Color(0.42, 0.36, 0.29)
	# Bench of the pilots.
	var bench := _ground(6.0, -5.0)
	builder.box(bench + Vector3(0, 0.45, 0), Vector3(0.45, 0.06, 2.0), 0.0, wood)
	for z: float in [-0.8, 0.8]:
		builder.box(bench + Vector3(0, 0.1, z), Vector3(0.4, 0.7, 0.08), 0.0, wood)
	# Wooden groynes run into the sea.
	for z: float in [-420.0, -210.0, 130.0, 340.0, 560.0]:
		for i in 34:
			var x := _crest_at(z) + WATERLINE + 14.0 - i * 1.6
			builder.tube(Vector3(x, -3.0, z), Vector3(x + _random.randf_range(-0.05, 0.05), 0.95 - i * 0.012 + _random.randf_range(-0.12, 0.12), z), 0.16, 0.14, 6, Color(0.17, 0.14, 0.11))
	# Hooded beach chairs.
	var stripes := [Color(0.2, 0.35, 0.65), Color(0.75, 0.2, 0.18), Color(0.25, 0.5, 0.35)]
	for i in 26:
		var z := -190.0 + i * 8.0 + _random.randf_range(-2.0, 2.0)
		if absf(z) < 24.0:
			continue
		var x := _crest_at(z) + _random.randf_range(-62.0, -50.0)
		var yaw := PI / 2 + _random.randf_range(-0.6, 0.6)
		var at := _ground(x, z)
		var turn := Basis(Vector3.UP, yaw)
		builder.box(at + Vector3(0, 0.3, 0), Vector3(1.2, 0.6, 0.8), yaw, Color(0.93, 0.92, 0.88))
		builder.box(at + turn * Vector3(0, 0.95, 0.35), Vector3(1.2, 1.3, 0.12), yaw, stripes[i % 3])
		builder.box(at + turn * Vector3(0, 1.58, 0.0), Vector3(1.2, 0.08, 0.8), yaw, Color(0.93, 0.92, 0.88))
		for side: float in [-0.58, 0.58]:
			builder.box(at + turn * Vector3(side, 1.1, 0.1), Vector3(0.05, 1.0, 0.55), yaw, Color(0.85, 0.8, 0.68))
		_add_box_obstacle(at, Vector3(0.6, 0.8, 0.45), yaw, 0.0, "Strandkorb")
	builder.add_to(self, MeshBuilder.vertex_color_material(true))
	_build_windsock(_ground(windsock_position.x, windsock_position.z))


func _build_village() -> void:
	var builder := MeshBuilder.new()
	var thatch := [Color(0.42, 0.37, 0.3), Color(0.36, 0.32, 0.27), Color(0.47, 0.41, 0.32)]
	var walls := [Color(0.95, 0.94, 0.9), Color(0.62, 0.3, 0.24), Color(0.95, 0.94, 0.9)]
	var placed: Array[Vector2] = []
	for attempt in 400:
		var spot := HAMLET + Vector2(_random.randfn(0, 60), _random.randfn(0, 110))
		if placed.size() >= 24 or slope_at(spot.x, spot.y) > 0.14 or placed.any(func(other: Vector2) -> bool: return other.distance_to(spot) < 24.0):
			continue
		placed.append(spot)
		var width := _random.randf_range(4.0, 5.0)
		_house(builder, _ground(spot.x, spot.y), _random.randf_range(-0.25, 0.25) + PI / 2, Vector3(width, 2.7, _random.randf_range(6.5, 9.0)), width * 1.05,
				walls[_random.randi() % 3], thatch[_random.randi() % 3], "Haus")
	_lighthouse(builder, _ground(LIGHTHOUSE.x, LIGHTHOUSE.y))
	builder.add_to(self, _building_material)


func _lighthouse(builder: MeshBuilder, foot: Vector3) -> void:
	var red := Color(0.72, 0.13, 0.1)
	var white := Color(0.95, 0.95, 0.93)
	var bands := 5
	var tall := 30.0
	for i in bands:
		builder.tube(foot + Vector3(0, -1.0 if i == 0 else tall * i / bands, 0), foot + Vector3(0, tall * (i + 1) / bands, 0),
				lerpf(3.4, 2.3, float(i) / bands), lerpf(3.4, 2.3, (i + 1.0) / bands), 24, red if i % 2 == 0 else white)
	builder.tube(foot + Vector3(0, tall, 0), foot + Vector3(0, tall + 0.4, 0), 3.3, 3.3, 24, Color(0.2, 0.2, 0.22))
	builder.tube(foot + Vector3(0, tall + 0.4, 0), foot + Vector3(0, tall + 3.4, 0), 1.7, 1.7, 16, Color(0.35, 0.45, 0.5))
	builder.tube(foot + Vector3(0, tall + 3.4, 0), foot + Vector3(0, tall + 5.2, 0), 2.1, 0.1, 16, red)
	_add_box_obstacle(foot, Vector3(2.4, tall / 2 + 1.5, 2.4), 0.0, 2.0, "Leuchtturm")
	_house(builder, foot + Vector3(9, 0, 0), 0.0, Vector3(3.2, 2.7, 5.0), 2.8, white, Color(0.5, 0.19, 0.12), "Haus")


## Low pines in the lee of the dunes.
func _wants_tree(x: float, z: float, chance: float) -> bool:
	var from_crest := x - _crest_at(z)
	if from_crest < 150.0 or HAMLET.distance_to(Vector2(x, z)) < 60.0 or LIGHTHOUSE.distance_to(Vector2(x, z)) < 45.0:
		return false
	return chance < (0.8 if _forest.get_noise_2d(x * 2.0, z * 2.0) > 0.2 else 0.03)


func _tree_height(is_conifer: bool) -> float:
	return _random.randf_range(4.5, 9.0) if is_conifer else _random.randf_range(3.5, 6.5)
