class_name Contest
extends Node3D
## A competition class for the player: training alone, or a contest against computer pilots who fly the same aircraft.
## The rivals are computed in the background. What differs between the classes is in the classes that extend this one.

signal announced(text: String, seconds: float)
signal horn_sounded(is_long: bool)

enum Kind { NONE, TRAINING, CONTEST }

const PLAYER := "Du"
const RIVALS := {"Mira": 1.0, "Jonas": 0.6, "Kolja": 0.25}  # name -> skill
const THROW_HEIGHT := 1.9
const LOW_THROTTLE := 0.2
const HIGH_THROTTLE := 0.5

var title := ""
var kind := Kind.NONE
var scores: ContestScores
var round_index := 0
var ballast_kg := 0.0
var best := 0.0  # of this aircraft, 0 without one
var is_new_record := false

var _arena: Arena
var _folder := ""  # of the aircraft
var _aircraft := {}  # with ballast
var _unloaded_aircraft := {}
var _weather := {}
var _rival_tasks: Array[int] = []
var _rival_results := {}  # name -> what _fly_rival returned
var _was_throttle_low := false
var _is_recorded := false


func _exit_tree() -> void:
	_wait_for_rivals()


func is_possible_at(_place: Arena) -> bool:
	return false


func is_active() -> bool:
	return kind != Kind.NONE


## The aircraft is in the hand of the helper.
func is_waiting() -> bool:
	return false


func is_flight_over() -> bool:
	return false


func begin(new_kind: Kind, rounds: int, arena: Arena, folder: String, aircraft: Dictionary, weather: Dictionary, ballast: float) -> void:
	end()
	kind = new_kind
	_arena = arena
	_folder = folder
	_unloaded_aircraft = aircraft
	_aircraft = with_ballast(aircraft, ballast)
	_weather = weather
	ballast_kg = ballast
	var pilots: Array[String] = [PLAYER]
	if kind == Kind.CONTEST:
		pilots.assign([PLAYER] + RIVALS.keys())
	scores = _new_scores(pilots, rounds)
	round_index = 0
	best = records().get(aircraft.name, 0.0)
	_is_recorded = false


func end() -> void:
	_wait_for_rivals()
	kind = Kind.NONE


func begin_round(_simulator: FlightSimulator) -> void:
	if _is_recorded:
		round_index += 1
	_wait_for_rivals()
	_was_throttle_low = false
	_is_recorded = false
	is_new_record = false
	_rival_results.clear()
	if kind == Kind.CONTEST:
		for rival: String in RIVALS:
			_rival_tasks.append(WorkerThreadPool.add_task(_compute_rival.bind(rival, _weather.duplicate(), round_index), false, "Rival"))


func is_finished() -> bool:
	return kind == Kind.CONTEST and _is_recorded and round_index + 1 >= scores.rounds and scores.is_round_complete(round_index)


func hand() -> Vector3:
	return Vector3.ZERO


func throw_heading_deg() -> float:
	return 0.0


func throw_speed() -> float:
	return 9.0


## Called while the aircraft is in the hand. The throttle stick can throw it.
func wait(_simulator: FlightSimulator, throttle: float, _delta: float) -> void:
	_was_throttle_low = _was_throttle_low or throttle < LOW_THROTTLE
	if is_waiting() and _was_throttle_low and throttle > HIGH_THROTTLE:
		launch()


func launch() -> void:
	pass


func give_up() -> void:
	pass


## Whether the space bar has to open the throttle, or to close it, before anything else happens.
func throttle_for_space_bar(throttle: float) -> float:
	return throttle


func allowed_throttle(_throttle: float) -> float:
	return 0.0


## Called after every step of the flight.
func observe(_simulator: FlightSimulator, _telemetry: Dictionary, _throttle: float, _delta: float) -> void:
	pass


## What the display shows: a headline and lines below it.
func describe() -> Dictionary:
	return {"title": title, "text": ""}


func records() -> Dictionary:
	var file := UserFiles.path(_records_file())
	var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string(file)) if FileAccess.file_exists(file) else null
	return saved if saved is Dictionary else {}


## The same aircraft with ballast at its centre of gravity.
static func with_ballast(aircraft: Dictionary, ballast: float) -> Dictionary:
	var loaded := aircraft.duplicate()
	loaded.mass_kg = aircraft.mass_kg + ballast
	loaded.cruise_speed_m_s = aircraft.cruise_speed_m_s * sqrt(loaded.mass_kg / aircraft.mass_kg)
	return loaded


func _new_scores(pilots: Array[String], rounds: int) -> ContestScores:
	return ContestScores.new(pilots, rounds)


func _records_file() -> String:
	return ""


## Runs in the background and returns the result of the rival.
func _fly_rival(_rival: String, _conditions: Dictionary, _index: int) -> Variant:
	return null


func _record_rival(_rival: String, _result: Variant) -> void:
	pass


func _process(_delta: float) -> void:
	# The results arrive a moment after the tasks have ended.
	if is_active() and not _rival_tasks.is_empty() and _rival_results.size() == RIVALS.size():
		_wait_for_rivals()
		for rival: String in _rival_results:
			_record_rival(rival, _rival_results[rival])


func _compute_rival(rival: String, weather: Dictionary, index: int) -> void:
	_store_rival.call_deferred(rival, _fly_rival(rival, weather, index), index)


func _store_rival(rival: String, result: Variant, index: int) -> void:
	if is_active() and index == round_index:
		_rival_results[rival] = result


func _wait_for_rivals() -> void:
	for task in _rival_tasks:
		WorkerThreadPool.wait_for_task_completion(task)
	_rival_tasks.clear()


func _save_record() -> void:
	var all := records()
	all[_aircraft.name] = best
	var file := FileAccess.open(UserFiles.path(_records_file()), FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(all, "\t"))
	else:
		announced.emit("Die Bestleistung konnte nicht gespeichert werden", 5.0)


## "Durchgang 2 von 4" or "Training".
func _round_name() -> String:
	return "%s · %s" % [title, "Durchgang %d von %d" % [round_index + 1, scores.rounds] if kind == Kind.CONTEST else "Training"]


func _what_next() -> String:
	return "Eingabetaste: zurück zum Menü" if is_finished() else "Eingabetaste oder R: nächster Flug"


## Scores of this round. value_title and value_text: the column with what was flown.
func _table(value_title: String, value_text: Callable) -> Array[String]:
	if not scores.is_round_complete(round_index):
		return ["", "Die anderen fliegen noch"]
	var lines: Array[String] = ["", "%-7s %9s %7s %8s" % ["", value_title, "Punkte", "Gesamt"]]
	var place := 0
	for entry in scores.standings():
		place += 1
		var result: Dictionary = scores.results[round_index][entry.pilot]
		lines.append("%d. %-7s %6s %7.0f %8.0f" % [place, entry.pilot, value_text.call(result) if result.failure == "" else "-", scores.points(round_index, entry.pilot), entry.total])
	if scores.discards() > 0:
		lines.append("Der schlechteste Durchgang ist gestrichen" if scores.discards() == 1 else "Die zwei schlechtesten Durchgänge sind gestrichen")
	if is_finished():
		var winner: String = scores.standings()[0].pilot
		lines.append("Gewonnen!" if winner == PLAYER else "%s gewinnt" % winner)
	return lines
