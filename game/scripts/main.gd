class_name Main
extends Node3D
## Runs the simulation: arena, weather, aircraft, pilot and cameras.

enum Start { RUNWAY, HAND, AIR }

const FIRST_AIRCRAFT := "res://aircraft/bryan"
const LONGEST_FRAME := 0.05
const CRASH_REASONS := {"terrain": "Boden", "nose": "Nase", "fuselage nose": "Rumpfnase", "fuselage belly": "Rumpf", "fuselage tail": "Heck", "canopy": "Haube", "fuselage top": "Rumpfrücken"}

var arena: Arena
var weather := Weather.new()
var pilot := PilotInput.new()
var camera := FlightCamera.new()
var hud := Hud.new()
var menu := Menu.new()
var simulator: FlightSimulator
var aircraft: AircraftView
var recorder: FlightRecorder
var telemetry := {}
var outcome := ""
var trim := {}
var controller := InavFlightController.new()
var region_download := RegionDownload.new()
var loading := LoadingScreen.new()
var planner := PlacePlanner.new()
var slope_contest := SlopeContest.new()
var duration_contest := DurationContest.new()
var lee_contest := LeeContest.new()
var contest: Contest = slope_contest  # the one flown last
var vario := VarioSound.new()
var yaw_string := YawString.new()
var wants_loading_bar := OS.get_cmdline_user_args().is_empty()  # the test pilot changes places at once
var controls := {"aileron": 0.0, "elevator": 0.0, "rudder": 0.0, "throttle": 0.0}  # what reaches the aircraft

var _setup := TransmitterSetup.new()
var _fpv_setup := FpvSetup.new()
var _view_before_setup := FlightCamera.View.PILOT
var _setup_layer := CanvasLayer.new()
var _sound := FlightSound.new()
var _folder := ""
var _loaded_ballast := 0.0
var _sites: Array[Arena] = [Arena.new(), DuneCoast.new(), RidgeEdge.new()]  # and the regions on this computer
var _start_mode := Start.RUNWAY
var _places_of_sites := {}  # index of a site -> _place
var _place := 0  # start place, -1 for the one chosen on the map
var _is_paused := false
var _handing_over := -1  # task id
var _speed_before := Vector3.ZERO


func _ready() -> void:
	if not OS.get_cmdline_user_args().is_empty():
		UserFiles.use_test_folder(OS.get_cmdline_user_args()[0])
	for folder in RegionArena.folders():
		_sites.append(RegionArena.new(folder))
	add_child(weather)
	add_child(loading)
	_show_site(0)
	add_child(pilot)
	add_child(controller)
	controller.autotrim_changed.connect(func(text: String) -> void: hud.show_notice(text, 5.0))
	add_child(vario)
	add_child(yaw_string)
	for each: Contest in [slope_contest, duration_contest, lee_contest]:
		add_child(each)
		each.announced.connect(func(text: String, seconds: float) -> void: hud.show_notice(text, seconds))
		each.horn_sounded.connect(_sound.sound_horn)
	add_child(camera)
	add_child(hud)
	add_child(menu)
	menu.setup(weather.settings, _sites.map(func(site: Arena) -> String: return site.title))
	menu.site_chosen.connect(set_site)
	add_child(region_download)
	region_download.changed.connect(menu.show_region_state)
	region_download.finished.connect(_add_region)
	if OS.get_cmdline_user_args().is_empty():
		region_download.fetch_missing()
	add_child(planner)
	planner.start_chosen.connect(set_own_start)
	menu.map_requested.connect(func() -> void: planner.open(arena))
	menu.show_places(arena, 0)
	menu.show_competitions(_competitions_here())
	menu.place_chosen.connect(set_place)
	menu.start_requested.connect(func(folder: String, start_mode: int) -> void:
		var choice := menu.contest_choice()
		if choice.kind == Contest.Kind.NONE:
			start_free_flight(folder, start_mode)
		else:
			start_contest(folder, {"F3F": slope_contest, "F5J": duration_contest, "Lee": lee_contest}[choice.competition], choice.kind, choice.rounds, menu.ballast_kg()))
	menu.weather_changed.connect(func(_settings: Dictionary) -> void: _apply_weather())
	menu.transmitter_requested.connect(_open_setup)
	menu.fpv_setup_requested.connect(_open_fpv_setup)
	menu.controller_chosen.connect(_choose_controller)
	menu.quit_requested.connect(func() -> void: get_tree().quit())
	_setup_layer.layer = 10
	add_child(_setup_layer)
	_setup.pilot = pilot
	_setup_layer.add_child(_setup)
	_setup_layer.add_child(_fpv_setup)
	for panel: PanelContainer in [_setup, _fpv_setup]:
		panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT)
		panel.position += Vector2(-60, 0)
		panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		panel.grow_vertical = Control.GROW_DIRECTION_BOTH
		panel.visible = false
	_fpv_setup.finished.connect(func() -> void:
		_fpv_setup.visible = false
		camera.view = _view_before_setup)
	_setup.finished.connect(func() -> void: _setup.visible = false)
	pilot.transmitter_changed.connect(func(_name: String) -> void: _show_controls())
	_show_controls()
	if menu.folders.is_empty():
		hud.show_warning("Kein Flugzeug gefunden. Erst mit dem Importer eines erzeugen.")
		return
	start_flight(FIRST_AIRCRAFT if FIRST_AIRCRAFT in menu.folders else menu.folders[0], Start.RUNWAY)
	set_menu(true)
	var arguments := OS.get_cmdline_user_args()
	if not arguments.is_empty():
		var tests: Node = load("res://tests/test_pilot.gd").new()
		tests.set("main", self)
		tests.set("arguments", arguments)
		add_child(tests)


