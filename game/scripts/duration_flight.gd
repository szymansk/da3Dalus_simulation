class_name DurationFlight
extends RefCounted
## One F5J flight as the timekeeper sees it: launch with the motor running, start height, duration and spot landing.

signal penalty_given(points: int, reason: String)
signal changed(state: State)

enum State { PREPARING, WAITING, MOTOR, GLIDING, STOPPING, OVER }

const START_HEIGHT_SECONDS := 10.0  # after the motor has stopped, 5.5.11.1.3 h) i)
const SHORTEST_MOTOR_RUN := 3.0  # 5.5.11.10 e)
const SHORT_MOTOR_POINTS := 100
const LONGEST_OVERFLIGHT := 60.0  # 5.5.11.12 k)
const FARTHEST_LANDING := 75.0  # m, 5.5.11.7 d)
const REST_SECONDS := 1.0
const LONGEST_SLIDE := 15.0

var rules: CompetitionClass
var state := State.PREPARING
var seconds := 0.0  # of the present state
var time_left := 600.0  # of the working time
var flight_time := 0.0  # scored: from release to the first contact, within the working time
var motor_time := 0.0
var start_height := 0.0
var landing_distance := -1.0
var penalty := 0
var failure := ""  # why the flight scores zero

var _rest := 0.0
var _is_late := false  # touched down after the working time


func _init(competition: CompetitionClass, preparation: float) -> void:
	rules = competition
	time_left = rules.task.working_time_s[0]
	seconds = -preparation


func is_over() -> bool:
	return state == State.OVER


func is_in_the_air() -> bool:
	return state in [State.MOTOR, State.GLIDING]


func is_height_measured() -> bool:
	return state == State.MOTOR or state == State.GLIDING and seconds <= START_HEIGHT_SECONDS


## Until the model is thrown.
func wait(delta: float) -> void:
	seconds += delta
	if state == State.PREPARING:
		if seconds < 0.0:
			return
		_enter(State.WAITING)
		return
	time_left -= delta
	if time_left <= 0.0:
		_fail("nicht gestartet")


func launch() -> void:
	if state == State.WAITING:
		_enter(State.MOTOR)


func give_up() -> void:
	_fail("aufgegeben")


## The timer in the model allows one run and no more than thirty seconds.
func allowed_throttle(throttle: float) -> float:
	return throttle if state == State.MOTOR else 0.0


## height: above the ground at the landing spot. nose_distance: level distance of the nose to the spot.
func observe(height: float, nose_distance: float, throttle: float, is_touching: bool, speed: float, has_lost_part: bool, delta: float) -> void:
	if state in [State.PREPARING, State.WAITING, State.OVER]:
		return
	seconds += delta
	if is_in_the_air():
		if time_left > 0.0:
			flight_time += minf(delta, time_left)
		if is_height_measured():
			start_height = maxf(start_height, height)
		if has_lost_part:
			_fail("Teil im Flug verloren")
			return
	time_left -= delta
	if state == State.MOTOR:
		motor_time += delta
		if throttle < 0.05 or motor_time >= rules.launch.motor_run_max_s:
			if motor_time < SHORTEST_MOTOR_RUN:
				penalty += SHORT_MOTOR_POINTS
				penalty_given.emit(SHORT_MOTOR_POINTS, "Motor vor Ablauf von %.0f s aus" % SHORTEST_MOTOR_RUN)
			_enter(State.GLIDING)
	if is_in_the_air():
		if time_left < -LONGEST_OVERFLIGHT:
			_fail("Rahmenzeit um mehr als eine Minute überflogen")
		elif is_touching:
			_is_late = time_left < 0.0
			_enter(State.STOPPING)
	elif state == State.STOPPING:
		_rest = _rest + delta if speed < 0.3 else 0.0
		if _rest >= REST_SECONDS or seconds > LONGEST_SLIDE:
			landing_distance = nose_distance
			if landing_distance > FARTHEST_LANDING:
				_fail("weiter als %.0f m vom Landepunkt gelandet" % FARTHEST_LANDING)
			else:
				_enter(State.OVER)


func landing_points() -> int:
	if landing_distance < 0.0 or _is_late or failure != "":
		return 0
	for step: Dictionary in rules.scoring.landing_bonus:
		if landing_distance <= step.up_to_m:
			return int(step.points)
	return 0


## The rule does not say whether three points count for every metre once 200 m are exceeded; only the metres above are taken.
func height_deduction() -> float:
	var metres := floorf(start_height)
	var deduction: Dictionary = rules.scoring.start_height_deduction
	return minf(metres, deduction.breakpoint_m) * deduction.points_per_m + maxf(0.0, metres - deduction.breakpoint_m) * deduction.points_per_m_above


func score() -> float:
	if failure != "":
		return 0.0
	return maxf(0.0, floorf(flight_time + 1e-6) * rules.scoring.points_per_second - height_deduction() + landing_points())


func _fail(reason: String) -> void:
	failure = reason
	_enter(State.OVER)


func _enter(next: State) -> void:
	state = next
	seconds = 0.0
	changed.emit(state)
