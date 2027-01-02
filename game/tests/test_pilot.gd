extends Node
## Flies the game without a person: godot --path game -- <scenario> <picture folder>
## Every check prints "ok" or "FAIL"; the exit code is the number of failures.

const FAKE_TRANSMITTER := 7
const LARGEST_TREMBLE := 4.0  # °/s

var main: Main
var arguments: PackedStringArray
var failures := 0
var _last_shot_frame := 0
var _frame_rate := 0  # 0: as fast as possible
var _next_frame_usec := 0


func _ready() -> void:
	match arguments[0]:
		"tour":
			await _tour(arguments[1])
		"circuit":
			await _circuit(arguments[1])
		"transmitter":
			await _transmitter(arguments[1])
		"weather":
			await _weather(arguments[1])
		"surfaces":
			await _surfaces(arguments[1])
		"fpv":
			await _fpv(arguments[1])
		"yaw_string":
			await _yaw_string(arguments[1])
		"inav":
			await _inav(arguments[1])
		"inav_display":
			await _inav_display(arguments[1])
		"inav_stall":
			await _inav_stall()
		"inav_autotrim":
			await _inav_autotrim(arguments[1])
		"inav_takeoff":
			await _inav_takeoff(arguments[1])
		"inav_tremble":
			await _inav_tremble()
		"inav_fleet":
			await _inav_fleet(arguments[1])
		"dune":
			await _dune(arguments[1])
		"lee_wind":
			_lee_wind()
		"lee_rules":
			_lee_rules()
		"lee_pilots":
			_lee_pilots()
		"lee":
			await _lee(arguments[1])
		"vario":
			await _vario()
			_save_vario_sample(arguments[1].path_join("vario.wav"))
		"f3f_rules":
			_f3f_rules()
		"f3f":
			await _f3f(arguments[1])
		"f5j_rivals":
			_f5j_rivals()
		"f5j_rules":
			_f5j_rules()
		"f5j":
			await _f5j(arguments[1])
		"f3f_rivals":
			_f3f_rivals()
		"dune_views":
			await _dune_views(arguments[1])
		"region_download":
			await _region_download()
		"region_flight":
			await _region_flight(arguments[1])
		"loading":
			await _loading(arguments[1])
		"loading_often":
			await _loading_often()
		"gallery":
			await _gallery(arguments[1])
		"fleet":
			await _fleet(arguments[1])
		"places":
			await _places(arguments[1])
		"map":
			await _map(arguments[1])
		"region_views":
			await _region_views(arguments[1])
		"thermal":
			await _thermal(arguments[1])
	print("%d failures" % failures)
	get_tree().quit(failures)


func _exit_tree() -> void:
	print("window: %s pixels" % DisplayServer.window_get_size())


func _process(delta: float) -> void:
	if _frame_rate > 0:  # without a window Engine.max_fps has no effect, and INAV would get its data far too often
		OS.delay_usec(clampi(_next_frame_usec - Time.get_ticks_usec(), 0, 100000))
		_next_frame_usec = maxi(_next_frame_usec, Time.get_ticks_usec() - 1000) + roundi(1e6 / _frame_rate)
	if delta > 0.05 and Engine.get_process_frames() > _last_shot_frame + 2:
		print("slow frame: %.0f ms at %.1f s" % [delta * 1000.0, Time.get_ticks_msec() / 1000.0])


func _tour(folder: String) -> void:
	main.pilot.is_overridden = true
	await _wait(0.5)
	await _shoot(folder, "menu")
	for path in main.menu.folders:
		main.start_flight(path, Main.Start.AIR)
		main.camera.view = FlightCamera.View.CHASE
		await _wait(1.5)
		await _shoot(folder, "chase_%s" % path.get_file())
	main.camera.view = FlightCamera.View.FPV
	await _wait(1.0)
	await _shoot(folder, "onboard")


## Take-off, a left-hand circuit and a crash into the ground, flown from the pilot's place.
func _circuit(folder: String) -> void:
	main.pilot.is_overridden = true
	main.start_flight("res://aircraft/sonas_40", Main.Start.RUNWAY)
	await _wait(3.0)
	await _shoot(folder, "standing")
	main.camera.view = FlightCamera.View.CHASE
	await _wait(2.0)
	await _shoot(folder, "standing_close")
	main.camera.view = FlightCamera.View.PILOT
	var heading := main.aircraft.rotation.y
	var time := 0.0
	var frames := 0
	var slowest := 0.0
	var shots := {2.5: "takeoff", 9.0: "circuit_1", 20.0: "circuit_2", 34.0: "circuit_3"}
	while time < 36.0 and not main.telemetry.crashed:
		var delta := get_process_delta_time()
		time += delta
		frames += 1
		if frames > 5:
			slowest = maxf(slowest, delta)
		var wanted_heading := heading + (0.0 if time < 6.0 else (time - 6.0) * TAU / 26.0)
		_steer(wanted_heading, 35.0, 16.0)
		for at: float in shots.keys():
			if time >= at:
				await _shoot(folder, shots[at])
				shots.erase(at)
		await get_tree().process_frame
	print("circuit: %.0f frames per second, longest frame %.0f ms" % [frames / time, slowest * 1000.0])
	_check(not main.telemetry.crashed, "flies a circuit without crashing")
	_check(absf(main.telemetry.height_above_ground - 35.0) < 15.0, "holds its height", main.telemetry.height_above_ground)
	_check(main.recorder.highest.distance > 60.0, "leaves the runway", main.recorder.highest.distance)
	main.pilot.throttle = 1.0
	main.pilot.aileron = 0.0
	main.pilot.elevator = -0.3
	while not main.telemetry.crashed and time < 60.0:
		time += get_process_delta_time()
		await get_tree().process_frame
	_check(main.telemetry.crashed, "a dive ends in a crash")
	await _wait(0.5)
	_press(KEY_ESCAPE)
	await _wait(0.5)
	_check(main.menu.visible and main.menu._report_folder != "", "the report is written")
	await _shoot(folder, "report")


## Teaches a made-up EdgeTX transmitter with channels in the order AETR, then flies with it.
func _transmitter(folder: String) -> void:
	# A real transmitter that is plugged in must not take over.
	for connection in Input.joy_connection_changed.get_connections():
		Input.joy_connection_changed.disconnect(connection.callable)
	main.pilot.use_device(FAKE_TRANSMITTER, "EdgeTX Test Joystick")
	main.pilot.profile = {}
	_sticks(0, 0, -1, 0)
	main._open_setup()
	await _wait(0.2)
	main._setup.advance()
	for value: float in [-1.0, 0.95]:
		_sticks(value, value, value, value)
		await _wait(0.15)
	_sticks(0, 0, -1, 0)
	await _wait(0.15)
	main._setup.advance()
	for sticks: Array in [[0, 0, 0.95, 0], [0.95, 0, -1, 0], [0, -1, -1, 0], [0, 0, -1, 0.95]]:
		_sticks(sticks[0], sticks[1], sticks[2], sticks[3])
		await _wait(0.9)
	_sticks(0.5, 0, -1, 0)
	await _wait(0.1)
	await _shoot(folder, "transmitter")
	main._setup.advance()
	_move_axis(6, 0.4)
	await _wait(0.9)
	_move_axis(6, 0.0)
	_move_axis(7, -0.4)
	await _wait(0.9)
	_move_axis(7, 0.0)
	_move_axis(5, 1.0)
	await _wait(0.9)
	_move_axis(4, 1.0)
	await _wait(0.9)
	main._setup.advance()
	var profile := main.pilot.profile
	_check(profile.get("throttle", {}).get("axis", -1) == 2 and profile.get("aileron", {}).get("axis", -1) == 0 and profile.get("elevator", {}).get("axis", -1) == 1 and profile.get("rudder", {}).get("axis", -1) == 3, "finds all four channels")
	var switched: Array[int] = []
	main.start_flight("res://aircraft/extra_300_ep", Main.Start.AIR)
	for position: float in [-1.0, 0.0, 1.0]:
		_move_axis(5, position)
		await _wait(0.1)
		switched.append(main.pilot.inav_switch)
	_check(switched == [0, 1, 2], "the switch has three INAV modes", switched)
	switched.clear()
	for position: float in [-1.0, 1.0]:
		_move_axis(4, position)
		await _wait(0.1)
		switched.append(main.pilot.autotrim_switch)
	_check(switched == [0, 1], "the autotrim switch is off and on", switched)
	_move_axis(4, -1.0)
	await _wait(0.1)
	main._open_setup()
	main._setup._begin_with_autotrim()
	await _wait(0.1)
	_move_axis(4, 1.0)
	await _wait(0.9)
	_check(main._setup._draft == main.pilot.profile, "the autotrim switch can be assigned on its own", main._setup._draft.get("inav_autotrim"))
	main._setup.finished.emit()
	main.start_flight("res://aircraft/extra_300_ep", Main.Start.AIR)
	_sticks(0.95, 1.0, 0.95, -1.0)
	await _wait(0.1)
	var pilot := main.pilot
	_check(absf(pilot.aileron - 1.0) < 0.02, "right stick rolls right", pilot.aileron)
	_check(absf(pilot.elevator + 1.0) < 0.02, "forward stick pushes the nose down", pilot.elevator)
	_check(absf(pilot.rudder + 1.0) < 0.02, "left stick yaws left", pilot.rudder)
	_check(absf(pilot.throttle - 1.0) < 0.02, "full throttle", pilot.throttle)
	_sticks(0.4, 0, 0, 0)
	await _wait(0.4)
	_check(main.aircraft.global_basis.x.y < -0.1, "the aircraft banks right", main.aircraft.global_basis.x.y)
	_check(profile.get("head_pan", {}).get("axis", -1) == 6 and profile.get("head_tilt", {}).get("axis", -1) == 7, "finds both head tracking channels")
	_move_axis(6, 0.5)
	_move_axis(7, -0.25)
	await _wait(0.6)
	_check(absf(pilot.head_pan - 0.5) < 0.02 and absf(pilot.head_tilt - 0.25) < 0.02, "the head channels keep their scale", Vector2(pilot.head_pan, pilot.head_tilt))
	main.camera.view = FlightCamera.View.PILOT
	await _wait(0.1)
	var looks := -main.camera.global_basis.z
	_check(absf(rad_to_deg(atan2(looks.x, -looks.z)) - 45.0) < 3.0 and looks.y > 0.3, "the pilot on the ground looks right and up with the head", looks)
	_move_axis(6, 0.0)
	_move_axis(7, 0.0)
	pilot.use_device(FAKE_TRANSMITTER + 1, "EdgeTX Test Joystick")
	await _wait(0.2)
	_check(pilot.is_flown_by_transmitter() and pilot.throttle == 0.0, "no throttle before the transmitter reports its stick", pilot.throttle)
	pilot.use_device(FAKE_TRANSMITTER, "EdgeTX Test Joystick")
	# Keyboard check on the same aircraft.
	main.pilot.use_transmitter = false
	main.start_flight("res://aircraft/extra_300_ep", Main.Start.AIR)
	_hold(KEY_LEFT, true)
	await _wait(0.5)
	_check(main.aircraft.global_basis.x.y > 0.1, "the left arrow key banks left", main.aircraft.global_basis.x.y)
	_hold(KEY_LEFT, false)
	var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string(UserFiles.path(PilotInput.PROFILE_FILE)))
	_check(saved is Dictionary and saved.has("EdgeTX Test Joystick"), "the transmitter profile is saved")


func _weather(folder: String) -> void:
	main.pilot.is_overridden = true
	for preset: String in Weather.PRESETS:
		main.weather.settings.merge(Weather.PRESETS[preset], true)
		main.start_flight("res://aircraft/dardo", Main.Start.AIR)
		main.camera.view = FlightCamera.View.CHASE
		var time := 0.0
		while time < 3.5:
			time += get_process_delta_time()
			_steer(main.aircraft.rotation.y, 80.0, 11.0)
			await get_tree().process_frame
		await _shoot(folder, "weather_%s" % preset.validate_filename().replace(" ", "_").replace("ö", "oe").replace("ü", "ue"))


