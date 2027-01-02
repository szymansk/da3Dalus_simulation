class_name Arena
extends Node3D
## Flying site: grass runway, village, woods, a soaring ridge and mountains.
## World axes: x east, y up, z south. The runway runs east-west through the origin at height 0.

signal progressed(share: float)

const CELLS := 512
const CHUNK_CELLS := 64
const FAR_CELLS := 240
const OBSTACLE_CELL := 32.0
const VILLAGE := Vector2(620, 330)
const WOODLAND_CELLS := 1024
const GROUND_TEXTURES := {"meadow_texture": "meadow", "soil_texture": "soil", "forest_floor_texture": "forest_floor", "rock_texture": "rock"}
const TREE_NEAR_DISTANCE := 260.0

# What another site changes.
var title := "Modellflugplatz"
var weather_preset := "Leichter Wind"
var cell := 8.0
var far_cell := 80.0
var runway_size := Vector2(160, 14)  # east-west, north-south; zero without a runway
var pilot_position := Vector3(0, 0, 17)
var home_direction := Vector3(0, 0.12, -1)  # where the pilot looks when the head is straight
var hand_start := Vector3(-2.0, 0, -6.0)  # seen from the pilot
var air_start := Vector3(0, 80.0, -70)
var windsock_position := Vector3(26, 0, -14)
var has_sea := false  # at height 0
var water_name := "Meer"
var places := []  # start places to choose from
var markers := []  # set by the user: name, at [x, z]
var own_start := Vector2.INF  # chosen by the user on the map, x and z
var is_at_own_start := false
var slope_course := {}  # along a slope edge: along, to_valley, safety_distance, is_for_races; empty where there is none
var landing_spot := Vector3.INF  # for duration contests; none where the ground is not level
var map_names := []  # name, at [x, z], is_landmark; the important ones first
var cloud_shadow_size := 12000.0
var roughness_length := 0.05  # m, open grassland
var tree_candidates := 62000
var grass_shader := "grass"

var shows_progress := false  # building then leaves room for a picture between its steps

var half := 0.0
var heights := PackedFloat32Array()  # rows from south to north, columns from west to east; the sea counts as ground

var _bed := PackedFloat32Array()  # like heights, with the ground below the sea

var _rolling := FastNoiseLite.new()
var _detail := FastNoiseLite.new()
var _ridged := FastNoiseLite.new()
var _forest := FastNoiseLite.new()
var _random := RandomNumberGenerator.new()
var _own_places := {}  # what the site had before the user chose a start
var _obstacles := {}  # Vector2i -> Array of obstacle dictionaries
var _windsock_pole: MeshInstance3D
var _windsock: Node3D
var _windsock_cloth: MeshInstance3D
var _vegetation_materials: Array[ShaderMaterial] = []
var _noise: ImageTexture
var _ground_materials: Array[ShaderMaterial] = []
var _woodland := Image.create_empty(WOODLAND_CELLS, WOODLAND_CELLS, false, Image.FORMAT_L8)
var _cloud_shadow: Texture2D
var _building_material := ShaderMaterial.new()
var _grass := Grass.new()
var _windsock_time := 0.0


func _init() -> void:
	_random.seed = 20
	landing_spot = Vector3(0, 0, 2)
	map_names = [{"name": "Dorf", "at": [VILLAGE.x, VILLAGE.y], "is_landmark": false}, {"name": "Hang", "at": [60, -540], "is_landmark": false}]
	for setup: Array in [[_rolling, 11, 0.0011, 3], [_detail, 12, 0.006, 3], [_forest, 14, 0.0032, 2]]:
		var noise: FastNoiseLite = setup[0]
		noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		noise.seed = setup[1]
		noise.frequency = setup[2]
		noise.fractal_octaves = setup[3]
	_ridged.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_ridged.seed = 13
	_ridged.frequency = 0.00042
	_ridged.fractal_type = FastNoiseLite.FRACTAL_NONE


## Ground and wind of the flight core.
func hand_over(simulator: FlightSimulator) -> void:
	simulator.set_terrain(heights, CELLS + 1, CELLS + 1, cell, -half, -half)
	simulator.set_runway(runway_size.x / 2.0, runway_size.y / 2.0)
	simulator.set_surroundings(roughness_length, has_sea)


func _step(share: float) -> void:
	if shows_progress:
		progressed.emit(share)
		await get_tree().process_frame
		await get_tree().process_frame


