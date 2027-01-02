class_name InavFlightController
extends Node

signal autotrim_changed(text: String)

## Runs the real INAV firmware as a separate program and lets it steer the aircraft.
## The program comes with the INAV Configurator; nothing of INAV is part of this simulation.

enum State { OFF, STARTING, CONFIGURING, READY, ARMED, FAILED }

const PROGRAMS := {
	"macOS": ["/Applications/INAV Configurator.app/Contents/Resources/app/resources/sitl/macos/inav_SITL", "~/Applications/INAV Configurator.app/Contents/Resources/app/resources/sitl/macos/inav_SITL"],
}
const FOLDER := "inav"
const PROCESS_FILE := "process.txt"
const CHOICES_FILE := "inav.json"
## UART2. UART1 on port 5760 stays free for the INAV Configurator.
const PORT := 5761
const LONGEST_START := 40.0
const DISARM_TIME := 0.7
const STATUS_INTERVAL := 0.1
const MSP2_INAV_STATUS := 0x2000
const MSP_BOXIDS := 119
const MSP_SERVO_CONFIGURATIONS := 120
const SERVO_RECORD_BYTES := 14
const ARMED_FLAG := 1 << 2
const AUTOTRIM_BOX := 37
## INAV averages the servo positions for 2 s (SERVO_AUTOTRIM_TIMER_MS in flight/servos.c).
const AUTOTRIM_TIME := 2.3
## INAV itself waits 0.5 s after switching off before it stores (fc/fc_core.c, line 902).
const SAVE_TIME_MS := 1200
## Position of the switch on channel 6 -> INAV's box number (fc_msp_box.c, permanentId). Acro has no box.
const MODES := [
	{"name": "Manuell", "boxes": [12]},
	{"name": "Acro", "boxes": []},
	{"name": "Angle", "boxes": [1]},
	{"name": "Höhe halten", "boxes": [1, 3]},
	{"name": "Position halten", "boxes": [11]},
	{"name": "Rückkehr (RTH)", "boxes": [10]},
]
const DEFAULT_MODE := 2
const NAMES_ON_SCREEN := ["Manuell", "Acro", "Angle", "Höhe", "Position", "Rückkehr"]
## INAV's number of each field of its display (osd_items_e in io/osd.h) -> column and row. All others stay hidden.
const DISPLAY_FIELDS := {
	8: [1, 1], 34: [20, 1], 14: [44, 1], 24: [22, 2],  # name, compass band, satellites, heading
	2: [24, 8], 3: [8, 8], 4: [8, 8],  # crosshairs, horizon, side bars: INAV centers them itself
	27: [9, 8], 13: [9, 9], 15: [36, 8], 26: [36, 9], 25: [34, 6],  # airspeed, GPS speed, altitude, climb rate, its arrows
	22: [24, 13], 23: [22, 14],  # direction and distance home
	7: [22, 15], 30: [11, 16],  # flight mode, messages
	1: [1, 13], 11: [1, 14], 12: [1, 15], 9: [1, 16],  # battery voltage, current, used charge, throttle
	100: [43, 14], 6: [43, 15],  # load factor, flight time
}
## Shown by INAV unless switched off: signal strength, on time with flight time.
const HIDDEN_FIELDS := [0, 28]
## Modes of a switch with three positions on the transmitter.
const SWITCH_MODES := [0, 2, 5]
const BLOCKERS := {8: "Fluglage", 9: "Sensoren werden kalibriert", 10: "überlastet", 11: "wartet auf GPS", 12: "Kompass nicht kalibriert", 13: "Beschleunigungssensor nicht kalibriert", 14: "Schalter", 15: "Sensorfehler", 18: "kein Empfänger", 19: "Gas nicht unten", 20: "Kommandozeile offen", 26: "ungültige Einstellung"}
## The Configurator's own preset "Airplane with a Tail" (js/defaults_dialog_entries.js, 8.0.1).
## Without the dynamic notch filter, which the simulated firmware does not have.
const AIRPLANE_PRESET := ["platform_type = AIRPLANE", "gyro_main_lpf_hz = 25", "dterm_lpf_hz = 10", "d_boost_min = 1", "d_boost_max = 1", "ahrs_inertia_comp_method = ADAPTIVE", "throttle_idle = 5", "rc_yaw_expo = 30", "rc_expo = 30", "roll_rate = 18", "pitch_rate = 9", "yaw_rate = 3", "nav_fw_pos_z_p = 25", "nav_fw_pos_z_i = 5", "nav_fw_pos_z_d = 8", "nav_fw_pos_xy_p = 55", "fw_turn_assist_pitch_gain = 0.4", "max_angle_inclination_rll = 450", "nav_fw_bank_angle = 35", "fw_p_pitch = 15", "fw_i_pitch = 5", "fw_d_pitch = 5", "fw_ff_pitch = 80", "fw_p_roll = 15", "fw_i_roll = 3", "fw_d_roll = 7", "fw_ff_roll = 50", "fw_p_yaw = 50", "fw_i_yaw = 0", "fw_d_yaw = 20", "fw_ff_yaw = 255", "airmode_type = STICK_CENTER_ONCE", "small_angle = 180", "nav_fw_control_smoothness = 2", "nav_rth_allow_landing = FS_ONLY", "nav_rth_altitude = 5000"]
## Gains of the preset that are lowered together: INAV's name of the axis, proportional gain, then the others.
const RATE_GAINS := [
	["roll", 15.0, {"i": 3.0, "d": 7.0, "ff": 50.0}],
	["pitch", 15.0, {"i": 5.0, "d": 5.0, "ff": 80.0}],
	["yaw", 50.0, {"d": 20.0}],
]
## Turn rate in °/s -> share of the full control travel (flight/pid.h and the limit of 500 us per axis).
const SHARE_PER_P := 1.0 / 31.0 / 500.0
const SHARE_PER_D := 1.0 / 1905.0 / 500.0
## The filter of the derivative part (dterm_lpf_hz) lets it act like this much proportional gain at high frequency.
const DERIVATIVE_LIMIT_RAD_S := TAU * 10.0
## The loop is laid out for this multiple of the cruise speed: full throttle in level flight.
const FASTEST_SHARE := 2.4
## Above this frequency the delay of filters, servos and frames turns damping into shaking.
const FASTEST_LOOP_RAD_S := 25.0
const GAIN_MARGIN := 2.0
## Settings of a real aircraft that describe its hardware; the simulated sensors replace them.
const HARDWARE_SETTINGS := ["_hardware", "align_", "acczero", "accgain", "magzero", "maggain", "receiver_type", "serialrx", "gps_provider", "gps_ublox", "vbat_", "current_", "battery_", "bat_", "motor_pwm", "servo_protocol", "blackbox", "osd_", "platform_type", "mag_declination", "inav_auto_mag_decl", "imu2_", "dynamic_gyro_notch", "setpoint_kalman", "i2c_speed", "rangefinder", "opflow", "pitot_scale", "init_gyro_cal", "gyro_zero", "ins_gravity", "failsafe_procedure", "model_preview_type", "applied_defaults", "tz_", "name", "vtx_", "log_"]

