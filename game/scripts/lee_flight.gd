class_name LeeFlight
extends RefCounted
## One flight out of the lee: the motor may run once and not for long. Safe is who glides in front of the edge again.

signal motor_stopped(seconds: float)

enum State { WAITING, FLYING, SAFE, FAILED }

const LONGEST_MOTOR_RUN := 10.0  # s, own choice for a motor that only has to help out
const MOTOR_ON := 0.05  # throttle
const SAFE_DISTANCE := 10.0  # m in front of the edge
const SAFE_HEIGHT := 5.0  # m above the edge
const SAFE_SECONDS := 3.0  # without the motor
const LONGEST_FLIGHT := 120.0

var state := State.WAITING
var seconds := 0.0
var motor_seconds := 0.0
var energy_wh := 0.0
var lowest_height := INF  # above the edge
var failure := ""
var is_motor_spent := false

var _has_motor_run := false
var _safe_for := 0.0


func launch() -> void:
	if state == State.WAITING:
		state = State.FLYING


func is_over() -> bool:
	return state in [State.SAFE, State.FAILED]


func is_motor_running() -> bool:
	return _has_motor_run and not is_motor_spent


func motor_seconds_left() -> float:
	return 0.0 if is_motor_spent else LONGEST_MOTOR_RUN - motor_seconds


func allowed_throttle(throttle: float) -> float:
	return throttle if state == State.FLYING and not is_motor_spent else 0.0


func give_up() -> void:
	_fail("aufgegeben")


## in_front: metres in front of the edge, negative behind it. height: above the edge. used_wh: taken from the battery so far.
func observe(in_front: float, height: float, throttle: float, used_wh: float, has_touched: bool, delta: float) -> void:
	if state != State.FLYING:
		return
	seconds += delta
	energy_wh = used_wh
	lowest_height = minf(lowest_height, height)
	if not is_motor_spent:
		if throttle > MOTOR_ON:
			_has_motor_run = true
			motor_seconds += delta
		if _has_motor_run and (throttle <= MOTOR_ON or motor_seconds >= LONGEST_MOTOR_RUN):
			is_motor_spent = true
			motor_stopped.emit(motor_seconds)
	if has_touched:
		_fail("Boden berührt")
		return
	_safe_for = _safe_for + delta if in_front >= SAFE_DISTANCE and height >= SAFE_HEIGHT and not is_motor_running() else 0.0
	if _safe_for >= SAFE_SECONDS:
		state = State.SAFE
	elif seconds > LONGEST_FLIGHT:
		_fail("nicht zurück an die Kante gekommen")


func _fail(reason: String) -> void:
	failure = reason
	state = State.FAILED
