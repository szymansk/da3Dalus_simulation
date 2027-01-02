class_name RegionArena
extends Arena
## Real region made by the Python package "regions". Photos, buildings and trees are loaded around the camera,
## square by square, on worker threads.

const CHUNK := 1000.0
const PHOTO_DISTANCE := 2600.0
const BUILDING_DISTANCE := 6000.0
const TREE_DISTANCE := 1400.0
const TREE_CELL := 250.0
const MOST_JOBS := 3
const TREE_LEVELS := [[0.0, 130.0], [130.0, 420.0], [420.0, TREE_DISTANCE * 1.05]]  # from, to

enum Part { PHOTO, BUILDINGS, TREES }

## Names of places for the map, one file for each region.
const NAME_FILES := ["res://places/karlsruhe.json"]

var source := ""

var _folder := ""
var _description := {}
var _rows := 0
var _columns := 0
var _region_size := Vector2.ZERO
var _water := PackedByteArray()
var _chunks := {}  # Vector2i (column from the west, row from the south) -> RegionChunk
var _shared := {}  # shader parameters of ground and buildings
var _tree_meshes := []
var _task := -1  # one piece of work while the region is built
var _jobs := {}  # [chunk key, part] -> task id


## Everything of one square kilometre.
class RegionChunk:
	var key: Vector2i
	var middle := Vector2.ZERO
	var ground_material := ShaderMaterial.new()
	var building_material := ShaderMaterial.new()
	var nodes := {}  # Part -> Node3D
	var is_loaded := {}  # Part -> bool
	var building_top := PackedByteArray()
	var tree_obstacles := {}  # Vector2i -> Array of obstacle dictionaries


## Regions on this computer. A test can name another place.
static func folders() -> Array[String]:
	var found: Array[String] = []
	var root := OS.get_environment("DA3DALUS_REGIONS") if OS.has_environment("DA3DALUS_REGIONS") else "user://regions"
	for name in DirAccess.get_directories_at(root) if DirAccess.dir_exists_absolute(root) else PackedStringArray():
		if not name.ends_with(".part") and FileAccess.file_exists(root.path_join(name).path_join("region.json")):
			found.append(root.path_join(name))
	return found


func _init(folder := "") -> void:
	super()
	_folder = folder
	landing_spot = Vector3.INF
	_description = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("region.json")))
	title = _description.title
	source = _description.source
	places = _description.places  # title, pilot [x, z], look [x, z]
	map_names = places.map(func(place: Dictionary) -> Dictionary: return {"name": place.title, "at": place.pilot, "is_landmark": true})
	for file: String in NAME_FILES:
		var known: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(file))
		if known.region == title:
			map_names = known.names
	water_name = "Wasser"
	cloud_shadow_size = 26000.0
	cell = _description.cell
	runway_size = Vector2.ZERO
	roughness_length = 0.3  # suburbs and woods
	hand_start = Vector3(-1.5, 0, 0)
	_region_size = Vector2(_description.chunk_columns, _description.chunk_rows) * CHUNK
	_columns = int(_region_size.x / cell) + 1
	_rows = int(_region_size.y / cell) + 1
	half = _region_size.x / 2.0
	choose_place(0)


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
	for job: Array in _jobs.keys():
		WorkerThreadPool.wait_for_task_completion(_jobs[job])
		var node: Node = _chunks[job[0]].nodes.get(job[1])
		if node and not node.is_inside_tree():
			node.free()
	_jobs.clear()


func choose_place(index: int) -> void:
	is_at_own_start = false
	var place: Dictionary = places[index]
	pilot_position = Vector3(place.pilot[0], 0, place.pilot[1])
	var look := Vector3(place.look[0] - place.pilot[0], 0, place.look[1] - place.pilot[1]).normalized()
	home_direction = look + Vector3(0, 0.12, 0)
	air_start = pilot_position + look * 60.0 + Vector3(0, 90.0, 0)
	windsock_position = pilot_position + look.rotated(Vector3.UP, 1.1) * 14.0
	if _windsock:
		_place_windsock()
		await finish_loading(Vector2(pilot_position.x, pilot_position.z), 1500.0)


func use_own_start() -> void:
	await finish_loading(own_start, 1500.0)
	super()
	windsock_position = pilot_position + Vector3(9, 0, 9)
	_place_windsock()