## A glider without motor sinks in calm air and climbs when it circles in a thermal.
func _thermal(folder: String) -> void:
	main.pilot.is_overridden = true
	var climbs := {}
	for preset: String in ["Ruhiger Morgen", "Thermiktag"]:
		main.weather.settings.merge(Weather.PRESETS[preset], true)
		main.start_flight("res://aircraft/dardo", Main.Start.AIR)
		var spot := Vector3(0, 1, 0)
		for thermal in main.simulator.get_thermals(250.0):
			if thermal.y > 0.8 and Vector2(thermal.x, thermal.z).length() < 1500.0:
				spot = thermal
		print("%s: %d thermals, circling at %.0f, %.0f" % [preset, main.simulator.get_thermals(250.0).size(), spot.x, spot.z])
		var radius := 28.0
		var begin := spot
		var drift := 0.0
		main.simulator.launch(Vector3(spot.x + radius, main.arena.height_at(spot.x, spot.z) + 250.0, spot.z), 0.0, 9.5)
		main.camera.view = FlightCamera.View.CHASE
		var time := 0.0
		var start_height := main.simulator.get_transform().origin.y
		while time < 22.0:
			var delta := get_process_delta_time()
			time += delta
			# The thermal drifts with the wind; a pilot follows it.
			var last := spot
			for thermal in main.simulator.get_thermals(250.0):
				if Vector2(thermal.x - last.x, thermal.z - last.z).length() < 15.0:
					spot = thermal
			drift = maxf(drift, Vector2(spot.x - begin.x, spot.z - begin.z).length())
			var offset := main.aircraft.global_position - Vector3(spot.x, 0, spot.z)
			# Counter-clockwise seen from above.
			var around := atan2(offset.x, offset.z)
			var inward := clampf((Vector2(offset.x, offset.z).length() - radius) * 0.04, -0.6, 0.6)
			_steer(around + PI / 2 + PI + inward, 0.0, 9.5)
			main.pilot.throttle = 0.0
			var pitch := asin(clampf(-main.aircraft.global_basis.z.y, -1, 1))
			main.pilot.elevator = clampf((0.09 * (main.telemetry.airspeed - 9.0) - pitch) * 1.2 + 0.12, -0.4, 0.5)
			await get_tree().process_frame
		climbs[preset] = (main.simulator.get_transform().origin.y - start_height) / time
		print("%s: mean climb %.2f m/s, height above ground %.0f, thermal drifted %.0f m" % [preset, climbs[preset], main.telemetry.height_above_ground, drift])
	await _shoot(folder, "thermal")
	_check(climbs["Ruhiger Morgen"] < -0.2 and climbs["Ruhiger Morgen"] > -1.5, "a glider sinks in calm air", climbs["Ruhiger Morgen"])
	_check(climbs["Thermiktag"] > 0.3, "a glider climbs in a thermal", climbs["Thermiktag"])
	main.camera.view = FlightCamera.View.PILOT
	main.camera.is_zooming = false
	main.simulator.launch(Vector3(-20, 190, -400), 90.0, 11.0)
	await _wait(1.0)
	await _shoot(folder, "thermal_pilot")
	main.simulator.launch(Vector3(480, main.arena.height_at(480, 330) + 45.0, 330), 90.0, 11.0)
	main.camera.view = FlightCamera.View.CHASE
	await _wait(1.5)
	await _shoot(folder, "village")


## Simple autopilot: heading by bank, height by pitch, speed by throttle.
func _steer(heading: float, height: float, speed: float) -> void:
	var pose := main.aircraft.global_basis
	var pitch := asin(clampf(-pose.z.y, -1, 1))
	var bank := atan2(-pose.x.y, pose.y.y)
	var is_on_ground: bool = main.telemetry.on_ground
	var heading_error := wrapf(heading - atan2(pose.z.x, pose.z.z), -PI, PI)
	var wanted_bank := 0.0 if is_on_ground else clampf(-heading_error * 1.2, -0.7, 0.7)
	var wanted_pitch := clampf((height - main.telemetry.height_above_ground) * 0.02, -0.15, 0.22)
	main.pilot.aileron = clampf((wanted_bank - bank) * 0.9, -0.6, 0.6)
	main.pilot.elevator = clampf((wanted_pitch - pitch) * 1.4 + absf(bank) * 0.18, -0.5, 0.6)
	main.pilot.rudder = clampf(-heading_error * 1.5, -0.8, 0.8) if is_on_ground else 0.0
	main.pilot.throttle = clampf(0.5 + (speed - main.telemetry.airspeed) * 0.12, 0.0, 1.0)


## Close pictures of the village, the woods, a field and the mountains.
func _surfaces(folder: String) -> void:
	main.pilot.is_overridden = true
	main.start_flight("res://aircraft/sonas_40", Main.Start.AIR)
	main.hud.visible = false
	var eye := Camera3D.new()
	eye.far = main.camera.far
	add_child(eye)
	eye.make_current()
	for view: Array in [["village", Vector2(560, 300), 6.0, Vector2(625, 335), 3.0], ["woods", Vector2(-330, -260), 2.0, Vector2(-420, -330), 3.0], ["trees", Vector2(300, 60), 5.0, Vector2(340, 110), 4.0], ["mountain", Vector2(1500, -1500), 250.0, Vector2(3500, -3500), 500.0]]:
		var from: Vector2 = view[1]
		var to: Vector2 = view[3]
		eye.global_position = Vector3(from.x, main.arena.height_at(from.x, from.y) + view[2], from.y)
		eye.look_at(Vector3(to.x, main.arena.height_at(to.x, to.y) + view[4], to.y))
		await _wait(0.4)
		await _shoot(folder, "surface_%s" % view[0])


## A glider stays up in front of the dune as long as the wind blows from the sea.
func _dune(folder: String) -> void:
	main.pilot.is_overridden = true
	main.set_site(1)
	_check(main.menu._start_mode.is_item_disabled(0), "no runway on the dune")
	var crest := main._pilot_ground().y
	print("crest %.1f m, wind from the sea 7 m/s, gusts off:" % crest)
	main.weather.settings.gustiness = 0.0
	main._apply_weather()
	for height: float in [2.0, 10.0, 20.0, 40.0]:
		var lifts := []
		for x: float in [-60.0, -40.0, -20.0, 0.0, 20.0]:
			var ground := main.arena.height_at(x, 0.0)
			lifts.append("%+.1f" % main.simulator.wind_at(Vector3(x, crest + height, 0.0)).y)
		print("  %2.0f m above the crest, 60 40 20 0 -20 m in front of it: updraft %s m/s" % [height, " ".join(lifts)])
	var beach := main.simulator.wind_at(Vector3(-80, main.arena.height_at(-80, 0) + 2.0, 0)).x
	var top := main.simulator.wind_at(Vector3(-2, crest + 2.0, 0)).x
	print("  wind 2 m above ground: beach %.1f, crest %.1f m/s" % [beach, top])
	_check(top / beach > 1.2 and top / beach < 2.0, "the wind is faster on the crest than on the beach", top / beach)
	main.weather.settings.gustiness = 0.6
	var heights := {}
	var has_picture := false
	for case: Array in [["sea wind", 7.0, 270.0], ["oblique wind", 8.0, 310.0], ["weak wind", 0.5, 270.0], ["land wind", 7.0, 90.0]]:
		main.weather.settings.wind_speed = case[1]
		main.weather.settings.wind_from_deg = case[2]
		main.start_flight("res://aircraft/dardo", Main.Start.HAND)
		var time := 0.0
		var leg := -1.0
		var length := 60.0 if case[0] == "sea wind" else 30.0
		var lowest := 1000.0
		while time < length and not main.telemetry.crashed and not main.telemetry.on_ground:
			time += get_process_delta_time()
			var at := main.aircraft.global_position
			if at.z * leg > 110.0:
				leg = -leg
			# First out into the lift, then along the dune.
			_soar(leg, (main.arena as DuneCoast)._crest_at(at.z) - 20.0 - at.x, 0.25 if time < 4.0 else 1.0)
			lowest = minf(lowest, at.y - crest)
			await get_tree().process_frame
			if case[0] == "sea wind" and not has_picture and time > 20.0:
				has_picture = true
				await _shoot(folder, "dune_pilot")
		heights[case[0]] = main.aircraft.global_position.y - crest if time >= length else -5.0
		print("%s: after %.0f s %.1f m above the crest, lowest %.1f m, at %.0f, %.0f, %.1f m above ground %s" % [case[0], time, main.aircraft.global_position.y - crest, lowest, main.aircraft.global_position.x, main.aircraft.global_position.z, main.telemetry.height_above_ground, main.outcome])
	_check(heights["sea wind"] > 5.0, "soars in the wind from the sea", heights["sea wind"])
	_check(heights["oblique wind"] > 0.0, "still soars in oblique wind", heights["oblique wind"])
	_check(heights["weak wind"] < -3.0, "sinks when the wind is weak", heights["weak wind"])
	_check(heights["land wind"] < -1.0, "sinks when the wind comes from the land", heights["land wind"])
	main.start_flight("res://aircraft/dardo", Main.Start.HAND)
	main.simulator.launch(Vector3(-250, 3, 0), 270.0, 9.0)
	var end := Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < end:
		main.pilot.elevator = -0.35
		main.pilot.aileron = 0.0
		if main.telemetry.crashed:
			break
		await get_tree().process_frame
	_check(main.outcome.contains("Meer"), "the sea ends the flight", main.outcome)
	main.set_site(0)
	_check(main.arena.title == "Modellflugplatz" and not main.menu._start_mode.is_item_disabled(0), "back at the airfield")
	main.weather.settings.merge(Weather.PRESETS["Hangwind Süd"], true)
	main.weather.settings.gustiness = 0.0
	main.weather.settings.convective_velocity = 0.0
	main._apply_weather()
	var foot := Vector3(60, 0, -440)
	foot.y = main.arena.height_at(foot.x, foot.z) + 30.0
	var updraft := main.simulator.wind_at(foot).y
	_check(updraft > 1.0 and updraft < 5.0, "the ridge north of the airfield lifts in south wind", updraft)
	main.start_flight("res://aircraft/sonas_40", Main.Start.RUNWAY)
	await _wait(1.0)
	_check(main.telemetry.on_ground and not main.telemetry.crashed, "stands on the runway")


## Mean wind behind the edges, in shares of a wind of 10 m/s.
func _lee_wind() -> void:
	main.weather.settings.gustiness = 0.0
	main.weather.settings.convective_velocity = 0.0
	main.weather.settings.wind_speed = 10.0
	for case: Array in [["dune", 1, 270.0, Vector3.ZERO, Vector3(1, 0, 0), 20.0], ["ridge", 2, 180.0, Vector3.ZERO, Vector3(0, 0, -1), 20.0]]:
		main.set_site(case[1])
		main.weather.settings.wind_speed = 10.0
		main.weather.settings.gustiness = 0.0
		main.weather.settings.convective_velocity = 0.0
		main.weather.settings.wind_from_deg = case[2]
		main._apply_weather()
		var profile := []
		for i in range(-10, 41):
			var at: Vector3 = case[3] + case[4] * i * case[5]
			profile.append("%.0f" % main.arena.height_at(at.x, at.z))
		print(case[0], " ground every %.0f m: " % case[5], " ".join(profile))
		for above: float in [2.0, 5.0, 10.0, 20.0, 40.0]:
			var line := []
			for i in range(-3, 21):
				var at: Vector3 = case[3] + case[4] * i * case[5] * 0.5
				at.y = main.arena.height_at(at.x, at.z) + above
				var wind := main.simulator.wind_at(at)
				line.append("%.0f/%+.1f" % [wind.dot(case[4]), wind.y])
			print("  %2.0f m above ground, along/up: %s" % [above, " ".join(line)])


## Shortest motor run that brings a glider back from each distance behind the edge: DA3DALUS_FLEET or DA3DALUS_AIRCRAFT, DA3DALUS_WIND.
func _lee_pilots() -> void:
	main.pilot.is_overridden = true
	main.set_site(2)
	var wind := OS.get_environment("DA3DALUS_WIND").to_float()
	if wind > 0.0:
		main.weather.settings.wind_speed = wind
	var course := SlopeCourse.new()
	add_child(course)
	course.build(main.arena, 100.0)
	for folder in _chosen_aircraft():
		main.start_flight(folder, Main.Start.HAND)
		var data := main.aircraft.data
		if not data.is_glider:
			continue
		for ballast_share: float in [0.0, 1.0]:
			var loaded := Contest.with_ballast(data, ballast_share * SlopeRace.new([], 4).sensible_ballast(data, main.weather.settings.wind_speed))
			var line := []
			for distance: float in [40.0, 80.0, 120.0, 160.0]:
				var best: LeeFlight = null
				for motor: float in [0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 8.0, 10.0]:
					var tries: Array[LeeFlight] = []
					for number in 3:  # other gusts
						var simulator := FlightSimulator.new()
						simulator.load_aircraft(JSON.stringify(loaded), number + 1)
						main.arena.hand_over(simulator)
						simulator.set_weather(main.weather.settings)
						tries.append(LeePilot.new(simulator, loaded, motor).fly(simulator, course, loaded, LeeContest.start_behind(course, main.arena, distance), 180.0, loaded.cruise_speed_m_s * 1.2))
					if tries.all(func(flight: LeeFlight) -> bool: return flight.state == LeeFlight.State.SAFE):
						best = tries[0]
						break
				line.append("%.0f m: %s" % [distance, "%.0f s, %.2f Wh, down to %+.0f m" % [best.motor_seconds, best.energy_wh, best.lowest_height] if best else "not within %.0f s" % LeeFlight.LONGEST_MOTOR_RUN])
			print("%s %.2f kg, wind %.0f m/s   %s" % [data.name, loaded.mass_kg, main.weather.settings.wind_speed, "   ".join(line)])


