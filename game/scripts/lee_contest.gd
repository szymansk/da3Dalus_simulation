class_name LeeContest
extends Contest
## Exercise: the model has been carried behind the edge. One short motor run has to bring it back into the lift.
## Every success moves the start farther back.

const FIRST_DISTANCE := 40.0  # m behind the edge
const FARTHER := 20.0
const FARTHEST := 160.0
const START_HEIGHT := 5.0  # m above the edge
const VOLTS_PER_CELL := 3.7

var flight: LeeFlight
var course := SlopeCourse.new()
var distance := FIRST_DISTANCE


func _ready() -> void:
	title = "Lee"
	add_child(course)
	course.visible = false


func is_possible_at(place: Arena) -> bool:
	return not place.slope_course.is_empty()


func is_waiting() -> bool:
	return is_active() and flight != null and flight.state == LeeFlight.State.WAITING


func is_flight_over() -> bool:
	return flight.is_over()


func begin(new_kind: Kind, rounds: int, arena: Arena, folder: String, aircraft: Dictionary, weather: Dictionary, ballast: float) -> void:
	super(new_kind, rounds, arena, folder, aircraft, weather, ballast)
	course.build(arena, 100.0)
	course.visible = true
	distance = FIRST_DISTANCE


func end() -> void:
	super()
	flight = null
	course.visible = false


func begin_round(simulator: FlightSimulator) -> void:
	super(simulator)
	if flight and flight.state == LeeFlight.State.SAFE:
		distance = minf(distance + FARTHER, FARTHEST)
	flight = LeeFlight.new()
	flight.motor_stopped.connect(func(seconds: float) -> void: announced.emit(Menu.with_commas("Motor aus nach %.1f s" % seconds), 2.5))


func hand() -> Vector3:
	return start_behind(course, _arena, distance)


func throw_heading_deg() -> float:
	return fposmod(rad_to_deg(atan2(course.to_valley.x, -course.to_valley.z)), 360.0)


## A bit faster than the wind that carried it there.
func throw_speed() -> float:
	return 3.0


func launch() -> void:
	if is_waiting():
		flight.launch()


func give_up() -> void:
	if flight and not flight.is_over():
		flight.give_up()


## Space lets the model go, starts the motor and stops it again.
func throttle_for_space_bar(throttle: float) -> float:
	if is_waiting():
		return 0.0
	return 0.0 if flight.is_motor_running() else 1.0 if flight.motor_seconds_left() > 0.0 else throttle


func allowed_throttle(throttle: float) -> float:
	return flight.allowed_throttle(throttle)


func observe(simulator: FlightSimulator, telemetry: Dictionary, throttle: float, delta: float) -> void:
	var at := simulator.get_transform().origin
	flight.observe(distance_in_front(course, at), at.y - course.start.y, throttle, used_wh(_aircraft, telemetry), telemetry.on_ground or telemetry.crashed, delta)


func _process(delta: float) -> void:
	if is_active() and flight and flight.is_over() and not _is_recorded:
		_is_recorded = true
		if flight.state == LeeFlight.State.SAFE:
			announced.emit("Zurück im Aufwind", 3.0)
			if distance > best:
				best = distance
				is_new_record = true
				_save_record()
	super(delta)


func _records_file() -> String:
	return "lee_records.json"


static func distance_in_front(slope: SlopeCourse, at: Vector3) -> float:
	return (at - slope.start).dot(slope.to_valley)


## Never closer to the ground than the height above the edge.
static func start_behind(slope: SlopeCourse, arena: Arena, metres: float) -> Vector3:
	var at := slope.start - slope.to_valley * metres
	at.y = maxf(slope.start.y, arena.height_at(at.x, at.z)) + START_HEIGHT
	return at


static func used_wh(aircraft: Dictionary, telemetry: Dictionary) -> float:
	var motor: Dictionary = aircraft.propulsion
	return (1.0 - telemetry.battery_left) * motor.battery_capacity_ah * motor.battery_cells * VOLTS_PER_CELL


func describe() -> Dictionary:
	var headline := "Raus aus dem Lee · Start %.0f m hinter der Kante" % distance
	var lines: Array[String] = []
	match flight.state:
		LeeFlight.State.WAITING:
			lines.append("Der Wind hat das Modell hinter die Kante getragen. Die Leertaste lässt es los.")
			lines.append("Der Motor darf einmal laufen, höchstens %.0f s. Leertaste oder Gasknüppel schaltet ihn ein und aus." % LeeFlight.LONGEST_MOTOR_RUN)
			lines.append("Geschafft: %.0f s ohne Motor gleiten, mindestens %.0f m vor der Kante und %.0f m darüber" % [LeeFlight.SAFE_SECONDS, LeeFlight.SAFE_DISTANCE, LeeFlight.SAFE_HEIGHT])
		LeeFlight.State.FLYING:
			headline = "Motor noch %.1f s" % flight.motor_seconds_left() if not flight.is_motor_spent else "Motor aus nach %.1f s" % flight.motor_seconds
			if flight.is_motor_running():
				headline = "Motor läuft, noch %.1f s" % flight.motor_seconds_left()
		LeeFlight.State.SAFE:
			headline += " · geschafft"
			lines.append("Motor %.1f s, %.2f Wh aus dem Akku, tiefster Punkt %.0f m %s der Kante" % [flight.motor_seconds, flight.energy_wh, absf(flight.lowest_height), "über" if flight.lowest_height >= 0.0 else "unter"])
			if is_new_record:
				lines.append("So weit hinter der Kante bist du mit diesem Flugzeug noch nie herausgekommen")
		LeeFlight.State.FAILED:
			headline += " · nicht geschafft, %s" % flight.failure
			lines.append("Motor %.1f s, %.2f Wh aus dem Akku" % [flight.motor_seconds, flight.energy_wh])
	if flight.is_over():
		if best > 0.0 and not is_new_record:
			lines.append("Bisher am weitesten mit diesem Flugzeug: %.0f m" % best)
		lines.append("")
		lines.append("Eingabetaste oder R: %s" % ("%.0f m hinter der Kante starten" % minf(distance + FARTHER, FARTHEST) if flight.state == LeeFlight.State.SAFE else "noch einmal"))
	elif flight.state == LeeFlight.State.FLYING:
		lines.append("G gibt den Flug auf")
	return {"title": Menu.with_commas(headline), "text": Menu.with_commas("\n".join(lines))}