## Without progress everything is done when this returns.
func build(cloud_shadow: Texture2D) -> void:
	half = cell * CELLS / 2.0
	_cloud_shadow = cloud_shadow
	_noise = _noise_texture()
	_building_material.shader = load("res://shaders/building.gdshader")
	_building_material.set_shader_parameter("noise_texture", _noise)
	_building_material.set_shader_parameter("cloud_shadow", _cloud_shadow)
	for surface: String in ["roof", "plaster"]:
		var file := "roof_tiles" if surface == "roof" else surface
		_building_material.set_shader_parameter(surface + "_texture", surface_texture(file))
		_building_material.set_shader_parameter(surface + "_normal", surface_texture(file + "_normal"))
	await _step(0.05)
	_build_heights()
	await _step(0.3)
	_build_terrain()
	await _step(0.5)
	_build_far_terrain()
	await _step(0.65)
	_build_airfield()
	_build_village()
	await _step(0.7)
	_build_trees()
	await _step(0.88)
	_grass.setup(self, _noise, _cloud_shadow)
	var woodland := ImageTexture.create_from_image(_woodland)
	for material in _ground_materials:
		material.set_shader_parameter("woodland", woodland)
	add_child(_grass)


## Picture made by textures/make_textures.py.
static func surface_texture(file: String) -> Texture2D:
	var extension := "png" if file in ["leaf_cluster", "needle_branch"] else "jpg"
	return load("res://textures/%s.%s" % [file, extension])


func shape_height(x: float, z: float) -> float:
	var field_distance := sqrt(x * x / 2.6 + z * z)
	var relief := smoothstep(110.0, 420.0, field_distance)
	var height := (_rolling.get_noise_2d(x, z) * 34.0 + 6.0 + _detail.get_noise_2d(x, z) * 5.0) * relief
	# Soaring ridge north of the field, across the common north and south winds.
	var along := (x - 60.0) / 520.0
	var across := (z + 540.0) / 135.0
	height += 62.0 * exp(-across * across) * exp(-along * along * along * along) * (1.0 + 0.25 * _detail.get_noise_2d(x * 0.6, 77.0))
	return height + _mountains(x, z)


## High in the north, lower elsewhere.
func _mountains(x: float, z: float) -> float:
	var north := smoothstep(1050.0, 3300.0, -z + absf(x) * 0.25)
	var around := smoothstep(1700.0, 6000.0, sqrt(x * x + z * z)) * 0.45
	var mountain := maxf(north, around)
	return mountain * (40.0 + 980.0 * _mountain_shape(x, z)) if mountain > 0.0 else 0.0


## Rounded ridges that carry smaller ridges; valleys stay smooth. Range 0 to about 1.
func _mountain_shape(x: float, z: float) -> float:
	var sum := 0.0
	var share := 0.55
	var weight := 1.0
	var zoom := 1.0
	for octave in 5:
		var noise := _ridged.get_noise_2d(x * zoom + 900.0 * octave, z * zoom)
		var ridge := 1.0 - sqrt(noise * noise + 0.012)
		sum += (ridge * ridge if octave > 0 else ridge) * share * weight
		weight = clampf(ridge * ridge * 1.2, 0.0, 1.0)
		share *= 0.42
		zoom *= 2.1
	return sum


func height_at(x: float, z: float) -> float:
	var row := clampf((-z + half) / cell, 0.0, CELLS - 0.001)
	var column := clampf((x + half) / cell, 0.0, CELLS - 0.001)
	var r := int(row)
	var c := int(column)
	var fr := row - r
	var fc := column - c
	var width := CELLS + 1
	var south := lerpf(heights[r * width + c], heights[r * width + c + 1], fc)
	var north := lerpf(heights[(r + 1) * width + c], heights[(r + 1) * width + c + 1], fc)
	return lerpf(south, north, fr)


func is_water(x: float, z: float) -> bool:
	return has_sea and height_at(x, z) <= 0.01


func is_in_water(at: Vector3) -> bool:
	return is_water(at.x, at.z) and at.y < height_at(at.x, at.z) + 0.05


func choose_place(_index: int) -> void:
	if is_at_own_start:
		is_at_own_start = false
		for property: String in _own_places:
			set(property, _own_places[property])