func _exit_tree() -> void:
	if _handing_over >= 0:
		WorkerThreadPool.wait_for_task_completion(_handing_over)
	for site in _sites:
		if site.get_parent() == null:
			site.free()


func start_free_flight(folder: String, start_mode: int) -> void:
	contest.end()
	start_flight(folder, start_mode)


func start_contest(folder: String, next: Contest, kind: Contest.Kind, rounds: int, ballast_kg: float) -> void:
	contest.end()
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("aircraft.json")))
	if not data is Dictionary or not next.is_possible_at(arena):
		hud.show_warning("%s ist hier nicht möglich" % next.title)
		return
	if kind == Contest.Kind.CONTEST:
		camera.view = FlightCamera.View.PILOT
	contest = next
	contest.begin(kind, rounds, arena, folder, data, weather.settings, ballast_kg)
	start_flight(folder, Start.HAND)


## In a contest this is the next flight of it.
func start_flight(folder: String, start_mode: int) -> void:
	_finish_recording("Flug abgebrochen")
	var ballast := contest.ballast_kg if contest.is_active() else 0.0
	if folder != _folder or aircraft == null or aircraft.is_broken or ballast != _loaded_ballast:
		var next_simulator := FlightSimulator.new()
		var text := FileAccess.get_file_as_string(folder.path_join("aircraft.json"))
		if ballast > 0.0:
			text = JSON.stringify(Contest.with_ballast(JSON.parse_string(text), ballast))
		var problem := next_simulator.load_aircraft(text)
		var view := AircraftView.new()
		if problem == "":
			problem = view.load_from(folder)
		if problem != "":
			view.free()
			hud.show_warning("Flugzeug nicht geladen: %s" % problem)
			return
		if aircraft:
			aircraft.queue_free()
			_sound.reparent(self)
		if ballast > 0.0:
			view.data = Contest.with_ballast(view.data, ballast)
		_loaded_ballast = ballast
		simulator = next_simulator
		aircraft = view
		_folder = folder
		camera.mount.load_for(aircraft.data)
		add_child(aircraft)
		if _sound.get_parent():
			_sound.reparent(aircraft, false)
		else:
			aircraft.add_child(_sound)
		_hand_over_site()
		trim = simulator.trim_level_flight(aircraft.data.cruise_speed_m_s)
		if trim.converged:
			simulator.set_trim(trim.aileron, trim.elevator, 0.0)
	_apply_weather()
	var has_wheels: bool = (aircraft.data.contacts as Array).any(func(contact: Dictionary) -> bool: return contact.is_wheel)
	has_wheels = has_wheels and arena.runway_size.x > 0.0 and not arena.is_at_own_start
	_start_mode = (Start.HAND if start_mode == Start.RUNWAY and not has_wheels else start_mode) as Start
	simulator.release_air()
	if contest.is_active():
		contest.begin_round(simulator)
	_launch()
	if not contest.is_active() and InavFlightController.is_chosen_for(aircraft.data.name):
		controller.start(aircraft.data, trim, simulator.rotation_response(InavFlightController.FASTEST_SHARE * aircraft.data.cruise_speed_m_s))
	else:
		controller.stop()
	recorder = FlightRecorder.new()
	recorder.pilot_position = _pilot_ground()
	outcome = ""
	hud.show_warning("")
	menu.select(folder, _start_mode)
	menu.hide_report()
	telemetry = simulator.get_telemetry()
	aircraft.update(simulator, 0.0)
	camera.follow(aircraft, simulator.get_velocity(), arena, pilot, 0.0)
	set_menu(false)