func hand_over(simulator: FlightSimulator) -> void:
	simulator.set_terrain(heights, _rows, _columns, cell, -_region_size.y / 2.0, -_region_size.x / 2.0, 5)
	simulator.set_runway(0.0, 0.0)
	simulator.set_surroundings(roughness_length, false)


func build(cloud_shadow: Texture2D) -> void:
	_cloud_shadow = cloud_shadow
	_noise = _noise_texture()
	await _step(0.03)
	var sections: Array[PackedByteArray] = []
	await _work(func() -> void: sections.assign(_read_sections(_folder.path_join("ground.bin"))))
	await _step(0.12)
	heights = sections[0].to_float32_array()
	_water = sections[2]
	var canopy_size := Vector2i(_region_size / float(_description.canopy_cell)) + Vector2i.ONE
	var photo := Image.new()
	await _work(func() -> void:
		photo.load(_folder.path_join("photo.jpg"))
		photo.generate_mipmaps()
		photo.compress(Image.COMPRESS_S3TC))
	await _step(0.4)
	_shared = {
		"height_map": _data_texture(_columns, _rows, Image.FORMAT_RF, sections[0]),
		"slope_map": _data_texture(_columns, _rows, Image.FORMAT_RG8, sections[1]),
		"water_map": _data_texture(_columns, _rows, Image.FORMAT_R8, sections[2]),
		"canopy_map": _data_texture(canopy_size.x, canopy_size.y, Image.FORMAT_RF, sections[3]),
		"region_photo": ImageTexture.create_from_image(photo),
		"noise_texture": _noise, "cloud_shadow": _cloud_shadow, "region_size": _region_size, "cell": cell, "cloud_shadow_size": cloud_shadow_size, "tree_distance": TREE_DISTANCE,
		"meadow_texture": surface_texture("meadow"), "soil_texture": surface_texture("soil"), "plaster_texture": surface_texture("plaster"),
	}
	_build_tree_kinds()
	await _step(0.45)
	var fine := _ground_mesh(int(CHUNK / cell))
	var coarse := _ground_mesh(int(CHUNK / 20.0))
	for column in int(_description.chunk_columns):
		for row in int(_description.chunk_rows):
			_add_chunk(Vector2i(column, row), fine, coarse)
	_build_windsock(windsock_position)
	_place_windsock()
	await _step(0.5)
	await finish_loading(Vector2(pilot_position.x, pilot_position.z), 1500.0)


## Waits until everything near a place is there.
func finish_loading(at: Vector2, distance: float) -> void:
	for chunk: RegionChunk in _chunks.values():
		for part: int in Part.values():
			var job := [chunk.key, part]
			if _distance(chunk, at) < distance and not chunk.is_loaded.get(part, false) and not _jobs.has(job):
				_start_job(chunk, part)
	var count := _jobs.size()
	while shows_progress and not _jobs.is_empty():
		for job: Array in _jobs.keys():
			if WorkerThreadPool.is_task_completed(_jobs[job]):
				_finish_job(job)
		await _step(lerpf(0.5, 0.88, 1.0 - float(_jobs.size()) / count))
	for job: Array in _jobs.keys():
		_finish_job(job)