## Start at the place the user chose, or at the nearest one with room for the pilot.
func use_own_start() -> void:
	if not is_at_own_start:
		_own_places = {"pilot_position": pilot_position, "hand_start": hand_start, "air_start": air_start}
	is_at_own_start = true
	var at := free_spot(own_start)
	pilot_position = Vector3(at.x, 0, at.y)
	hand_start = Vector3(-1.5, 0, 0)
	air_start = pilot_position + Vector3(0, 90.0, 0)


## Nearest place within 80 m without trees, buildings or water; the place itself if there is none.
func free_spot(at: Vector2) -> Vector2:
	for ring in range(0, 81, 4):
		for i in maxi(1, ring):
			var spot := at + Vector2(ring, 0).rotated(i * TAU / maxi(1, ring))
			if is_free(spot):
				return spot
	return at


func is_free(spot: Vector2) -> bool:
	for i in 9:
		var x := spot.x + (3.0 * cos(i * TAU / 8) if i < 8 else 0.0)
		var z := spot.y + (3.0 * sin(i * TAU / 8) if i < 8 else 0.0)
		for height: float in [1.0, 4.0, 8.0]:
			if is_water(x, z) or obstacle_at(Vector3(x, height_at(x, z) + height, z)) != "":
				return false
	return true


func place_titles() -> Array:
	return places.map(func(place: Dictionary) -> String: return place.title) if not places.is_empty() else [title]


## East-west and north-south, around the origin.
func map_size() -> Vector2:
	return Vector2(half, half) * 2.0


## Photos for the overview map: [texture, area with x east and y south]. Without any the map is painted.
func map_layers(_width: float) -> Array:
	return []


## Overview map from the heights, north up. Runs on a worker thread.
func paint_map() -> Image:
	var picture := Image.create_empty(CELLS, CELLS, false, Image.FORMAT_RGB8)
	var nodes := CELLS + 1
	var woods_per_cell := WOODLAND_CELLS / CELLS
	for y in CELLS:
		var row := CELLS - 1 - y
		for x in CELLS:
			var i := row * nodes + x
			var slope := Vector2(_bed[i + 1] - _bed[i], _bed[i] - _bed[i + nodes]) / cell  # to the east and south
			var color := _map_color(_bed[i], slope.length())
			color = color.lerp(Color(0.13, 0.25, 0.1), 0.85 * _woodland.get_pixel(x * woods_per_cell, y * woods_per_cell).r)
			if not has_sea or _bed[i] > 0.0:
				color *= clampf(1.0 + 0.9 * (slope.x + slope.y), 0.45, 1.5)  # light from the north-west
			picture.set_pixel(x, y, color)
	var middle := Vector2(CELLS, CELLS) / 2.0
	picture.fill_rect(Rect2i(Vector2i(middle - runway_size / 2.0 / cell), Vector2i((runway_size / cell).ceil())), Color(0.62, 0.72, 0.4))
	for cell_obstacles: Array in _obstacles.values():
		for obstacle: Dictionary in cell_obstacles:
			if obstacle.kind == "box" and obstacle.half.x > 2.0:
				var spread := maxf(obstacle.half.x, obstacle.half.z) / cell
				var corner := Vector2(obstacle.position.x, obstacle.position.z) / cell + middle - Vector2(spread, spread)
				picture.fill_rect(Rect2i(Vector2i(corner), Vector2i.ONE * ceili(spread * 2.0)), Color(0.6, 0.3, 0.22))
	return picture


func _map_color(height: float, slope: float) -> Color:
	if has_sea and height <= 0.0:
		return Color(0.3, 0.55, 0.62).lerp(Color(0.1, 0.28, 0.42), clampf(-height / 6.0, 0.0, 1.0))
	return Color(0.36, 0.48, 0.2).lerp(Color(0.5, 0.47, 0.42), smoothstep(0.55, 0.9, slope))


func slope_at(x: float, z: float) -> float:
	return Vector2(height_at(x + 6, z) - height_at(x - 6, z), height_at(x, z + 6) - height_at(x, z - 6)).length() / 12.0


