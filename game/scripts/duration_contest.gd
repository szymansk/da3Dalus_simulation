class_name DurationContest
extends Contest
## F5J: up with the motor for as short as possible, ten minutes in thermals, down again at the spot.
## Everybody of a group flies at the same time and in the same air, so a circling rival shows where it rises.

const PREPARATION := 15.0  # s before the start signal; the rules give five minutes
const SPOT_DISTANCE := 12.0  # m between the pilots, at least 10
const MINUTES_LEFT_SIGNAL := 120.0  # the signal after eight of ten minutes
const COUNTDOWN := 10
const RING_COLOR := Color(1.0, 0.95, 0.9)

var competition := CompetitionClass.new("F5J")
var flight: DurationFlight

var _spot := Vector3.ZERO
var _side := Vector3.ZERO  # from the spot of one pilot to the next, across the wind
var _markers := Node3D.new()
var _rival_views := {}  # name -> AircraftView
var _rival_poses := {}  # name -> Array[Transform3D]
var _labels: Array[Label3D] = []
var _clock := 0.0  # since the start signal
var _last_time_left := 0.0


func _ready() -> void:
	title = "F5J"
	add_child(_markers)
	_markers.visible = false


func is_possible_at(place: Arena) -> bool:
	return place.landing_spot.is_finite() and not place.is_at_own_start


func is_waiting() -> bool:
	return is_active() and flight != null and flight.state in [DurationFlight.State.PREPARING, DurationFlight.State.WAITING]


func is_flight_over() -> bool:
	return flight.is_over()


func begin(new_kind: Kind, rounds: int, arena: Arena, folder: String, aircraft: Dictionary, weather: Dictionary, ballast: float) -> void:
	super(new_kind, rounds, arena, folder, aircraft, weather, ballast)
	_spot = _on_ground(arena.landing_spot)
	var into_wind := deg_to_rad(throw_heading_deg())
	_side = Vector3(cos(into_wind), 0, sin(into_wind))
	if _side.dot(arena.pilot_position - arena.landing_spot) > 0.0:
		_side = -_side
	_draw_spots()
	_markers.visible = true


func end() -> void:
	super()
	flight = null
	_markers.visible = false
	_remove_rivals()


func begin_round(simulator: FlightSimulator) -> void:
	_remove_rivals()
	super(simulator)
	flight = DurationFlight.new(competition, PREPARATION)
	flight.penalty_given.connect(func(points: int, reason: String) -> void: announced.emit("%s, %d Strafpunkte" % [reason, points], 4.0))
	flight.changed.connect(_on_state_changed)
	simulator.share_air(_spot, _air_seed(round_index))
	_clock = 0.0
	_last_time_left = flight.time_left


func hand() -> Vector3:
	return _spot + Vector3(0, THROW_HEIGHT, 0)


func throw_heading_deg() -> float:
	return _weather.wind_from_deg if _weather.wind_speed > 0.3 else 270.0


func throw_speed() -> float:
	return minf(0.9 * _aircraft.cruise_speed_m_s, 9.0)


func wait(simulator: FlightSimulator, throttle: float, delta: float) -> void:
	if flight.state == DurationFlight.State.PREPARING:
		# The start signal waits until everybody is ready.
		if flight.seconds + delta < 0.0 or kind == Kind.TRAINING or _rival_poses.size() == RIVALS.size():
			flight.wait(delta)
		return
	simulator.advance_air(delta)
	flight.wait(delta)
	_pass_time(delta)
	super(simulator, throttle, delta)


## The model is thrown with the motor running.
func launch() -> void:
	flight.launch()


func give_up() -> void:
	if flight and not flight.is_over():
		flight.give_up()


func throttle_for_space_bar(throttle: float) -> float:
	match flight.state:
		DurationFlight.State.WAITING:
			return 1.0
		DurationFlight.State.MOTOR:
			return 0.0
	return throttle


func allowed_throttle(throttle: float) -> float:
	return flight.allowed_throttle(throttle)


func observe(simulator: FlightSimulator, telemetry: Dictionary, throttle: float, delta: float) -> void:
	var pose := simulator.get_transform()
	var nose := pose * ThermalPilot.nose_of(_aircraft) - _spot
	flight.observe(pose.origin.y - _spot.y, Vector2(nose.x, nose.z).length(), throttle, telemetry.on_ground or telemetry.crashed,
			0.0 if telemetry.crashed else simulator.get_velocity().length(), telemetry.wing_broken and not telemetry.crashed, delta)
	_pass_time(delta)