## Places are built when they are first needed and then kept. The old one stays until the new one is complete.
func _show_site(index: int) -> void:
	var next := _sites[index]
	if next.get_parent() == null:
		next.visible = arena == null
		next.shows_progress = loading.visible
		if not next.progressed.is_connected(loading.advance):
			next.progressed.connect(loading.advance)
		add_child(next)
		await next.build(weather.cloud_shadow_texture())
		PlacePlanner.load_for(next)
	if arena:
		arena.visible = false
	arena = next
	arena.visible = true
	weather.set_shadow_size(arena.cloud_shadow_size)


func _competitions_here() -> Array[String]:
	var titles: Array[String] = []
	for each: Contest in [slope_contest, duration_contest, lee_contest]:
		if each.is_possible_at(arena):
			titles.append(each.title)
	return titles


func set_site(index: int) -> void:
	if arena == _sites[index] or loading.visible:
		return
	_finish_recording("Flug abgebrochen")
	contest.end()
	await _begin_loading(_sites[index].title)
	await _show_site(index)
	_place = -1 if arena.is_at_own_start else maxi(0, _places_of_sites.get(index, 0))
	weather.settings.merge(Weather.PRESETS[arena.weather_preset], true)
	menu.show_site(index, arena.weather_preset, arena.runway_size.x > 0.0, arena.get("source") if arena is RegionArena else "")
	menu.show_places(arena, _place)
	menu.show_competitions(_competitions_here())
	planner.show_arena(arena)
	if simulator:
		await _hand_over_site_in_background()
		start_flight(_folder, _start_mode)
		set_menu(true)
	await _end_loading()


func _begin_loading(title: String) -> void:
	if wants_loading_bar:
		loading.begin(title)
		get_viewport().gui_release_focus()
		for frame in 2:
			await get_tree().process_frame


## The first pictures of a new place take longest, so the bar stays until they are there.
func _end_loading() -> void:
	if loading.visible:
		loading.advance(0.95)
		for frame in 4:
			await get_tree().process_frame
		loading.finish()


func _add_region(folder: String) -> void:
	_sites.append(RegionArena.new(folder))
	menu.add_site(_sites[-1].title)


func set_place(index: int) -> void:
	if loading.visible:
		return
	_finish_recording("Flug abgebrochen")
	contest.end()
	var titles := arena.place_titles()
	_place = index if index < titles.size() else -1
	await _begin_loading(titles[index] if _place >= 0 else "Eigener Startpunkt")
	arena.shows_progress = loading.visible
	if _place >= 0:
		await arena.choose_place(index)
	else:
		await arena.use_own_start()
	menu.show_places(arena, _place)
	menu.show_competitions(_competitions_here())
	_places_of_sites[_sites.find(arena)] = _place
	start_flight(_folder, _start_mode)
	set_menu(true)
	await _end_loading()


## at: chosen on the map.
func set_own_start(at: Vector2) -> void:
	arena.own_start = at
	PlacePlanner.save(arena)
	await set_place(arena.place_titles().size())
	planner.visible = true  # a new start closes it
	var moved := at.distance_to(Vector2(arena.pilot_position.x, arena.pilot_position.z))
	if not arena.is_free(Vector2(arena.pilot_position.x, arena.pilot_position.z)):
		planner.show_hint("Hier ist es eng. Starte besser in der Luft oder wähle einen freien Platz.")
	elif moved > 5.0:
		planner.show_hint("Startpunkt gesetzt, %.0f m daneben, weil dort Platz ist" % moved)
	else:
		planner.show_hint("Startpunkt gesetzt")