## Name of the obstacle at a point, or an empty string.
func obstacle_at(point: Vector3) -> String:
	var key := Vector2i(floori(point.x / OBSTACLE_CELL), floori(point.z / OBSTACLE_CELL))
	for obstacle: Dictionary in _obstacles.get(key, []):
		var local: Vector3 = point - obstacle.position
		if obstacle.kind == "tree":
			var height: float = obstacle.height
			if local.y < 0 or local.y > height:
				continue
			var share := local.y / height
			var radius := 0.03 * height
			if obstacle.conifer:
				if share > 0.12:
					radius = obstacle.radius * (1.0 - share) + 0.1
			elif share > 0.3:
				var bulge := (share - 0.65) / 0.36
				radius = obstacle.radius * sqrt(maxf(0.0, 1.0 - bulge * bulge))
			if Vector2(local.x, local.z).length() < radius:
				return "Baum"
		else:
			var turned := local.rotated(Vector3.UP, -obstacle.yaw)
			var half: Vector3 = obstacle.half
			var top: float = 2.0 * half.y
			if obstacle.roof > 0.0:
				top += obstacle.roof * clampf(1.0 - absf(turned.x) / half.x, 0.0, 1.0)
			if absf(turned.x) < half.x and absf(turned.z) < half.z and turned.y > -1.0 and turned.y < top:
				return obstacle.label
	return ""


func set_wind(wind: Vector3) -> void:
	_grass.set_wind(Vector2(wind.x, wind.z))
	for material in _vegetation_materials:
		material.set_shader_parameter("wind", Vector2(wind.x, wind.z))


func follow_camera(camera: Camera3D) -> void:
	var eye := camera.global_position
	_grass.follow(camera, eye.y - height_at(eye.x, eye.z))


func update_windsock(wind: Vector3, delta: float) -> void:
	var speed := Vector2(wind.x, wind.z).length()
	if speed > 0.05:
		var target := atan2(wind.x, wind.z)
		_windsock.rotation.y = lerp_angle(_windsock.rotation.y, target, 1.0 - exp(-delta * 2.0))
	_windsock_time += delta * (1.0 + speed)
	# A windsock hangs in calm air and stands straight at about 8 m/s.
	var lift := clampf(speed / 8.0, 0.0, 1.0)
	_windsock_cloth.rotation.x = (1.0 - lift) * deg_to_rad(78) + 0.05 * lift * sin(_windsock_time * 3.0)


func _build_heights() -> void:
	var width := CELLS + 1
	_bed.resize(width * width)
	for row in width:
		var z := half - row * cell
		for column in width:
			_bed[row * width + column] = shape_height(-half + column * cell, z)
	heights = _bed.duplicate()
	if has_sea:
		for i in heights.size():
			heights[i] = maxf(heights[i], 0.0)


func _grid_mesh(columns: int, rows: int, vertex_at: Callable, normal_at: Callable) -> ArrayMesh:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()
	for r in rows + 1:
		for c in columns + 1:
			vertices.append(vertex_at.call(c, r))
			normals.append(normal_at.call(c, r))
	for r in rows:
		for c in columns:
			var i := r * (columns + 1) + c
			indices.append_array([i, i + columns + 1, i + 1, i + 1, i + columns + 1, i + columns + 2])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _ground_material() -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = load("res://shaders/terrain.gdshader")
	material.set_shader_parameter("runway_half_size", runway_size / 2.0)
	material.set_shader_parameter("noise_texture", _noise)
	material.set_shader_parameter("cloud_shadow", _cloud_shadow)
	material.set_shader_parameter("village", VILLAGE)
	for parameter: String in GROUND_TEXTURES:
		material.set_shader_parameter(parameter, surface_texture(GROUND_TEXTURES[parameter]))
	material.set_shader_parameter("rock_normal", surface_texture("rock_normal"))
	material.set_shader_parameter("woodland_size", 2.0 * half)
	return material


func _build_terrain() -> void:
	var material := _ground_material()
	_ground_materials.append(material)
	var width := CELLS + 1
	for chunk_row in range(0, CELLS, CHUNK_CELLS):
		for chunk_column in range(0, CELLS, CHUNK_CELLS):
			var vertex := func(c: int, r: int) -> Vector3:
				var column := chunk_column + c
				var row := chunk_row + r
				return Vector3(-half + column * cell, _bed[row * width + column], half - row * cell)
			var normal := func(c: int, r: int) -> Vector3:
				var column := chunk_column + c
				var row := chunk_row + r
				var east := _bed[row * width + mini(column + 1, CELLS)] - _bed[row * width + maxi(column - 1, 0)]
				var north := _bed[mini(row + 1, CELLS) * width + column] - _bed[maxi(row - 1, 0) * width + column]
				return Vector3(-east, 2.0 * cell, north).normalized()
			var instance := MeshInstance3D.new()
			instance.mesh = _grid_mesh(CHUNK_CELLS, CHUNK_CELLS, vertex, normal)
			instance.material_override = material
			add_child(instance)