## INAV reads the numbers of --chanmap from a buffer without an end (numBuf in parseMapping, target/SITL/target.c). Behind it
## lies the lowest byte of the address of the argument. When that happens to be a digit, an output is lost and the ailerons
## or the motor stay dead. Filling the environment moves the argument: 24 to 240 characters work, this is the middle.
const SAFE_DISTANCE := 132

var state := State.OFF
var message := ""
var mode := DEFAULT_MODE
var link := InavLink.new()
var screen := InavScreen.new()
var active_boxes := {}  # INAV's box number -> true
var wants_autotrim := false
var servo_middles := PackedInt32Array()  # microseconds: roll, pitch, yaw

var _aircraft_name := ""
var _process_id := -1
var _stream := StreamPeerTCP.new()
var _received := PackedByteArray()
var _text := ""
var _pending: PackedStringArray = []
var _sent_line := ""
var _rejected: PackedStringArray = []
var _script := ""
var _is_command_line_open := false
var _is_storing := false
var _waited := 0.0
var _until_status := 0.0
var _wants_to_arm := false
var _held := 0.0
var _last_switch := -1
var _last_autotrim_switch := -1
var _autotrim_time := 0.0
var _last_values := []  # arguments of the latest InavLink.measurements
var _box_order := PackedByteArray()  # which box each bit of the status stands for


static func program() -> String:
	for path: String in PROGRAMS.get(OS.get_name(), []):
		var full := path.replace("~", OS.get_environment("HOME"))
		if FileAccess.file_exists(full):
			return full
	return ""


