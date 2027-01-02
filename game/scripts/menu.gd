class_name Menu
extends CanvasLayer
## Aircraft, start, weather and transmitter settings.

signal start_requested(folder: String, start_mode: int)
signal site_chosen(index: int)
signal map_requested
signal place_chosen(index: int)
signal weather_changed(settings: Dictionary)
signal transmitter_requested
signal fpv_setup_requested(folder: String)
signal controller_chosen(aircraft_name: String, is_chosen: bool)
signal quit_requested

const STARTS := ["Bodenstart von der Piste", "Handstart am Platz", "In der Luft"]
const SLIDERS := [
	["wind_speed", "Wind", "m/s", 0.0, 15.0, 0.5],
	["wind_from_deg", "Wind aus", "°", 0.0, 350.0, 10.0],
	["gustiness", "Böigkeit", "", 0.0, 2.5, 0.1],
	["convective_velocity", "Thermik", "m/s", 0.0, 4.0, 0.1],
	["mixing_height", "Wolkenbasis", "m", 400.0, 2500.0, 50.0],
	["cloud_cover", "Bewölkung", "", 0.0, 1.0, 0.05],
	["temperature_c", "Temperatur", "°C", -10.0, 38.0, 1.0],
]

const CONTESTS := [
	{"text": "Frei fliegen", "competition": "", "kind": Contest.Kind.NONE, "rounds": 0},
	{"text": "F3F-Training gegen die Uhr", "competition": "F3F", "kind": Contest.Kind.TRAINING, "rounds": 1},
	{"text": "F3F-Wettbewerb, 4 Durchgänge, 3 Gegner", "competition": "F3F", "kind": Contest.Kind.CONTEST, "rounds": 4},
	{"text": "Raus aus dem Lee, mit einem kurzen Motorlauf", "competition": "Lee", "kind": Contest.Kind.TRAINING, "rounds": 1},
	{"text": "F5J-Training, Thermik und Ziellandung", "competition": "F5J", "kind": Contest.Kind.TRAINING, "rounds": 1},
	{"text": "F5J kurz, 1 Durchgang von 10 min, 3 Gegner", "competition": "F5J", "kind": Contest.Kind.CONTEST, "rounds": 1},
	{"text": "F5J-Wettbewerb, 4 Durchgänge, 3 Gegner", "competition": "F5J", "kind": Contest.Kind.CONTEST, "rounds": 4},
]

var folders: PackedStringArray = []

var _aircraft := OptionButton.new()
var _details := Label.new()
var _assumptions := Label.new()
var _preview_panel := PanelContainer.new()
var _preview := AircraftPreview.new()
var _use_inav := CheckBox.new()
var _load_tuning := Button.new()
var _tuning_dialog := FileDialog.new()
var _aircraft_name := ""
var _site := OptionButton.new()
var _place := OptionButton.new()  # start places of a region
var _region_state := Label.new()
var _source := Label.new()  # who made the data of a real region; its licence asks for this line
var _has_runway := true
var _start_mode := OptionButton.new()
var _contest := OptionButton.new()  # where there is a course for it
var _contest_objection := Label.new()
var _ballast_row := HBoxContainer.new()
var _ballast := HSlider.new()
var _ballast_label := Label.new()
var _slope_rules := SlopeRace.new([], 0)
var _duration_rules := CompetitionClass.new("F5J")
var _aircraft_data := {}
var _preset := OptionButton.new()
var _controls := Label.new()
var _sliders := {}
var _slider_labels := {}
var _weather := {}
var _is_updating := false
var _report_panel := PanelContainer.new()
var _report := Label.new()
var _report_folder := ""
var _panel := PanelContainer.new()