func _lee_rules() -> void:
	var fly := func(flight: LeeFlight, seconds: float, in_front: float, height: float, throttle: float, touches := false) -> void:
		for i in roundi(seconds * 60.0):
			flight.observe(in_front, height, flight.allowed_throttle(throttle), 0.0, touches, 1.0 / 60.0)
	var flight := LeeFlight.new()
	_check(flight.allowed_throttle(1.0) == 0.0, "no motor before the start")
	flight.launch()
	fly.call(flight, 2.0, -50.0, -3.0, 0.0)
	fly.call(flight, 4.0, -30.0, 2.0, 1.0)
	_check(flight.is_motor_running() and absf(flight.motor_seconds_left() - 6.0) < 0.05, "the clock of the motor runs", flight.motor_seconds_left())
	fly.call(flight, 1.0, -10.0, 6.0, 0.0)
	_check(flight.allowed_throttle(1.0) == 0.0 and absf(flight.motor_seconds - 4.0) < 0.05, "only one run", flight.motor_seconds)
	fly.call(flight, 2.5, 12.0, 6.0, 0.0)
	fly.call(flight, 1.0, 8.0, 6.0, 0.0)
	fly.call(flight, 2.5, 12.0, 6.0, 0.0)
	_check(not flight.is_over(), "leaving the safe area starts the count again")
	fly.call(flight, 1.0, 12.0, 6.0, 0.0)
	_check(flight.state == LeeFlight.State.SAFE and is_equal_approx(flight.lowest_height, -3.0), "safe after three seconds of gliding", flight.lowest_height)
	flight = LeeFlight.new()
	flight.launch()
	fly.call(flight, 8.0, 20.0, 20.0, 1.0)
	_check(not flight.is_over(), "with the motor running nobody is safe")
	fly.call(flight, 3.0, -20.0, 20.0, 1.0)
	_check(flight.is_motor_spent and absf(flight.motor_seconds - LeeFlight.LONGEST_MOTOR_RUN) < 0.05, "the motor stops after ten seconds", flight.motor_seconds)
	fly.call(flight, 0.1, -20.0, -20.0, 0.0, true)
	_check(flight.state == LeeFlight.State.FAILED, "touching the ground ends it", flight.failure)


## The exercise as a player sees it: chosen in the menu, flown twice, the second time from farther behind.
func _lee(folder: String) -> void:
	main.pilot.is_overridden = true
	main.set_site(2)
	_check(main.menu._contest.visible, "exercises can be chosen at the ridge")
	var index := main.menu._contest.get_item_index(3)
	main.menu._contest.select(index)
	main.menu._contest.item_selected.emit(index)
	main.menu._aircraft.select(main.menu.folders.find("res://aircraft/dardo"))
	main.menu._show_details()
	main.set_menu(true)
	await _shoot(folder, "lee_menu")
	_check(main.menu.contest_choice().competition == "Lee", "lee exercise chosen", main.menu.contest_choice().text)
	main.menu.start_requested.emit("res://aircraft/dardo", Main.Start.RUNWAY)
	var contest := main.lee_contest
	_check(main.contest == contest and contest.is_waiting(), "waits behind the edge")
	for flight_number in 2:
		var expected := LeeContest.FIRST_DISTANCE + flight_number * LeeContest.FARTHER
		_check(contest.distance == expected, "start behind the edge", contest.distance)
		await _wait(0.6)
		_check(contest.is_waiting() and main.aircraft.global_position.distance_to(contest.hand()) < 0.1, "stays where it is")
		await _shoot(folder, "lee_waiting_%d" % flight_number)
		main.pilot.throttle = 0.0
		_press(KEY_SPACE)
		await get_tree().process_frame
		await get_tree().process_frame
		_check(contest.flight.state == LeeFlight.State.FLYING and main.pilot.throttle == 0.0, "let go with the motor off")
		_press(KEY_SPACE)
		await get_tree().process_frame
		_check(main.pilot.throttle == 1.0, "space starts the motor")
		var pilot := LeePilot.new(main.simulator, main.aircraft.data, 7.0)
		var has_picture := false
		var limit := Time.get_ticks_msec() + 130000
		while not contest.flight.is_over() and Time.get_ticks_msec() < limit:
			var sticks := pilot.steer(main.simulator, contest.course, contest.flight)
			main.pilot.aileron = sticks.aileron
			main.pilot.elevator = sticks.elevator
			main.pilot.rudder = sticks.rudder
			main.pilot.throttle = sticks.throttle
			if not has_picture and contest.flight.motor_seconds > 3.0:
				has_picture = true
				await _shoot(folder, "lee_motor_%d" % flight_number)
			await get_tree().process_frame
		await get_tree().process_frame
		await get_tree().process_frame
		print(contest.describe().title, "\n", contest.describe().text)
		_check(contest.flight.state == LeeFlight.State.SAFE, "back in the lift", contest.flight.failure)
		await _shoot(folder, "lee_result_%d" % flight_number)
		if flight_number == 0:
			_press(KEY_ENTER)
			await get_tree().process_frame
			await get_tree().process_frame
	_check(contest.records().get("DARDO", 0.0) == LeeContest.FIRST_DISTANCE + LeeContest.FARTHER, "farthest start is kept", contest.records())


## Flies along the dune, -1 to the north or 1 to the south, and turns into the wind at the ends.
func _soar(leg: float, to_the_east: float, along: float) -> void:
	var pose := main.aircraft.global_basis
	var pitch := asin(clampf(-pose.z.y, -1, 1))
	var bank := atan2(-pose.x.y, pose.y.y)
	var wind := main.simulator.wind_at(main.aircraft.global_position)
	var speed := clampf(absf(wind.x) + 4.0, 9.0, 14.0)
	var across := clampf((clampf(to_the_east * 0.12, -3.0, 3.0) - wind.x) / speed, -0.95, 0.95)
	var direction := Vector3(across, 0, leg * along * sqrt(1.0 - across * across))
	var heading_error := wrapf(atan2(-direction.x, -direction.z) - atan2(pose.z.x, pose.z.z), -PI, PI)
	var wanted_bank := clampf(-heading_error * 1.2, -0.7, 0.7)
	var wanted_pitch := clampf((main.telemetry.airspeed - speed) * 0.06, -0.2, 0.15)
	main.pilot.aileron = clampf((wanted_bank - bank) * 0.9, -0.6, 0.6)
	main.pilot.elevator = clampf((wanted_pitch - pitch) * 1.4 + absf(bank) * 0.18, -0.5, 0.6)
	main.pilot.rudder = clampf(wanted_bank * 0.3, -0.3, 0.3)
	main.pilot.throttle = 0.0


## Measures the tone itself: pitch by counting waves, beeps by counting pauses.
func _vario() -> void:
	main.pilot.is_overridden = true
	var last_pitch := 0.0
	var last_beeps := 0.0
	for climb: float in [0.5, 1.0, 2.0, 4.0]:
		var heard := _listen(climb)
		_check(absf(heard.pitch / VarioSound.pitch(climb) - 1.0) < 0.03 and heard.pitch > last_pitch and heard.beeps > last_beeps and absf(heard.sounding - 0.5) < 0.04, "climbing %.1f m/s" % climb, heard)
		last_pitch = heard.pitch
		last_beeps = heard.beeps
	var slow_sink := _listen(-1.5)
	var fast_sink := _listen(-4.0)
	_check(slow_sink.sounding > 0.98 and slow_sink.pitch < 450.0 and fast_sink.pitch < slow_sink.pitch, "a steady low tone in sink, lower when faster", [slow_sink, fast_sink])
	_check(_listen(0.0).sounding == 0.0 and _listen(-0.7).sounding == 0.0, "silent in between")
	main.start_flight("res://aircraft/dardo", Main.Start.AIR)
	await _wait(0.3)
	_check(not main.vario.playing, "off at first")
	_press(KEY_V)
	await _wait(0.5)
	_check(main.vario.playing and main.vario.is_on, "V switches it on")
	_check(absf(main.vario.climb_rate - main.telemetry.climb_rate) < 1.0, "follows the climb rate", [main.vario.climb_rate, main.telemetry.climb_rate])
	var again := VarioSound.new()
	add_child(again)
	_check(again.is_on, "the choice is kept")
	again.queue_free()
	main.set_menu(true)
	await _wait(0.1)
	_check(not main.vario.playing, "silent in the menu")
	main.set_site(1)
	main.start_contest("res://aircraft/dardo", main.slope_contest, Contest.Kind.CONTEST, 4, 0.0)
	main.contest.launch()
	await _wait(0.3)
	_check(not main.vario.playing, "silent in the contest")
	main.start_contest("res://aircraft/dardo", main.slope_contest, Contest.Kind.TRAINING, 1, 0.0)
	main.contest.launch()
	await _wait(0.3)
	_check(main.vario.playing, "sounds in training")
	_press(KEY_V)
	await _wait(0.1)
	_check(not main.vario.playing, "V switches it off")


## A sample to listen to: sink, still air, rising climb and back.
func _save_vario_sample(path: String) -> void:
	var vario := VarioSound.new()
	var bytes := PackedByteArray()
	var steps := 15 * 60
	for step in steps:
		vario.climb_rate = -2.5 + 7.0 * pow(sin(PI * step / steps), 1.5)
		for sample in vario.synthesize(int(VarioSound.RATE / 60.0)):
			bytes.resize(bytes.size() + 2)
			bytes.encode_s16(bytes.size() - 2, int(clampf(sample.x, -1.0, 1.0) * 20000.0))
	vario.free()
	var wave := AudioStreamWAV.new()
	wave.format = AudioStreamWAV.FORMAT_16_BITS
	wave.mix_rate = int(VarioSound.RATE)
	wave.data = bytes
	wave.save_to_wav(path)


func _listen(climb: float) -> Dictionary:
	var vario := VarioSound.new()
	vario.climb_rate = climb
	var seconds := 8.0
	var samples := vario.synthesize(int(VarioSound.RATE * seconds))
	vario.free()
	var window := 80  # samples, longer than one wave
	var sounding := 0
	var beeps := 0
	var waves := 0
	var was_loud := false
	for start in range(0, samples.size() - window, window):
		var loudest := 0.0
		for i in window:
			loudest = maxf(loudest, absf(samples[start + i].x))
		var is_loud := loudest > 0.1
		sounding += int(is_loud)
		beeps += int(is_loud and not was_loud)
		was_loud = is_loud
	for i in samples.size() - 1:
		waves += int(samples[i].x < 0.0 and samples[i + 1].x >= 0.0)
	var share := float(sounding * window) / samples.size()
	return {"pitch": waves / (seconds * share) if share > 0.0 else 0.0, "beeps": beeps / seconds, "sounding": share}


## A model of two points, 1 m long, on straight lines: x from Base A, y height, z beyond the safety line.
func _judge(points: Array, speed := 20.0, is_crashed := false, pictures_per_second := 50.0) -> SlopeRaceFlight:
	var flight := SlopeRaceFlight.new(SlopeRace.new([], 4).rules)
	flight.launch()
	var delta := 1.0 / pictures_per_second
	for i in points.size() - 1:
		var from: Vector3 = points[i]
		var to: Vector3 = points[i + 1]
		var steps := maxi(1, int(ceilf(from.distance_to(to) / speed / delta)))
		var step_time := from.distance_to(to) / speed / steps
		for step in steps:
			var at := from.lerp(to, (step + 1.0) / steps)
			var is_last := i == points.size() - 2 and step == steps - 1
			flight.observe(PackedVector3Array([at, at + Vector3(0.5, 0, 0), at - Vector3(0.5, 0, 0)]), false, is_crashed and is_last, false, step_time)
	return flight


func _legs(count: int, from := Vector3(50, 5, -20)) -> Array:
	var points := [from, Vector3(-10, 5, -20)]
	for leg in count:
		points.append(Vector3(105 if leg % 2 == 0 else -5, 5, -20))
	return points


## The judges' rules with a point that flies along lines, without any physics.
func _f3f_rules() -> void:
	var flight := _judge(_legs(10))
	_check(flight.legs == 10 and flight.state == SlopeRaceFlight.State.LANDING, "ten legs, then landing", flight.legs)
	# The middle flies from -0.5 m (nose over Base A) to 105 m, eight times 110 m, and back to 0.5 m (tail over Base A).
	var way := 105.5 + 8 * 110.0 + 104.5
	_check(absf(flight.time - way / 20.0) < 0.02, "time is the way over the speed", "%.3f s for %.0f m" % [flight.time, way])
	_check(flight.penalty == 0 and flight.failure == "", "no penalty")
	for pictures: float in [24.0, 144.0]:
		var other := _judge(_legs(10), 20.0, false, pictures)
		_check(absf(other.time - way / 20.0) < 0.02, "same time with %.0f pictures per second" % pictures, "%.3f s" % other.time)
	var short := _judge(_legs(4) + [Vector3(97, 5, -20), Vector3(-5, 5, -20)])
	_check(short.legs == 4, "a turn before the plane does not count", short.legs)
	flight = _judge(_legs(3), 20.0, true)
	_check(flight.failure != "" and flight.is_over() and not flight.is_valid(), "a crash on the course scores zero", flight.failure)
	flight = _judge(_legs(4) + [Vector3(50, 5, 3), Vector3(50, 5, -20), Vector3(50, 5, 3)])
	_check(flight.penalty == 200, "every crossing of the safety line costs 100 points", flight.penalty)
	var low := _legs(10)
	low[-1] = Vector3(-5, -8, -20)
	flight = _judge(low + [Vector3(-60, -8, -20), Vector3(-120, -8, -20)])
	_check(flight.failure != "", "too low for five seconds after the course scores zero", flight.failure)
	flight = _judge(low + [Vector3(-40, -8, -20), Vector3(-40, 6, -20)])
	_check(flight.failure == "" and flight.state == SlopeRaceFlight.State.LANDING, "climbing out in time is fine")
	flight = _judge([Vector3(50, 5, -20), Vector3(20, 5, -20), Vector3(80, 5, -20), Vector3(20, 5, -20), Vector3(80, 5, -20), Vector3(20, 5, -20)], 8.0)
	_check(flight.is_timed and flight.legs == 0 and flight.time > 2.0, "after 30 s the time runs without the first crossing", flight.time)
	flight = SlopeRaceFlight.new(SlopeRace.new([], 4).rules)
	for i in 310:
		flight.wait(0.1)
	_check(flight.failure != "", "no launch within 30 s scores zero", flight.failure)
	flight = _judge(_legs(2))
	for i in 150:
		flight.observe_wind(2.0, 0.0, 0.1)
	flight.observe_wind(5.0, 0.0, 0.1)
	for i in 150:
		flight.observe_wind(8.0, 50.0, 0.1)
	_check(not flight.is_over(), "wind outside the limits for less than 20 s does not matter")
	for i in 60:
		flight.observe_wind(8.0, 50.0, 0.1)
	_check(flight.state == SlopeRaceFlight.State.REPEATED, "after 20 s the flight is repeated")
	var race := SlopeRace.new(["a", "b", "c"], 4)
	for times: Array in [[50.0, 40.0, 80.0], [40.0, 50.0, 80.0], [50.0, 50.0, 100.0], [40.0, 80.0, 0.0]]:
		var index := race.results.size()
		for i in 3:
			race.record(index, ["a", "b", "c"][i], times[i], "crash" if times[i] == 0.0 else "", 100 if index == 1 and i == 0 else 0)
	_check(is_equal_approx(race.points(0, "a"), 800.0) and is_equal_approx(race.points(0, "b"), 1000.0) and is_equal_approx(race.points(0, "c"), 500.0), "1000 for the fastest, the others in proportion")
	var table := race.standings()
	_check(table[0].pilot == "a" and is_equal_approx(table[0].total, 2900.0), "the lowest round is discarded, the penalty stays", table[0])
	_check(is_equal_approx(table[1].total, 2800.0) and is_equal_approx(table[2].total, 1500.0), "totals of the others", [table[1].total, table[2].total])
	_check(race.objection({"mass_kg": 2.0, "reference": {"area_m2": 0.25}}) != "" and race.objection({"mass_kg": 1.35, "reference": {"area_m2": 0.369}}) == "", "75 g/dm2 and more are not admitted")