static func is_chosen_for(aircraft_name: String) -> bool:
	return _choices().get(aircraft_name, false)


static func choose_for(aircraft_name: String, is_chosen: bool) -> void:
	var choices := _choices()
	choices[aircraft_name] = is_chosen
	var file := FileAccess.open(UserFiles.path(CHOICES_FILE), FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(choices, "\t"))


static func _choices() -> Dictionary:
	var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string(UserFiles.path(CHOICES_FILE))) if FileAccess.file_exists(UserFiles.path(CHOICES_FILE)) else null
	return saved if saved is Dictionary else {}


## Settings exported from a real aircraft with "diff all" in INAV's command line.
static func tuning_path(aircraft_name: String) -> String:
	return UserFiles.path(FOLDER).path_join(aircraft_name.to_lower() + "_tuning.txt")


## Copies the file next to INAV's memory. Returns how many settings it contains that count here.
static func import_tuning(aircraft_name: String, source: String) -> int:
	var text := FileAccess.get_file_as_string(source)
	var count := tuning_lines(text).size()
	if count > 0:
		DirAccess.make_dir_recursive_absolute(UserFiles.path(FOLDER))
		var file := FileAccess.open(tuning_path(aircraft_name), FileAccess.WRITE)
		if file == null:
			return 0
		file.store_string(text)
	return count


## Tuning only: mixer, switches and sensors belong to the simulated aircraft. Of several profiles the first one counts.
static func tuning_lines(text: String) -> PackedStringArray:
	var lines := PackedStringArray()
	var is_first_profile := true
	for raw in text.split("\n"):
		var line := raw.strip_edges()
		for profile: String in ["profile ", "control_profile ", "mixer_profile ", "battery_profile "]:
			if line.begins_with(profile):
				is_first_profile = line.trim_prefix(profile).to_int() == 1
		if not line.begins_with("set ") or not line.contains("=") or not is_first_profile:
			continue
		var key := line.trim_prefix("set ").get_slice("=", 0).strip_edges()
		if not HARDWARE_SETTINGS.any(func(part: String) -> bool: return key.begins_with(part) or (part.begins_with("_") and key.ends_with(part))):
			lines.append(line)
	return lines


func is_active() -> bool:
	return state != State.OFF


func mode_name() -> String:
	return MODES[mode].name if is_active() and state != State.FAILED else ""


## INAV itself reports the chosen mode as active. It refuses a mode when, for example, the position is unknown.
func is_mode_active() -> bool:
	if state != State.ARMED:
		return false
	for position in MODES.size():
		for box: int in MODES[position].boxes:
			if active_boxes.has(box) != MODES[mode].boxes.has(box) and (MODES[mode].boxes.has(box) or MODES[mode].boxes.is_empty()):
				return false
	return true


## INAV has new servo centers. It stores them when it is switched off while the switch is still on.
func is_autotrim_measured() -> bool:
	return _autotrim_time > AUTOTRIM_TIME


## INAV refuses to arm with this mode switched on, so it can only begin in flight.
func set_autotrim(is_on: bool) -> void:
	if state != State.ARMED or is_on == wants_autotrim:
		return
	if is_on:
		autotrim_changed.emit("Autotrim misst: 2 Sekunden ruhig geradeaus fliegen")
	else:
		autotrim_changed.emit("Autotrim aus, die alte Trimmung gilt wieder" if is_autotrim_measured() else "Autotrim abgebrochen")
	wants_autotrim = is_on
	_autotrim_time = 0.0


func is_holding() -> bool:
	return state in [State.STARTING, State.CONFIGURING, State.READY]


func start(data: Dictionary, trim: Dictionary, response: Dictionary) -> void:
	if state not in [State.OFF, State.FAILED] and data.name == _aircraft_name and OS.is_process_running(_process_id):
		_rearm()
		return
	stop()
	_aircraft_name = data.name
	message = ""
	if program() == "":
		_fail("INAV nicht gefunden. Bitte den INAV Configurator (Version 8) in „Programme“ installieren.")
		return
	if _is_port_taken():
		_end_leftover_process()
	if _is_port_taken():
		_fail("Auf Port %d läuft schon ein INAV. Bitte SITL im INAV Configurator beenden." % PORT)
		return
	_script = "\n".join(_configuration(data, trim, response))
	_waited = 0.0
	_launch()