func _build_far_terrain() -> void:
	var far_half := far_cell * FAR_CELLS / 2.0
	var far_height := func(x: float, z: float) -> float:
		var height := shape_height(x, z)
		return height - far_cell * 1.1 if maxf(absf(x), absf(z)) < half - far_cell else height - far_cell * 0.0375
	var vertex := func(c: int, r: int) -> Vector3:
		var x := -far_half + c * far_cell
		var z := far_half - r * far_cell
		return Vector3(x, far_height.call(x, z), z)
	var normal := func(c: int, r: int) -> Vector3:
		var x := -far_half + c * far_cell
		var z := far_half - r * far_cell
		var step := far_cell * 0.6
		return Vector3(shape_height(x - step, z) - shape_height(x + step, z), 2.0 * step, shape_height(x, z - step) - shape_height(x, z + step)).normalized()
	var instance := MeshInstance3D.new()
	instance.mesh = _grid_mesh(FAR_CELLS, FAR_CELLS, vertex, normal)
	var material: ShaderMaterial = (get_child(0) as MeshInstance3D).material_override.duplicate()
	material.set_shader_parameter("far_woods", 1.0)
	_ground_materials.append(material)
	instance.material_override = material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)


func _noise_texture() -> ImageTexture:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.02
	noise.fractal_octaves = 5
	var image := noise.get_seamless_image(512, 512)
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)


func _build_airfield() -> void:
	var builder := MeshBuilder.new()
	var wood := Color(0.42, 0.29, 0.18)
	# Club hut, bench, safety fence and model stands south of the runway.
	_house(builder, Vector3(-34, 0, 42), 0.0, Vector3(4.0, 2.6, 7.0), 1.7, Color(0.45, 0.3, 0.18), Color(0.25, 0.27, 0.3), "Vereinsheim")
	for i in 21:
		var x := -40.0 + i * 4.0
		builder.box(Vector3(x, 0.5, 12.5), Vector3(0.08, 1.0, 0.08), 0.0, wood)
		if i < 20:
			builder.box(Vector3(x + 2.0, 0.85, 12.5), Vector3(4.0, 0.06, 0.04), 0.0, wood)
	for x: float in [-14.0, 12.0]:
		builder.box(Vector3(x, 0.45, 24), Vector3(2.0, 0.06, 0.45), 0.0, wood)
		builder.box(Vector3(x - 0.8, 0.21, 24), Vector3(0.08, 0.42, 0.4), 0.0, wood)
		builder.box(Vector3(x + 0.8, 0.21, 24), Vector3(0.08, 0.42, 0.4), 0.0, wood)
	for x: float in [-runway_size.x / 2, -40.0, 0.0, 40.0, runway_size.x / 2]:
		for z: float in [-runway_size.y / 2, runway_size.y / 2]:
			builder.box(Vector3(x, 0.02, z), Vector3(1.2, 0.05, 0.25), 0.0, Color(0.92, 0.92, 0.9))
	# Cars of the club members.
	for car: Array in [[-24.0, Color(0.6, 0.08, 0.07)], [-19.5, Color(0.75, 0.77, 0.8)], [-15.0, Color(0.1, 0.2, 0.42)]]:
		var x: float = car[0]
		builder.box(Vector3(x, 0.62, 48), Vector3(1.8, 0.75, 4.3), 0.0, car[1])
		builder.box(Vector3(x, 1.22, 48.2), Vector3(1.55, 0.55, 2.3), 0.0, Color(0.08, 0.1, 0.13))
		for corner: Vector2 in [Vector2(-0.8, -1.3), Vector2(0.8, -1.3), Vector2(-0.8, 1.3), Vector2(0.8, 1.3)]:
			builder.box(Vector3(x + corner.x, 0.3, 48 + corner.y), Vector3(0.22, 0.6, 0.6), 0.0, Color(0.03, 0.03, 0.03))
		_add_box_obstacle(Vector3(x, 0, 48), Vector3(0.9, 0.75, 2.15), 0.0, 0.0, "Auto")
	builder.add_to(self, _building_material)
	_build_windsock(windsock_position)