## A whole contest: one flight by the test pilot per round, the rivals fly in the background.
func _f3f(folder: String) -> void:
	main.pilot.is_overridden = true
	main.set_site(1)
	main.menu._contest.select(2)
	main.menu._contest.item_selected.emit(2)
	main.menu._aircraft.select(main.menu.folders.find("res://aircraft/dardo"))
	main.menu._show_details()
	main.weather.settings.wind_speed = 9.0
	main.menu._show_weather()
	main.menu._show_contest()
	main.set_menu(true)
	await _shoot(folder, "f3f_menu")
	_check(main.menu.contest_choice().kind == Contest.Kind.CONTEST and main.menu.ballast_kg() > 0.2, "contest with ballast chosen", main.menu.ballast_kg())
	InavFlightController.choose_for("DARDO", true)
	main.menu.start_requested.emit("res://aircraft/dardo", Main.Start.RUNWAY)
	var contest := main.slope_contest
	_check(contest.is_waiting() and main.controller.state == InavFlightController.State.OFF, "waits in the hand, without INAV")
	_check(absf(main.aircraft.data.mass_kg - 1.35 - main.menu.ballast_kg()) < 1e-6, "flies with ballast", main.aircraft.data.mass_kg)
	InavFlightController.choose_for("DARDO", false)
	await _wait(1.0)
	_check(contest.is_waiting() and main.simulator.get_velocity().length() > 5.0 and main.aircraft.global_position.distance_to(contest.hand()) < 0.1, "stays in the hand")
	await _shoot(folder, "f3f_waiting")
	for round_number in 4:
		if round_number > 0:
			_press(KEY_ENTER)
			await get_tree().process_frame
			await get_tree().process_frame
		_check(contest.round_index == round_number and contest.is_waiting(), "round starts", round_number + 1)
		if round_number == 1:  # by throttle stick
			main.pilot.throttle = 0.0
			await get_tree().process_frame
			await get_tree().process_frame
			main.pilot.throttle = 0.9
		else:
			_press(KEY_SPACE)
		await get_tree().process_frame
		await get_tree().process_frame
		_check(contest.flight.state == SlopeRaceFlight.State.LAUNCHED, "thrown")
		main.pilot.throttle = 0.9
		var racer := SlopeRacer.new(main.simulator, main.aircraft.data, 0.8)
		var has_picture := false
		var limit := Time.get_ticks_msec() + 180000
		while not contest.flight.is_over() and Time.get_ticks_msec() < limit:
			var is_landing := contest.flight.state == SlopeRaceFlight.State.LANDING
			if is_landing:
				_glide_down()
			else:
				var sticks := racer.steer(main.simulator, contest.course, contest.flight)
				main.pilot.aileron = sticks.aileron
				main.pilot.elevator = sticks.elevator
				main.pilot.rudder = sticks.rudder
			if round_number == 0 and not has_picture and contest.flight.legs == 3:
				has_picture = true
				await _shoot(folder, "f3f_course")
			if round_number == 2 and contest.flight.legs == 2:
				_press(KEY_ENTER)
				await get_tree().process_frame
				await get_tree().process_frame
				_check(contest.flight.legs >= 2 and contest.round_index == 2, "a flight cannot be repeated")
				_press(KEY_G)
			await get_tree().process_frame
		_check(main.telemetry.propeller_rpm < 1500.0, "the motor stays off", main.telemetry.propeller_rpm)
		var tables := Time.get_ticks_msec() + 60000
		while not contest.scores.is_round_complete(round_number) and Time.get_ticks_msec() < tables:
			await get_tree().process_frame
		print(contest.describe().title, "\n", contest.describe().text)
		_check(contest.scores.is_round_complete(round_number), "all results are in")
		_check(contest.flight.is_valid() == (round_number != 2), "flight counts", contest.flight.failure)
	await _shoot(folder, "f3f_result")
	_check(contest.is_finished() and contest.describe().text.contains("gestrichen"), "contest is over")
	_check(contest.records().get("DARDO", 0.0) > 30.0, "best time is kept", contest.records())
	_press(KEY_ENTER)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(main.menu.visible and not contest.is_active(), "back in the menu")
	main.menu._contest.select(0)
	main.menu.start_requested.emit("res://aircraft/dardo", Main.Start.HAND)
	_check(not contest.is_active() and is_equal_approx(main.aircraft.data.mass_kg, 1.35), "free flight without ballast")


## Wings level, slowly down over the land.
func _glide_down() -> void:
	var pose := main.aircraft.global_basis
	var at := main.aircraft.global_position
	var east := 1.0 if at.x < 60.0 else -1.0
	var error := wrapf(atan2(-east, 0.0) - atan2(pose.z.x, pose.z.z), -PI, PI)
	var bank := atan2(-pose.x.y, pose.y.y)
	var pitch := asin(clampf(-pose.z.y, -1, 1))
	main.pilot.aileron = clampf((clampf(-error * 1.0, -0.6, 0.6) - bank) * 0.8, -0.6, 0.6)
	var flare: float = 0.12 if main.telemetry.height_above_ground < 1.5 else -0.05 + 0.03 * (main.telemetry.airspeed - main.aircraft.data.cruise_speed_m_s)
	main.pilot.elevator = clampf((clampf(flare, -0.25, 0.2) - pitch) * 1.2 + absf(bank) * 0.15, -0.5, 0.6)
	main.pilot.rudder = 0.0


## The timekeeper of F5J with made up flights.
func _f5j_rules() -> void:
	var competition := CompetitionClass.new("F5J")
	# motor 20 s up to 140 m, 6 m more in the ten seconds after that, landing 2.4 m from the spot with 5 s left
	var flight := _timed_flight(competition, 20.0, 140.0, 146.0, 595.0 - 10.0, 2.4, 10.0)
	_check(flight.failure == "" and absf(flight.flight_time - 585.0) < 0.02, "flight time from release to touchdown", flight.flight_time)
	_check(floorf(flight.start_height) == 146.0, "start height up to ten seconds after the motor", flight.start_height)
	_check(is_equal_approx(flight.score(), 585.0 - 73.0 + 40.0), "score", flight.score())
	flight = _timed_flight(competition, 60.0, 240.0, 240.0, 500.0, 0.5, 0.0)
	_check(absf(flight.motor_time - 30.0) < 0.02, "the motor stops after thirty seconds", flight.motor_time)
	_check(is_equal_approx(flight.height_deduction(), 220.0) and flight.landing_points() == 50, "three points for every metre above 200", flight.height_deduction())
	flight = _timed_flight(competition, 15.0, 100.0, 100.0, 620.0, 0.5, 0.0)
	_check(int(flight.flight_time) == 600 and flight.landing_points() == 0 and is_equal_approx(flight.score(), 550.0), "late: no landing points, no more than 600 s", flight.score())
	flight = _timed_flight(competition, 15.0, 100.0, 100.0, 661.0, 0.5, 0.0)
	_check(flight.failure != "" and flight.score() == 0.0, "more than a minute late", flight.failure)
	flight = _timed_flight(competition, 15.0, 100.0, 100.0, 300.0, 76.0, 0.0)
	_check(flight.score() == 0.0, "too far from the spot", flight.failure)
	flight = _timed_flight(competition, 2.0, 30.0, 30.0, 60.0, 9.5, 0.0)
	_check(flight.penalty == 100 and flight.landing_points() == 5, "motor run too short", flight.penalty)
	flight = _timed_flight(competition, 15.0, 100.0, 100.0, 595.0, 0.5, 20.0)
	_check(absf(flight.flight_time - 580.0) < 0.02 and flight.landing_points() == 0, "the working time also runs before the launch", flight.flight_time)
	var idle := DurationFlight.new(competition, 1.0)
	idle.launch()
	_check(idle.state == DurationFlight.State.PREPARING, "no launch before the signal")
	for i in 602:
		idle.wait(1.0)
	_check(idle.failure != "", "never launched", idle.failure)
	var scores := DurationScores.new(["a", "b"], 5, competition)
	for value: float in [400.0, 600.0, 500.0, 500.0]:
		scores.record(scores.results.size(), "a", value)
		scores.record(scores.results.size() - 1, "b", 500.0, "", 0)
	_check(scores.discards() == 0 and is_equal_approx(scores.points(0, "a"), 800.0) and is_equal_approx(scores.points(0, "b"), 1000.0), "in proportion to the best", scores.points(0, "a"))
	scores.record(4, "a", 0.0, "failed")
	scores.record(4, "b", 500.0, "", 100)
	_check(scores.discards() == 1, "one discard from the fifth round on")
	for entry in scores.standings():
		_check(is_equal_approx(entry.total, 3800.0 if entry.pilot == "a" else 1000.0 * 4 - 833.3333 + 833.3333 - 100.0), "total of " + entry.pilot, entry.total)
	for file: String in ["dardo", "bobber"]:
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://aircraft/%s/aircraft.json" % file)) if FileAccess.file_exists("res://aircraft/%s/aircraft.json" % file) else {}
		if not data.is_empty():
			print(data.name, ": ", competition.objection(data), " ballast up to ", competition.largest_ballast(data))


func _timed_flight(competition: CompetitionClass, motor_seconds: float, motor_height: float, highest: float, seconds_in_air: float, distance: float, waiting: float) -> DurationFlight:
	const STEP := 0.01
	var flight := DurationFlight.new(competition, 0.0)
	flight.wait(0.0)
	for i in int(waiting / STEP):
		flight.wait(STEP)
	flight.launch()
	for i in roundi((seconds_in_air + 3.0) / STEP):
		var time := (i + 1) * STEP
		var is_down := time >= seconds_in_air - STEP / 2.0
		var height := motor_height * minf(1.0, time / minf(motor_seconds, 30.0)) if time <= motor_seconds else highest if time < motor_seconds + 10.5 else 300.0 if time < seconds_in_air - 10.0 else 5.0
		if motor_seconds > 30.0:
			height = minf(height, motor_height)
		flight.observe(0.0 if is_down else height, distance, 1.0 if time <= motor_seconds else 0.0, is_down, 0.0 if is_down else 10.0, false, STEP)
	return flight


