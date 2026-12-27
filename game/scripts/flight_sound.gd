class_name FlightSound
extends Node3D
## Motor, propeller and wind noise, made from loops computed at start.

const RATE := 44100
const LOOP_PROPELLER_SPEED := 600.0  # rad/s the propeller loops stand for
const POLE_PAIRS := 7  # of a common outrunner; its whine rises in this step

var _propeller := AudioStreamPlayer3D.new()
var _blade_noise := AudioStreamPlayer3D.new()  # rushing of the blades, once per blade
var _motor := AudioStreamPlayer3D.new()
var _air := AudioStreamPlayer3D.new()
var _impact := AudioStreamPlayer3D.new()
var _signal := AudioStreamPlayer.new()
var _last_leg_signal := AudioStreamPlayer.new()
var _time := 0.0
var has_surf := false
var _surf := AudioStreamPlayer.new()
var _surroundings := AudioStreamPlayer.new()  # wind in the grass and trees, birds


func _ready() -> void:
	var turns := 40
	var samples := int(RATE * turns * TAU / LOOP_PROPELLER_SPEED)
	var random := RandomNumberGenerator.new()
	random.seed = 1
	var propeller := PackedFloat32Array()
	for i in samples:
		var angle := TAU * turns * i / samples
		var value := 0.0
		for harmonic in range(1, 9):
			value += sin(2.0 * angle * harmonic + harmonic * harmonic) / pow(harmonic, 1.1)
		value += 0.35 * sin(14.0 * angle) + 0.25 * sin(angle)
		propeller.append(value * 0.22)
	_propeller.stream = _loop(propeller)
	var blade_noise := PackedFloat32Array()
	var motor := PackedFloat32Array()
	var last := 0.0
	for i in samples:
		var angle := TAU * turns * i / samples
		var hiss := random.randf_range(-1, 1)
		blade_noise.append((hiss - last) * 0.4 * (0.25 + 0.75 * pow(0.5 + 0.5 * cos(2.0 * angle), 3.0)))
		last = lerpf(last, hiss, 0.5)
		var turn := POLE_PAIRS * angle
		motor.append((0.5 * sin(2.0 * turn) + 0.3 * sin(6.0 * turn) + 0.12 * sin(12.0 * turn)) * (0.85 + 0.15 * cos(angle)) * 0.6)
	_blade_noise.stream = _loop(blade_noise)
	_motor.stream = _loop(motor)
	var air := PackedFloat32Array()
	var low := 0.0
	var length := RATE * 2
	for i in length:
		low = lerpf(low, random.randf_range(-1, 1), 0.12)
		air.append(low)
	var overlap := 4000
	for i in overlap:
		air[i] = lerpf(air[length - overlap + i], air[i], float(i) / overlap)
	air.resize(length - overlap)
	_air.stream = _loop(air)
	for player: AudioStreamPlayer3D in [_propeller, _blade_noise, _motor, _air]:
		player.unit_size = 14.0
		player.max_distance = 1500.0
		player.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_IDLE_STEP
		player.volume_db = -80.0
		add_child(player)
		player.play()
	_make_signal(_signal, 1)
	_make_signal(_last_leg_signal, 2)
	_make_impact(random)
	_make_surroundings(random)
	_make_surf(random)


func crash(speed: float) -> void:
	_impact.volume_db = linear_to_db(clampf(speed / 15.0, 0.1, 1.5))
	_impact.play()


## The judge at the turning plane presses a button.
func signal_base(is_last_leg: bool) -> void:
	(_last_leg_signal if is_last_leg else _signal).play()


