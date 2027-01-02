class_name PilotInput
extends Node
## Stick positions from the keyboard or from an EdgeTX transmitter connected as a USB joystick.

signal transmitter_changed(name: String)

const PROFILE_FILE := "transmitters.json"
const FUNCTIONS := ["aileron", "elevator", "throttle", "rudder", "flap"]
const HEAD_FUNCTIONS := ["head_pan", "head_tilt"]
const KEY_HEAD_RATE := 0.9
const KEY_RATE := 3.5
const KEY_RETURN_RATE := 6.0
const KEY_THROTTLE_RATE := 0.7

var aileron := 0.0   # +1 rolls right
var elevator := 0.0  # +1 nose up
var rudder := 0.0    # +1 nose right
var throttle := 0.0  # 0..1
var flap := 0.0      # 0..1
var head_pan := 0.0   # +1 looks right
var head_tilt := 0.0  # +1 looks up

var inav_switch := -1  # 0 manual, 1 levelled, 2 return; -1 without a switch on the transmitter
var autotrim_switch := -1  # 0 off, 1 on; -1 without a switch on the transmitter

var device := -1
var device_name := ""
var profile := {}
var use_transmitter := true
var is_overridden := false  # the test pilot flies

var _profiles := {}
var _reported_axes := {}  # Godot shows 0 for an axis until it moves for the first time


func _ready() -> void:
	var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string(UserFiles.path(PROFILE_FILE))) if FileAccess.file_exists(UserFiles.path(PROFILE_FILE)) else null
	if saved is Dictionary:
		_profiles = saved
	Input.joy_connection_changed.connect(func(_id: int, _connected: bool) -> void: find_transmitter())
	find_transmitter()


func find_transmitter() -> void:
	device = -1
	device_name = ""
	for id in Input.get_connected_joypads():
		var is_known := _profiles.has(Input.get_joy_name(id))
		if device < 0 or is_known:
			device = id
			device_name = Input.get_joy_name(id)
			if is_known:
				break
	use_device(device, device_name)


func use_device(id: int, joystick_name: String) -> void:
	device = id
	device_name = joystick_name
	_reported_axes.clear()
	profile = _profiles.get(joystick_name, {})
	transmitter_changed.emit(joystick_name)


func is_flown_by_transmitter() -> bool:
	return use_transmitter and device >= 0 and not profile.is_empty()


func save_profile(new_profile: Dictionary) -> void:
	profile = new_profile
	_profiles[device_name] = new_profile
	var file := FileAccess.open(UserFiles.path(PROFILE_FILE), FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(_profiles, "\t"))
	else:
		push_error("Senderprofil nicht gespeichert: %s" % error_string(FileAccess.get_open_error()))
	transmitter_changed.emit(device_name)


## Stick value -1..1 from a raw axis value. Channel: axis, low, center, high, direction (+1 or -1).
static func normalized(raw: float, channel: Dictionary) -> float:
	var span: float = channel.high - channel.center if raw > channel.center else channel.center - channel.low
	return clampf((raw - channel.center) / maxf(span, 0.05), -1.0, 1.0) * channel.direction


func update(delta: float) -> void:
	if is_overridden:
		return
	if is_flown_by_transmitter():
		# No smoothing: the transmitter's own rates and expo stay untouched.
		aileron = _stick("aileron")
		elevator = _stick("elevator")
		rudder = _stick("rudder")
		if profile.has("throttle"):
			throttle = _share("throttle")
		flap = _share("flap") if profile.has("flap") else 0.0
		inav_switch = roundi(_stick("inav_mode")) + 1 if profile.has("inav_mode") and (_share("inav_mode") > 0.0 or _reported_axes.has(int(profile.inav_mode.axis))) else -1
		autotrim_switch = int(_share("inav_autotrim") > 0.5) if profile.has("inav_autotrim") else -1
		return
	inav_switch = -1
	autotrim_switch = -1
	aileron = _key_stick(aileron, KEY_RIGHT, KEY_LEFT, delta)
	elevator = _key_stick(elevator, KEY_DOWN, KEY_UP, delta)
	rudder = _key_stick(rudder, KEY_D, KEY_A, delta)
	var throttle_keys := float(Input.is_physical_key_pressed(KEY_W)) - float(Input.is_physical_key_pressed(KEY_S))
	throttle = clampf(throttle + throttle_keys * KEY_THROTTLE_RATE * delta, 0.0, 1.0)


## 0..1. Stays 0 until the axis reports for the first time, otherwise a flight would begin at half throttle.
func _share(function: String) -> float:
	var axis: int = profile[function].axis
	if Input.get_joy_axis(device, axis) != 0.0:
		_reported_axes[axis] = true
	return (_stick(function) + 1.0) / 2.0 if _reported_axes.has(axis) else 0.0


func has_head_tracking() -> bool:
	return is_flown_by_transmitter() and profile.has("head_pan")


## Separate from the sticks, because one can look around while the flight is paused.
func update_head(delta: float) -> void:
	if is_overridden:
		return
	if has_head_tracking():
		head_pan = _stick("head_pan")
		head_tilt = _stick("head_tilt")
		return
	var pan_keys := float(Input.is_physical_key_pressed(KEY_L)) - float(Input.is_physical_key_pressed(KEY_J))
	var tilt_keys := float(Input.is_physical_key_pressed(KEY_I)) - float(Input.is_physical_key_pressed(KEY_K))
	head_pan = clampf(head_pan + pan_keys * KEY_HEAD_RATE * delta, -1.0, 1.0)
	head_tilt = clampf(head_tilt + tilt_keys * KEY_HEAD_RATE * delta, -1.0, 1.0)
	if Input.is_physical_key_pressed(KEY_H):
		head_pan = 0.0
		head_tilt = 0.0


func _stick(function: String) -> float:
	if not profile.has(function):
		return 0.0
	return normalized(Input.get_joy_axis(device, int(profile[function].axis)), profile[function])


func _key_stick(value: float, more: Key, less: Key, delta: float) -> float:
	var target := float(Input.is_physical_key_pressed(more)) - float(Input.is_physical_key_pressed(less))
	# Shift allows full throws; without it the keys give a gentle deflection.
	target *= 1.0 if Input.is_physical_key_pressed(KEY_SHIFT) else 0.45
	return move_toward(value, target, delta * (KEY_RATE if target != 0.0 else KEY_RETURN_RATE))