func _launch() -> void:
	DirAccess.make_dir_recursive_absolute(UserFiles.path(FOLDER))
	link = InavLink.new()
	var port := link.open()
	var executable := program()
	var memory := ProjectSettings.globalize_path(UserFiles.path(FOLDER).path_join(_aircraft_name.to_lower() + ".bin"))
	if port > 0:
		# The shell only redirects INAV's long output into a file and is then replaced by INAV. --chanmap has to stay the
		# last argument and the environment empty, see SAFE_DISTANCE.
		var log_file := ProjectSettings.globalize_path(UserFiles.path(FOLDER).path_join("inav.log"))
		_process_id = OS.create_process("/bin/sh", ["-c", 'log="$1"; shift; exec /usr/bin/env -i "$@" >"$log" 2>&1', "inav", log_file, "DISTANCE=" + "x".repeat(SAFE_DISTANCE), executable, "--path=" + memory, "--sim=xp", "--simip=127.0.0.1", "--simport=%d" % port, "--chanmap=M01-01,S01-02,S02-03,S03-04"])
	if _process_id <= 0:
		_fail("INAV ließ sich nicht starten.")
		return
	var process_file := FileAccess.open(UserFiles.path(FOLDER).path_join(PROCESS_FILE), FileAccess.WRITE)
	if process_file:
		process_file.store_string(str(_process_id))
	state = State.STARTING


func stop() -> void:
	if state == State.ARMED and is_autotrim_measured():
		_disarm_to_store_trim()
	wants_autotrim = false
	_autotrim_time = 0.0
	_stream.disconnect_from_host()
	link.close()
	screen.close()
	active_boxes.clear()
	if _process_id > 0 and OS.is_process_running(_process_id):
		OS.kill(_process_id)
	_process_id = -1
	_is_storing = false
	state = State.OFF


## Without this INAV would be ended before it has stored the new servo centers.
func _disarm_to_store_trim() -> void:
	if _process_id <= 0 or not OS.is_process_running(_process_id) or _last_values.is_empty():
		return
	var channels: PackedFloat32Array = _last_values[3]
	channels[4] = 0.0
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < SAVE_TIME_MS:
		link.fetch_commands(InavLink.measurements(_last_values[0], _last_values[1], _last_values[2], channels))
		OS.delay_msec(10)


func _exit_tree() -> void:
	stop()


## Exchanges one set of values. The commands of INAV are in link.commands afterwards.
func update(pose: Transform3D, velocity: Vector3, telemetry: Dictionary, pilot: PilotInput, delta: float) -> void:
	if state in [State.OFF, State.FAILED]:
		return
	if not OS.is_process_running(_process_id) and not _is_storing:
		_fail("INAV wurde unerwartet beendet.")
		return
	# Only a movement of the switch counts, so the keys can still choose the other modes.
	if pilot.inav_switch != _last_switch and pilot.inav_switch >= 0:
		mode = SWITCH_MODES[pilot.inav_switch]
	_last_switch = pilot.inav_switch
	# A switch that is already on at the start waits until it has been off once.
	if pilot.autotrim_switch != _last_autotrim_switch and pilot.autotrim_switch >= 0 and _last_autotrim_switch >= 0:
		set_autotrim(pilot.autotrim_switch == 1)
	_last_autotrim_switch = pilot.autotrim_switch
	var measured := telemetry
	if is_holding():
		# Held at the start: an aircraft at rest, whatever speed it will be released with.
		measured = telemetry.merged({"airspeed": 0.0, "specific_force_g": pose.basis.inverse() * Vector3.UP, "body_rates_deg_s": Vector3.ZERO}, true)
		var up: Vector3 = measured.specific_force_g
		measured.specific_force_g = Vector3(-up.z, up.x, -up.y)
		velocity = Vector3.ZERO
	var is_live := state == State.ARMED
	var channels := PackedFloat32Array([pilot.aileron if is_live else 0.0, -pilot.elevator if is_live else 0.0, pilot.throttle if is_live else 0.0, pilot.rudder if is_live else 0.0,
		1.0 if _wants_to_arm else 0.0, (mode + 0.5) / MODES.size() if is_live else (DEFAULT_MODE + 0.5) / MODES.size(), 1.0 if wants_autotrim else 0.0, 0.0])
	_last_values = [pose, velocity, measured, channels]
	link.fetch_commands(InavLink.measurements(pose, velocity, measured, channels))
	_talk(delta)