func _hand_over_site() -> void:
	arena.hand_over(simulator)


func _pilot_ground() -> Vector3:
	return Vector3(arena.pilot_position.x, arena.height_at(arena.pilot_position.x, arena.pilot_position.z), arena.pilot_position.z)


func set_menu(is_open: bool) -> void:
	menu.visible = is_open
	if not is_open:
		planner.close()
	hud.visible = not is_open
	if is_open:
		_show_controls()


func is_running() -> bool:
	return aircraft != null and not menu.visible and not _is_paused


func _launch() -> void:
	var into_wind: float = weather.settings.wind_from_deg if weather.settings.wind_speed > 0.3 else 270.0
	pilot.flap = 0.0
	match _start_mode:
		Start.RUNWAY:
			var heading := 90.0 if cos(deg_to_rad(into_wind - 90.0)) >= 0.0 else 270.0
			var from := -arena.runway_size.x * 0.4 if heading == 90.0 else arena.runway_size.x * 0.4
			simulator.place_on_ground(from, 0.0, heading)
			pilot.throttle = 0.0
		Start.HAND:
			if contest.is_active():
				simulator.throw_by_hand(contest.hand(), contest.throw_heading_deg(), contest.throw_speed())
				pilot.throttle = 0.0
				return
			# Against the wind a gentle throw is enough.
			var hand := _pilot_ground() + arena.hand_start + Vector3(0, Contest.THROW_HEIGHT, 0)
			var wind := simulator.wind_at(hand)
			var cruise: float = aircraft.data.cruise_speed_m_s
			simulator.throw_by_hand(hand, into_wind, clampf(1.3 * cruise - Vector2(wind.x, wind.z).length(), 4.0, minf(0.9 * cruise, 9.0)))
			pilot.throttle = 0.75
		Start.AIR:
			var direction := Vector3(sin(deg_to_rad(into_wind)), 0, -cos(deg_to_rad(into_wind)))
			var at := arena.air_start - direction * 0.75 * arena.air_start.y
			at.y += maxf(arena.height_at(at.x, at.z), _pilot_ground().y)
			simulator.launch(at, into_wind, aircraft.data.cruise_speed_m_s)
			pilot.throttle = trim.throttle if trim.converged else 0.5


## The wind over a large region takes half a second. Nothing else may use the simulator meanwhile.
func _hand_over_site_in_background() -> void:
	loading.advance(0.9)
	_handing_over = WorkerThreadPool.add_task(_hand_over_site)
	while loading.visible and not WorkerThreadPool.is_task_completed(_handing_over):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(_handing_over)
	_handing_over = -1


func _process(delta: float) -> void:
	if aircraft == null or _handing_over >= 0:
		return
	var wind := simulator.wind_at(aircraft.global_position)
	if is_running():
		pilot.update(delta)
	# Also while paused: without data INAV would assume a lost connection.
	controller.update(simulator.get_transform(), simulator.get_velocity(), telemetry, pilot, delta)
	if is_running():
		if controller.is_holding():
			hud.show_warning("INAV: %s" % controller.message)
		else:
			_fly(minf(delta, LONGEST_FRAME))
	aircraft.update(simulator, delta if is_running() else 0.0)
	var velocity := simulator.get_velocity()
	pilot.update_head(delta)
	camera.follow(aircraft, velocity, arena, pilot, delta)
	yaw_string.update(aircraft.global_transform, camera.mount, telemetry, camera.view == FlightCamera.View.FPV, delta if is_running() else 0.0)
	arena.follow_camera(camera)
	weather.update(simulator, delta)
	arena.update_windsock(simulator.wind_at(arena.windsock_position + Vector3(0, arena.height_at(arena.windsock_position.x, arena.windsock_position.z) + 5.0, 0)), delta)
	_sound.has_surf = arena.has_sea
	_sound.update(simulator.get_propeller_speed(), telemetry, wind.length(), aircraft, camera.global_position, not is_running())
	vario.update(telemetry.climb_rate, is_running() and _is_vario_allowed() and not contest.is_waiting() and outcome == "", delta)
	hud.show_flight(telemetry, wind, aircraft.global_position.y - _pilot_ground().y, aircraft.global_position.distance_to(_pilot_ground()), controls.throttle, aircraft.data.strength)
	hud.show_status(aircraft.data.name, Engine.get_frames_per_second())
	hud.show_settings(_active_settings())
	hud.is_contest = contest.kind == Contest.Kind.CONTEST
	hud.race_panel.visible = contest.is_active()
	if contest.is_active():
		hud.race_panel.show_state(contest.describe())
	hud.marker_view.visible = hud.overview_map.shows_markers
	hud.marker_view.show_markers(camera, arena, aircraft.global_position)
	hud.overview_map.show_position(arena, simulator.get_transform(), arena.pilot_position)
	hud.inav_display.screen = controller.screen
	hud.show_inav_display(_view_kind(), telemetry, aircraft.data.propulsion.battery_capacity_ah if aircraft.data.get("propulsion") else 0.0)


