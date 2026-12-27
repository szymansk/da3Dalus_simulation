class_name SlopeContest
extends Node3D
## Runs F3F for the player: training against the clock, or a contest against computer pilots who fly the same aircraft.

signal announced(text: String, seconds: float)
signal base_signalled(is_last_leg: bool)

enum Kind { NONE, TRAINING, CONTEST }

const RECORDS_FILE := "f3f_records.json"
const PLAYER := "Du"
const RIVALS := {"Mira": 1.0, "Jonas": 0.6, "Kolja": 0.25}  # name -> skill
const THROW_HEIGHT := 1.9
const LOW_THROTTLE := 0.2
const HIGH_THROTTLE := 0.5

var kind := Kind.NONE
var race: SlopeRace
var flight: SlopeRaceFlight
var course := SlopeCourse.new()
var round_index := 0
var ballast_kg := 0.0
var best_time := 0.0  # of this aircraft, 0 without one
var is_new_record := false

var _arena: Arena
var _aircraft := {}  # with ballast
var _unloaded_aircraft := {}
var _weather := {}
var _rival_tasks: Array[int] = []
var _rival_flights := {}  # name -> SlopeRaceFlight
var _was_throttle_low := false
var _is_recorded := false


func _ready() -> void:
	add_child(course)
	course.visible = false


func _exit_tree() -> void:
	_wait_for_rivals()


func is_active() -> bool:
	return kind != Kind.NONE


func is_waiting() -> bool:
	return is_active() and flight != null and flight.state == SlopeRaceFlight.State.WAITING


func begin(new_kind: Kind, arena: Arena, aircraft: Dictionary, weather: Dictionary, ballast: float) -> void:
	end()
	kind = new_kind
	_arena = arena
	_unloaded_aircraft = aircraft
	_aircraft = SlopeRace.with_ballast(aircraft, ballast)
	_weather = weather
	ballast_kg = ballast
	var pilots: Array[String] = [PLAYER]
	if kind == Kind.CONTEST:
		pilots.assign([PLAYER] + RIVALS.keys())
	race = SlopeRace.new(pilots, 4)
	round_index = 0
	best_time = records().get(aircraft.name, 0.0)
	course.build(arena, race.rules.course.length_m)
	course.visible = true


func end() -> void:
	_wait_for_rivals()
	kind = Kind.NONE
	flight = null
	course.visible = false


func begin_round() -> void:
	if flight and _is_recorded:
		round_index += 1
	_wait_for_rivals()
	flight = SlopeRaceFlight.new(race.rules)
	flight.base_passed.connect(_on_base_passed)
	flight.penalty_given.connect(func(points: int) -> void: announced.emit("Sicherheitslinie überflogen, %d Strafpunkte" % points, 3.0))
	_was_throttle_low = false
	_is_recorded = false
	is_new_record = false
	_rival_flights.clear()
	if kind == Kind.CONTEST:
		for rival: String in RIVALS:
			_rival_tasks.append(WorkerThreadPool.add_task(_fly_rival.bind(rival, _weather.duplicate(), round_index), false, "F3F rival"))


func is_finished() -> bool:
	return kind == Kind.CONTEST and _is_recorded and round_index + 1 >= race.rounds and race.is_round_complete(round_index)


func hand() -> Vector3:
	return course.start + _arena.hand_start + Vector3(0, THROW_HEIGHT, 0)


func throw_heading_deg() -> float:
	return fposmod(rad_to_deg(atan2(course.to_valley.x, -course.to_valley.z)), 360.0)


## The aircraft is in the hand of the helper. Returns true when it is thrown.
func wait(throttle: float, delta: float) -> bool:
	flight.wait(delta)
	_was_throttle_low = _was_throttle_low or throttle < LOW_THROTTLE
	if flight.state == SlopeRaceFlight.State.WAITING and _was_throttle_low and throttle > HIGH_THROTTLE:
		launch()
	return flight.state == SlopeRaceFlight.State.LAUNCHED


func launch() -> void:
	if is_waiting():
		flight.launch()


func give_up() -> void:
	if flight and not flight.is_over():
		flight.give_up()


## Called after every step of the flight.
func observe(simulator: FlightSimulator, telemetry: Dictionary, delta: float) -> void:
	var pose := simulator.get_transform()
	flight.observe(course.places_of(_aircraft.contacts, pose), telemetry.on_ground, telemetry.crashed, _arena.is_water(pose.origin.x, pose.origin.z), delta)
	update_wind(simulator, delta)


func update_wind(simulator: FlightSimulator, delta: float) -> void:
	var wind := simulator.wind_at(course.start + Vector3(0, 3, 0))
	flight.observe_wind(Vector2(wind.x, wind.z).length(), rad_to_deg(Vector3(wind.x, 0, wind.z).angle_to(-course.to_valley)), delta)


func _process(_delta: float) -> void:
	if not is_active() or flight == null:
		return
	if flight.state == SlopeRaceFlight.State.OVER and not _is_recorded:
		_is_recorded = true
		race.record(round_index, PLAYER, flight.time, flight.failure, flight.penalty)
		if flight.is_valid() and (best_time <= 0.0 or flight.time < best_time):
			best_time = flight.time
			is_new_record = true
			_save_record()
	# The results arrive a moment after the tasks have ended.
	if not _rival_tasks.is_empty() and _rival_flights.size() == RIVALS.size():
		_wait_for_rivals()
		for rival: String in _rival_flights:
			var other: SlopeRaceFlight = _rival_flights[rival]
			race.record(round_index, rival, other.time, other.failure, other.penalty)