func _talk(delta: float) -> void:
	_waited += delta
	if is_holding() and _waited > LONGEST_START:
		_fail("INAV wird nicht startklar: %s" % (message if message != "" else "keine Verbindung"))
		return
	if state in [State.READY, State.ARMED]:
		screen.update(delta)
	_stream.poll()
	if _is_storing:
		# Godot notices the end of a connection only after everything that arrived has been read.
		if _stream.get_status() == StreamPeerTCP.STATUS_CONNECTED and _stream.get_available_bytes() > 0:
			_stream.get_data(_stream.get_available_bytes())
			_stream.poll()
		if _stream.get_status() != StreamPeerTCP.STATUS_CONNECTED or not OS.is_process_running(_process_id):
			_launch_with_stored_settings()
		return
	match _stream.get_status():
		StreamPeerTCP.STATUS_CONNECTED:
			var count := _stream.get_available_bytes()
			if count > 0:
				_received.append_array(_stream.get_data(count)[1])
		StreamPeerTCP.STATUS_CONNECTING:
			return
		_:
			_received.clear()
			_stream = StreamPeerTCP.new()
			_stream.connect_to_host("127.0.0.1", PORT)
			_is_command_line_open = false
			return
	match state:
		State.STARTING:
			if link.is_connected:
				if _is_configured():
					_rearm()
				else:
					_open_command_line()
		State.CONFIGURING:
			_configure()
		State.READY, State.ARMED:
			_read_status()
			_until_status -= delta
			if _until_status <= 0.0:
				_until_status = STATUS_INTERVAL
				_stream.put_data(_request(MSP2_INAV_STATUS))
				_stream.put_data(_request(MSP_SERVO_CONFIGURATIONS))
				if _box_order.is_empty():
					_stream.put_data(_request(MSP_BOXIDS))
			if state == State.ARMED and wants_autotrim and active_boxes.has(AUTOTRIM_BOX):
				var was_measured := is_autotrim_measured()
				_autotrim_time += delta
				if is_autotrim_measured() and not was_measured:
					autotrim_changed.emit("Autotrim fertig: %s\nEingeschaltet lassen, dann speichert INAV beim Neustart (R)" % trim_text())
			if state == State.READY:
				_held += delta
				if wants_autotrim and _held > DISARM_TIME / 2.0:
					# Stored by now. INAV would not arm with the mode still on.
					if is_autotrim_measured():
						autotrim_changed.emit("Autotrim gespeichert (%s)" % trim_text())
					wants_autotrim = false
					_autotrim_time = 0.0
				# The switch has to be off once before INAV accepts it.
				_wants_to_arm = _held > DISARM_TIME and message == ""


func trim_text() -> String:
	if servo_middles.size() < 3:
		return "Werte unbekannt"
	return "Quer %+d, Höhe %+d, Seite %+d µs" % [servo_middles[0] - 1500, servo_middles[1] - 1500, servo_middles[2] - 1500]


func _rearm() -> void:
	_wants_to_arm = false
	_held = 0.0
	_waited = 0.0
	message = "wird startklar"
	_box_order.clear()
	state = State.READY


func _fail(reason: String) -> void:
	stop()
	message = reason
	state = State.FAILED


## The command line of INAV, one line at a time.
func _open_command_line() -> void:
	state = State.CONFIGURING
	message = "wird eingerichtet"
	_pending = _script.split("\n")
	_rejected.clear()
	_text = ""
	_sent_line = ""
	_received.clear()
	_stream.put_data("#\n".to_ascii_buffer())


func _configure() -> void:
	_text += _received.get_string_from_ascii()
	_received.clear()
	# INAV prints this when it waits for the next line.
	if not _text.ends_with("\n# "):
		return
	if _text.contains("Invalid") or _text.contains("ERROR") or _text.contains("Unknown"):
		_rejected.append(_sent_line)
	_text = ""
	if _pending.is_empty():
		if not _rejected.is_empty():
			push_warning("INAV lehnt ab: %s" % "; ".join(_rejected))
		_stream.put_data("save\n".to_ascii_buffer())
		_is_storing = true
		return
	_sent_line = _pending[0]
	_pending.remove_at(0)
	_stream.put_data((_sent_line + "\n").to_ascii_buffer())


