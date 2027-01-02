class_name SlopeContest
extends Contest
## F3F: ten legs along the slope against the clock.

var flight: SlopeRaceFlight
var course := SlopeCourse.new()


func _ready() -> void:
	title = "F3F"
	add_child(course)
	course.visible = false


func is_possible_at(place: Arena) -> bool:
	return place.slope_course.get("is_for_races", false)


func is_waiting() -> bool:
	return is_active() and flight != null and flight.state == SlopeRaceFlight.State.WAITING


func is_flight_over() -> bool:
	return flight.is_over()


func begin(new_kind: Kind, rounds: int, arena: Arena, folder: String, aircraft: Dictionary, weather: Dictionary, ballast: float) -> void:
	super(new_kind, rounds, arena, folder, aircraft, weather, ballast)
	course.build(arena, _rules().course.length_m)
	course.visible = true


func end() -> void:
	super()
	flight = null
	course.visible = false


func begin_round(simulator: FlightSimulator) -> void:
	super(simulator)
	flight = SlopeRaceFlight.new(_rules())
	flight.base_passed.connect(_on_base_passed)
	flight.penalty_given.connect(func(points: int) -> void: announced.emit("Sicherheitslinie überflogen, %d Strafpunkte" % points, 3.0))


func hand() -> Vector3:
	return course.start + _arena.hand_start + Vector3(0, THROW_HEIGHT, 0)


func throw_heading_deg() -> float:
	return fposmod(rad_to_deg(atan2(course.to_valley.x, -course.to_valley.z)), 360.0)


func throw_speed() -> float:
	return SlopeRacer.THROW_SPEED


func wait(simulator: FlightSimulator, throttle: float, delta: float) -> void:
	_update_wind(simulator, delta)
	flight.wait(delta)
	super(simulator, throttle, delta)


func launch() -> void:
	if is_waiting():
		flight.launch()


func give_up() -> void:
	if flight and not flight.is_over():
		flight.give_up()


func observe(simulator: FlightSimulator, telemetry: Dictionary, _throttle: float, delta: float) -> void:
	var pose := simulator.get_transform()
	flight.observe(course.places_of(_aircraft.contacts, pose), telemetry.on_ground, telemetry.crashed, _arena.is_water(pose.origin.x, pose.origin.z), delta)
	_update_wind(simulator, delta)


func _update_wind(simulator: FlightSimulator, delta: float) -> void:
	var wind := simulator.wind_at(course.start + Vector3(0, 3, 0))
	flight.observe_wind(Vector2(wind.x, wind.z).length(), rad_to_deg(Vector3(wind.x, 0, wind.z).angle_to(-course.to_valley)), delta)


func _process(delta: float) -> void:
	if not is_active() or flight == null:
		return
	if flight.state == SlopeRaceFlight.State.OVER and not _is_recorded:
		_is_recorded = true
		scores.record(round_index, PLAYER, flight.time, flight.failure, flight.penalty)
		if flight.is_valid() and (best <= 0.0 or flight.time < best):
			best = flight.time
			is_new_record = true
			_save_record()
	super(delta)


func _rules() -> Dictionary:
	return (scores as SlopeRace).rules


func _new_scores(pilots: Array[String], rounds: int) -> ContestScores:
	return SlopeRace.new(pilots, rounds)


func _records_file() -> String:
	return "f3f_records.json"


func _fly_rival(rival: String, conditions: Dictionary, index: int) -> Variant:
	var aircraft := with_ballast(_unloaded_aircraft, (scores as SlopeRace).sensible_ballast(_unloaded_aircraft, conditions.wind_speed))
	var simulator := FlightSimulator.new()
	simulator.load_aircraft(JSON.stringify(aircraft), 100 * (index + 1) + RIVALS.keys().find(rival))
	_arena.hand_over(simulator)
	simulator.set_weather(conditions)
	var racer := SlopeRacer.new(simulator, aircraft, RIVALS[rival])
	return racer.fly(simulator, course, aircraft, _rules(), hand(), throw_heading_deg())


func _record_rival(rival: String, result: Variant) -> void:
	var other: SlopeRaceFlight = result
	scores.record(round_index, rival, other.time, other.failure, other.penalty)


func _on_base_passed(_index: int, legs_flown: int) -> void:
	var is_last := legs_flown == int(_rules().course.legs) - 1
	horn_sounded.emit(is_last)
	if is_last:
		announced.emit("Letzte Strecke", 1.5)


func describe() -> Dictionary:
	var rules := _rules()
	var legs := int(rules.course.legs)
	var headline := _round_name()
	var lines: Array[String] = []
	match flight.state:
		SlopeRaceFlight.State.WAITING:
			headline += " · Start in höchstens %.0f s" % ceilf(rules.launch.seconds_to_launch - flight.seconds)
			lines.append("Leertaste oder Gasknüppel nach vorn wirft das Modell, der Motor bleibt aus")
			lines.append("Erst %s über Basis A (rote Flaggen) hinaus, dann zehn Strecken zwischen den Flaggen" % ("links" if course.is_base_b_on_the_right() else "rechts"))
		SlopeRaceFlight.State.LAUNCHED:
			headline += " · Einflug in höchstens %.0f s" % ceilf(rules.launch.seconds_to_enter_course - flight.seconds)
			lines.append("Über Basis A hinaus und zurück in den Kurs")
		SlopeRaceFlight.State.ON_COURSE:
			headline = "Strecke %d von %d nach %s     %.1f s" % [flight.legs + 1, legs, "B" if flight.legs % 2 == 0 else "A", flight.time]
		SlopeRaceFlight.State.CLIMBING_OUT:
			headline = "%.2f s · jetzt über die Startebene steigen" % flight.time
		SlopeRaceFlight.State.LANDING:
			headline = "%.2f s · jetzt landen" % flight.time
			lines.append("Im Umkreis von %.0f m, nicht im Wasser" % flight.landing_radius)
		SlopeRaceFlight.State.REPEATED:
			headline += " · Wind außerhalb der Grenzen, der Durchgang wird wiederholt"
			lines.append("Erlaubt sind %.0f bis %.0f m/s, höchstens %.0f° schräg zum Hang" % [rules.wind.slowest_m_s, rules.wind.fastest_m_s, rules.wind.largest_deviation_deg])
		SlopeRaceFlight.State.OVER:
			headline += " · %.2f s" % flight.time if flight.is_valid() else " · 0 Punkte, %s" % flight.failure
	if flight.penalty > 0:
		lines.append("Strafpunkte: %d" % flight.penalty)
	if flight.is_over():
		if is_new_record:
			lines.append("Neue Bestzeit mit diesem Flugzeug")
		elif best > 0.0:
			lines.append("Bestzeit mit diesem Flugzeug: %.2f s" % best)
		if kind == Kind.CONTEST and flight.state == SlopeRaceFlight.State.OVER:
			lines.append_array(_table("Zeit", func(result: Dictionary) -> String: return "%.2f" % result.value))
		lines.append("")
		lines.append(_what_next())
	elif flight.state != SlopeRaceFlight.State.WAITING:
		lines.append("G gibt den Flug auf")
	return {"title": Menu.with_commas(headline), "text": Menu.with_commas("\n".join(lines))}