func _build_windsock(at: Vector3) -> void:
	var pole := MeshInstance3D.new()
	var cylinder := CylinderMesh.new()
	cylinder.top_radius = 0.03
	cylinder.bottom_radius = 0.05
	cylinder.height = 5.0
	pole.mesh = cylinder
	pole.position = at + Vector3(0, 2.5, 0)
	var steel := StandardMaterial3D.new()
	steel.albedo_color = Color(0.8, 0.8, 0.82)
	pole.material_override = steel
	add_child(pole)
	_windsock_pole = pole
	_add_box_obstacle(at, Vector3(0.08, 2.5, 0.08), 0.0, 0.0, "Windsackmast")
	_windsock = Node3D.new()
	_windsock.position = at + Vector3(0, 4.95, 0)
	add_child(_windsock)
	_windsock_cloth = MeshInstance3D.new()
	var builder := MeshBuilder.new()
	var segments := 5
	var length := 2.0
	for i in segments:
		var color := Color(0.95, 0.3, 0.05) if i % 2 == 0 else Color(0.95, 0.95, 0.95)
		builder.tube(Vector3(0, 0, length * i / segments), Vector3(0, 0, length * (i + 1) / segments),
				lerpf(0.24, 0.12, float(i) / segments), lerpf(0.24, 0.12, float(i + 1) / segments), 12, color)
	_windsock_cloth.mesh = builder.mesh()
	_windsock_cloth.material_override = MeshBuilder.vertex_color_material(true)
	_windsock.add_child(_windsock_cloth)


func _build_village() -> void:
	var builder := MeshBuilder.new()
	var walls := [Color(0.93, 0.9, 0.82), Color(0.9, 0.82, 0.66), Color(0.84, 0.86, 0.86), Color(0.82, 0.66, 0.55)]
	var roofs := [Color(0.5, 0.19, 0.12), Color(0.42, 0.17, 0.12), Color(0.24, 0.22, 0.23)]
	var placed: Array[Vector2] = []
	_church(builder, VILLAGE)
	placed.append(VILLAGE)
	var attempts := 0
	while placed.size() < 46 and attempts < 2000:
		attempts += 1
		var spot := VILLAGE + Vector2(_random.randfn(0, 95), _random.randfn(0, 70))
		var is_free := absf(spot.y - VILLAGE.y - 14.0 * sin(spot.x * 0.02)) > 11.0
		for other in placed:
			is_free = is_free and other.distance_to(spot) > (30.0 if other == VILLAGE else 21.0)
		if not is_free or slope_at(spot.x, spot.y) > 0.16:
			continue
		placed.append(spot)
		var size := Vector3(_random.randf_range(4.0, 5.5), _random.randf_range(3.0, 5.6), _random.randf_range(5.0, 8.0))
		var yaw := _random.randf_range(-0.2, 0.2) + (PI / 2 if _random.randf() < 0.5 else 0.0)
		_house(builder, Vector3(spot.x, height_at(spot.x, spot.y), spot.y), yaw, size, size.x * _random.randf_range(0.7, 1.0),
				walls[_random.randi() % walls.size()], roofs[_random.randi() % roofs.size()], "Haus")
	# Farms closer to the field.
	for farm: Array in [[Vector2(-330, 210), 0.3], [Vector2(-380, 175), 1.4], [Vector2(330, -260), -0.4]]:
		var spot: Vector2 = farm[0]
		_house(builder, Vector3(spot.x, height_at(spot.x, spot.y), spot.y), farm[1], Vector3(6.5, 5.0, 12.0), 4.5, Color(0.5, 0.33, 0.22), roofs[0], "Scheune")
	builder.add_to(self, _building_material)


