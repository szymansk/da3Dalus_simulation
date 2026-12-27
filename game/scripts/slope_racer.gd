class_name SlopeRacer
extends RefCounted
## Flies the F3F course by itself, as a rival and as a test pilot.

const THROW_SPEED := 10.0  # m/s over the ground, with a run
const STEP := 1.0 / 60.0
const STRAIGHT_SECONDS := 2.0  # after the throw, out into the lift

## skill 0..1: how hard the turns are and how low and close to the edge the course is flown.
var skill := 1.0

var _cruise := 10.0
var _elevator_per_lift := 0.0  # stick for the lift coefficient of cruise
var _has_ailerons := true
var _turns_in := false
var _last_bank := 0.0


func _init(simulator: FlightSimulator, aircraft: Dictionary, pilot_skill: float) -> void:
	skill = pilot_skill
	var cruise_speed: float = aircraft.cruise_speed_m_s
	_cruise = cruise_speed
	_has_ailerons = (aircraft.strips as Array).any(func(strip: Dictionary) -> bool: return strip.mix.get("aileron", 0.0) != 0.0)
	var slow := simulator.trim_level_flight(cruise_speed)
	var fast := simulator.trim_level_flight(1.5 * cruise_speed)
	if slow.converged and fast.converged:
		simulator.set_trim(slow.aileron, slow.elevator, 0.0)
		_elevator_per_lift = (slow.elevator - fast.elevator) / (1.0 - 1.0 / 2.25)


func steer(simulator: FlightSimulator, course: SlopeCourse, flight: SlopeRaceFlight) -> Dictionary:
	var is_towards_b := heads_for_b(flight, course, simulator)
	var is_launched := flight.state == SlopeRaceFlight.State.LAUNCHED
	var pose := simulator.get_transform()
	var velocity := simulator.get_velocity()
	var telemetry := simulator.get_telemetry()
	var wind := simulator.wind_at(pose.origin)
	var place := course.place(pose.origin)
	var speed := maxf(telemetry.airspeed, 5.0)
	# Along the course, at a chosen distance in front of the edge, against the wind as far as needed.
	var wanted_distance := (lerpf(18.0, 13.0, skill) if _has_ailerons else lerpf(23.0, 19.0, skill)) + course.safety_distance
	var to_valley := clampf((wanted_distance + place.z) * 0.25, -4.0, 4.0)
	var across := clampf((to_valley - wind.dot(course.to_valley)) / speed, -0.9, 0.9)
	var ahead := (1.0 if is_towards_b else -1.0) * sqrt(1.0 - across * across)
	var wanted := course.along * ahead + course.to_valley * across
	if is_launched and flight.seconds < STRAIGHT_SECONDS:
		wanted = course.to_valley
	var nose := -pose.basis.z
	var error := wrapf(atan2(-wanted.x, -wanted.z) - atan2(-nose.x, -nose.z), -PI, PI)  # positive is to the left
	if absf(error) > 1.9:  # always turn away from the slope
		var is_valley_left := (-nose).cross(Vector3.UP).dot(course.to_valley) > 0.0
		error = absf(error) if is_valley_left else -absf(error)
	var available := 1.8 * pow(speed / _cruise, 2.0)
	var hardest := clampf(minf(available, lerpf(3.5, 6.0, skill)), 1.05, 8.0)
	var steepest := acos(minf(1.0, 1.25 / hardest))  # keeps a reserve to hold the height
	if is_launched or not _has_ailerons:
		steepest = minf(steepest, 0.7 if is_launched else lerpf(0.6, 0.8, skill))
	var wanted_bank := clampf(-error * 2.5, -steepest, steepest)
	var bank := atan2(-pose.basis.x.y, pose.basis.y.y)
	# Height above the starting area; speed comes first.
	var wanted_height := lerpf(8.0, 3.0, skill) if _has_ailerons and not is_launched else 10.0
	var wanted_climb := clampf((wanted_height - place.y) * 0.7, -5.0, 4.0)
	var slowest := maxf(_cruise, Vector2(wind.x, wind.z).length() + 3.0)  # else the wind carries it over the edge
	if speed < 1.05 * slowest:
		wanted_climb = minf(wanted_climb, (speed - 0.95 * slowest) * 1.5)
	if telemetry.height_above_ground < 3.0:
		wanted_climb = maxf(wanted_climb, 1.0)
	var pull := clampf((1.0 + (wanted_climb - velocity.y) * 0.25) / maxf(cos(bank), 0.16), -0.5, hardest)
	var stick: float = _elevator_per_lift * (pull * pow(_cruise / speed, 2.0) - 1.0) + 0.04 * (pull - telemetry.load_factor)
	var roll_gain := 0.9 * minf(1.0, _cruise / speed * 1.3)
	var roll_rate := wrapf(bank - _last_bank, -PI, PI) / STEP
	_last_bank = bank
	var roll := clampf((wanted_bank - bank) * roll_gain - (0.0 if _has_ailerons else 0.25 * roll_rate), -1.0, 1.0)
	return {"aileron": roll, "elevator": clampf(stick, -0.8, 1.0), "rudder": clampf(wanted_bank * 0.2, -0.3, 0.3) if _has_ailerons else roll}


## A whole flight as fast as the computer can. The simulator already has its weather, terrain and trim.
func fly(simulator: FlightSimulator, course: SlopeCourse, aircraft: Dictionary, rules: Dictionary, hand: Vector3, into_wind_deg: float) -> SlopeRaceFlight:
	var flight := SlopeRaceFlight.new(rules)
	simulator.throw_by_hand(hand, into_wind_deg, THROW_SPEED)
	flight.launch()
	_turns_in = false
	while flight.state in [SlopeRaceFlight.State.LAUNCHED, SlopeRaceFlight.State.ON_COURSE, SlopeRaceFlight.State.CLIMBING_OUT] and flight.time < 300.0:
		var sticks := steer(simulator, course, flight)
		simulator.step(STEP, sticks.aileron, sticks.elevator, sticks.rudder, 0.0, 0.0)
		var pose := simulator.get_transform()
		var telemetry := simulator.get_telemetry()
		var is_in_water: bool = pose.origin.y < 0.0
		flight.observe(course.places_of(aircraft.contacts, pose), telemetry.on_ground, telemetry.crashed or is_in_water, is_in_water, STEP)
	flight.skip_landing()
	if not flight.is_over():
		flight.give_up()
	return flight


## Before the course: out beyond Base A first, with room for the turn.
func heads_for_b(flight: SlopeRaceFlight, course: SlopeCourse, simulator: FlightSimulator) -> bool:
	if flight.state == SlopeRaceFlight.State.LAUNCHED:
		_turns_in = _turns_in or course.place(simulator.get_transform().origin).x < -25.0
		return _turns_in
	return flight.legs % 2 == 0
