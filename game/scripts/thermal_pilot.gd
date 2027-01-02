class_name ThermalPilot
extends RefCounted
## Flies F5J by itself: climbs with the motor, circles in thermals and lands at the spot when the time is up.
## It knows where thermals are within its sight, as pilots do from birds, clouds and other models.

const STEP := 1.0 / 60.0
const POSE_INTERVAL := 6  # steps between recorded poses
const CIRCLE := 24.0  # m, radius in a thermal
const CIRCUIT_SECONDS := 44.0  # before the end of the working time the model leaves its circle for the landing
const CIRCUIT_HEIGHT := 14.0
const TURN_HEIGHT := 4.5  # lost while turning into the wind
const HOLDING_CIRCLE := 22.0
const GLIDE_SHARE := 0.8  # of the glide ratio in calm air, what is left of it in gusts and corrections

const SLIDE_DECELERATION := 4.0  # twice that on grass, m/s²

enum Landing { CIRCLE, DOWNWIND, FINAL }

## skill 0..1: sees farther, starts lower and lands more precisely.
var skill := 1.0
var poses: Array[Transform3D] = []  # every POSE_INTERVAL steps from the start signal
var highest := 0.0

var _cruise := 10.0
var _has_ailerons := true
var _glide := 14.0  # m forward for one down
var _sink_error := 0.0  # summed up on the final approach, m
var _spot := Vector3.ZERO
var _thermal := Vector2.INF
var _until_choice := 0.0
var _is_going_home := false
var _landing := Landing.CIRCLE
var _last_bank := 0.0
var _strong_wind := false
var _headwind_home := 0.0  # m/s
var _direction := 0.0  # of the present circle, +1 is to the left


## simulator: not yet in flight, it tells how well the aircraft glides.
func _init(simulator: FlightSimulator, aircraft: Dictionary, spot: Vector3, pilot_skill: float) -> void:
	skill = pilot_skill
	_spot = spot
	_cruise = aircraft.cruise_speed_m_s
	var level := simulator.trim_level_flight(_cruise)
	if level.converged and level.thrust > 0.0:
		_glide = clampf(aircraft.mass_kg * 9.81 / level.thrust, 6.0, 25.0)
	_has_ailerons = (aircraft.strips as Array).any(func(strip: Dictionary) -> bool: return strip.mix.get("aileron", 0.0) != 0.0)


