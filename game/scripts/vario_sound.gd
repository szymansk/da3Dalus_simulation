class_name VarioSound
extends AudioStreamPlayer
## Variometer tone in the style of the Bräuniger instruments for paragliders.
##
## From the manual of the IQ-BASIC-GPS (2010): the tone changes in pitch and in beeps per second with the climb rate,
## climb base 600 to 1400 Hz, climb threshold 0 to 0.2 m/s, sink base 300 to 1000 Hz, an adjustable sink threshold.
## How much pitch and beeps change per m/s is not given there in numbers; those values are chosen by ear.

const CHOICE_FILE := "vario.json"
const RATE := 22050.0
const CLIMB_THRESHOLD := 0.1  # m/s
const CLIMB_BASE := 700.0  # Hz
const CLIMB_OCTAVE := 5.0  # m/s that double the pitch
const HIGHEST := 1800.0
const SLOWEST_BEEPS := 1.6  # per second
const BEEPS_PER_CLIMB := 1.25  # more beeps per second for every m/s
const FASTEST_BEEPS := 9.0
const SINK_THRESHOLD := -1.0
const SINK_BASE := 420.0
const SINK_OCTAVE := 6.0
const LOWEST := 200.0
const SETTLING_TIME := 0.35  # s, a pressure sensor is not quicker
const EDGE_TIME := 0.004  # s, avoids clicks

var is_on := false
var climb_rate := 0.0  # what the instrument shows

var _phase := 0.0
var _beep_phase := 0.0
var _loudness := 0.0


func _ready() -> void:
	var generator := AudioStreamGenerator.new()
	generator.mix_rate = RATE
	generator.buffer_length = 0.1
	stream = generator
	volume_db = -9.0
	var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string(UserFiles.path(CHOICE_FILE))) if FileAccess.file_exists(UserFiles.path(CHOICE_FILE)) else null
	is_on = saved is Dictionary and saved.get("is_on", false)


func toggle() -> void:
	is_on = not is_on
	var file := FileAccess.open(UserFiles.path(CHOICE_FILE), FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify({"is_on": is_on}))


func update(true_climb_rate: float, is_allowed: bool, delta: float) -> void:
	climb_rate = lerpf(climb_rate, true_climb_rate, 1.0 - exp(-delta / SETTLING_TIME))
	if not (is_on and is_allowed):
		if playing:
			stop()
		return
	if not playing:
		play()
	var playback := get_stream_playback() as AudioStreamGeneratorPlayback
	playback.push_buffer(synthesize(playback.get_frames_available()))


static func pitch(climb: float) -> float:
	if climb > CLIMB_THRESHOLD:
		return minf(CLIMB_BASE * pow(2.0, climb / CLIMB_OCTAVE), HIGHEST)
	if climb < SINK_THRESHOLD:
		return maxf(SINK_BASE * pow(2.0, (climb - SINK_THRESHOLD) / SINK_OCTAVE), LOWEST)
	return 0.0


## 0 is a steady tone.
static func beeps_per_second(climb: float) -> float:
	return minf(SLOWEST_BEEPS + BEEPS_PER_CLIMB * climb, FASTEST_BEEPS) if climb > CLIMB_THRESHOLD else 0.0


## The next samples for the present climb rate. Phases go on without a jump.
func synthesize(count: int) -> PackedVector2Array:
	var samples := PackedVector2Array()
	samples.resize(count)
	var tone := pitch(climb_rate)
	var beeps := beeps_per_second(climb_rate)
	if beeps == 0.0:
		_beep_phase = 0.0  # climbing starts with a beep
	for i in count:
		_beep_phase = fposmod(_beep_phase + beeps / RATE, 1.0)
		var wanted := 1.0 if tone > 0.0 and _beep_phase < 0.5 else 0.0  # beep and pause are equally long
		_loudness = move_toward(_loudness, wanted, 1.0 / (EDGE_TIME * RATE))
		_phase = fposmod(_phase + (tone if tone > 0.0 else SINK_BASE) / RATE, 1.0)
		var angle := TAU * _phase
		var value := _loudness * 0.5 * (sin(angle) + 0.33 * sin(3.0 * angle) + 0.15 * sin(5.0 * angle))  # hollow like a piezo buzzer
		samples[i] = Vector2(value, value)
	return samples