func setup(weather: Dictionary, sites: Array) -> void:
	layer = 5
	_weather = weather
	_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_LEFT)
	_panel.position = Vector2(40, 0)
	_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	_panel.custom_minimum_size = Vector2(500, 0)
	add_child(_panel)
	_preview_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_LEFT)
	_preview_panel.position = Vector2(590, 0)
	_preview_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	var preview_column := VBoxContainer.new()
	preview_column.add_child(_preview)
	preview_column.add_child(_assumptions)
	_preview_panel.add_child(preview_column)
	add_child(_preview_panel)
	for panel: PanelContainer in [_panel, _report_panel, _preview_panel]:
		panel.add_theme_stylebox_override("panel", panel_style())
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 5)
	_panel.add_child(column)
	_heading(column, "da3Dalus Testflug", 28)
	_heading(column, "Flugzeug", 18)
	column.add_child(_aircraft)
	_aircraft.item_selected.connect(func(_index: int) -> void: _show_details())
	for label: Label in [_details, _assumptions]:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.custom_minimum_size = Vector2(480, 0)
		label.add_theme_font_size_override("font_size", 13)
		label.modulate = Color(1, 1, 1, 0.8)
	column.add_child(_details)
	_add_controller_choice(column)
	_heading(column, "Ort und Start", 18)
	for text: String in sites:
		_site.add_item(text)
	_site.item_selected.connect(func(index: int) -> void: site_chosen.emit(index))
	column.add_child(_site)
	_place.item_selected.connect(func(index: int) -> void: place_chosen.emit(index))
	_place.visible = false
	column.add_child(_place)
	_region_state.visible = false
	_region_state.add_theme_font_size_override("font_size", 13)
	column.add_child(_region_state)
	_source.visible = false
	_source.add_theme_font_size_override("font_size", 11)
	add_child(_source)
	_source.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	_source.position += Vector2(-14, -10)
	_source.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_source.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_source.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.75))
	_source.add_theme_constant_override("outline_size", 4)
	for text: String in STARTS:
		_start_mode.add_item(text)
	var start_row := HBoxContainer.new()
	column.add_child(start_row)
	_start_mode.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	start_row.add_child(_start_mode)
	_button(start_row, "Karte und Markierungen", func() -> void: map_requested.emit())
	_add_contest_choice(column)
	_heading(column, "Wetter", 18)
	for text: String in Weather.PRESETS:
		_preset.add_item(text)
	_preset.add_item("Eigene Einstellung")
	_preset.item_selected.connect(_use_preset)
	column.add_child(_preset)
	var grid := GridContainer.new()
	grid.columns = 3
	column.add_child(grid)
	for entry: Array in SLIDERS:
		var label := Label.new()
		label.text = entry[1]
		grid.add_child(label)
		var slider := HSlider.new()
		slider.min_value = entry[3]
		slider.max_value = entry[4]
		slider.step = entry[5]
		slider.custom_minimum_size = Vector2(260, 24)
		slider.value_changed.connect(func(value: float) -> void: _change(entry, value))
		grid.add_child(slider)
		var value_label := Label.new()
		value_label.custom_minimum_size = Vector2(90, 0)
		grid.add_child(value_label)
		_sliders[entry[0]] = slider
		_slider_labels[entry[0]] = value_label
	_heading(column, "Steuerung", 18)
	_controls.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_controls.custom_minimum_size = Vector2(480, 0)
	column.add_child(_controls)
	_button(column, "Sender einrichten (EdgeTX)", func() -> void: transmitter_requested.emit())
	_button(column, "FPV-Kamera einstellen", func() -> void: fpv_setup_requested.emit(folders[_aircraft.selected]))
	var row := HBoxContainer.new()
	column.add_child(row)
	var start := _button(row, "Starten", func() -> void: start_requested.emit(folders[_aircraft.selected], _start_mode.selected))
	start.custom_minimum_size = Vector2(240, 44)
	_button(row, "Beenden", func() -> void: quit_requested.emit())
	_build_report()
	_fit_preview()
	_show_weather()
	_preset.select(Weather.PRESETS.keys().find("Leichter Wind"))
	find_aircraft()


## German decimal commas for text on screen and in reports.
static func with_commas(text: String) -> String:
	var decimal_point := RegEx.create_from_string("(\\d)\\.(\\d)")
	return decimal_point.sub(text, "$1,$2", true)


static func panel_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.09, 0.11, 0.14, 0.88)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(18)
	return style


func find_aircraft() -> void:
	folders.clear()
	_aircraft.clear()
	for root: String in ["user://aircraft", "res://aircraft"]:
		for folder in DirAccess.get_directories_at(root) if DirAccess.dir_exists_absolute(root) else PackedStringArray():
			var path := root.path_join(folder)
			if FileAccess.file_exists(path.path_join("aircraft.json")):
				folders.append(path)
				_aircraft.add_item(folder.to_upper().replace("_", " "))
	if not folders.is_empty():
		_aircraft.select(0)
		_show_details()


## While the list is open, the preview follows the entry under the mouse.
func _process(_delta: float) -> void:
	if not visible or folders.is_empty():
		return
	var entry := _aircraft.get_popup().get_focused_item() if _aircraft.get_popup().visible else -1
	var folder := folders[entry if entry >= 0 else _aircraft.selected]
	if folder != _preview.folder:
		_preview.show_aircraft(folder)
		_describe(folder)