## The rules of F3F and F5J forbid a variometer.
func _is_vario_allowed() -> bool:
	return contest.kind != Contest.Kind.CONTEST


func _fly(delta: float) -> void:
	_speed_before = simulator.get_velocity()
	if contest.is_waiting():
		contest.wait(simulator, pilot.throttle, delta)
		return
	controls = {"aileron": pilot.aileron, "elevator": pilot.elevator, "rudder": pilot.rudder, "throttle": pilot.throttle}
	if controller.state == InavFlightController.State.ARMED:
		controls = controller.link.commands.duplicate()
	if contest.is_active():
		controls.throttle = contest.allowed_throttle(controls.throttle)
	simulator.step(delta, controls.aileron, controls.elevator, controls.rudder, controls.throttle, pilot.flap)
	telemetry = simulator.get_telemetry()
	if not telemetry.crashed:
		var hit := _hit_obstacle()
		if hit != "":
			simulator.mark_crashed(hit)
			telemetry = simulator.get_telemetry()
	if contest.is_active():
		contest.observe(simulator, telemetry, controls.throttle, delta)
	if outcome == "":
		recorder.add(telemetry, simulator.get_transform().origin, pilot, controls, controller.mode_name(), delta)
	if telemetry.crashed and outcome == "":
		aircraft.break_apart(arena, _speed_before)
		_sound.crash(_speed_before.length())
		var at := simulator.get_transform().origin
		var touched: String = arena.water_name if arena.is_water(at.x, at.z) and at.y < arena.height_at(at.x, at.z) + 1.0 else CRASH_REASONS.get(telemetry.crash_reason, telemetry.crash_reason)
		outcome = "Absturz, zuerst berührt: %s" % touched
		if telemetry.wing_broken:
			outcome = "Flügelbruch in der Luft, danach Absturz"
		hud.show_warning(outcome if contest.is_active() else "%s\nR startet neu, Esc zeigt den Bericht" % outcome)
	elif telemetry.wing_broken and not telemetry.crashed:
		aircraft.lose_wing(arena, telemetry.lost_wing_side, simulator.get_velocity())
		hud.show_warning("Flügel gebrochen")
	elif outcome == "":
		if telemetry.stalled_share > 0.4 and not telemetry.on_ground:
			hud.show_warning("Strömungsabriss")
		elif telemetry.battery_left <= 0.05:
			hud.show_warning("Akku fast leer")
		elif controller.message != "":
			hud.show_warning("INAV: %s" % controller.message)
		else:
			hud.show_warning("")