func steer(simulator: FlightSimulator, flight: DurationFlight, delta: float) -> Dictionary:
	var pose := simulator.get_transform()
	var telemetry := simulator.get_telemetry()
	var from_spot := pose.origin - _spot
	var flat := Vector2(from_spot.x, from_spot.z)
	var here := Vector2(pose.origin.x, pose.origin.z)
	var height := from_spot.y
	highest = maxf(highest, height)
	if flight.state == DurationFlight.State.MOTOR:
		_choose_thermal(simulator, here, height, delta)
		var heading := _heading_of(pose)
		if flight.motor_time > 3.2 and _thermal.is_finite():
			heading = _heading_to(_thermal - here)
		# Without a thermal in sight every metre up to 200 m is worth its half point.
		var enough := lerpf(170.0, 95.0, skill) if _thermal.is_finite() else lerpf(150.0, 190.0, skill)
		var pitch := clampf(0.3 + (telemetry.airspeed - 1.05 * _cruise) * 0.1, -0.1, 0.8)
		return _hold(pose, heading, pitch, 0.5, 0.0 if height > enough and flight.motor_time > 3.2 else 1.0, delta)
	var wind := simulator.wind_at(_spot + Vector3(0, 10, 0))
	var wind_here := simulator.wind_at(pose.origin)
	_headwind_home = Vector2(wind_here.x, wind_here.z).dot(flat.normalized())
	var home_speed := _cruise + 0.5 * maxf(_headwind_home, 0.0)
	var downwind := Vector2(wind.x, wind.z).normalized() if Vector2(wind.x, wind.z).length() > 0.3 else Vector2(1, 0)
	# No higher than the remaining time needs, and down again in time.
	var sink := _cruise / 15.0
	var glide_height := CIRCUIT_HEIGHT + maxf(0.0, flight.time_left - CIRCUIT_SECONDS) * sink
	var enough := glide_height + 40.0
	_is_going_home = _is_going_home or height > enough or height < _height_to_glide(flat.length()) + 22.0 or flight.time_left < 45.0 + flat.length() / _speed_home()
	if not _is_going_home:
		_choose_thermal(simulator, here, height, delta)
		if _thermal.is_finite():
			return _circle(pose, here - _thermal, CIRCLE, telemetry.airspeed, 0.97 * _cruise, delta)
		var waiting_place := -downwind * (150.0 if _strong_wind else 0.0)
		return _hold(pose, _heading_to(waiting_place - flat), _pitch_for(telemetry.airspeed, home_speed), 0.5, 0.0, delta)
	# A lift on the way home is welcome while there is time.
	if height > 60.0 and height < 0.7 * enough and flight.time_left > 90.0 + flat.length() / _speed_home():
		_is_going_home = false
	var headwind := Vector2(wind.x, wind.z).length()
	# It slides on after touching down, so it has to do that before the spot.
	var slide := pow(maxf(0.8 * _cruise - headwind, 2.0), 2) / SLIDE_DECELERATION
	flat -= downwind * slide
	var way := flat.length()
	var home := _heading_to(-flat)
	# Height lost on the way to the spot against the wind.
	var needed: float = way / (GLIDE_SHARE * _glide) * telemetry.airspeed / maxf(telemetry.airspeed - headwind, 3.0)
	if _landing == Landing.CIRCLE and height < CIRCUIT_HEIGHT + 2.0:
		_landing = Landing.DOWNWIND
	if _landing == Landing.DOWNWIND and height < needed + TURN_HEIGHT:
		_landing = Landing.FINAL
	if _landing == Landing.CIRCLE:
		# Too high: faster and steeper.
		var surplus := clampf((height - glide_height) / 15.0, 0.0, 1.0)
		var speed := maxf(_cruise * (1.0 + 0.8 * surplus), home_speed if way > 60.0 else 0.0)
		return _circle(pose, flat - downwind * 15.0, HOLDING_CIRCLE, telemetry.airspeed, speed, delta)
	if _landing == Landing.DOWNWIND:
		return _hold(pose, _heading_to(downwind), _pitch_for(telemetry.airspeed, _cruise), 0.7, 0.0, delta)
	var ahead := Vector2(-pose.basis.z.x, -pose.basis.z.z).normalized().dot(-flat)
	var is_facing := ahead > 0.6 * way
	if not is_facing and height > 2.5 and way > 4.0:
		return _hold(pose, home, _pitch_for(telemetry.airspeed, _cruise), 0.8, 0.0, delta)
	# Straight at the spot: down to it when too high, as far as it glides when too low.
	var wanted_climb: float = -telemetry.airspeed * clampf(height / maxf(ahead, 0.5), 0.0, 0.3)
	wanted_climb = maxf(wanted_climb, -0.9 - 1.2 * maxf(height, 0.0))  # flare
	_sink_error = clampf(_sink_error + (wanted_climb - telemetry.climb_rate) * delta, -2.0, 2.0)
	var pitch := clampf(wanted_climb / maxf(telemetry.airspeed, 5.0) + 0.04 + (wanted_climb - telemetry.climb_rate) * 0.06 + _sink_error * 0.06, -0.35, 0.12)
	if height > 0.8:
		pitch = minf(pitch, _pitch_for(telemetry.airspeed, 0.85 * _cruise) + 0.04)
	return _hold(pose, home if way > 8.0 and is_facing else _heading_of(pose), pitch, 0.6 if height > 3.0 else 0.2, 0.0, delta)


func _speed_home() -> float:
	return maxf(0.9 * _cruise - 0.5 * _headwind_home, 2.5)


## Height lost on the way back over this distance, against the wind.
func _height_to_glide(distance: float) -> float:
	return distance / (0.65 * _glide) * _cruise / _speed_home()


## The whole flight, as fast as the computer can, from the start signal until the model rests.
func fly(simulator: FlightSimulator, aircraft: Dictionary, competition: CompetitionClass, hand: Vector3, into_wind_deg: float, throw_speed: float, reaction: float) -> DurationFlight:
	var flight := DurationFlight.new(competition, 0.0)
	flight.wait(0.0)
	simulator.throw_by_hand(hand, into_wind_deg, throw_speed)
	var count := 0
	var waited := 0.0
	var nose := nose_of(aircraft)
	while not flight.is_over():
		if count % POSE_INTERVAL == 0:
			poses.append(simulator.get_transform())
		count += 1
		if waited < reaction:
			waited += STEP
			flight.wait(STEP)
			if waited >= reaction:
				flight.launch()
			continue
		var sticks := {"aileron": 0.0, "elevator": 0.0, "rudder": 0.0, "throttle": 0.0}
		if flight.is_in_the_air():
			sticks = steer(simulator, flight, STEP)
		simulator.step(STEP, sticks.aileron, sticks.elevator, sticks.rudder, flight.allowed_throttle(sticks.throttle), 0.0)
		var telemetry := simulator.get_telemetry()
		var pose := simulator.get_transform()
		var from_spot := pose * nose - _spot
		flight.observe(pose.origin.y - _spot.y, Vector2(from_spot.x, from_spot.z).length(), sticks.throttle, telemetry.on_ground or telemetry.crashed,
				0.0 if telemetry.crashed else simulator.get_velocity().length(), telemetry.wing_broken and not telemetry.crashed, STEP)
	poses.append(simulator.get_transform())
	return flight