func _make_signal(player: AudioStreamPlayer, beeps: int) -> void:
	var values := PackedFloat32Array()
	for beep in beeps:
		for i in int(RATE * 0.22):
			var time := float(i) / RATE
			var loudness := smoothstep(0.0, 0.005, time) * (1.0 - smoothstep(0.15, 0.17, time))
			values.append(loudness * (0.3 * sin(TAU * 1150.0 * time) + 0.12 * sin(TAU * 3450.0 * time)))
	player.stream = _loop(values)
	(player.stream as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_DISABLED
	add_child(player)


func update(propeller_speed: float, telemetry: Dictionary, wind_speed: float, aircraft: Node3D, listener: Vector3, is_paused: bool) -> void:
	_surroundings.volume_db = linear_to_db(0.02 + 0.03 * clampf(wind_speed / 8.0, 0.0, 2.0))
	_surf.volume_db = linear_to_db(0.16 if has_surf else 0.0001)
	for player: AudioStreamPlayer3D in [_propeller, _blade_noise, _motor, _air]:
		player.stream_paused = is_paused
	if is_paused:
		return
	_time += get_process_delta_time()
	# Gusts keep the load on the propeller from being perfectly steady.
	var wobble := 1.0 + 0.004 * sin(_time * 7.3) + 0.003 * sin(_time * 12.9)
	var pitch := clampf(propeller_speed / LOOP_PROPELLER_SPEED * wobble, 0.05, 4.0)
	_propeller.pitch_scale = pitch
	_blade_noise.pitch_scale = pitch
	_motor.pitch_scale = pitch
	# A propeller is loudest in its own plane: a fly-by swells when the aircraft is abeam.
	var toward := (listener - aircraft.global_position).normalized()
	var abeam := 1.0 - absf(toward.dot(aircraft.global_basis.z.normalized()))
	var power := clampf(propeller_speed / 900.0, 0.0, 1.3)
	var load_share := 0.35 + 0.05 * minf(absf(telemetry.thrust), 20.0)
	_propeller.volume_db = linear_to_db(0.0001 + power * power * load_share * (0.4 + 0.6 * abeam))
	_blade_noise.volume_db = linear_to_db(0.0001 + 0.6 * power * power * power * load_share * (1.0 - 0.5 * abeam))
	_motor.volume_db = linear_to_db(0.0001 + 0.10 * power * (0.3 + 0.7 * clampf(telemetry.motor_current / 30.0, 0.0, 1.0)))
	var airspeed: float = telemetry.airspeed
	var buffet: float = telemetry.stalled_share * (0.6 + 0.4 * sin(_time * 55.0))
	_air.pitch_scale = clampf(0.5 + airspeed / 25.0, 0.5, 2.5)
	_air.volume_db = linear_to_db(0.0001 + 0.25 * pow(clampf(airspeed / 30.0, 0.0, 1.5), 2.0) * (1.0 + 3.0 * buffet))


func _make_impact(random: RandomNumberGenerator) -> void:
	var values := PackedFloat32Array()
	values.resize(int(RATE * 0.9))
	for hit in 9:
		var start := int(RATE * (0.0 if hit == 0 else random.randf_range(0.02, 0.5)))
		var strength := 1.0 if hit == 0 else random.randf_range(0.15, 0.5)
		var pitch := random.randf_range(140.0, 900.0)
		for i in mini(int(RATE * 0.12), values.size() - start):
			var time := float(i) / RATE
			values[start + i] += strength * exp(-time * 45.0) * (0.6 * random.randf_range(-1, 1) + 0.6 * sin(TAU * pitch * time))
	_impact.stream = _loop(values)
	(_impact.stream as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_DISABLED
	_impact.unit_size = 25.0
	add_child(_impact)


func _make_surroundings(random: RandomNumberGenerator) -> void:
	var length := RATE * 12
	var values := PackedFloat32Array()
	values.resize(length)
	var low := 0.0
	for i in length:
		low = lerpf(low, random.randf_range(-1, 1), 0.05)
		values[i] = low * (0.7 + 0.3 * sin(TAU * 2.0 * i / length))
	for bird in 7:
		var start := random.randi_range(0, length - RATE * 2)
		var pitch := random.randf_range(2600.0, 4600.0)
		var loudness := random.randf_range(0.1, 0.35)
		for note in random.randi_range(2, 6):
			for i in int(RATE * 0.07):
				var time := float(i) / RATE
				var sweep := pitch * (1.0 + 0.25 * sin(time * 60.0 + note))
				values[start + int(note * RATE * 0.13) + i] += loudness * sin(PI * time / 0.07) * sin(TAU * sweep * time)
	_surroundings.stream = _loop(values)
	add_child(_surroundings)
	_surroundings.play()


## Waves break one after another: a low roar that turns into a hiss.
func _make_surf(random: RandomNumberGenerator) -> void:
	var length := RATE * 24
	var values := PackedFloat32Array()
	values.resize(length)
	var low := 0.0
	var middle := 0.0
	var starts: Array[float] = [0.0, 6.5, 12.0, 18.5]
	for i in length:
		var hiss := random.randf_range(-1, 1)
		low = lerpf(low, hiss, 0.02)
		middle = lerpf(middle, hiss, 0.25)
		var value := low * 1.2
		for start in starts:
			var time := fposmod(float(i) / RATE - start, 24.0)
			value += low * 5.0 * smoothstep(0.0, 1.2, time) * exp(-time * 0.7) + middle * 0.5 * smoothstep(0.6, 2.2, time) * exp(-time * 0.55)
		values[i] = value
	_surf.stream = _loop(values)
	_surf.volume_db = -80.0
	add_child(_surf)
	_surf.play()


func _loop(values: PackedFloat32Array) -> AudioStreamWAV:
	var bytes := PackedByteArray()
	bytes.resize(values.size() * 2)
	for i in values.size():
		bytes.encode_s16(2 * i, int(clampf(values[i], -1.0, 1.0) * 32000.0))
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = RATE
	stream.data = bytes
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_end = values.size()
	return stream