## half_size: half width across the ridge, wall height, half length along the ridge.
func _house(builder: MeshBuilder, base: Vector3, yaw: float, half_size: Vector3, roof_height: float, wall: Color, roof: Color, label: String) -> void:
	var turn := Basis(Vector3.UP, yaw)
	var w := half_size.x
	var h := half_size.y
	var l := half_size.z
	builder.box(base + Vector3(0, h / 2 - 0.75, 0), Vector3(2 * w, h + 1.5, 2 * l), yaw, wall)
	var over := 0.5
	var drop := roof_height * over / w
	for side: float in [-1.0, 1.0]:
		var eave := side * (w + over)
		var a := base + turn * Vector3(eave, h - drop, -l - over)
		var b := base + turn * Vector3(eave, h - drop, l + over)
		var c := base + turn * Vector3(0, h + roof_height, l + over)
		var d := base + turn * Vector3(0, h + roof_height, -l - over)
		var lift := Vector3(0, 0.18, 0)
		builder.quad(a + lift, b + lift, c + lift, d + lift, roof, side < 0)
		builder.quad(a, b, c, d, roof.darkened(0.5), side > 0)
		builder.quad(a, b, b + lift, a + lift, roof.darkened(0.3), side < 0)
		builder.triangle(base + turn * Vector3(-w, h, side * l), base + turn * Vector3(w, h, side * l), base + turn * Vector3(0, h + roof_height, side * l), wall, side > 0)
	var glass := Color(0.12, 0.16, 0.2)
	var frame := Color(0.95, 0.95, 0.93)
	var floors := maxi(1, int(h / 2.6))
	for floor_index in floors:
		var y := 1.5 + floor_index * 2.7
		var count := int(l / 1.7)
		for i in count:
			var along := (i + 0.5) / count * 2.0 * l - l
			for side: float in [-1.0, 1.0]:
				builder.box(base + turn * Vector3(side * w, y, along), Vector3(0.1, 1.35, 1.15), yaw, frame)
				builder.box(base + turn * Vector3(side * (w + 0.02), y, along), Vector3(0.12, 1.15, 0.95), yaw, glass)
	for side: float in [-1.0, 1.0]:
		builder.box(base + turn * Vector3(0, 1.0, side * l), Vector3(1.0, 2.0, 0.12), yaw, Color(0.3, 0.2, 0.13))
	builder.box(base + turn * Vector3(w * 0.4, h + roof_height * 0.85, l * 0.4), Vector3(0.6, 1.7, 0.6), yaw, Color(0.45, 0.25, 0.2))
	_add_box_obstacle(base, Vector3(w, h / 2, l), yaw, roof_height, label)


func _church(builder: MeshBuilder, spot: Vector2) -> void:
	var base := Vector3(spot.x, height_at(spot.x, spot.y), spot.y)
	var plaster := Color(0.95, 0.94, 0.9)
	_house(builder, base, PI / 2, Vector3(5, 7, 11), 5.5, plaster, Color(0.36, 0.17, 0.13), "Kirche")
	var tower := base + Vector3(-13, 0, 0)
	builder.box(tower + Vector3(0, 9, 0), Vector3(5, 20, 5), 0, plaster)
	var tip := tower + Vector3(0, 31, 0)
	for i in 4:
		var a := tower + Vector3(0, 19, 0) + Vector3(3, 0, 3).rotated(Vector3.UP, i * PI / 2)
		var b := tower + Vector3(0, 19, 0) + Vector3(3, 0, 3).rotated(Vector3.UP, (i + 1) * PI / 2)
		builder.triangle(a, b, tip, Color(0.2, 0.32, 0.29), true)
	_add_box_obstacle(tower, Vector3(2.5, 9.5, 2.5), 0.0, 12.0, "Kirchturm")


func _add_box_obstacle(at: Vector3, half: Vector3, yaw: float, roof: float, label: String) -> void:
	_add_obstacle({"kind": "box", "position": at, "half": half, "yaw": yaw, "roof": roof, "label": label}, maxf(half.x, half.z) * 1.5)


func _add_obstacle(obstacle: Dictionary, reach: float) -> void:
	var at: Vector3 = obstacle.position
	for i in range(floori((at.x - reach) / OBSTACLE_CELL), floori((at.x + reach) / OBSTACLE_CELL) + 1):
		for j in range(floori((at.z - reach) / OBSTACLE_CELL), floori((at.z + reach) / OBSTACLE_CELL) + 1):
			_obstacles.get_or_add(Vector2i(i, j), []).append(obstacle)


## Leaves and needles collect under a tree; a group of trees covers the ground completely.
func _cover_with_litter(x: float, z: float) -> void:
	var pixel := 2.0 * half / WOODLAND_CELLS
	var center := Vector2i(int((x + half) / pixel), int((z + half) / pixel))
	for row in range(maxi(center.y - 2, 0), mini(center.y + 3, WOODLAND_CELLS)):
		for column in range(maxi(center.x - 2, 0), mini(center.x + 3, WOODLAND_CELLS)):
			var share := maxf(0.0, 1.0 - Vector2(column - center.x, row - center.y).length() / 2.5)
			_woodland.set_pixel(column, row, Color.WHITE * minf(1.0, _woodland.get_pixel(column, row).r + 0.6 * share))