func _hit_obstacle() -> String:
	var pose := simulator.get_transform()
	for contact: Dictionary in aircraft.data.contacts:
		var at := pose * AircraftView.from_body(contact.position_m)
		if arena.is_in_water(at):
			return arena.water_name
		var hit := arena.obstacle_at(at)
		if hit != "":
			return hit
	return ""


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo or loading.visible:
		return
	# Plus and minus lie elsewhere on every keyboard, so the printed sign counts.
	match key.keycode:
		KEY_PLUS, KEY_EQUAL, KEY_KP_ADD:
			hud.overview_map.change_scale(-1)
		KEY_MINUS, KEY_KP_SUBTRACT:
			hud.overview_map.change_scale(1)
	match key.physical_keycode:
		KEY_ESCAPE:
			if planner.visible:
				planner.close()
			elif _fpv_setup.visible:
				_fpv_setup.cancel()
			elif _setup.visible:
				_setup.visible = false
			elif menu.visible:
				if outcome == "":
					set_menu(false)
			else:
				if telemetry.crashed or telemetry.on_ground:
					_finish_recording("Auf dem Boden abgestellt")
				set_menu(true)
		KEY_R, KEY_ENTER, KEY_KP_ENTER:
			if contest.is_active():
				_go_on_with_contest()
			elif key.physical_keycode == KEY_R:
				start_flight(_folder, _start_mode)
		KEY_SPACE:
			if is_running() and contest.is_active():
				var was_waiting := contest.is_waiting()
				if not pilot.is_flown_by_transmitter():
					pilot.throttle = contest.throttle_for_space_bar(pilot.throttle)
				if was_waiting and (contest != duration_contest or pilot.throttle > Contest.HIGH_THROTTLE):
					contest.launch()
		KEY_G:
			if is_running() and contest.is_active():
				contest.give_up()
		KEY_C:
			if contest.kind == Contest.Kind.CONTEST:
				hud.show_notice("Im Wettbewerb wird vom Boden aus geflogen", 3.0)
				return
			camera.view = ((camera.view + 1) % FlightCamera.View.size()) as FlightCamera.View
		KEY_Z:
			camera.is_zooming = not camera.is_zooming
		KEY_T:
			camera.is_head_free = not camera.is_head_free
		KEY_O:
			hud.toggle_inav_display(_view_kind())
			_announce_display()
		KEY_N:
			hud.overview_map.toggle_markers()
			hud.show_notice("Markierungen %s" % ("an" if hud.overview_map.shows_markers else "aus"))
		KEY_V:
			if _is_vario_allowed():
				vario.toggle()
				hud.show_notice("Vario-Ton %s" % ("an" if vario.is_on else "aus"))
			else:
				hud.show_notice("Im Wettbewerb ist ein Vario verboten", 3.0)
		KEY_B:
			yaw_string.toggle()
			hud.show_notice("Schiebefaden %s" % (("an" if camera.view == FlightCamera.View.FPV else "an, zu sehen mit der FPV-Kamera") if yaw_string.is_on else "aus"))
		KEY_M:
			hud.overview_map.toggle()
		KEY_P:
			_is_paused = not _is_paused
		KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6:
			controller.mode = key.physical_keycode - KEY_1
		KEY_7:
			if controller.state == InavFlightController.State.ARMED:
				controller.set_autotrim(not controller.wants_autotrim)
			else:
				hud.show_notice("Autotrim geht nur im Flug mit INAV")
		KEY_F:
			pilot.flap = 0.0 if pilot.flap > 0.5 else 1.0


func _go_on_with_contest() -> void:
	if menu.visible:
		return
	if contest.is_finished():
		_finish_recording("Wettbewerb beendet")
		contest.end()
		set_menu(true)
	elif contest.is_flight_over() or contest.kind == Contest.Kind.TRAINING:
		start_flight(_folder, _start_mode)
	else:
		hud.show_notice("Im Wettbewerb zählt jeder Flug. G gibt ihn auf.", 3.0)


func _finish_recording(fallback: String) -> void:
	if recorder == null or recorder.flight_time < 1.0:
		return
	var text := recorder.report(aircraft.data, weather.settings, outcome if outcome != "" else fallback)
	var folder := recorder.save(aircraft.data.name, text)
	menu.show_report(text if folder != "" else text + "\nBericht konnte nicht gespeichert werden.", folder)
	outcome = outcome if outcome != "" else fallback
	recorder = FlightRecorder.new()


func _apply_weather() -> void:
	weather.apply()
	if simulator:
		simulator.set_weather(weather.settings)
		arena.set_wind(simulator.wind_at(_pilot_ground() + Vector3(0, 10, 0)))


func _open_setup() -> void:
	if _fpv_setup.visible:
		_fpv_setup.cancel()
	_setup.visible = true
	_setup.begin()


## Shows the picture of the camera while it is being adjusted.
func _open_fpv_setup(folder: String) -> void:
	if folder != _folder:
		start_free_flight(folder, _start_mode)
		set_menu(true)
	if aircraft == null or _fpv_setup.visible:
		return
	_setup.visible = false
	menu.hide_report()
	_view_before_setup = camera.view
	camera.view = FlightCamera.View.FPV
	_fpv_setup.visible = true
	_fpv_setup.begin(camera.mount, aircraft.data)