func _fly_rival(rival: String, weather: Dictionary, index: int) -> void:
	var aircraft := SlopeRace.with_ballast(_unloaded_aircraft, race.sensible_ballast(_unloaded_aircraft, weather.wind_speed))
	var simulator := FlightSimulator.new()
	simulator.load_aircraft(JSON.stringify(aircraft), 100 * (index + 1) + RIVALS.keys().find(rival))
	_arena.hand_over(simulator)
	simulator.set_weather(weather)
	var racer := SlopeRacer.new(simulator, aircraft, RIVALS[rival])
	var result := racer.fly(simulator, course, aircraft, race.rules, hand(), throw_heading_deg())
	_store_rival.call_deferred(rival, result, index)


func _store_rival(rival: String, result: SlopeRaceFlight, index: int) -> void:
	if is_active() and index == round_index:
		_rival_flights[rival] = result


func _wait_for_rivals() -> void:
	for task in _rival_tasks:
		WorkerThreadPool.wait_for_task_completion(task)
	_rival_tasks.clear()


func _on_base_passed(_index: int, legs_flown: int) -> void:
	base_signalled.emit(legs_flown == int(race.rules.course.legs) - 1)
	if legs_flown == int(race.rules.course.legs) - 1:
		announced.emit("Letzte Strecke", 1.5)


static func records() -> Dictionary:
	var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string(UserFiles.path(RECORDS_FILE))) if FileAccess.file_exists(UserFiles.path(RECORDS_FILE)) else null
	return saved if saved is Dictionary else {}


func _save_record() -> void:
	var all := records()
	all[_aircraft.name] = best_time
	var file := FileAccess.open(UserFiles.path(RECORDS_FILE), FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(all, "\t"))
	else:
		announced.emit("Die Bestzeit konnte nicht gespeichert werden", 5.0)


## What the display shows: a headline and lines below it.
func describe() -> Dictionary:
	var rules := race.rules
	var legs := int(rules.course.legs)
	var turn := "Durchgang %d von %d" % [round_index + 1, race.rounds] if kind == Kind.CONTEST else "Training"
	var title := "F3F · %s" % turn
	var lines: Array[String] = []
	match flight.state:
		SlopeRaceFlight.State.WAITING:
			title += " · Start in höchstens %.0f s" % ceilf(rules.launch.seconds_to_launch - flight.seconds)
			lines.append("Leertaste oder Gasknüppel nach vorn wirft das Modell, der Motor bleibt aus")
			lines.append("Erst %s über Basis A (rote Flaggen) hinaus, dann zehn Strecken zwischen den Flaggen" % ("links" if course.is_base_b_on_the_right() else "rechts"))
		SlopeRaceFlight.State.LAUNCHED:
			title += " · Einflug in höchstens %.0f s" % ceilf(rules.launch.seconds_to_enter_course - flight.seconds)
			lines.append("Über Basis A hinaus und zurück in den Kurs")
		SlopeRaceFlight.State.ON_COURSE:
			title = "Strecke %d von %d nach %s     %.1f s" % [flight.legs + 1, legs, "B" if flight.legs % 2 == 0 else "A", flight.time]
		SlopeRaceFlight.State.CLIMBING_OUT:
			title = "%.2f s · jetzt über die Startebene steigen" % flight.time
		SlopeRaceFlight.State.LANDING:
			title = "%.2f s · jetzt landen" % flight.time
			lines.append("Im Umkreis von %.0f m, nicht im Wasser" % flight.landing_radius)
		SlopeRaceFlight.State.REPEATED:
			title += " · Wind außerhalb der Grenzen, der Durchgang wird wiederholt"
			lines.append("Erlaubt sind %.0f bis %.0f m/s, höchstens %.0f° schräg zum Hang" % [rules.wind.slowest_m_s, rules.wind.fastest_m_s, rules.wind.largest_deviation_deg])
		SlopeRaceFlight.State.OVER:
			title += " · %.2f s" % flight.time if flight.is_valid() else " · 0 Punkte, %s" % flight.failure
	if flight.penalty > 0:
		lines.append("Strafpunkte: %d" % flight.penalty)
	if flight.is_over():
		if is_new_record:
			lines.append("Neue Bestzeit mit diesem Flugzeug")
		elif best_time > 0.0:
			lines.append("Bestzeit mit diesem Flugzeug: %.2f s" % best_time)
		if kind == Kind.CONTEST and flight.state == SlopeRaceFlight.State.OVER:
			lines.append_array(_table())
		lines.append("")
		lines.append("Eingabetaste: zurück zum Menü" if is_finished() else "Eingabetaste oder R: nächster Flug")
	elif flight.state != SlopeRaceFlight.State.WAITING:
		lines.append("G gibt den Flug auf")
	return {"title": Menu.with_commas(title), "text": Menu.with_commas("\n".join(lines))}


func _table() -> Array[String]:
	if not race.is_round_complete(round_index):
		return ["", "Die anderen fliegen noch"]
	var lines: Array[String] = ["", "%-7s %9s %7s %8s" % ["", "Zeit", "Punkte", "Gesamt"]]
	var place := 0
	for entry in race.standings():
		place += 1
		var result: Dictionary = race.results[round_index][entry.pilot]
		lines.append("%d. %-7s %6s %7.0f %8.0f" % [place, entry.pilot, "%.2f" % result.time if result.time > 0.0 else "-", race.points(round_index, entry.pilot), entry.total])
	if race.discards() > 0:
		lines.append("Der schlechteste Durchgang ist gestrichen" if race.discards() == 1 else "Die zwei schlechtesten Durchgänge sind gestrichen")
	if is_finished():
		var winner: String = race.standings()[0].pilot
		lines.append("Gewonnen!" if winner == PLAYER else "%s gewinnt" % winner)
	return lines