## After "save" INAV closes the connection and starts itself again. That sometimes crashes (systemReset in
## target/SITL/target.c), so it is started anew from here.
func _launch_with_stored_settings() -> void:
	_is_storing = false
	var marker := FileAccess.open(_marker_path(), FileAccess.WRITE)
	if marker:
		marker.store_string(_script.sha256_text())
	_stream.disconnect_from_host()
	link.close()
	var start := Time.get_ticks_msec()
	while OS.is_process_running(_process_id) and Time.get_ticks_msec() - start < 1000:
		OS.kill(_process_id)
		OS.delay_msec(5)
	_launch()


func _marker_path() -> String:
	return UserFiles.path(FOLDER).path_join(_aircraft_name.to_lower() + "_configured.txt")


## Settings changed later in the INAV Configurator stay as long as nothing here changes.
func _is_configured() -> bool:
	return FileAccess.file_exists(_marker_path()) and FileAccess.get_file_as_string(_marker_path()) == _script.sha256_text()


## The preset suits aircraft of about 1 m span and more. Small quick ones shake with it at high speed, because the
## effect of the controls grows with the square of the speed. The owner of a real one would lower the gains.
static func gentler_gains(response: Dictionary) -> PackedStringArray:
	var lines := PackedStringArray()
	for axis in 3:
		var share: float = RATE_GAINS[axis][1] * SHARE_PER_P + RATE_GAINS[axis][2].d * SHARE_PER_D * DERIVATIVE_LIMIT_RAD_S
		var effect: float = response.acceleration[axis] * rad_to_deg(share)
		var allowed := Vector2(response.damping[axis], FASTEST_LOOP_RAD_S).length() / GAIN_MARGIN
		if effect <= allowed:
			continue
		lines.append("set fw_p_%s = %d" % [RATE_GAINS[axis][0], roundi(RATE_GAINS[axis][1] * allowed / effect)])
		for gain: String in RATE_GAINS[axis][2]:
			lines.append("set fw_%s_%s = %d" % [gain, RATE_GAINS[axis][0], roundi(RATE_GAINS[axis][2][gain] * allowed / effect)])
	return lines


func _configuration(data: Dictionary, trim: Dictionary, response: Dictionary) -> PackedStringArray:
	var lines := PackedStringArray()
	for setting: String in AIRPLANE_PRESET:
		lines.append("set " + setting)
	lines.append_array(gentler_gains(response))
	var cruise_speed := roundi(data.cruise_speed_m_s * 100.0)
	lines.append("set fw_reference_airspeed = %d" % cruise_speed)
	lines.append("set nav_auto_speed = %d" % cruise_speed)
	if not data.is_glider and trim.get("converged", false):
		var cruise_throttle := clampi(1000 + roundi(trim.throttle * 1000.0), 1100, 1800)
		lines.append("set nav_fw_min_thr = %d" % maxi(1000, cruise_throttle - 200))
		lines.append("set nav_fw_max_thr = %d" % mini(2000, cruise_throttle + 400))
		lines.append("set nav_fw_cruise_thr = %d" % cruise_throttle)
	if FileAccess.file_exists(tuning_path(_aircraft_name)):
		lines.append_array(tuning_lines(FileAccess.get_file_as_string(tuning_path(_aircraft_name))))
	# When the picture hangs, no stick positions arrive. INAV waits for them and goes on without a movement of the sticks.
	for setting: String in ["failsafe_delay = 200", "failsafe_recovery_delay = 0", "failsafe_stick_threshold = 0", "receiver_type = SIM (SITL)", "gps_provider = FAKE", "pitot_hardware = FAKE", "inav_auto_mag_decl = OFF", "mag_declination = 0", "failsafe_procedure = NONE", "inav_reset_home = EACH_ARM", "inav_reset_altitude = EACH_ARM", "nav_extra_arming_safety = ALLOW_BYPASS", "fixed_wing_auto_arm = OFF"]:
		lines.append("set " + setting)
	# UART3 (number 2) sends the display, function MSP_OSD of io/serial.h.
	lines.append_array(["feature OSD", "serial 2 33554432 115200 115200 0 115200", "set osd_video_system = HDZERO", "set osd_units = METRIC", "set name = %s" % _aircraft_name.left(16)])
	for field: int in DISPLAY_FIELDS:
		lines.append("osd_layout 0 %d %d %d V" % [field, DISPLAY_FIELDS[field][0], DISPLAY_FIELDS[field][1]])
	for field: int in HIDDEN_FIELDS:
		lines.append("osd_layout 0 %d 0 0 H" % field)
	lines.append_array(["feature GPS", "map AETR", "mmix reset", "mmix 0 1.0 0.0 0.0 0.0", "smix reset"])
	# Roll, pitch and yaw as INAV wants them. How they reach the control surfaces is up to the simulated aircraft.
	for axis in 3:
		lines.append("smix %d %d %d 100 0 -1" % [axis, axis + 1, axis])
	lines.append("aux 0 0 0 1700 2100")
	var number := 1
	for position in MODES.size():
		for box: int in MODES[position].boxes:
			var low := 1000 + position * 1000 / MODES.size()
			lines.append("aux %d %d 1 %d %d" % [number, box, floori(low / 25.0) * 25, floori((low + 1000 / MODES.size()) / 25.0) * 25])
			number += 1
	lines.append("aux %d %d 2 1700 2100" % [number, AUTOTRIM_BOX])
	return lines