## A short contest of one round, flown for the player by a computer pilot. The rivals fly in the background.
func _f5j(folder: String) -> void:
	main.pilot.is_overridden = true
	main.set_menu(true)
	main.weather.settings.merge(Weather.PRESETS["Thermiktag"], true)
	main.menu._show_weather()
	main.menu._aircraft.select(main.menu.folders.find("res://aircraft/dardo"))
	main.menu._show_details()
	main.menu._contest.select(main.menu._contest.get_item_index(5))
	main.menu._contest.item_selected.emit(0)
	await get_tree().create_timer(0.5).timeout
	await _shoot(folder, "f5j_menu")
	_check(main.menu.contest_choice().competition == "F5J" and main.menu.ballast_kg() == 0.0, "contest chosen, without ballast")
	main.menu.start_requested.emit("res://aircraft/dardo", Main.Start.RUNWAY)
	var contest := main.duration_contest
	_check(main.contest == contest and contest.is_waiting() and not main._is_vario_allowed(), "waits in the hand, without vario")
	var limit := Time.get_ticks_msec() + 90000
	while contest.flight.state == DurationFlight.State.PREPARING and Time.get_ticks_msec() < limit:
		await get_tree().process_frame
	_check(contest._rival_views.size() == 3 and contest.flight.state == DurationFlight.State.WAITING, "start signal with all rivals", contest._rival_views.size())
	await _shoot(folder, "f5j_waiting")
	var space := InputEventKey.new()
	space.physical_keycode = KEY_SPACE
	space.pressed = true
	main._unhandled_key_input(space)
	_check(contest.flight.state == DurationFlight.State.MOTOR and main.pilot.throttle == 1.0, "thrown with the motor running")
	var spare := FlightSimulator.new()
	spare.load_aircraft(JSON.stringify(main.aircraft.data))
	var racer := ThermalPilot.new(spare, main.aircraft.data, contest._spot, 1.0)
	var pictures := {560.0: "f5j_climb", 480.0: "f5j_thermal", 18.0: "f5j_approach"}
	var steps_ahead := int(OS.get_environment("DA3DALUS_HASTE"))  # extra steps per picture
	while not contest.flight.is_over():
		_let_fly(racer, contest.flight, maxf(get_process_delta_time(), 0.001))
		for i in steps_ahead:
			main._fly(1.0 / 60.0)
			_let_fly(racer, contest.flight, 1.0 / 60.0)
		for left: float in pictures.keys():
			if contest.flight.time_left < left:
				var picture: String = pictures[left]
				pictures.erase(left)
				_check(contest._rival_views.values().any(func(view: AircraftView) -> bool: return view.global_position.y > 20.0) or left < 100.0, "rivals are in the air")
				print("%s: height %.0f m, rivals %s, %.0f pictures/s" % [picture, main.aircraft.global_position.y, contest._rival_views.values().map(func(view: AircraftView) -> String: return "%.0f" % view.global_position.y), Engine.get_frames_per_second()])
				await _shoot(folder, picture)
		await get_tree().process_frame
	await get_tree().create_timer(1.0).timeout
	print(contest.describe().title, "\n", contest.describe().text)
	await _shoot(folder, "f5j_result")
	_check(contest.flight.failure == "" and contest.flight.flight_time > 300.0, "flight counts", contest.flight.failure)
	_check(contest.is_finished() and contest.scores.is_round_complete(0), "contest is over")
	for rival: String in Contest.RIVALS:
		var view: AircraftView = contest._rival_views[rival]
		_check(view.global_position.distance_to(contest._rival_spot(rival)) < 80.0, "%s has landed" % rival, view.global_position.distance_to(contest._rival_spot(rival)))
	main._go_on_with_contest()
	_check(main.menu.visible and not contest.is_active() and contest._rival_views.is_empty(), "back in the menu")


func _let_fly(racer: ThermalPilot, flight: DurationFlight, delta: float) -> void:
	if not flight.is_in_the_air():
		return
	var sticks := racer.steer(main.simulator, flight, delta)
	main.pilot.aileron = sticks.aileron
	main.pilot.elevator = sticks.elevator
	main.pilot.rudder = sticks.rudder
	main.pilot.throttle = sticks.throttle


## Computer pilots fly F5J with the gliders: DA3DALUS_FLEET, DA3DALUS_WEATHER.
func _f5j_rivals() -> void:
	main.pilot.is_overridden = true
	var preset := OS.get_environment("DA3DALUS_WEATHER")
	var weather: Dictionary = Weather.PRESETS[preset if preset != "" else "Thermiktag"]
	var competition := CompetitionClass.new("F5J")
	for folder in _chosen_aircraft():
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("aircraft.json")))
		if not data.is_glider or competition.objection(data) != "":
			continue
		for skill: float in [0.25, 0.6, 1.0]:
			var started := Time.get_ticks_msec()
			var simulator := FlightSimulator.new()
			simulator.load_aircraft(JSON.stringify(data), 300)
			main.arena.hand_over(simulator)
			simulator.set_weather(weather)
			var spot := main.arena.landing_spot
			spot.y = main.arena.height_at(spot.x, spot.z)
			var racer := ThermalPilot.new(simulator, data, spot, skill)
			var flight := racer.fly(simulator, data, competition, spot + Vector3(0, 1.9, 0), weather.wind_from_deg, minf(data.cruise_speed_m_s * 0.9, 9.0), 1.0)
			print("%s skill %.2f: score %.0f, flight %.0f s, start %.0f m, motor %.0f s, highest %.0f m, landing %.1f m with %.0f s left, %d points, penalty %d %s, %d ms" % [data.name, skill, flight.score(), flight.flight_time, flight.start_height, flight.motor_time, racer.highest, flight.landing_distance, flight.time_left, flight.landing_points(), flight.penalty, flight.failure + (" crashed " + str(simulator.get_telemetry().crash_reason) if simulator.get_telemetry().crashed else ""), Time.get_ticks_msec() - started])


## Computer pilots fly the F3F course with the gliders: DA3DALUS_FLEET, DA3DALUS_WIND, DA3DALUS_SITE (1 dune, 2 ridge).
func _f3f_rivals() -> void:
	main.pilot.is_overridden = true
	main.set_site(maxi(1, OS.get_environment("DA3DALUS_SITE").to_int()))
	var course := SlopeCourse.new()
	add_child(course)
	course.build(main.arena, 100.0)
	var wind := OS.get_environment("DA3DALUS_WIND").to_float()
	if wind > 0.0:
		main.weather.settings.wind_speed = wind
	var rules := SlopeRace.new([], 4).rules
	for folder in _chosen_aircraft():
		main.start_flight(folder, Main.Start.HAND)
		var data := main.aircraft.data
		if not data.is_glider:
			continue
		var race := SlopeRace.new([], 4)
		var loaded := Contest.with_ballast(data, race.sensible_ballast(data, main.weather.settings.wind_speed))
		for skill: float in [0.0, 0.5, 1.0]:
			var started := Time.get_ticks_msec()
			var simulator := FlightSimulator.new()
			simulator.load_aircraft(JSON.stringify(loaded))
			main.arena.hand_over(simulator)
			simulator.set_weather(main.weather.settings)
			var racer := SlopeRacer.new(simulator, loaded, skill)
			var flight := racer.fly(simulator, course, loaded, rules, main._pilot_ground() + main.arena.hand_start + Vector3(0, 1.9, 0), main.weather.settings.wind_from_deg)
			print("%s skill %.1f: %.2f s, %d legs, penalty %d %s, computed in %d ms, %.2f kg, at %s" % [data.name, skill, flight.time, flight.legs, flight.penalty, flight.failure, Time.get_ticks_msec() - started, loaded.mass_kg, course.place(simulator.get_transform().origin)])


func _dune_views(folder: String) -> void:
	main.pilot.is_overridden = true
	var started := Time.get_ticks_msec()
	main.set_site(1)
	print("site built in %d ms" % (Time.get_ticks_msec() - started))
	main.start_flight("res://aircraft/dardo", Main.Start.HAND)
	main.hud.visible = false
	var eye := Camera3D.new()
	eye.far = main.camera.far
	add_child(eye)
	eye.make_current()
	for view: Array in [["sea", Vector3(3, 1.75, 0), Vector3(-100, 6, -30)], ["along", Vector3(0, 1.75, 0), Vector3(-25, 8, -100)], ["beach", Vector3(-88, 1.7, 40), Vector3(0, 14, -20)], ["high", Vector3(-170, 60, 170), Vector3(60, 0, -80)], ["inland", Vector3(10, 4, 0), Vector3(300, 0, 120)], ["surf", Vector3(-70, 1.7, 0), Vector3(-130, 0, -40)]]:
		eye.global_position = view[1] + Vector3(0, main.arena.height_at(view[1].x, view[1].z), 0)
		eye.look_at(view[2])
		await _wait(0.6)
		await _shoot(folder, "dune_%s" % view[0])


## Loads a small region from a server on this computer: DA3DALUS_TEST_URL and DA3DALUS_TEST_SHA256.
func _region_download() -> void:
	var download := main.region_download
	download.root = UserFiles.path("regions")
	var folder := download.root.path_join("small")
	for file in DirAccess.get_files_at(folder) if DirAccess.dir_exists_absolute(folder) else PackedStringArray():
		DirAccess.remove_absolute(folder.path_join(file))
	DirAccess.remove_absolute(folder)
	var package := {"name": "small", "title": "Testregion", "url": OS.get_environment("DA3DALUS_TEST_URL"), "sha256": "0"}
	download.fetch(package)
	while download.is_busy():
		await get_tree().process_frame
	_check(main._sites.size() == 3 and "beschädigt" in main.menu._region_state.text, "a damaged file is refused")
	download.fetch(package.merged({"url": OS.get_environment("DA3DALUS_TEST_URL") + "x"}, true))
	while download.is_busy():
		await get_tree().process_frame
	_check(main._sites.size() == 3 and "404" in main.menu._region_state.text, "a missing file is reported")
	download.fetch(package.merged({"sha256": OS.get_environment("DA3DALUS_TEST_SHA256")}, true))
	while download.is_busy():
		await get_tree().process_frame
	_check(main._sites.size() == 4 and not main.menu._region_state.visible, "the region is there after loading")
	main.set_site(3)
	_check(main.arena.title == "Testregion" and main.menu._place.visible, "the region can be chosen")


## Changing the place with the bar: it moves, the picture goes on, and in the end the new place is there.
func _loading(folder: String) -> void:
	main.pilot.is_overridden = true
	main.wants_loading_bar = true
	main.start_flight("res://aircraft/dardo", Main.Start.AIR)
	main.set_menu(true)
	for index in range(1, main._sites.size()):
		main.set_site(index)
		await _watch_bar(folder, "loading_%d" % index)
		_check(main.arena == main._sites[index] and main.arena.visible and not main._sites[index - 1].visible, "%s is there" % main.arena.title)
	main.set_place(3)
	await _watch_bar(folder, "loading_place")
	await _wait(0.3)
	await _shoot(folder, "menu_region")
	main.set_site(0)
	await _watch_bar(folder, "")
	_check(main.arena == main._sites[0], "back at the airfield")


func _watch_bar(folder: String, label: String) -> void:
	var started := Time.get_ticks_msec()
	var last := started
	var longest := 0
	var seen := {}
	while main.loading.visible:
		await get_tree().process_frame
		var now := Time.get_ticks_msec()
		if now - last > 150:
			print("%d ms without a picture up to %.0f %%" % [now - last, 100.0 * main.loading._bar.value])
		longest = maxi(longest, now - last)
		last = now
		if not seen.has(main.loading._bar.value):
			seen[main.loading._bar.value] = true
			if label != "" and seen.size() == 5 and DisplayServer.get_name() != "headless":
				await RenderingServer.frame_post_draw
				get_viewport().get_texture().get_image().save_png(folder.path_join(label + ".png"))
	_check(longest < 1500, "%s: %d ms, %d steps" % [main.arena.title, last - started, seen.size()], longest)


## Changes the place again and again without a pause, as fast as the threads allow. It must never get stuck.
func _loading_often() -> void:
	main.pilot.is_overridden = true
	main.start_flight("res://aircraft/dardo", Main.Start.AIR)
	main.set_site(3)
	var started := Time.get_ticks_msec()
	var count := 0
	while Time.get_ticks_msec() - started < 15000:
		main.set_place(count % 4)
		for frame in count % 7:
			await get_tree().process_frame
		count += 1
	_check(count > 20, "changed the place without getting stuck", count)
	count = 0
	started = Time.get_ticks_msec()
	while Time.get_ticks_msec() - started < 40000:
		var region := RegionArena.new(RegionArena.folders()[0])
		main.add_child(region)
		region.build(main.weather.cloud_shadow_texture())
		if count % 2 == 0:
			await get_tree().process_frame
		region.free()
		count += 1
	_check(count > 10, "built the region without getting stuck", count)


## Every aircraft flies level and turns both ways. DA3DALUS_FLEET=1/5 flies the second fifth only, DA3DALUS_FLEET=dardo,bryan these two.
func _fleet(folder: String) -> void:
	main.pilot.is_overridden = true
	main.weather.settings.merge(Weather.PRESETS["Leichter Wind"], true)
	for path in _chosen_aircraft():
		main.start_flight(path, Main.Start.AIR)
		main.set_menu(false)
		main.camera.view = FlightCamera.View.CHASE
		var has_ailerons: bool = main.aircraft.data.strips.any(func(strip: Dictionary) -> bool: return strip.mix.has("aileron"))
		var throttle := 0.0 if main.aircraft.data.is_glider else 0.55
		var reached: Array[float] = []
		for wanted: float in [0.0, 0.6, -0.6]:
			var time := 0.0
			var mean := 0.0
			var samples := 0
			var duration := 5.0 if has_ailerons else 9.0  # the rudder turns slowly
			while time < duration and not main.telemetry.crashed:
				_hold_attitude(wanted, 0.0, throttle)
				if not has_ailerons:
					main.pilot.rudder = clampf((wanted - _bank_angle()) * 1.2, -1.0, 1.0)
				await get_tree().process_frame
				time += get_process_delta_time()
				if time > duration - 2.0:
					mean += rad_to_deg(_bank_angle())
					samples += 1
			reached.append(mean / maxi(samples, 1))
			if wanted == 0.0:
				await _shoot(folder, "fleet_" + path.get_file())
		var is_fine: bool = main.trim.converged and not main.telemetry.crashed and absf(reached[0]) < 25.0 and reached[1] > 12.0 and reached[2] < -12.0
		_check(is_fine, "%s flies and turns" % path.get_file(), "bank %.0f, %.0f, %.0f°, %.1f m/s, trim %s" % [reached[0], reached[1], reached[2], main.telemetry.airspeed, main.trim.converged])


