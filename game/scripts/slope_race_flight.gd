class_name SlopeRaceFlight
extends RefCounted
## One F3F flight as the judges see it: launch, first crossing of Base A, ten legs, climb out and landing.

signal base_passed(index: int, legs_flown: int)  # 0 is Base A, 1 is Base B
signal penalty_given(points: int)
signal changed(state: State)

enum State { WAITING, LAUNCHED, ON_COURSE, CLIMBING_OUT, LANDING, OVER, REPEATED }

const ON_GROUND_SECONDS := 1.0  # a wing may brush the grass

var rules: Dictionary
var state := State.WAITING
var seconds := 0.0  # of the present state
var time := 0.0  # scored time
var is_timed := false
var legs := 0
var penalty := 0
var failure := ""  # why the flight scores zero
var landing_radius := 200.0  # m around the starting area

var _has_entered := false
var _was_outside := false  # the whole model was beyond Base A
var _front_before := INF  # places of the foremost and hindmost part, from Base A
var _back_before := INF
var _is_beyond_safety := false
var _grounded_seconds := 0.0
var _bad_wind_seconds := 0.0


func _init(race_rules: Dictionary) -> void:
	rules = race_rules


func is_flying() -> bool:
	return state in [State.LAUNCHED, State.ON_COURSE, State.CLIMBING_OUT, State.LANDING]


func is_over() -> bool:
	return state in [State.OVER, State.REPEATED]


func is_valid() -> bool:
	return state == State.OVER and failure == ""


## The starter's thirty seconds.
func wait(delta: float) -> void:
	seconds += delta
	if seconds > rules.launch.seconds_to_launch:
		_fail("nicht innerhalb von %.0f s gestartet" % rules.launch.seconds_to_launch)


func launch() -> void:
	_enter(State.LAUNCHED)


func give_up() -> void:
	_fail("aufgegeben")


## Computer pilots are not watched while they land.
func skip_landing() -> void:
	if state == State.LANDING:
		_enter(State.OVER)


## parts: places of the outermost points of the model on the course, see SlopeCourse.place.
func observe(parts: PackedVector3Array, is_on_ground: bool, is_crashed: bool, is_in_water: bool, delta: float) -> void:
	if not is_flying():
		return
	seconds += delta
	var front := -INF
	var back := INF
	var lowest := INF
	var deepest := -INF  # beyond the safety plane
	for part in parts:
		front = maxf(front, part.x)
		back = minf(back, part.x)
		lowest = minf(lowest, part.y)
		deepest = maxf(deepest, part.z)
	_watch_course(front, back, delta)
	_front_before = front
	_back_before = back
	if state in [State.LAUNCHED, State.ON_COURSE]:
		if deepest > 0.0 and not _is_beyond_safety:
			penalty += int(rules.penalties.safety_plane_points)
			penalty_given.emit(int(rules.penalties.safety_plane_points))
		_is_beyond_safety = deepest > 0.0
	elif state == State.CLIMBING_OUT:
		if lowest > 0.0:  # every part of the model
			_enter(State.LANDING)
		elif seconds > rules.climb_after_course.seconds:
			_fail("nach dem Kurs nicht innerhalb von %.0f s über die Startebene gestiegen" % rules.climb_after_course.seconds)
	_watch_ground(parts[0], is_on_ground, is_crashed, is_in_water, delta)


## Times are taken between two pictures, because the result counts hundredths.
func _watch_course(front: float, back: float, delta: float) -> void:
	var length: float = rules.course.length_m
	if state == State.LAUNCHED:
		if front < 0.0:
			_was_outside = true
		elif _was_outside:
			_has_entered = true
			is_timed = true
			time = delta * (1.0 - _share(_front_before, front, 0.0))
			_enter(State.ON_COURSE)
			base_passed.emit(0, 0)
			return
		if seconds > rules.launch.seconds_to_enter_course:
			is_timed = true
			time = seconds - rules.launch.seconds_to_enter_course
			_enter(State.ON_COURSE)
		return
	if state != State.ON_COURSE:
		return
	if not _has_entered:  # the time runs, but the first leg still begins with crossing Base A towards B
		time += delta
		if front < 0.0:
			_was_outside = true
		elif _was_outside:
			_has_entered = true
			base_passed.emit(0, 0)
		return
	var is_towards_b := legs % 2 == 0
	var is_passed := front >= length if is_towards_b else back <= 0.0
	if not is_passed:
		time += delta
		return
	var share := _share(_front_before, front, length) if is_towards_b else _share(_back_before, back, 0.0)
	legs += 1
	if legs == int(rules.course.legs):
		time += delta * share
		is_timed = false
		_enter(State.CLIMBING_OUT)
	else:
		time += delta
	base_passed.emit(1 if is_towards_b else 0, legs)


static func _share(before: float, after: float, line: float) -> float:
	return clampf((line - before) / (after - before), 0.0, 1.0) if is_finite(before) and absf(after - before) > 1e-6 else 1.0


func _watch_ground(place: Vector3, is_on_ground: bool, is_crashed: bool, is_in_water: bool, delta: float) -> void:
	_grounded_seconds = _grounded_seconds + delta if is_on_ground else 0.0
	if not is_crashed and _grounded_seconds < ON_GROUND_SECONDS:
		return
	if state in [State.LAUNCHED, State.ON_COURSE]:
		_fail("Flug nicht beendet")
	elif state == State.CLIMBING_OUT:
		_fail("nach dem Kurs nicht über die Startebene gestiegen")
	elif state == State.LANDING:
		if is_in_water or Vector2(place.x - rules.course.length_m / 2.0, place.z).length() > landing_radius:
			_fail("außerhalb des Landefelds gelandet")
		else:
			_enter(State.OVER)


## The round stops when the wind has been outside its limits for twenty seconds; the flight is then repeated.
## deviation_deg: from the line perpendicular to the course.
func observe_wind(speed: float, deviation_deg: float, delta: float) -> void:
	var limits: Dictionary = rules.wind
	var is_bad: bool = speed < limits.slowest_m_s or speed > limits.fastest_m_s or absf(deviation_deg) > limits.largest_deviation_deg
	_bad_wind_seconds = _bad_wind_seconds + delta if is_bad else 0.0
	if _bad_wind_seconds >= limits.seconds and state in [State.WAITING, State.LAUNCHED, State.ON_COURSE]:
		_enter(State.REPEATED)


func _fail(reason: String) -> void:
	failure = reason
	is_timed = false
	_enter(State.OVER)


func _enter(next: State) -> void:
	state = next
	seconds = 0.0
	changed.emit(state)
