class_name FlightRecorder
extends RefCounted
## Records a test flight and writes a report and a CSV file to user://flights.

const INTERVAL := 0.05
const FOLDER := "flights"
const COLUMNS := ["time_s", "east_m", "south_m", "height_m", "airspeed_m_s", "climb_rate_m_s", "angle_of_attack_deg", "sideslip_deg", "load_factor", "root_moment_nm", "thrust_n", "propeller_rpm", "motor_current_a", "battery_voltage_v", "aileron", "elevator", "rudder", "throttle", "flap", "surface_aileron", "surface_elevator", "surface_rudder", "motor_throttle", "inav_mode"]

var pilot_position := Vector3.ZERO  # on the ground
var flight_time := 0.0
var highest := {"airspeed": 0.0, "height": 0.0, "load_factor": 1.0, "root_moment": 0.0, "motor_current": 0.0, "distance": 0.0, "climb_rate": 0.0}
var lowest := {"load_factor": 1.0, "battery_voltage": 100.0, "airspeed": 1000.0}
var energy_wh := 0.0
var stalls := 0

var _lines := PackedStringArray()
var _until_next := 0.0
var _is_stalled := false
var _inav_modes := PackedStringArray()


func add(telemetry: Dictionary, at: Vector3, input: PilotInput, controls: Dictionary, inav_mode: String, delta: float) -> void:
	if not telemetry.on_ground:
		flight_time += delta
		highest.airspeed = maxf(highest.airspeed, telemetry.airspeed)
		lowest.airspeed = minf(lowest.airspeed, telemetry.airspeed)
		highest.load_factor = maxf(highest.load_factor, telemetry.load_factor)
		lowest.load_factor = minf(lowest.load_factor, telemetry.load_factor)
		highest.climb_rate = maxf(highest.climb_rate, telemetry.climb_rate)
		var stalled: bool = telemetry.stalled_share > (0.15 if _is_stalled else 0.4)
		if stalled and not _is_stalled:
			stalls += 1
		_is_stalled = stalled
	highest.height = maxf(highest.height, at.y - pilot_position.y)
	highest.root_moment = maxf(highest.root_moment, telemetry.root_moment)
	highest.motor_current = maxf(highest.motor_current, telemetry.motor_current)
	highest.distance = maxf(highest.distance, Vector2(at.x, at.z).distance_to(Vector2(pilot_position.x, pilot_position.z)))
	lowest.battery_voltage = minf(lowest.battery_voltage, telemetry.battery_voltage)
	energy_wh += telemetry.battery_voltage * telemetry.motor_current * delta / 3600.0
	_until_next -= delta
	if _until_next > 0.0:
		return
	_until_next += INTERVAL
	var values := [_lines.size() * INTERVAL, at.x, at.z, telemetry.height_above_ground, telemetry.airspeed, telemetry.climb_rate, telemetry.angle_of_attack_deg, telemetry.sideslip_deg, telemetry.load_factor, telemetry.root_moment, telemetry.thrust, telemetry.propeller_rpm, telemetry.motor_current, telemetry.battery_voltage, input.aileron, input.elevator, input.rudder, input.throttle, input.flap, controls.aileron, controls.elevator, controls.rudder, controls.throttle]
	_lines.append(",".join(values.map(func(value: float) -> String: return "%.4f" % value)) + "," + inav_mode)
	if inav_mode != "" and not inav_mode in _inav_modes:
		_inav_modes.append(inav_mode)


func report(aircraft: Dictionary, weather: Dictionary, outcome: String) -> String:
	var strength: Variant = aircraft.get("strength")
	var bending := "%.1f Nm (Bruchmoment unbekannt)" % highest.root_moment
	if strength is Dictionary:
		bending = "%.1f Nm von %.1f Nm bis zum Bruch (%.0f %%)" % [highest.root_moment, strength.ultimate_root_moment_nm, 100.0 * highest.root_moment / strength.ultimate_root_moment_nm]
	var slowest: float = lowest.airspeed if flight_time > 0.0 else 0.0
	var lines := [
		"# Testflug %s" % aircraft.name, "",
		"Ergebnis: %s" % outcome, "",
		"- Flugzeit: %.0f s" % flight_time,
		"- Geschwindigkeit: %.0f bis %.0f km/h" % [slowest * 3.6, highest.airspeed * 3.6],
		"- Größte Höhe über dem Piloten: %.0f m, größte Entfernung: %.0f m" % [highest.height, highest.distance],
		"- Bestes Steigen: %.1f m/s" % highest.climb_rate,
		"- Lastvielfaches: %.1f bis %.1f g" % [lowest.load_factor, highest.load_factor],
		"- Größtes Biegemoment an der Flügelwurzel: %s" % bending,
		"- Strömungsabrisse: %d" % stalls,
		"- Energie: %.1f Wh, größter Strom %.0f A, kleinste Spannung %.1f V" % [energy_wh, highest.motor_current, lowest.battery_voltage],
		"- Wetter: Wind %.1f m/s aus %.0f°, Böigkeit %.1f, Thermik %.1f m/s, %.0f °C" % [weather.wind_speed, weather.wind_from_deg, weather.gustiness, weather.convective_velocity, weather.temperature_c],
		"- Flugregler: %s" % ("INAV (%s)" % ", ".join(_inav_modes) if not _inav_modes.is_empty() else "keiner"),
		"", "Annahmen zum Flugzeug:",
	]
	for assumption: String in aircraft.get("assumptions", []):
		lines.append("- %s" % assumption)
	return Menu.with_commas("\n".join(lines) + "\n")


## Returns the folder path, or an empty string when nothing was written.
func save(aircraft_name: String, text: String) -> String:
	if DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(UserFiles.path(FOLDER))) != OK:
		return ""
	var stem := "%s/%s_%s" % [UserFiles.path(FOLDER), Time.get_datetime_string_from_system().replace(":", "-"), aircraft_name.to_lower()]
	var report_file := FileAccess.open(stem + ".md", FileAccess.WRITE)
	var log_file := FileAccess.open(stem + ".csv", FileAccess.WRITE)
	if report_file == null or log_file == null:
		return ""
	report_file.store_string(text)
	log_file.store_line(",".join(COLUMNS))
	log_file.store_string("\n".join(_lines) + "\n")
	return ProjectSettings.globalize_path(UserFiles.path(FOLDER))
