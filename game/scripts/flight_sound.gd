class_name FlightSound
extends Node3D
## Motor, propeller and wind noise, made from loops computed at start.

const RATE := 44100
const LOOP_PROPELLER_SPEED := 600.0  # rad/s the propeller loop stands for

var _propeller := AudioStreamPlayer3D.new()
var _air := AudioStreamPlayer3D.new()
var _impact := AudioStreamPlayer3D.new()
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
	for player: AudioStreamPlayer3D in [_propeller, _air]:
		player.unit_size = 14.0
		player.max_distance = 1500.0
		player.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_IDLE_STEP
		player.volume_db = -80.0
		add_child(player)
		player.play()
	_make_impact(random)
	_make_surroundings(random)


func crash(speed: float) -> void:
	_impact.volume_db = linear_to_db(clampf(speed / 15.0, 0.1, 1.5))
	_impact.play()


func update(propeller_speed: float, thrust: float, airspeed: float, wind_speed: float, is_paused: bool) -> void:
	_surroundings.volume_db = linear_to_db(0.02 + 0.03 * clampf(wind_speed / 8.0, 0.0, 2.0))
	_propeller.stream_paused = is_paused
	_air.stream_paused = is_paused
	_propeller.pitch_scale = clampf(propeller_speed / LOOP_PROPELLER_SPEED, 0.05, 4.0)
	var power := clampf(propeller_speed / 900.0, 0.0, 1.3)
	_propeller.volume_db = linear_to_db(0.0001 + power * power * (0.35 + 0.05 * minf(absf(thrust), 20.0)))
	_air.pitch_scale = clampf(0.5 + airspeed / 25.0, 0.5, 2.5)
	_air.volume_db = linear_to_db(0.0001 + 0.25 * pow(clampf(airspeed / 30.0, 0.0, 1.5), 2.0))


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