## Runs on a worker thread, while the picture goes on when progress is shown.
func _work(piece: Callable) -> void:
	_task = WorkerThreadPool.add_task(piece)
	while shows_progress and not WorkerThreadPool.is_task_completed(_task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1


func height_at(x: float, z: float) -> float:
	var row := clampf((_region_size.y / 2.0 - z) / cell, 0.0, _rows - 1.001)
	var column := clampf((x + _region_size.x / 2.0) / cell, 0.0, _columns - 1.001)
	var i := int(row) * _columns + int(column)
	var share := column - int(column)
	return lerpf(lerpf(heights[i], heights[i + 1], share), lerpf(heights[i + _columns], heights[i + _columns + 1], share), row - int(row))


func is_water(x: float, z: float) -> bool:
	var row := clampi(roundi((_region_size.y / 2.0 - z) / cell), 0, _rows - 1)
	var column := clampi(roundi((x + _region_size.x / 2.0) / cell), 0, _columns - 1)
	return _water[row * _columns + column] > 127


func obstacle_at(point: Vector3) -> String:
	var chunk: RegionChunk = _chunks.get(_key_at(point.x, point.z))
	if chunk == null:
		return ""
	if chunk.is_loaded.get(Part.BUILDINGS, false) and not chunk.building_top.is_empty():
		var corner := _corner(chunk.key)
		var column := clampi(int(point.x - corner.x), 0, 999)
		var row := clampi(int(corner.y + CHUNK - point.z), 0, 999)
		var top := chunk.building_top.decode_u16((row * 1000 + column) * 2) / 100.0
		if top > 0.0 and point.y < height_at(point.x, point.z) + top:
			return "Gebäude"
	if not chunk.is_loaded.get(Part.TREES, false):
		return ""
	_obstacles = chunk.tree_obstacles
	return super(point)


func map_size() -> Vector2:
	return _region_size


## Near the aircraft the sharper photos of the squares lie on top, as far as they are loaded.
func map_layers(width: float) -> Array:
	var layers := [[_shared.region_photo, Rect2(-_region_size / 2.0, _region_size)]]
	if width < 2000.0:
		for chunk: RegionChunk in _chunks.values():
			if chunk.is_loaded.get(Part.PHOTO, false):
				layers.append([chunk.ground_material.get_shader_parameter("chunk_photo"), Rect2(_corner(chunk.key), Vector2(CHUNK, CHUNK))])
	return layers


func set_wind(wind: Vector3) -> void:
	for material in _vegetation_materials:
		material.set_shader_parameter("wind", Vector2(wind.x, wind.z))


func follow_camera(camera: Camera3D) -> void:
	var eye := camera.global_position
	for chunk: RegionChunk in _chunks.values():
		chunk.ground_material.set_shader_parameter("eye", eye)
	for job: Array in _jobs.keys():
		if WorkerThreadPool.is_task_completed(_jobs[job]):
			_finish_job(job)
	var at := Vector2(eye.x, eye.z)
	var next: RegionChunk
	var next_part := 0
	var least := INF
	for chunk: RegionChunk in _chunks.values():
		var distance := _distance(chunk, at)
		for part: int in Part.values():
			var reach := _reach(part)
			if chunk.is_loaded.get(part, false):
				if distance > reach + 400.0:
					_unload(chunk, part)
			elif distance < reach and distance / reach < least and not _jobs.has([chunk.key, part]):
				least = distance / reach
				next = chunk
				next_part = part
	if next and _jobs.size() < MOST_JOBS:
		_start_job(next, next_part)


func _reach(part: int) -> float:
	return PHOTO_DISTANCE if part == Part.PHOTO else BUILDING_DISTANCE if part == Part.BUILDINGS else TREE_DISTANCE * 1.05 + 150.0


func _key_at(x: float, z: float) -> Vector2i:
	return Vector2i(floori((x + _region_size.x / 2.0) / CHUNK), floori((_region_size.y / 2.0 - z) / CHUNK))


## North-west corner: x, z.
func _corner(key: Vector2i) -> Vector2:
	return Vector2(key.x * CHUNK - _region_size.x / 2.0, _region_size.y / 2.0 - (key.y + 1) * CHUNK)


## From the nearest edge of the square.
func _distance(chunk: RegionChunk, at: Vector2) -> float:
	var away := (at - chunk.middle).abs() - Vector2(CHUNK, CHUNK) / 2.0
	return away.max(Vector2.ZERO).length()


static func _read_sections(file: String) -> Array[PackedByteArray]:
	var sections: Array[PackedByteArray] = []
	var bytes := FileAccess.get_file_as_bytes(file)
	var at := 0
	while at < bytes.size():
		var length := bytes.decode_u32(at)
		var packed := bytes.decode_u32(at + 4)
		sections.append(bytes.slice(at + 8, at + 8 + packed).decompress(length, FileAccess.COMPRESSION_DEFLATE) if length > 0 else PackedByteArray())
		at += 8 + packed
	return sections


func _data_texture(width: int, height: int, format: Image.Format, data: PackedByteArray) -> ImageTexture:
	return ImageTexture.create_from_image(Image.create_from_data(width, height, false, format, data))


## Flat square with a skirt that hides the gap to a neighbour with another grid. The shader lifts it.
func _ground_mesh(cells: int) -> ArrayMesh:
	var vertices := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var step := CHUNK / cells
	var width := cells + 3
	for r in width:
		for c in width:
			var is_skirt := r == 0 or c == 0 or r == width - 1 or c == width - 1
			vertices.append(Vector3(clampi(c - 1, 0, cells) * step, 0, clampi(r - 1, 0, cells) * step))
			colors.append(Color(1.0 if is_skirt else 0.0, 0, 0))
	for r in width - 1:
		for c in width - 1:
			var i := r * width + c
			indices.append_array([i, i + 1, i + width, i + 1, i + width + 1, i + width])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _add_chunk(key: Vector2i, fine: ArrayMesh, coarse: ArrayMesh) -> void:
	var chunk := RegionChunk.new()
	chunk.key = key
	var corner := _corner(key)
	chunk.middle = corner + Vector2(CHUNK, CHUNK) / 2.0
	for material: ShaderMaterial in [chunk.ground_material, chunk.building_material]:
		material.shader = load("res://shaders/region_ground.gdshader" if material == chunk.ground_material else "res://shaders/region_building.gdshader")
		for parameter: String in _shared:
			material.set_shader_parameter(parameter, _shared[parameter])
		material.set_shader_parameter("chunk_corner", corner)
	for mesh: ArrayMesh in [fine, coarse]:
		var ground := MeshInstance3D.new()
		ground.mesh = mesh
		ground.material_override = chunk.ground_material
		ground.position = Vector3(corner.x, 0, corner.y)
		ground.custom_aabb = AABB(Vector3(0, -60, 0), Vector3(CHUNK, 500, CHUNK))
		if mesh == fine:
			ground.visibility_range_end = 1700.0
		else:
			ground.visibility_range_begin = 1700.0
			ground.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(ground)
	_chunks[key] = chunk


func _build_tree_kinds() -> void:
	_tree_meshes = [[Foliage.leaf_tree(190, 0.085, 1), Foliage.leaf_tree(34, 0.17, 1), Foliage.leaf_tree(10, 0.27, 1)],
			[Foliage.conifer(110, 0.55, 2), Foliage.conifer(26, 0.8, 2), Foliage.conifer(9, 1.5, 2)]]
	for file: String in ["leaf_cluster", "needle_branch"]:
		var material := ShaderMaterial.new()
		material.shader = load("res://shaders/tree.gdshader")
		material.set_shader_parameter("foliage", surface_texture(file))
		material.set_shader_parameter("bark", surface_texture("bark"))
		material.set_shader_parameter("cloud_shadow", _cloud_shadow)
		material.set_shader_parameter("cloud_shadow_size", cloud_shadow_size)
		_vegetation_materials.append(material)


func _start_job(chunk: RegionChunk, part: int) -> void:
	var work: Callable = [_load_photo, _load_buildings, _load_trees][part]
	_jobs[[chunk.key, part]] = WorkerThreadPool.add_task(work.bind(chunk))


func _finish_job(job: Array) -> void:
	WorkerThreadPool.wait_for_task_completion(_jobs[job])
	_jobs.erase(job)
	var chunk: RegionChunk = _chunks[job[0]]
	chunk.is_loaded[job[1]] = true
	if chunk.nodes.get(job[1]):
		add_child(chunk.nodes[job[1]])
	if job[1] == Part.PHOTO:
		for material: ShaderMaterial in [chunk.ground_material, chunk.building_material]:
			material.set_shader_parameter("has_chunk_photo", 1.0)


func _unload(chunk: RegionChunk, part: int) -> void:
	chunk.is_loaded[part] = false
	if chunk.nodes.get(part):
		(chunk.nodes[part] as Node3D).queue_free()
		chunk.nodes.erase(part)
	match part:
		Part.PHOTO:
			for material: ShaderMaterial in [chunk.ground_material, chunk.building_material]:
				material.set_shader_parameter("has_chunk_photo", 0.0)
				material.set_shader_parameter("chunk_photo", null)
		Part.BUILDINGS:
			chunk.building_top = PackedByteArray()
		Part.TREES:
			chunk.tree_obstacles = {}


func _chunk_file(chunk: RegionChunk, extension: String) -> String:
	return _folder.path_join("%d_%d.%s" % [chunk.key.x, chunk.key.y, extension])


func _load_photo(chunk: RegionChunk) -> void:
	var image := Image.load_from_file(_chunk_file(chunk, "jpg"))
	image.generate_mipmaps()
	image.compress(Image.COMPRESS_S3TC)
	var texture := ImageTexture.create_from_image(image)
	for material: ShaderMaterial in [chunk.ground_material, chunk.building_material]:
		material.set_shader_parameter("chunk_photo", texture)


func _load_buildings(chunk: RegionChunk) -> void:
	var sections := _read_sections(_chunk_file(chunk, "bin"))
	chunk.building_top = sections[4]
	if sections[0].is_empty():
		return
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = sections[0].to_vector3_array()
	arrays[Mesh.ARRAY_NORMAL] = sections[1].to_vector3_array()
	arrays[Mesh.ARRAY_TEX_UV] = sections[2].to_vector2_array()
	arrays[Mesh.ARRAY_TEX_UV2] = sections[3].to_vector2_array()
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.material_override = chunk.building_material
	chunk.nodes[Part.BUILDINGS] = instance


func _load_trees(chunk: RegionChunk) -> void:
	var values := _read_sections(_chunk_file(chunk, "bin"))[5].to_float32_array()
	var groups := {}  # Vector3i (cell, cell, kind) -> transforms
	var obstacles := {}
	for i in range(0, values.size(), 6):
		var at := Vector3(values[i], values[i + 1] - 0.2, values[i + 2])
		var height := values[i + 3]
		var radius := values[i + 4]
		var is_conifer := values[i + 5] > 0.5
		var spread := radius / (0.2 if is_conifer else 0.36)
		var pose := Transform3D(Basis(Vector3.UP, fposmod(at.x * 12.9898 + at.z * 78.233, TAU)).scaled(Vector3(spread, height, spread)), at)
		groups.get_or_add(Vector3i(floori(at.x / TREE_CELL), floori(at.z / TREE_CELL), int(is_conifer)), []).append(pose)
		var obstacle := {"kind": "tree", "position": at, "height": height, "radius": radius, "conifer": is_conifer}
		for a in range(floori((at.x - radius) / OBSTACLE_CELL), floori((at.x + radius) / OBSTACLE_CELL) + 1):
			for b in range(floori((at.z - radius) / OBSTACLE_CELL), floori((at.z + radius) / OBSTACLE_CELL) + 1):
				obstacles.get_or_add(Vector2i(a, b), []).append(obstacle)
	chunk.tree_obstacles = obstacles
	var node := Node3D.new()
	for key: Vector3i in groups:
		var poses: Array = groups[key]
		var origin := Vector3((key.x + 0.5) * TREE_CELL, 0, (key.y + 0.5) * TREE_CELL)
		var buffer := PackedFloat32Array()
		buffer.resize(poses.size() * 16)
		var lowest := INF
		var highest := -INF
		for i in poses.size():
			var pose: Transform3D = poses[i]
			lowest = minf(lowest, pose.origin.y)
			highest = maxf(highest, pose.origin.y + pose.basis.y.length())
			for line in 3:
				buffer[i * 16 + line * 4] = pose.basis.x[line]
				buffer[i * 16 + line * 4 + 1] = pose.basis.y[line]
				buffer[i * 16 + line * 4 + 2] = pose.basis.z[line]
				buffer[i * 16 + line * 4 + 3] = pose.origin[line] - origin[line]
			buffer[i * 16 + 12] = fposmod(pose.origin.x * 0.731, 1.0)
			buffer[i * 16 + 13] = fposmod(pose.origin.z * 0.517, 1.0)
		for level in TREE_LEVELS.size():
			var multimesh := MultiMesh.new()
			multimesh.transform_format = MultiMesh.TRANSFORM_3D
			multimesh.use_custom_data = true
			multimesh.mesh = _tree_meshes[key.z][level]
			multimesh.instance_count = poses.size()
			multimesh.buffer = buffer
			var instance := MultiMeshInstance3D.new()
			instance.multimesh = multimesh
			instance.material_override = _vegetation_materials[key.z]
			instance.position = origin
			instance.custom_aabb = AABB(Vector3(-TREE_CELL / 2 - 6, lowest, -TREE_CELL / 2 - 6), Vector3(TREE_CELL + 12, highest - lowest, TREE_CELL + 12))
			instance.visibility_range_begin = TREE_LEVELS[level][0] + (TREE_CELL / 2 if level > 0 else 0.0)
			instance.visibility_range_end = TREE_LEVELS[level][1] + TREE_CELL / 2
			if level > 0:
				instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.add_child(instance)
	chunk.nodes[Part.TREES] = node


func _place_windsock() -> void:
	var ground := height_at(windsock_position.x, windsock_position.z)
	_windsock_pole.position = Vector3(windsock_position.x, ground + 2.5, windsock_position.z)
	_windsock.position = Vector3(windsock_position.x, ground + 4.95, windsock_position.z)