## chance: random number from 0 to 1 that belongs to the place.
func _wants_tree(x: float, z: float, chance: float) -> bool:
	var field_distance := sqrt(x * x / 2.2 + z * z)
	var wood := _forest.get_noise_2d(x, z)
	var is_hedge := absf(fposmod(x + 0.3 * z, 310.0) - 155.0) < 3.0 and wood > -0.25
	if field_distance < 125.0:
		return false
	var keep := chance < 0.9 if wood > 0.16 and field_distance > 190.0 else (is_hedge and chance < 0.9) or chance < 0.012
	if VILLAGE.distance_to(Vector2(x, z)) < 190.0:
		keep = chance < 0.035
	return keep


func _tree_height(is_conifer: bool) -> float:
	return _random.randf_range(9.0, 19.0) if is_conifer else _random.randf_range(7.0, 15.0)


func _build_trees() -> void:
	var near_meshes := [Foliage.leaf_tree(190, 0.085, 1), Foliage.conifer(110, 0.55, 2)]
	var far_meshes := [Foliage.leaf_tree(34, 0.17, 1), Foliage.conifer(26, 0.8, 2)]
	for file: String in ["leaf_cluster", "needle_branch"]:
		var material := ShaderMaterial.new()
		material.shader = load("res://shaders/tree.gdshader")
		material.set_shader_parameter("foliage", surface_texture(file))
		material.set_shader_parameter("bark", surface_texture("bark"))
		material.set_shader_parameter("cloud_shadow", _cloud_shadow)
		_vegetation_materials.append(material)
	var chunks := {}  # [chunk, kind] -> Array of transforms
	for i in tree_candidates:
		var x := _random.randf_range(-half + 5, half - 5)
		var z := _random.randf_range(-half + 5, half - 5)
		var chance := _random.randf()
		var keep := _wants_tree(x, z, chance)
		var height := height_at(x, z)
		var slope := slope_at(x, z)
		if not keep or slope > 0.85 or height > 420.0 or obstacle_at(Vector3(x, height + 1.0, z)) != "":
			continue
		var is_conifer := _random.randf() < clampf(0.25 + height / 260.0 + _detail.get_noise_2d(x * 0.4, z * 0.4), 0.05, 1.0)
		var size := _tree_height(is_conifer)
		var spread := size * _random.randf_range(0.9, 1.15)
		var at := Vector3(x, height - 0.2, z)
		var pose := Transform3D(Basis(Vector3.UP, _random.randf() * TAU).scaled(Vector3(spread, size, spread)), at)
		var key := Vector3i(floori(x / 256.0), floori(z / 256.0), int(is_conifer))
		chunks.get_or_add(key, []).append(pose)
		_cover_with_litter(x, z)
		_add_obstacle({"kind": "tree", "position": at, "height": size, "radius": spread * (0.2 if is_conifer else 0.36), "conifer": is_conifer}, spread * 0.4)
	for key: Vector3i in chunks:
		var origin := Vector3((key.x + 0.5) * 256.0, 0, (key.y + 0.5) * 256.0)
		for level in 2:
			var multimesh := MultiMesh.new()
			multimesh.transform_format = MultiMesh.TRANSFORM_3D
			multimesh.use_custom_data = true
			multimesh.mesh = (near_meshes if level == 0 else far_meshes)[key.z]
			var poses: Array = chunks[key]
			multimesh.instance_count = poses.size()
			for i in poses.size():
				var pose: Transform3D = poses[i]
				pose.origin -= origin
				multimesh.set_instance_transform(i, pose)
				multimesh.set_instance_custom_data(i, Color(fposmod(pose.origin.x * 0.731, 1.0), fposmod(pose.origin.z * 0.517, 1.0), 0, 0))
			var instance := MultiMeshInstance3D.new()
			instance.multimesh = multimesh
			instance.material_override = _vegetation_materials[key.z]
			instance.position = origin
			if level == 0:
				instance.visibility_range_end = TREE_NEAR_DISTANCE + 180.0
			else:
				instance.visibility_range_begin = TREE_NEAR_DISTANCE + 180.0
				instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(instance)
