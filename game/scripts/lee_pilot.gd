class_name LeePilot
extends RefCounted
## Flies out of the lee by itself, straight against the wind. Shows how short a motor run is enough.

const STEP := 1.0 / 60.0

var motor_seconds := 0.0  # how long it lets the motor run

var _cruise := 10.0
var _elevator_per_lift := 0.0  # stick for the lift coefficient of cruise
var _has_ailerons := true


func _init(simulator: FlightSimulator, aircraft: Dictionary, wanted_motor_seconds: float) -> void:
	motor_seconds = wanted_motor_seconds
	_cruise = aircraft.cruise_speed_m_s
	_has_ailerons = (aircraft.strips as Array).any(func(strip: Dictionary) -> bool: return strip.mix.get("aileron", 0.0) != 0.0)
	var slow := simulator.trim_level_flight(_cruise)
	var fast := simulator.trim_level_flight(1.5 * _cruise)
	if slow.converged and fast.converged:
		simulator.set_trim(slow.aileron, slow.elevator, 0.0)
		_elevator_per_lift = (slow.elevator - fast.elevator) / (1.0 - 1.0 / 2.25)


func steer(simulator: FlightSimulator, course: SlopeCourse, flight: LeeFlight) -> Dictionary:
	var pose := simulator.get_transform()
	var velocity := simulator.get_velocity()
	var telemetry := simulator.get_telemetry()
	var wind := simulator.wind_at(pose.origin)
	var speed := maxf(telemetry.airspeed, 5.0)
	var in_front := LeeContest.distance_in_front(course, pose.origin)
	var height := pose.origin.y - course.start.y
	var is_motor_wanted := flight.motor_seconds < motor_seconds
	# Against the wind, and fast enough to get ahead. Beyond the edge the lift does the rest.
	var target := maxf(1.05 * _cruise, Vector2(wind.x, wind.z).length() + 5.0)
	var wanted_climb := clampf((speed - target) * 1.5, -8.0, 8.0)
	if in_front > 0.0:
		wanted_climb = minf(wanted_climb, (12.0 - height) * 0.7)
	if telemetry.height_above_ground < 4.0:
		wanted_climb = maxf(wanted_climb, 0.5)
	var wanted := course.to_valley
	if in_front > 15.0:
		wanted = (course.along + course.to_valley * clampf(-wind.dot(course.to_valley) / speed, 0.0, 0.9)).normalized()
	var nose := -pose.basis.z
	var error := wrapf(atan2(-wanted.x, -wanted.z) - atan2(-nose.x, -nose.z), -PI, PI)
	var bank := atan2(-pose.basis.x.y, pose.basis.y.y)
	var wanted_bank := clampf(-error * 1.5, -0.6, 0.6)
	var hardest := clampf(1.8 * pow(speed / _cruise, 2.0), 1.05, 4.0)
	var pull := clampf((1.0 + (wanted_climb - velocity.y) * 0.25) / maxf(cos(bank), 0.3), 0.0, hardest)
	var stick: float = _elevator_per_lift * (pull * pow(_cruise / speed, 2.0) - 1.0) + 0.04 * (pull - telemetry.load_factor)
	var roll := clampf((wanted_bank - bank) * 0.9 * minf(1.0, _cruise / speed * 1.3), -1.0, 1.0)
	return {"aileron": roll, "elevator": clampf(stick, -0.8, 1.0), "rudder": clampf(wanted_bank * 0.2, -0.3, 0.3) if _has_ailerons else roll, "throttle": 1.0 if is_motor_wanted else 0.0}


## A whole flight as fast as the computer can. The simulator already has its weather and terrain.
func fly(simulator: FlightSimulator, course: SlopeCourse, aircraft: Dictionary, from: Vector3, heading_deg: float, speed: float) -> LeeFlight:
	var flight := LeeFlight.new()
	simulator.launch(from, heading_deg, speed)
	flight.launch()
	while not flight.is_over():
		var sticks := steer(simulator, course, flight)
		var throttle := flight.allowed_throttle(sticks.throttle)
		simulator.step(STEP, sticks.aileron, sticks.elevator, sticks.rudder, throttle, 0.0)
		var telemetry := simulator.get_telemetry()
		var at := simulator.get_transform().origin
		flight.observe(LeeContest.distance_in_front(course, at), at.y - course.start.y, throttle, LeeContest.used_wh(aircraft, telemetry), telemetry.on_ground or telemetry.crashed or at.y < 0.0 and course.start.y < 20.0, STEP)
	return flight