func _announce_display() -> void:
	if not controller.is_active() or controller.state == InavFlightController.State.FAILED:
		hud.show_notice("INAV-Display braucht „Mit INAV fliegen“ im Menü")
	else:
		hud.show_notice("INAV-Display %s" % ("an" if hud.wants_inav_display[_view_kind()] else "aus"))


func _view_kind() -> String:
	return "fpv" if camera.view == FlightCamera.View.FPV else "outside"


## Lines for SettingsPanel.
func _active_settings() -> Array:
	var lines := []
	if controller.is_active() and controller.state != InavFlightController.State.FAILED:
		var modes := []
		for i in InavFlightController.MODES.size():
			modes.append(["%d %s" % [i + 1, InavFlightController.NAMES_ON_SCREEN[i]], i == controller.mode])
		lines.append({"title": "INAV", "choices": modes, "is_pending": not controller.is_mode_active(), "announce": "INAV"})
		lines.append({"title": "Trimmung", "choices": [["7 Autotrim", controller.wants_autotrim]], "is_pending": not controller.is_autotrim_measured()})
	else:
		lines.append({"title": "INAV", "choices": [[("in dieser Übung aus" if contest == lee_contest else "in %s nicht erlaubt" % contest.title) if contest.is_active() else "aus, im Menü einschaltbar" if controller.state == InavFlightController.State.OFF else "gestört", false]]})
	var views := []
	for i in FlightCamera.NAMES.size():
		views.append([FlightCamera.NAMES[i], i == camera.view])
	lines.append({"title": "Kamera (C)", "choices": views})
	match camera.view:
		FlightCamera.View.PILOT:
			var options := [["Z Zoom", camera.is_zooming]]
			if pilot.has_head_tracking():
				options.append(["T Kopf frei", camera.is_head_free])
			lines.append({"title": "Blick", "choices": options, "announce": "Blick"})
		FlightCamera.View.FPV:
			lines.append({"title": "Blick", "choices": [["Brille" if pilot.has_head_tracking() else "Tasten J L I K", true], ["B Schiebefaden", yaw_string.is_on]]})
	if controller.is_active() and controller.state != InavFlightController.State.FAILED:
		lines.append({"title": "Anzeige", "choices": [["O INAV-Display", hud.wants_inav_display[_view_kind()]]]})
	var control := [["Testpilot" if pilot.is_overridden else (pilot.device_name if pilot.is_flown_by_transmitter() else "Tastatur"), true]]
	if not pilot.is_overridden and not pilot.is_flown_by_transmitter():
		control.append(["Umschalt volle Ausschläge", Input.is_physical_key_pressed(KEY_SHIFT)])
	lines.append({"title": "Steuerung", "choices": control})
	if (aircraft.data.strips as Array).any(func(strip: Dictionary) -> bool: return strip.mix.get("flap", 0.0) != 0.0):
		lines.append({"title": "Klappen (F)", "choices": [["ausgefahren", pilot.flap > 0.5]], "announce": "Klappen"})
	lines.append({"title": "Wetter", "choices": [[Weather.preset_name(weather.settings), true], ["Böen", weather.settings.gustiness > 0.0], ["Thermik", weather.settings.convective_velocity > 0.0]]})
	lines.append({"title": "Vario (V)", "choices": [["Ton", vario.is_on and _is_vario_allowed()]]})
	lines.append({"title": "Flug (P)", "choices": [["Pause", _is_paused]], "announce": "Flug"})
	return lines


func _choose_controller(aircraft_name: String, is_chosen: bool) -> void:
	InavFlightController.choose_for(aircraft_name, is_chosen)
	if aircraft and aircraft.data.name == aircraft_name and outcome == "":
		# The running flight would otherwise go on with the other choice.
		start_free_flight(_folder, _start_mode)
		set_menu(true)


func _show_controls() -> void:
	if pilot.is_flown_by_transmitter():
		menu.show_controls("Sender: %s" % pilot.device_name)
	elif pilot.device >= 0:
		menu.show_controls("Sender erkannt: %s. Bitte einmal einrichten, bis dahin steuert die Tastatur." % pilot.device_name)
	else:
		menu.show_controls("Tastatur. Für den Sender: per USB anschließen und „USB Joystick“ wählen.")