func _describe(folder: String) -> void:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("aircraft.json")))
	if not data is Dictionary:
		return
	_details.text = with_commas("Spannweite %.2f m, Masse %.2f kg, Flächenbelastung %.0f g/dm²" % [data.reference.span_m, data.mass_kg, data.mass_kg * 10.0 / data.reference.area_m2])
	_assumptions.text = with_commas("\n".join((data.assumptions as Array).map(func(line: String) -> String: return "• " + line)))
	_fit_preview()


## The report needs the right half of the screen.
func _fit_preview() -> void:
	_preview.custom_minimum_size = Vector2(320, 260) if _report_panel.visible else Vector2(760, 540)
	_assumptions.visible = not _report_panel.visible
	_preview_panel.reset_size()


func select(folder: String, start_mode: int) -> void:
	_aircraft.select(maxi(0, folders.find(folder)))
	_start_mode.select(start_mode)
	_show_details()


func add_site(text: String) -> void:
	_site.add_item(text)


func show_region_state(text: String) -> void:
	_region_state.text = text
	_region_state.visible = text != ""


func show_site(index: int, preset: String, has_runway: bool, source: String) -> void:
	_source.text = "Daten: %s" % source
	_source.visible = source != ""
	_has_runway = has_runway
	_show_contest()
	_site.select(index)
	_start_mode.set_item_disabled(0, not has_runway)
	_show_weather()
	_preset.select(Weather.PRESETS.keys().find(preset))


## Titles of the competition classes that can be flown at this place. The choice stays if it still can.
func show_competitions(titles: Array[String]) -> void:
	var chosen := _contest.get_selected_id()
	_contest.clear()
	for id in CONTESTS.size():
		if CONTESTS[id].competition == "" or CONTESTS[id].competition in titles:
			_contest.add_item(CONTESTS[id].text, id)
	_contest.visible = _contest.item_count > 1
	_contest.select(maxi(0, _contest.get_item_index(chosen)))
	_show_contest()


## The start the user chose on the map is the last entry.
func show_places(arena: Arena, selected: int) -> void:
	_place.clear()
	for title: String in arena.place_titles():
		_place.add_item("Start: %s" % title)
	if arena.own_start.is_finite():
		_place.add_item("Start: eigener Punkt")
	_place.visible = _place.item_count > 1
	_place.select(selected if selected >= 0 else _place.item_count - 1)


func show_controls(text: String) -> void:
	_controls.text = text


func show_report(text: String, folder: String) -> void:
	_report.text = text
	_report_folder = folder
	_report_panel.visible = true
	_fit_preview()


func hide_report() -> void:
	_report_panel.visible = false
	_fit_preview()


func _build_report() -> void:
	_report_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT)
	_report_panel.position = Vector2(-40, 0)
	_report_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	_report_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_report_panel.visible = false
	add_child(_report_panel)
	var column := VBoxContainer.new()
	_report_panel.add_child(column)
	_report.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_report.custom_minimum_size = Vector2(560, 0)
	_report.add_theme_font_size_override("font_size", 14)
	column.add_child(_report)
	_button(column, "Ordner mit Bericht und Messwerten öffnen", func() -> void: OS.shell_open(_report_folder))


func _show_details() -> void:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(folders[_aircraft.selected].path_join("aircraft.json")))
	if not data is Dictionary:
		_details.text = "Flugzeugdatei nicht lesbar"
		return
	_aircraft_name = data.name
	_aircraft_data = data
	_show_contest()
	_show_controller_choice()
	if _start_mode.selected == 0 and not (_has_runway and (data.contacts as Array).any(func(contact: Dictionary) -> bool: return contact.is_wheel)):
		_start_mode.select(1)


## One of CONTESTS; free flight if the aircraft is not admitted.
func contest_choice() -> Dictionary:
	return CONTESTS[_contest.get_selected_id()] if _contest.visible and _objection() == "" else CONTESTS[0]


func _wanted_competition() -> String:
	return CONTESTS[_contest.get_selected_id()].competition if _contest.visible else ""


func _objection() -> String:
	match _wanted_competition():
		"F3F":
			return _slope_rules.objection(_aircraft_data)
		"F5J":
			return _duration_rules.objection(_aircraft_data) if _aircraft_data.propulsion else "kein Motor"
		"Lee":
			return "" if _aircraft_data.propulsion else "kein Motor"
	return ""


func ballast_kg() -> float:
	return _ballast.value


func _add_contest_choice(parent: Control) -> void:
	_contest.visible = false
	_contest.item_selected.connect(func(_index: int) -> void: _show_contest())
	parent.add_child(_contest)
	_contest_objection.add_theme_font_size_override("font_size", 13)
	parent.add_child(_contest_objection)
	parent.add_child(_ballast_row)
	_ballast.custom_minimum_size = Vector2(200, 24)
	_ballast.step = 0.05
	_ballast.value_changed.connect(func(_value: float) -> void: _show_ballast())
	var label := Label.new()
	label.text = "Ballast"
	_ballast_row.add_child(label)
	_ballast_row.add_child(_ballast)
	_ballast_row.add_child(_ballast_label)