## A picture of every aircraft from above and the front.
func _gallery(folder: String) -> void:
	main.pilot.is_overridden = true
	var eye := Camera3D.new()
	eye.fov = 40.0
	add_child(eye)
	var choice := OS.get_environment("DA3DALUS_FLEET")
	for path in main.menu.folders:
		if choice != "" and not path.get_file() in choice.split(","):
			continue
		main.start_flight(path, Main.Start.AIR)
		main.set_menu(false)
		main.set_process(false)
		main.set_physics_process(false)
		main.hud.visible = false
		eye.make_current()
		var pose := main.aircraft.global_transform
		eye.global_position = pose.origin + (pose.basis * Vector3(-0.75, 0.6, -1.0)).normalized() * main.aircraft.span * 1.75
		eye.look_at(pose.origin)
		await get_tree().process_frame
		await _shoot(folder, "gallery_" + path.get_file())
		eye.global_position = pose.origin + (pose.basis * Vector3(-0.6, -0.8, -0.8)).normalized() * main.aircraft.span * 1.75
		eye.look_at(pose.origin)
		await _shoot(folder, "below_" + path.get_file())
		eye.global_position = pose.origin + Vector3(0.75, -0.45, 0.5).normalized() * 60.0
		eye.look_at(pose.origin)
		await _shoot(folder, "far_" + path.get_file())
		main.set_process(true)
		main.set_physics_process(true)
	main.camera.make_current()
	main.set_menu(true)
	await _shoot(folder, "preview")
	main.menu._preview._time = PI / AircraftPreview.TILT_SPEED
	await _shoot(folder, "preview_below")
	var slowest := 0.0
	for path in main.menu.folders:
		var began := Time.get_ticks_usec()
		main.menu._preview.show_aircraft(path)
		slowest = maxf(slowest, (Time.get_ticks_usec() - began) / 1000.0)
		_check(main.menu._preview._aircraft != null and main.menu._preview._distance > 0.3, "%s has a preview" % path.get_file(), "%.2f m" % main.menu._preview._distance)
	_check(slowest < 150.0, "previews come at once", "slowest %.0f ms" % slowest)
	main.menu.show_report("Bericht", "")
	await _shoot(folder, "preview_beside_report")
	main.menu.hide_report()
	main.menu._aircraft.show_popup()
	await _wait(0.4)
	await _shoot(folder, "gallery_menu")


## The folder in DA3DALUS_AIRCRAFT, for a design that is not in the game, else names or a part of the fleet (0/5 to 4/5) from DA3DALUS_FLEET, else all.
func _chosen_aircraft() -> Array[String]:
	if OS.has_environment("DA3DALUS_AIRCRAFT"):
		return [OS.get_environment("DA3DALUS_AIRCRAFT")]
	var choice := OS.get_environment("DA3DALUS_FLEET")
	var part := choice.split("/", false)
	var chosen: Array[String] = []
	for index in main.menu.folders.size():
		var path := main.menu.folders[index]
		if choice == "" or (index % part[1].to_int() == part[0].to_int() if part.size() == 2 else path.get_file() in choice.split(",")):
			chosen.append(path)
	return chosen


func _bank_angle() -> float:
	var pose := main.simulator.get_transform().basis
	return atan2(-pose.x.y, pose.y.y)


## Own start and markers, chosen with the mouse on the large map.
func _places(folder: String) -> void:
	main.pilot.is_overridden = true
	main.start_flight("res://aircraft/dardo", Main.Start.HAND)
	main.set_menu(true)
	var planner := main.planner
	for index in main._sites.size():
		main.set_site(index)
		planner.open(main.arena)
		await _wait(0.6)
		var land := main.arena.map_size()
		var wanted := Vector2(land.x * 0.11, land.y * 0.13)
		await _shoot(folder, "planner_%d_whole" % index)
		await _click_sheet(planner.sheet.to_sheet(wanted))
		var pilot := Vector2(main.arena.pilot_position.x, main.arena.pilot_position.z)
		_check(main.arena.is_at_own_start and pilot.distance_to(wanted) < 82.0 + land.x / 900.0, "start chosen on the map of %s" % main.arena.title, planner._hint.text)
		_check(main.arena.is_free(pilot) and main._start_mode == Main.Start.HAND, "room for the pilot")
		planner.choose_tool(PlacePlanner.Tool.MARKER)
		var before := main.arena.markers.size()
		planner.sheet.middle = pilot
		planner.sheet.width = 2500.0
		await _wait(0.1)
		await _click_sheet(planner.sheet.to_sheet(pilot + Vector2(-300, -120)))
		planner._name.text = "Kirche"
		planner._rename("Kirche")
		await _click_sheet(planner.sheet.to_sheet(pilot + Vector2(-420, 150)))
		await _click_sheet(planner.sheet.to_sheet(pilot + Vector2(-100, 200)))
		_check(main.arena.markers.size() == before + 3 and main.arena.markers[before].name == "Kirche", "three markers", main.arena.markers)
		await _shoot(folder, "planner_%d_markers" % index)
		planner.delete_marker()
		_check(main.arena.markers.size() == before + 2, "a marker is deleted")
		main.set_menu(false)
		main.start_flight("res://aircraft/dardo", Main.Start.HAND)
		main.camera.view = FlightCamera.View.CHASE
		var time := 0.0
		while time < 5.0 and not main.telemetry.crashed:
			_hold_attitude(0.0, 0.4, 1.0)
			await get_tree().process_frame
			time += get_process_delta_time()
		_check(not main.telemetry.crashed, "takes off from there", main.outcome)
		await _shoot(folder, "markers_%d" % index)
		main.set_menu(true)
		var fresh := Arena.new()
		fresh.title = main.arena.title
		PlacePlanner.load_for(fresh)
		_check(fresh.markers.size() == before + 2 and fresh.own_start.distance_to(main.arena.own_start) < 0.1, "start and markers are kept")
		fresh.free()
		main.set_place(0)
		_check(not main.arena.is_at_own_start and pilot.distance_to(Vector2(main.arena.pilot_position.x, main.arena.pilot_position.z)) > 100.0, "back at the usual start")
	main.set_site(1)
	planner.open(main.arena)
	planner.choose_tool(PlacePlanner.Tool.START)
	await _wait(0.2)
	var old := main.arena.pilot_position
	await _click_sheet(planner.sheet.to_sheet(Vector2(-500, 0)))
	_check(main.arena.pilot_position == old and "Wasser" in planner._hint.text, "no start on the water", planner._hint.text)


## A real click, so that the way through the user interface is checked too.
func _click_sheet(point: Vector2) -> void:
	var sheet := main.planner.sheet
	for is_pressed: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = is_pressed
		event.position = sheet.get_viewport().get_screen_transform() * sheet.get_global_transform_with_canvas() * point
		event.global_position = event.position
		Input.parse_input_event(event)
		await get_tree().process_frame
	await _wait(0.1)


## Overview map at every site: position, heading, scale, keys and what is kept for the next start.
func _map(folder: String) -> void:
	main.pilot.is_overridden = true
	var map := main.hud.overview_map
	for index in main._sites.size():
		main.set_site(index)
		main.start_flight("res://aircraft/dardo", Main.Start.AIR)
		main.camera.view = FlightCamera.View.CHASE
		var time := 0.0
		while time < 9.0:
			_hold_attitude(0.4 if time > 4.0 else 0.0, 0.1, 0.9)
			await get_tree().process_frame
			time += get_process_delta_time()
		var place := main.simulator.get_transform().origin
		_check(map.sheet.aircraft.distance_to(Vector2(place.x, place.z)) < 1.0 and map.sheet.track.size() > 5, "the map follows the aircraft at %s" % main.arena.title)
		var velocity := main.simulator.get_velocity() - main.simulator.wind_at(place)  # strong wind may carry it backwards
		_check(absf(angle_difference(map.sheet.heading, atan2(velocity.x, -velocity.z))) < 0.5, "the arrow points where the aircraft flies", rad_to_deg(map.sheet.heading))
		var widths := map.sheet.widths()
		for i in widths.size():
			map.sheet.width = widths[i]
			await _wait(0.1)
			await _shoot(folder, "map_%d_%d" % [index, i])
		map.sheet.width = 2500.0
		_press(KEY_PLUS)
		await _wait(0.1)
		_check(map.sheet.width == 1000.0, "plus shows more detail", map.sheet.width)
		_press(KEY_MINUS)
		_press(KEY_MINUS)
		await _wait(0.1)
		_check(map.sheet.width > 2500.0 or map.sheet.width == widths[-1], "minus shows more land", map.sheet.width)
	_press(KEY_M)
	await _wait(0.2)
	_check(not map.sheet.visible and map.covered_area() == Rect2(), "M hides the map")
	await _shoot(folder, "map_off")
	var next := OverviewMap.new()
	main.hud.add_child(next)
	_check(not next.is_shown and next.sheet.width == map.sheet.width, "the choice is kept")
	next.queue_free()
	_press(KEY_M)
	await _wait(0.2)
	_check(map.sheet.visible, "M shows the map again")


## Real flights in the region: hand launch at every place, water, a building, a tree and a turn over the city.
func _region_flight(folder: String) -> void:
	main.pilot.is_overridden = true
	main.set_site(3)
	var region := main.arena as RegionArena
	for index in region.places.size():
		main.set_place(index)
		main.start_flight("res://aircraft/dardo", Main.Start.HAND)
		main.camera.view = FlightCamera.View.PILOT
		_check(region.obstacle_at(main.simulator.get_transform().origin) == "", "free place to start: %s" % region.places[index].title)
		var time := 0.0
		var slowest := 0.0
		while time < 12.0 and not main.telemetry.crashed:
			_hold_attitude(0.35 if time > 6.0 else 0.0, 0.4 if time < 6.0 else 0.0, 1.0)
			await get_tree().process_frame
			time += get_process_delta_time()
			slowest = maxf(slowest, get_process_delta_time()) if time > 1.0 else 0.0
		_check(not main.telemetry.crashed, "12 s of flight at %s" % region.places[index].title, main.outcome)
		print("%d fps, slowest frame %.0f ms, %.0f m above ground" % [Engine.get_frames_per_second(), slowest * 1000.0, main.telemetry.height_above_ground])
		await _shoot(folder, "flight_%d_pilot" % index)
		main.camera.view = FlightCamera.View.CHASE
		await _wait(0.4)
		await _shoot(folder, "flight_%d_chase" % index)
		main.camera.view = FlightCamera.View.FPV
		await _wait(0.3)
		await _shoot(folder, "flight_%d_fpv" % index)
	var wet := _nearest(region, region.places[0].pilot, func(at: Vector3) -> bool: return region.is_water(at.x, at.z) and region.is_water(at.x + 25, at.z) and region.is_water(at.x - 25, at.z))
	main.set_place(0)
	await _drop(wet + Vector3(0, 12, 0), "Wasser")
	var roof := _nearest(region, region.places[0].pilot, func(at: Vector3) -> bool: return region.obstacle_at(at + Vector3(0, 6, 0)) == "Gebäude" and region.obstacle_at(at + Vector3(8, 6, 0)) == "Gebäude" and region.obstacle_at(at + Vector3(-8, 6, 0)) == "Gebäude")
	await _drop(roof + Vector3(0, 40, 0), "Gebäude")


func _nearest(region: RegionArena, pilot: Array, is_right: Callable) -> Vector3:
	for ring in range(10, 900, 6):
		for i in 24:
			var at := Vector3(pilot[0] + ring * cos(i * TAU / 24), 0, pilot[1] + ring * sin(i * TAU / 24))
			at.y = region.height_at(at.x, at.z)
			if is_right.call(at):
				return at
	return Vector3.ZERO


## Lets the aircraft fall and compares what it hits first.
func _drop(from: Vector3, expected: String) -> void:
	main.start_flight("res://aircraft/dardo", Main.Start.AIR)
	main.simulator.launch(from, 0.0, 1.0)
	var time := 0.0
	while time < 8.0 and not main.telemetry.crashed:
		main.pilot.throttle = 0.0
		main.pilot.elevator = 0.0
		main.pilot.aileron = 0.0
		await get_tree().process_frame
		time += get_process_delta_time()
	_check(expected in main.outcome, "falls on: %s" % expected, main.outcome)


func _hold_attitude(wanted_bank: float, wanted_pitch: float, throttle: float) -> void:
	var pose := main.simulator.get_transform().basis
	var bank := atan2(-pose.x.y, pose.y.y)
	var pitch := asin(clampf(-pose.z.y, -1.0, 1.0))
	main.pilot.aileron = clampf((wanted_bank - bank) * 0.9, -0.6, 0.6)
	main.pilot.elevator = clampf((wanted_pitch - pitch) * 1.4 + absf(bank) * 0.18, -0.5, 0.6)
	main.pilot.rudder = clampf(wanted_bank * 0.3, -0.3, 0.3)
	main.pilot.throttle = throttle