func _pass_time(delta: float) -> void:
	_clock += delta
	for rival: String in _rival_views:
		var poses: Array[Transform3D] = _rival_poses[rival]
		var place := _clock / (ThermalPilot.STEP * ThermalPilot.POSE_INTERVAL)
		var index := mini(int(place), poses.size() - 1)
		_rival_views[rival].transform = poses[index].interpolate_with(poses[mini(index + 1, poses.size() - 1)], clampf(place - index, 0.0, 1.0))
	if flight.is_over():
		return
	var left := flight.time_left
	if left <= MINUTES_LEFT_SIGNAL and _last_time_left > MINUTES_LEFT_SIGNAL:
		horn_sounded.emit(true)
		announced.emit("Noch zwei Minuten", 3.0)
	elif left <= 0.0 and _last_time_left > 0.0:
		horn_sounded.emit(true)
		announced.emit("Rahmenzeit zu Ende", 3.0)
	elif left > 0.0 and left <= COUNTDOWN and ceili(left) < ceili(_last_time_left):
		horn_sounded.emit(false)
	_last_time_left = left


func _on_state_changed(state: DurationFlight.State) -> void:
	match state:
		DurationFlight.State.WAITING:
			horn_sounded.emit(true)
			announced.emit("Start frei", 2.0)
		DurationFlight.State.GLIDING:
			announced.emit("Motor aus", 2.0)


func _process(delta: float) -> void:
	if not is_active() or flight == null:
		return
	if flight.is_over() and not _is_recorded:
		_is_recorded = true
		scores.record(round_index, PLAYER, flight.score(), flight.failure, flight.penalty)
		if flight.score() > best:
			best = flight.score()
			is_new_record = true
			_save_record()
	super(delta)
	# The same size on screen however far the camera zooms in.
	var camera := get_viewport().get_camera_3d()
	if camera:
		for label in _labels:
			label.pixel_size = 0.0011 * tan(deg_to_rad(camera.fov) / 2.0)


func _new_scores(pilots: Array[String], rounds: int) -> ContestScores:
	return DurationScores.new(pilots, rounds, competition)


func _records_file() -> String:
	return "f5j_records.json"


## Every round has other thermals, but they are the same for all.
func _air_seed(index: int) -> int:
	return 1000 + index


func _rival_spot(rival: String) -> Vector3:
	return _on_ground(_spot + _side * SPOT_DISTANCE * (RIVALS.keys().find(rival) + 1))


func _on_ground(point: Vector3) -> Vector3:
	return Vector3(point.x, _arena.height_at(point.x, point.z), point.z)


func _fly_rival(rival: String, conditions: Dictionary, index: int) -> Variant:
	var skill: float = RIVALS[rival]
	var simulator := FlightSimulator.new()
	simulator.load_aircraft(JSON.stringify(_unloaded_aircraft))
	_arena.hand_over(simulator)
	simulator.set_weather(conditions)
	simulator.share_air(_spot, _air_seed(index))
	var spot := _rival_spot(rival)
	var pilot := ThermalPilot.new(simulator, _unloaded_aircraft, spot, skill)
	var speed: float = minf(0.9 * _unloaded_aircraft.cruise_speed_m_s, 9.0)
	var result := pilot.fly(simulator, _unloaded_aircraft, competition, spot + Vector3(0, THROW_HEIGHT, 0), throw_heading_deg(), speed, lerpf(4.0, 1.0, skill))
	return {"flight": result, "poses": pilot.poses}


func _record_rival(rival: String, result: Variant) -> void:
	var other: DurationFlight = result.flight
	scores.record(round_index, rival, other.score(), other.failure, other.penalty)
	_rival_poses[rival] = result.poses
	var view := AircraftView.new()
	view.paint_index = RIVALS.keys().find(rival) + 1
	if view.load_from(_folder) != "":
		view.free()
		return
	add_child(view)
	view.transform = result.poses[0]
	_rival_views[rival] = view
	var label := Label3D.new()
	label.text = rival
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.fixed_size = true
	label.font_size = 28
	label.outline_size = 8
	label.modulate = Color(1, 1, 1, 0.85)
	label.offset = Vector2(0, 34)
	view.add_child(label)
	_labels.append(label)


func _remove_rivals() -> void:
	for view: AircraftView in _rival_views.values():
		view.queue_free()
	_rival_views.clear()
	_labels.clear()
	_rival_poses.clear()


