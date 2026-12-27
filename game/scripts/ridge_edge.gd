class_name RidgeEdge
extends Arena
## Ridge across the south wind with a steep lee side: strong lift in front of the edge, sink and backflow behind it.
## The pilot stands on the edge at the origin, looking south over the valley.

const RIDGE_HEIGHT := 70.0
const CREST_WIDTH := 14.0
const WINDWARD_LENGTH := 175.0  # from the edge down to the valley
const LEE_LENGTH := 125.0
const RIDGE_REACH := 620.0  # to both sides
const CLEAR_AREA := Rect2(-230, -190, 460, 400)  # without trees


func _init() -> void:
	super()
	title = "Hangkante im Mittelgebirge"
	map_names = [{"name": "Dorf", "at": [VILLAGE.x, VILLAGE.y], "is_landmark": false}, {"name": "Lee", "at": [0, -110], "is_landmark": false}]
	weather_preset = "Hangwind Süd"
	cell = 5.0
	runway_size = Vector2.ZERO
	landing_spot = Vector3.INF
	pilot_position = Vector3(0, 0, 0)
	home_direction = Vector3(0, 0.05, 1)
	hand_start = Vector3(0, 0, 1.5)
	air_start = Vector3(0, 40, 20)
	windsock_position = Vector3(26, 0, -4)
	slope_course = {"along": Vector3(1, 0, 0), "to_valley": Vector3(0, 0, 1), "safety_distance": 4.0}
	tree_candidates = 30000


func shape_height(x: float, z: float) -> float:
	var away := smoothstep(20.0, 160.0, absf(x))
	var from_edge := z - 25.0 * _rolling.get_noise_2d(x * 1.5, 500.0) * away  # positive towards the valley
	var profile := 1.0
	if from_edge > 0.0:
		profile = 1.0 - smoothstep(0.0, WINDWARD_LENGTH, from_edge)
	elif from_edge < -CREST_WIDTH:
		profile = 1.0 - smoothstep(0.0, LEE_LENGTH, -from_edge - CREST_WIDTH)
	var ridge := RIDGE_HEIGHT * profile * exp(-pow(x / RIDGE_REACH, 4.0)) * (1.0 + 0.15 * _detail.get_noise_2d(x * 0.6, 77.0) * away)
	var valley := (_rolling.get_noise_2d(x, z) * 22.0 + _detail.get_noise_2d(x, z) * 4.0) * smoothstep(60.0, 420.0, absf(z))
	return ridge + valley + _mountains(x, z)


func _build_airfield() -> void:
	var builder := MeshBuilder.new()
	var wood := Color(0.42, 0.29, 0.18)
	var bench := Vector3(-7, height_at(-7, -4), -4)
	builder.box(bench + Vector3(0, 0.45, 0), Vector3(2.0, 0.06, 0.45), 0.0, wood)
	for x: float in [-0.8, 0.8]:
		builder.box(bench + Vector3(x, 0.1, 0), Vector3(0.08, 0.7, 0.4), 0.0, wood)
	builder.add_to(self, _building_material)
	_build_windsock(Vector3(windsock_position.x, height_at(windsock_position.x, windsock_position.z), windsock_position.z))


func _wants_tree(x: float, z: float, chance: float) -> bool:
	return not CLEAR_AREA.has_point(Vector2(x, z)) and super(x, z, chance)