## Pictures at every start place, then a fast flight across the region that must stay smooth.
func _region_views(folder: String) -> void:
	main.pilot.is_overridden = true
	var started := Time.get_ticks_msec()
	main.set_site(3)
	print("site built in %d ms" % (Time.get_ticks_msec() - started))
	var region := main.arena as RegionArena
	main.start_flight("res://aircraft/dardo", Main.Start.AIR)
	main.set_menu(true)
	main.menu.visible = false
	var eye := Camera3D.new()
	eye.far = main.camera.far
	add_child(eye)
	eye.make_current()
	main.set_process(false)
	for index in region.places.size():
		region.choose_place(index)
		for height: float in [1.75, 60.0, 250.0]:
			var ground := region.height_at(region.pilot_position.x, region.pilot_position.z)
			eye.global_position = region.pilot_position + Vector3(0, ground + height, 0)
			eye.look_at(eye.global_position + region.home_direction * Vector3(1, 0, 1) - Vector3(0, 0.0 if height < 2.0 else 0.25, 0))
			for i in 60:
				region.follow_camera(eye)
				await get_tree().process_frame
			print("%s, %d m: %d fps, %d triangles" % [region.places[index].title, height, Engine.get_frames_per_second(), RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)])
			await _shoot(folder, "region_%d_%d" % [index, height])
	var longest := 0.0
	var from: Vector3 = Vector3(region.places[0].pilot[0], 0, region.places[0].pilot[1])
	var to: Vector3 = Vector3(region.places[-1].pilot[0], 0, region.places[-1].pilot[1])
	var frames := 900
	var before := Time.get_ticks_usec()
	for i in frames:
		var at := from.lerp(to, float(i) / frames)
		at.y = region.height_at(at.x, at.z) + 70.0
		eye.global_position = at
		eye.look_at(at + (to - from).normalized() - Vector3(0, 0.2, 0))
		region.follow_camera(eye)
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		longest = maxf(longest, (now - before) / 1000.0)
		before = now
	print("longest frame %.0f ms, video memory %.0f MB" % [longest, Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1e6])
	_check(longest < 60.0, "loading does not stop the picture", longest)


## The FPV camera turns with the head, stops at its servo limits and stays fixed to the aircraft.
func _fpv(folder: String) -> void:
	main.pilot.is_overridden = true
	main.start_flight("res://aircraft/sonas_40", Main.Start.AIR)
	var mount := main.camera.mount
	mount.values = FpvMount.defaults(main.aircraft.data)
	main.camera.view = FlightCamera.View.FPV
	await _wait(1.0)
	await _shoot(folder, "fpv")
	mount.values.right_limit_deg = 40.0
	mount.values.down_limit_deg = 20.0
	mount.values.servo_speed_deg_s = 100.0
	main.pilot.head_pan = 1.0
	main.pilot.head_tilt = -1.0
	await _wait(0.2)
	_check(mount.pan_deg > 10.0 and mount.pan_deg < 35.0, "the servo needs time to turn", mount.pan_deg)
	await _wait(0.6)
	_check(is_equal_approx(mount.pan_deg, 40.0) and is_equal_approx(mount.tilt_deg, -20.0), "the camera stops at its limits", Vector2(mount.pan_deg, mount.tilt_deg))
	var looks := main.aircraft.global_basis.orthonormalized().inverse() * -main.camera.global_basis.z
	_check(looks.x > 0.5 and looks.y < -0.3 and looks.z < -0.5, "it looks right, down and ahead", looks)
	var distance := main.camera.global_position.distance_to(main.aircraft.global_position)
	_check(absf(distance - Vector3(mount.values.right_mm, mount.values.up_mm, mount.values.forward_mm).length() / 1000.0) < 0.03, "it sits at its mounting place", distance)
	await _shoot(folder, "fpv_limit")
	main.pilot.head_pan = 0.0
	main.pilot.head_tilt = 0.0
	for path in main.menu.folders:
		main.start_flight(path, Main.Start.AIR)
		mount.values = FpvMount.defaults(main.aircraft.data)
		main.camera.view = FlightCamera.View.FPV
		await _wait(0.5)
		await _shoot(folder, "fpv_%s" % path.get_file())
	main.set_menu(true)
	main._open_fpv_setup(main._folder)
	await _wait(0.3)
	await _shoot(folder, "fpv_setup")
	main._fpv_setup.cancel()


## The thread shows from which side the air comes, is in the picture of every aircraft and can be switched off.
func _yaw_string(folder: String) -> void:
	var thread := main.yaw_string
	main.pilot.is_overridden = true
	main.weather.settings.merge(Weather.PRESETS.values()[0], true)
	main.weather.settings.merge({"wind_speed": 0.0, "gustiness": 0.0, "convective_velocity": 0.0}, true)
	main._apply_weather()
	main.start_flight("res://aircraft/sonas_40", Main.Start.AIR)
	main.camera.mount.values = FpvMount.defaults(main.aircraft.data)
	_check(not thread.visible, "no thread in the view of the pilot")
	main.camera.view = FlightCamera.View.FPV
	await _wait(1.5)
	_check(thread.visible and absf(thread.angle_deg) < 2.0, "clean flight: it streams straight back", thread.angle_deg)
	await _shoot(folder, "yaw_string_clean")
	for side: float in [1.0, -1.0]:
		main.pilot.rudder = side
		await _wait(0.5)
		var flow := main.aircraft.global_basis.orthonormalized().inverse() * (main.simulator.wind_at(main.aircraft.global_position) - main.simulator.get_velocity())
		var expected := rad_to_deg(atan2(flow.x, flow.z))
		_check(thread.angle_deg * side > 3.0, "rudder %s: it streams to that side" % ("right" if side > 0.0 else "left"), thread.angle_deg)
		_check(absf(thread.angle_deg - expected) < 3.0, "it follows the air at the aircraft", Vector2(thread.angle_deg, expected))
		_check(thread.to_local(thread.tip()).x * side > 0.0, "its free end lies on that side")
		await _shoot(folder, "yaw_string_%s" % ("right" if side > 0.0 else "left"))
		main.pilot.rudder = 0.0
		await _wait(2.0)
	var spread := []
	for gustiness: float in [0.0, 1.0]:
		main.weather.settings.merge({"wind_speed": 9.0, "gustiness": gustiness}, true)
		main._apply_weather()
		main.start_flight("res://aircraft/sonas_40", Main.Start.AIR)
		await _wait(1.0)
		var lowest := INF
		var highest := -INF
		for i in 120:
			await get_tree().process_frame
			lowest = minf(lowest, thread.angle_deg)
			highest = maxf(highest, thread.angle_deg)
		spread.append(highest - lowest)
	_check(spread[1] > 2.0 * spread[0] and spread[1] > 1.0, "gusts move it, steady wind does not", spread)
	var picture := main.get_viewport().get_visible_rect()
	for path in main.menu.folders:
		main.start_flight(path, Main.Start.AIR)
		main.camera.mount.values = FpvMount.defaults(main.aircraft.data)
		for lens: float in [60.0, 100.0, 150.0]:
			main.camera.mount.values.field_of_view_deg = lens
			await _wait(0.1)
			for at: Vector3 in [thread.global_position, thread.tip()]:
				if main.camera.is_position_behind(at) or not picture.has_point(main.camera.unproject_position(at)):
					_check(false, "%s with %.0f°: the thread is in the picture" % [path.get_file(), lens], main.camera.unproject_position(at))
	_check(true, "%d aircraft looked at" % main.menu.folders.size())
	_press(KEY_B)
	await _wait(0.1)
	_check(not thread.visible and not thread.is_on, "B switches it off")
	var again := YawString.new()
	main.add_child(again)
	_check(not again.is_on, "the choice is kept for the next start")
	again.free()
	_press(KEY_B)
	await _wait(0.1)
	_check(thread.visible, "B switches it on again")


func _move_axis(axis: int, value: float) -> void:
	var event := InputEventJoypadMotion.new()
	event.device = FAKE_TRANSMITTER
	event.axis = axis as JoyAxis
	event.axis_value = value
	Input.parse_input_event(event)


func _sticks(aileron: float, elevator: float, throttle: float, rudder: float) -> void:
	var values := [aileron, elevator, throttle, rudder]
	for i in 4:
		var event := InputEventJoypadMotion.new()
		event.device = FAKE_TRANSMITTER
		event.axis = i as JoyAxis
		event.axis_value = values[i]
		Input.parse_input_event(event)


func _press(key: Key) -> void:
	_hold(key, true)
	_hold(key, false)