func _show_contest() -> void:
	if _aircraft_data.is_empty():
		return
	var competition := _wanted_competition()
	var objection := _objection()
	var is_wanted := competition != ""
	_contest_objection.text = "Für %s nicht geeignet: %s" % [competition, objection] if competition == "Lee" else "Für %s nicht zugelassen: %s" % [competition, objection]
	_contest_objection.visible = is_wanted and objection != ""
	_ballast_row.visible = is_wanted and objection == ""
	_start_mode.disabled = is_wanted and objection == ""
	# In thermals every gram is one too many, along a slope ballast makes fast.
	var is_slope := competition in ["F3F", "Lee"]
	_ballast.max_value = _slope_rules.largest_ballast(_aircraft_data) if is_slope else _duration_rules.largest_ballast(_aircraft_data)
	_ballast.value = _slope_rules.sensible_ballast(_aircraft_data, _weather.wind_speed) if is_slope else 0.0
	_show_ballast()
	_panel.reset_size()


func _show_ballast() -> void:
	var mass: float = _aircraft_data.mass_kg + _ballast.value
	_ballast_label.text = with_commas("%.2f kg, zusammen %.0f g/dm²" % [_ballast.value, mass * 10.0 / _aircraft_data.reference.area_m2])


## Whether the INAV firmware flies this aircraft, and with which settings.
func _add_controller_choice(parent: Control) -> void:
	var row := HBoxContainer.new()
	parent.add_child(row)
	_use_inav.toggled.connect(func(is_on: bool) -> void:
		controller_chosen.emit(_aircraft_name, is_on))
	row.add_child(_use_inav)
	_load_tuning.text = "Einstellungen laden"
	_load_tuning.tooltip_text = "Textdatei aus der INAV-Kommandozeile des echten Flugzeugs („diff all“)"
	_load_tuning.pressed.connect(func() -> void: _tuning_dialog.popup_centered(Vector2i(900, 600)))
	row.add_child(_load_tuning)
	_tuning_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_tuning_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_tuning_dialog.use_native_dialog = true
	_tuning_dialog.title = "INAV-Einstellungen („diff all“) laden"
	_tuning_dialog.filters = PackedStringArray(["*.txt ; Textdatei"])
	_tuning_dialog.file_selected.connect(func(path: String) -> void:
		var count := InavFlightController.import_tuning(_aircraft_name, path)
		_load_tuning.text = "%d Werte geladen" % count if count > 0 else "Keine Einstellungen gefunden"
		if count > 0 and _use_inav.button_pressed:
			controller_chosen.emit(_aircraft_name, true))
	add_child(_tuning_dialog)


func _show_controller_choice() -> void:
	var is_available := InavFlightController.program() != ""
	_use_inav.disabled = not is_available
	_use_inav.text = "Mit INAV fliegen" if is_available else "Mit INAV fliegen (INAV Configurator 8 fehlt)"
	_use_inav.set_pressed_no_signal(is_available and InavFlightController.is_chosen_for(_aircraft_name))
	_load_tuning.disabled = not is_available
	_load_tuning.text = "Eigene Einstellungen geladen" if FileAccess.file_exists(InavFlightController.tuning_path(_aircraft_name)) else "Einstellungen laden"


func _use_preset(index: int) -> void:
	if index < Weather.PRESETS.size():
		_weather.merge(Weather.PRESETS.values()[index], true)
		_show_weather()
		_show_contest()
		weather_changed.emit(_weather)


func _show_weather() -> void:
	_is_updating = true
	for entry: Array in SLIDERS:
		_sliders[entry[0]].value = _weather[entry[0]]
		_change(entry, _weather[entry[0]])
	_is_updating = false


func _change(entry: Array, value: float) -> void:
	var digits := 0 if entry[5] >= 1.0 else (1 if entry[5] >= 0.1 else 2)
	_slider_labels[entry[0]].text = with_commas("%.*f %s" % [digits, value, entry[2]])
	if not _is_updating:
		_weather[entry[0]] = value
		if entry[0] == "wind_speed":
			_show_contest()
		_preset.select(Weather.PRESETS.size())
		weather_changed.emit(_weather)


func _heading(parent: Control, text: String, size: int) -> void:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	parent.add_child(label)


func _button(parent: Control, text: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.pressed.connect(action)
	parent.add_child(button)
	return button