static func nose_of(aircraft: Dictionary) -> Vector3:
	var foremost: Array = aircraft.contacts[0].position_m
	for contact: Dictionary in aircraft.contacts:
		if contact.position_m[0] > foremost[0]:
			foremost = contact.position_m
	return AircraftView.from_body(foremost)


func _choose_thermal(simulator: FlightSimulator, here: Vector2, height: float, delta: float) -> void:
	_until_choice -= delta
	# In strong wind a circling model would never come back.
	var wind := simulator.wind_at(simulator.get_transform().origin)
	if Vector2(wind.x, wind.z).length() > 0.55 * _cruise:
		_strong_wind = true
	if _strong_wind:
		_thermal = Vector2.INF
		return
	var candidates := simulator.get_thermals(maxf(height, 60.0))
	if _thermal.is_finite():  # it drifts and leans
		var nearest := INF
		var moved := _thermal
		for thermal in candidates:
			var at := Vector2(thermal.x, thermal.z)
			if at.distance_to(_thermal) < nearest and thermal.y > 0.25:
				nearest = at.distance_to(_thermal)
				moved = at
		_thermal = moved if nearest < 20.0 else Vector2.INF
	if _until_choice > 0.0 and _thermal.is_finite():
		return
	_until_choice = 6.0
	var sight := lerpf(250.0, 700.0, skill)
	var best := 0.0
	var chosen := Vector2.INF
	for thermal in candidates:
		var at := Vector2(thermal.x, thermal.z)
		var way := at.distance_to(here)
		var back := at.distance_to(Vector2(_spot.x, _spot.z))
		if way > sight or thermal.y < 0.35 or way / 9.0 + _height_to_glide(back) > height + 25.0:
			continue
		var value := thermal.y - way / 700.0 + (0.4 if at.distance_to(_thermal) < 1.0 else 0.0)
		if value > best:
			best = value
			chosen = at
	_thermal = chosen


func _circle(pose: Transform3D, offset: Vector2, radius: float, airspeed: float, speed: float, delta: float) -> Dictionary:
	var distance := offset.length()
	if distance > 2.5 * radius:
		_direction = 0.0
		return _hold(pose, _heading_to(-offset), _pitch_for(airspeed, speed), 0.6, 0.0, delta)
	var forward := -pose.basis.z
	if _direction == 0.0:
		_direction = 1.0 if offset.x * forward.z - offset.y * forward.x < 0.0 else -1.0
	var tangent := Vector2(offset.y, -offset.x).normalized() * _direction
	var inward := clampf((distance - radius) * 0.05, -0.7, 0.9)
	var wanted := (tangent - offset.normalized() * inward).normalized()
	var steady := atan(airspeed * airspeed / (9.81 * radius)) * _direction
	return _hold(pose, _heading_to(wanted), _pitch_for(airspeed, speed), 1.0 if speed > 1.3 * _cruise else 0.75, 0.0, delta, clampf(steady, -0.75, 0.75))


static func _pitch_for(airspeed: float, speed: float) -> float:
	return clampf((airspeed - speed) * 0.07 - 0.04, -0.35, 0.2)


static func _heading_of(pose: Transform3D) -> float:
	return atan2(pose.basis.z.x, pose.basis.z.z)


## Angle as atan2(-x, -z): positive turns to the left.
static func _heading_to(direction: Vector2) -> float:
	return atan2(-direction.x, -direction.y)


## steady_bank: for a circle, positive to the left.
func _hold(pose: Transform3D, heading: float, pitch: float, steepest: float, throttle: float, delta: float, steady_bank := 0.0) -> Dictionary:
	var error := wrapf(heading - _heading_of(pose), -PI, PI)
	var wanted_bank := clampf(-error * 1.2 - steady_bank, -steepest, steepest)
	var bank := atan2(-pose.basis.x.y, pose.basis.y.y)
	var bank_rate := wrapf(bank - _last_bank, -PI, PI) / delta
	_last_bank = bank
	var nose := asin(clampf(-pose.basis.z.y, -1.0, 1.0))
	var roll := clampf((wanted_bank - bank) * 0.9 - (0.0 if _has_ailerons else 0.25 * bank_rate), -0.8, 0.8)
	return {"aileron": roll, "elevator": clampf((pitch - nose) * 1.4 + absf(bank) * 0.2, -0.5, 0.7), "rudder": clampf(wanted_bank * 0.2, -0.3, 0.3) if _has_ailerons else roll, "throttle": throttle}