func _hold(key: Key, is_pressed: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = key
	event.keycode = key
	event.pressed = is_pressed
	Input.parse_input_event(event)


## The real INAV firmware flies: directions, levelling, holding height and flying home.
func _inav(folder: String) -> void:
	main.pilot.is_overridden = true
	var pilot := main.pilot
	var controller := main.controller
	main.weather.settings.merge(Weather.PRESETS.values()[0], true)
	InavFlightController.choose_for("SONAS_40", true)
	main.start_flight("res://aircraft/sonas_40", Main.Start.AIR)
	var started := Time.get_ticks_msec()
	while controller.is_holding():
		await get_tree().process_frame
	print("INAV armed after %.1f s" % ((Time.get_ticks_msec() - started) / 1000.0))
	_check(controller.state == InavFlightController.State.ARMED, "INAV takes over", controller.message)
	if controller.state != InavFlightController.State.ARMED:
		return
	_check(controller._rejected.is_empty(), "INAV accepts every setting", "; ".join(controller._rejected))
	var cruise := pilot.throttle
	controller.mode = 0
	await _wait(0.4)
	for stick: String in ["aileron", "elevator", "rudder"]:
		pilot.set(stick, 0.5)
		await _wait(0.25)
		_check(main.controls[stick] > 0.1, "manual: %s has the right direction" % stick, main.controls[stick])
		pilot.set(stick, 0.0)
		await _wait(0.1)
	controller.mode = 2
	pilot.aileron = 1.0
	await _wait(2.0)
	_check(_bank() > 25.0 and _bank() < 60.0, "angle: full stick banks right and stops", _bank())
	await _shoot(folder, "inav_bank")
	pilot.aileron = 0.0
	await _wait(3.0)
	_check(absf(_bank()) < 6.0, "angle: levels by itself", _bank())
	controller.mode = 3
	await _wait(4.0)
	var height := main.aircraft.global_position.y
	await _wait(12.0)
	_check(absf(main.aircraft.global_position.y - height) < 8.0, "holds its height", main.aircraft.global_position.y - height)
	var distance := Vector2(main.aircraft.global_position.x, main.aircraft.global_position.z).length()
	_check(distance > 150.0, "has flown away", distance)
	controller.mode = 5
	for second in 12:
		await _wait(4.0)
		distance = Vector2(main.aircraft.global_position.x, main.aircraft.global_position.z + 70.0).length()
		print("  returning: %.0f m away, %.0f m high, bank %.0f°, %.1f m/s, throttle %.2f" % [distance, main.telemetry.height_above_ground, _bank(), main.telemetry.airspeed, main.controls.throttle])
	_check(distance < 170.0 and not main.telemetry.crashed, "comes home", distance)
	controller.mode = 2
	started = Time.get_ticks_msec()
	_press(KEY_R)
	await _wait(0.1)
	while controller.is_holding():
		await get_tree().process_frame
	print("INAV armed again after %.1f s" % ((Time.get_ticks_msec() - started) / 1000.0))
	_check(controller.state == InavFlightController.State.ARMED, "a new flight starts without a new firmware", controller.message)
	pilot.throttle = cruise
	await _wait(3.0)
	_check(not main.telemetry.crashed and absf(_bank()) < 10.0, "flies level again", _bank())
	InavFlightController.choose_for("SONAS_40", false)
	main.start_flight("res://aircraft/sonas_40", Main.Start.AIR)
	_check(not controller.is_active(), "flies without INAV when it is switched off")


## INAV's own display in the FPV picture, and the settings panel outside of it.
func _inav_display(folder: String) -> void:
	main.pilot.is_overridden = true
	main.hud.wants_inav_display = {"fpv": true, "outside": false}
	main.weather.settings.merge(Weather.PRESETS["Leichter Wind"], true)
	main.start_flight("res://aircraft/sonas_40", Main.Start.AIR)
	await _wait(0.3)
	await _shoot(folder, "settings_without_inav")
	InavFlightController.choose_for("SONAS_40", true)
	main.start_flight("res://aircraft/sonas_40", Main.Start.AIR)
	var controller := main.controller
	main.camera.view = FlightCamera.View.FPV
	while controller.is_holding():
		await get_tree().process_frame
	_check(controller.state == InavFlightController.State.ARMED and controller._rejected.is_empty(), "INAV accepts the settings of its display", controller.message + "; ".join(controller._rejected))
	await _wait(4.0)
	print(_screen_text())
	_check(main.hud.inav_display.visible, "INAV's display is in the FPV picture")
	for shown: Array in [[0, "MANU"], [1, "ACRO"], [2, "ANGL"], [3, "ALTH", "AH"], [4, "LOTR", "PH"], [5, "RTH"]]:
		controller.mode = shown[0]
		await _wait(1.5)
		_check(controller.is_mode_active(), "INAV confirms mode %s" % InavFlightController.MODES[shown[0]].name, controller.active_boxes.keys())
		_check(shown.slice(1).any(func(part: String) -> bool: return _screen_text().contains(part)), "its display names the mode", _screen_text().split("\n")[15])
	controller.mode = 3
	main.pilot.aileron = 0.4
	await _wait(1.5)
	await _shoot(folder, "inav_display")
	main.pilot.aileron = 0.0
	var volts := main.hud.inav_display._drawn.slice(13 * InavScreen.COLUMNS + 1, 13 * InavScreen.COLUMNS + 9)
	_check(volts.has(InavScreen.VOLT), "the battery is shown", volts)
	_press(KEY_O)
	await _wait(0.2)
	_check(not main.hud.inav_display.visible, "O switches it off")
	await _shoot(folder, "settings_fpv")
	_press(KEY_O)
	await _wait(0.2)
	main.camera.view = FlightCamera.View.CHASE
	await _wait(0.2)
	_check(not main.hud.inav_display.visible, "from outside it is off at first")
	await _shoot(folder, "settings_chase")
	_press(KEY_O)
	await _wait(0.2)
	_check(main.hud.inav_display.visible, "O switches it on from outside")
	await _shoot(folder, "inav_display_chase")
	main.camera.view = FlightCamera.View.PILOT
	await _wait(0.2)
	await _shoot(folder, "inav_display_pilot")
	_press(KEY_O)
	await _wait(0.2)
	_check(not main.hud.inav_display.visible, "and off again")
	InavFlightController.choose_for("SONAS_40", false)


func _screen_text() -> String:
	var text := ""
	for cell in main.controller.screen.characters.size():
		var character := main.controller.screen.characters[cell]
		text += String.chr(character) if character >= 0x20 and character < 0x60 else "~"
		if cell % InavScreen.COLUMNS == InavScreen.COLUMNS - 1:
			text += "\n"
	return text


## A picture that hangs for a moment must not leave INAV without a pilot.
func _inav_stall() -> void:
	main.pilot.is_overridden = true
	main.weather.settings.merge(Weather.PRESETS["Ruhiger Morgen"], true)
	InavFlightController.choose_for("SONAS_40", true)
	main.start_flight("res://aircraft/sonas_40", Main.Start.AIR)
	while main.controller.is_holding():
		await get_tree().process_frame
	main.controller.mode = 3
	await _wait(3.0)
	for stall: int in [300, 1500, 4000, 22000]:
		OS.delay_msec(stall)
		await _wait(2.0)
		_check(main.controller.is_mode_active() and not main.controller.active_boxes.has(27), "INAV goes on after %d ms" % stall, _screen_text().split("\n")[15].strip_edges())
	InavFlightController.choose_for("SONAS_40", false)


## A badly trimmed aircraft: INAV's autotrim learns the servo centers and keeps them for the next flights.
func _inav_autotrim(folder: String) -> void:
	main.pilot.is_overridden = true
	main.weather.settings.merge(Weather.PRESETS["Ruhiger Morgen"], true)
	InavFlightController.choose_for("SONAS_40", true)
	var controller := main.controller
	var pilot := main.pilot
	pilot.autotrim_switch = 0
	await _start_mistrimmed()
	var before := controller.servo_middles.duplicate()
	await _wait(3.0)
	pilot.autotrim_switch = 1
	await _wait(1.0)
	_check(controller.active_boxes.has(InavFlightController.AUTOTRIM_BOX) and not controller.is_autotrim_measured(), "the switch starts INAV's autotrim", controller.active_boxes.keys())
	await _shoot(folder, "inav_autotrim")
	await _wait(2.5)
	var measured := controller.servo_middles.duplicate()
	_check(controller.is_autotrim_measured() and absi(measured[0] - before[0]) > 20, "INAV has new servo centers", "%s -> %s" % [before, measured])
	main.camera.view = FlightCamera.View.CHASE
	await _shoot(folder, "inav_autotrim_measured")
	pilot.autotrim_switch = 0
	await _wait(0.5)
	_check(controller.servo_middles == before, "switched off, the old ones are back", controller.servo_middles)
	pilot.autotrim_switch = 1
	await _wait(3.5)
	measured = controller.servo_middles.duplicate()
	await _start_mistrimmed()
	_check(controller.state == InavFlightController.State.ARMED and not controller.wants_autotrim, "INAV arms again although the switch is still on", controller.message)
	_check(controller.servo_middles == measured, "the restart keeps the new centers", "%s, before %s" % [controller.servo_middles, measured])
	controller.mode = 0
	await _wait(2.0)
	_check(absf(_bank()) < 15.0, "without stabilisation it now flies almost level", "%.0f°" % _bank())
	controller.mode = 2
	controller.stop()
	await _start_mistrimmed()
	_check(controller.servo_middles == measured, "a new start of INAV keeps them", controller.servo_middles)
	pilot.autotrim_switch = 0
	_set_mistrim(-0.05)
	await _wait(3.0)
	pilot.autotrim_switch = 1
	await _wait(3.5)
	measured = controller.servo_middles.duplicate()
	controller.stop()
	await _start_mistrimmed()
	_check(controller.servo_middles == measured, "quitting right after the measurement stores it too", "%s, before %s" % [controller.servo_middles, measured])
	InavFlightController.choose_for("SONAS_40", false)


func _start_mistrimmed() -> void:
	main.start_flight("res://aircraft/sonas_40", Main.Start.AIR)
	_set_mistrim(0.12)
	main.pilot.throttle = main.simulator.trim_level_flight(main.aircraft.data.cruise_speed_m_s).throttle
	while main.controller.is_holding():
		await get_tree().process_frame
	await _wait(0.5)


func _set_mistrim(aileron: float) -> void:
	var trim: Dictionary = main.simulator.trim_level_flight(main.aircraft.data.cruise_speed_m_s)
	main.simulator.set_trim(trim.aileron + aileron, trim.elevator, 0.0)


## Take-off from the runway in the levelled mode, right after the first start of the firmware.
func _inav_takeoff(folder: String) -> void:
	main.pilot.is_overridden = true
	InavFlightController.choose_for("SONAS_40", true)
	var export_file := FileAccess.open(UserFiles.path("diff_all.txt"), FileAccess.WRITE)
	export_file.store_string("# diff all\nset fw_p_roll = 22\nset acc_hardware = BMI270\n")
	export_file.close()
	_check(InavFlightController.import_tuning("SONAS_40", UserFiles.path("diff_all.txt")) == 1, "reads the settings of a real aircraft")
	main.start_flight("res://aircraft/sonas_40", Main.Start.RUNWAY)
	while main.controller.is_holding():
		await get_tree().process_frame
	_check(main.controller.state == InavFlightController.State.ARMED, "INAV takes over on the ground", main.controller.message)
	_check(main.controller._script.contains("set fw_p_roll = 22") and main.controller._rejected.is_empty(), "INAV accepts them")
	main.pilot.throttle = 0.9
	await _wait(2.5)
	main.pilot.elevator = 0.4
	await _wait(6.0)
	_check(not main.telemetry.crashed and main.telemetry.height_above_ground > 8.0 and absf(_bank()) < 15.0, "takes off with INAV", "%.0f m, bank %.0f°" % [main.telemetry.height_above_ground, _bank()])
	await _shoot(folder, "inav_takeoff")


## Whether the control loop of INAV and the aircraft shake each other up, at cruise and at full throttle.
func _inav_tremble() -> void:
	main.pilot.is_overridden = true
	_frame_rate = 60 if OS.get_environment("DA3DALUS_FPS") == "" else OS.get_environment("DA3DALUS_FPS").to_int()
	var weather := OS.get_environment("DA3DALUS_WEATHER")  # in wind the scatter also holds the gusts
	main.weather.settings.merge(Weather.PRESETS[weather] if weather != "" else Weather.PRESETS.values()[0], true)
	for path in _chosen_aircraft():
		var aircraft_name: String = JSON.parse_string(FileAccess.get_file_as_string(path.path_join("aircraft.json"))).name
		InavFlightController.choose_for(aircraft_name, true)
		main.start_flight(path, Main.Start.AIR)
		var cruise := main.pilot.throttle
		while main.controller.is_holding():
			await get_tree().process_frame
		for flight: Array in [["cruise", cruise, 3.0], ["three quarters", 0.75, 4.0], ["full", 1.0, 5.0]]:
			main.controller.mode = 3
			main.pilot.throttle = flight[1]
			await _wait(flight[2])
			main.controller.mode = 2
			main.pilot.aileron = 0.4
			main.pilot.elevator = 0.2
			main.pilot.rudder = 0.3
			var outputs := Vector4.ZERO  # largest deflections
			var end := Time.get_ticks_msec() + 400
			while Time.get_ticks_msec() < end:
				await get_tree().process_frame
				outputs = outputs.max(Vector4(main.controls.aileron, main.controls.elevator, main.controls.rudder, main.controls.throttle).abs())
			_check(outputs[outputs.min_axis_index()] > 0.01, "%s: INAV moves every output" % aircraft_name, outputs)
			main.pilot.aileron = 0.0
			main.pilot.elevator = 0.0
			main.pilot.rudder = 0.0
			await _wait(1.0)
			var shaking := await _measure_tremble(2.0)
			_check(shaking[0] < LARGEST_TREMBLE and not main.telemetry.crashed, "%s: steady at %s" % [aircraft_name, flight[0]], "%.1f m/s, rates %s °/s, controls %s, %d pictures/s" % [main.telemetry.airspeed, shaking[1], shaking[2], shaking[3]])


## Scatter of the fast part of the turn rates and of INAV's commands about roll, pitch and yaw.
func _measure_tremble(seconds: float) -> Array:
	var rates: Array[Vector3] = []
	var commands: Array[Vector3] = []
	var end := Time.get_ticks_msec() + roundi(seconds * 1000.0)
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame
		rates.append(main.telemetry.body_rates_deg_s)
		commands.append(Vector3(main.controls.aileron, main.controls.elevator, main.controls.rudder))
	var scatter := _fast_scatter(rates)
	return [maxf(scatter.x, maxf(scatter.y, scatter.z)), "%.1f %.1f %.1f" % [scatter.x, scatter.y, scatter.z], "%.3f %.3f %.3f" % [_fast_scatter(commands).x, _fast_scatter(commands).y, _fast_scatter(commands).z], roundi(rates.size() / seconds)]


## What is left without the mean over a quarter of a second.
func _fast_scatter(values: Array[Vector3]) -> Vector3:
	var half := maxi(1, _frame_rate / 8)
	var squares := Vector3.ZERO
	for i in range(half, values.size() - half):
		var mean := Vector3.ZERO
		for j in range(i - half, i + half + 1):
			mean += values[j] / (2 * half + 1)
		squares += (values[i] - mean) * (values[i] - mean)
	squares /= maxi(1, values.size() - 2 * half)
	return Vector3(sqrt(squares.x), sqrt(squares.y), sqrt(squares.z))


## Every aircraft with INAV's preset for airplanes, and settings taken over from a real one.
func _inav_fleet(folder: String) -> void:
	_frame_rate = 60
	main.pilot.is_overridden = true
	var real_export := "# diff all\nset fw_p_roll = 22\nset acc_hardware = BMI270\nset receiver_type = SERIAL\nset serialrx_provider = CRSF\nprofile 2\nset fw_p_roll = 40\n"
	_check(InavFlightController.tuning_lines(real_export) == PackedStringArray(["set fw_p_roll = 22"]), "takes over the tuning, not the hardware", InavFlightController.tuning_lines(real_export))
	main.weather.settings.merge(Weather.PRESETS["Leichter Wind"], true)
	for path in _chosen_aircraft():
		var aircraft_name: String = JSON.parse_string(FileAccess.get_file_as_string(path.path_join("aircraft.json"))).name
		InavFlightController.choose_for(aircraft_name, true)
		main.start_flight(path, Main.Start.AIR)
		var throttle := main.pilot.throttle
		while main.controller.is_holding():
			await get_tree().process_frame
		_check(main.controller.state == InavFlightController.State.ARMED and main.controller._rejected.is_empty(), "%s: INAV takes over" % aircraft_name, main.controller.message)
		main.pilot.throttle = throttle
		main.controller.mode = 3
		await _wait(3.0)
		var height := main.aircraft.global_position.y
		var rates := PackedFloat32Array()
		var strongest_bank := 0.0
		var end := Time.get_ticks_msec() + 9000
		while Time.get_ticks_msec() < end:
			rates.append(main.telemetry.body_rates_deg_s.length())
			strongest_bank = maxf(strongest_bank, absf(_bank()))
			await get_tree().process_frame
		rates.sort()
		var climb := main.aircraft.global_position.y - height
		_check(not main.telemetry.crashed and strongest_bank < 25.0 and rates[int(rates.size() * 0.9)] < 40.0 and absf(climb) < 15.0, "%s: steady flight" % aircraft_name, "height %+.1f m, bank up to %.0f°, turn rate %.0f°/s, %.1f m/s, throttle %.2f" % [climb, strongest_bank, rates[int(rates.size() * 0.9)], main.telemetry.airspeed, main.controls.throttle])
	await _shoot(folder, "inav_fleet")
	_press(KEY_ESCAPE)
	await _wait(0.3)
	await _shoot(folder, "inav_menu")


func _bank() -> float:
	return rad_to_deg(asin(clampf(-main.simulator.get_transform().basis.x.y, -1.0, 1.0)))


func _check(is_true: bool, label: String, value: Variant = "") -> void:
	failures += int(not is_true)
	print("%s  %s %s" % ["ok  " if is_true else "FAIL", label, value])


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _shoot(folder: String, label: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var start := Time.get_ticks_usec()
	for frame in 60:
		await get_tree().process_frame
	var measured := 60e6 / (Time.get_ticks_usec() - start)
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(folder.path_join(label + ".png"))
	_last_shot_frame = Engine.get_process_frames()
	print("%s: %.0f fps" % [label, measured])