## A target for the player, a small mark for each rival.
func _draw_spots() -> void:
	for child in _markers.get_children():
		child.free()
	var builder := MeshBuilder.new()
	for radius: float in [1.0, 5.0, 10.0]:
		_draw_ring(builder, _spot, radius - 0.06, radius + 0.06, RING_COLOR)
	_draw_ring(builder, _spot, 0.0, 0.3, Color(0.95, 0.1, 0.05))
	if kind == Kind.CONTEST:
		for rival: String in RIVALS:
			_draw_ring(builder, _rival_spot(rival), 0.0, 0.25, Color(0.2, 0.4, 0.95))
	builder.add_to(_markers, MeshBuilder.vertex_color_material(true))


func _draw_ring(builder: MeshBuilder, center: Vector3, inner: float, outer: float, color: Color) -> void:
	const SIDES := 48
	for i in SIDES:
		var corners: Array[Vector3] = []
		for corner: Vector2 in [Vector2(i, inner), Vector2(i, outer), Vector2(i + 1, outer), Vector2(i + 1, inner)]:
			var angle := TAU * corner.x / SIDES
			corners.append(_on_ground(center + Vector3(cos(angle), 0, sin(angle)) * corner.y) + Vector3(0, 0.03, 0))
		builder.quad(corners[0], corners[1], corners[2], corners[3], color)


func describe() -> Dictionary:
	var headline := _round_name()
	var lines: Array[String] = []
	var motor_limit: float = competition.launch.motor_run_max_s
	match flight.state:
		DurationFlight.State.PREPARING:
			headline += " · Startsignal in %.0f s" % ceilf(-flight.seconds) if flight.seconds < -0.05 else " · die anderen machen sich bereit"
			lines.append("Höchstens %.0f s mit Motor steigen, dann bis zum Ende der zehn Minuten oben bleiben" % motor_limit)
			lines.append("Jeder Meter Starthöhe kostet einen halben Punkt, über 200 m drei Punkte")
			lines.append("Am Ende auf dem roten Punkt landen: bis zu %d Punkte zusätzlich" % int(competition.scoring.landing_bonus_max))
			if _weather.convective_velocity < 0.7:
				lines.append("Bei diesem Wetter gibt es kaum Thermik, besser passt „Thermiktag“")
		DurationFlight.State.WAITING:
			headline += " · Start frei, Rahmenzeit %s" % _clock_text(flight.time_left)
			lines.append("Leertaste oder Gasknüppel nach vorn: Motor an und Wurf")
		DurationFlight.State.MOTOR:
			headline = "Motor %.0f von %.0f s     Rahmenzeit %s" % [flight.motor_time, motor_limit, _clock_text(flight.time_left)]
			lines.append("Leertaste oder Gas zurück stellt den Motor ab. Er läuft nur einmal")
		DurationFlight.State.GLIDING, DurationFlight.State.STOPPING:
			headline = "Rahmenzeit %s" % _clock_text(flight.time_left)
			if flight.state == DurationFlight.State.STOPPING:
				headline += " · ausgleiten lassen"
			elif flight.is_height_measured():
				lines.append("Die Starthöhe wird noch %.0f s gemessen, nicht mehr steigen" % ceilf(DurationFlight.START_HEIGHT_SECONDS - flight.seconds))
			elif flight.time_left < 0.0:
				lines.append("Sofort landen, nach einer Minute zählt der Flug nicht mehr")
		DurationFlight.State.OVER:
			headline += " · %.1f Punkte" % flight.score() if flight.failure == "" else " · 0 Punkte, %s" % flight.failure
			lines.append("Flugzeit %s, Starthöhe %.0f m (−%.1f), Landung %s" % [_clock_text(flight.flight_time), floorf(flight.start_height), flight.height_deduction(), "%.1f m vom Punkt (+%d)" % [flight.landing_distance, flight.landing_points()] if flight.landing_distance >= 0.0 else "nicht gemessen"])
	if flight.penalty > 0:
		lines.append("Strafpunkte: %d" % flight.penalty)
	if flight.is_over():
		if is_new_record:
			lines.append("Neue Bestleistung mit diesem Flugzeug")
		elif best > 0.0:
			lines.append("Bestleistung mit diesem Flugzeug: %.1f Punkte" % best)
		if kind == Kind.CONTEST:
			lines.append_array(_table("Flug", func(result: Dictionary) -> String: return "%.1f" % result.value))
		lines.append("")
		lines.append(_what_next())
	elif not is_waiting():
		lines.append("G gibt den Flug auf")
	return {"title": Menu.with_commas(headline), "text": Menu.with_commas("\n".join(lines))}


## "8:05", after the end "+0:12".
static func _clock_text(seconds: float) -> String:
	var whole := int(floorf(seconds + 1e-6)) if seconds >= 0.0 else int(floorf(-seconds))
	return "%s%d:%02d" % ["+" if seconds < 0.0 else "", floori(whole / 60.0), whole % 60]