## INAV outlives a simulation that was killed. Only a process started from here is ended.
func _end_leftover_process() -> void:
	var process := FileAccess.get_file_as_string(UserFiles.path(FOLDER).path_join(PROCESS_FILE)).to_int()
	var command := []
	if process <= 0 or OS.execute("/bin/ps", ["-o", "command=", "-p", str(process)], command) != 0:
		return
	if (command[0] as String).contains("--path=" + ProjectSettings.globalize_path(UserFiles.path(FOLDER))):
		OS.kill(process)
		OS.delay_msec(300)


func _is_port_taken() -> bool:
	var probe := StreamPeerTCP.new()
	if probe.connect_to_host("127.0.0.1", PORT) != OK:
		return false
	for attempt in 20:
		probe.poll()
		if probe.get_status() != StreamPeerTCP.STATUS_CONNECTING:
			break
		OS.delay_msec(5)
	var is_taken := probe.get_status() == StreamPeerTCP.STATUS_CONNECTED
	probe.disconnect_from_host()
	return is_taken


static func _request(function: int) -> PackedByteArray:
	var body := PackedByteArray([0, function & 0xff, function >> 8, 0, 0])
	var packet := "$X<".to_ascii_buffer()
	packet.append_array(body)
	packet.append(_checksum(body))
	return packet


## CRC-8/DVB-S2, as MSP version 2 uses it.
static func _checksum(bytes: PackedByteArray) -> int:
	var crc := 0
	for byte in bytes:
		crc ^= byte
		for bit in 8:
			crc = ((crc << 1) ^ 0xd5) & 0xff if crc & 0x80 else (crc << 1) & 0xff
	return crc


func _read_status() -> void:
	while _received.size() >= 9:
		if _received[0] != 0x24 or _received[1] != 0x58:
			_received.remove_at(0)
			continue
		var length := _received.decode_u16(6)
		if _received.size() < length + 9:
			return
		var is_valid := _checksum(_received.slice(3, 8 + length)) == _received[8 + length]
		if is_valid and _received.decode_u16(4) == MSP2_INAV_STATUS and length >= 13:
			active_boxes.clear()
			for bit in _box_order.size():
				if 8 + 13 + bit / 8 < 8 + length and _received[8 + 13 + bit / 8] & (1 << bit % 8):
					active_boxes[_box_order[bit]] = true
			_take_status(_received.decode_u32(8 + 9))
		elif is_valid and _received.decode_u16(4) == MSP_BOXIDS:
			_box_order = _received.slice(8, 8 + length)
		elif is_valid and _received.decode_u16(4) == MSP_SERVO_CONFIGURATIONS and length >= 4 * SERVO_RECORD_BYTES:
			servo_middles.clear()
			for servo in range(1, 4):  # as assigned by the smix lines
				servo_middles.append(_received.decode_u16(8 + servo * SERVO_RECORD_BYTES + 4))
		_received = _received.slice(length + 9)


func _take_status(flags: int) -> void:
	var is_armed := flags & ARMED_FLAG != 0
	if state == State.READY:
		var reasons := PackedStringArray()
		for bit: int in range(6, 31):
			if flags & (1 << bit):
				reasons.append(BLOCKERS.get(bit, "Sperre %d" % bit))
		message = ", ".join(reasons)
		if is_armed and _wants_to_arm:
			state = State.ARMED
			message = ""
		elif is_armed:
			_held = 0.0
	elif state == State.ARMED and not is_armed:
		message = "INAV hat abgeschaltet"
