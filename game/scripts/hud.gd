class_name Hud
extends CanvasLayer
## Flight data and active settings on screen. INAV's own display can take the place of the flight data.

const NOTICE_TIME := 1.8
const CHOICES_FILE := "display.json"

var inav_display := InavDisplay.new()
var overview_map := OverviewMap.new()
var marker_view := MarkerView.new()
var race_panel := RacePanel.new()
## Chosen separately for the FPV picture and for the views from outside, and kept for the next start.
var is_contest := false  # the rules forbid all data about the flight
var wants_inav_display := {"fpv": true, "outside": false}

var _values := Label.new()
var _status := Label.new()
var _warning := Label.new()
var _hint := Label.new()
var _settings := SettingsPanel.new()
var _notice := Label.new()
var _notice_left := 0.0


func _ready() -> void:
	var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string(UserFiles.path(CHOICES_FILE))) if FileAccess.file_exists(UserFiles.path(CHOICES_FILE)) else null
	if saved is Dictionary:
		wants_inav_display.merge(saved, true)
	add_child(marker_view)
	add_child(inav_display)
	add_child(_settings)
	add_child(race_panel)
	race_panel.visible = false
	add_child(overview_map)
	overview_map.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	overview_map.position += Vector2(-16, 14)
	overview_map.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_settings.position = Vector2(16, 42)
	_settings.changed.connect(func(text: String) -> void: show_notice(text))
	_notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_place(_notice, Control.PRESET_CENTER_TOP, Vector2(0, 305), 26)
	_notice.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_place(_values, Control.PRESET_BOTTOM_LEFT, Vector2(18, -18), 19)
	_place(_status, Control.PRESET_TOP_LEFT, Vector2(18, 14), 16)
	_place(_hint, Control.PRESET_BOTTOM_RIGHT, Vector2(-18, -18), 14)
	_place(_warning, Control.PRESET_CENTER_TOP, Vector2(0, 90), 30)
	_values.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_hint.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_hint.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_warning.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_warning.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_warning.add_theme_color_override("font_color", Color(1.0, 0.85, 0.3))
	_hint.text = "Esc Menü · R neu starten · C Kamera · Z Zoom · P Pause · F Klappen\nPfeile Quer/Höhe · A/D Seite · W/S Gas · Umschalt volle Ausschläge\nMit INAV: 1 Manuell · 2 Acro · 3 Angle · 4 Höhe · 5 Position · 6 Rückkehr · 7 Autotrim\nJ/L/I/K FPV-Kamera drehen · H gerade · T Kopf oder automatisch folgen · O INAV-Display\nB Schiebefaden im FPV-Bild · M Karte · + und − Kartenmaßstab · N Markierungen · V Vario-Ton"


func show_flight(telemetry: Dictionary, wind: Vector3, height: float, distance: float, throttle: float, strength: Variant) -> void:
	var bending := "%.1f Nm" % telemetry.root_moment
	if strength is Dictionary:
		bending = "%.0f %% der Bruchlast" % (100.0 * telemetry.root_moment / strength.ultimate_root_moment_nm)
	_values.text = Menu.with_commas("\n".join([
		"Fahrt        %4.0f km/h" % (telemetry.airspeed * 3.6),
		"Höhe         %4.0f m" % height,
		"Steigen      %+4.1f m/s" % telemetry.climb_rate,
		"Entfernung   %4.0f m" % distance,
		"Last         %+4.1f g" % telemetry.load_factor,
		"Biegung      %s" % bending,
		"Gas          %4.0f %%   %.0f U/min" % [throttle * 100.0, telemetry.propeller_rpm],
		"Akku         %4.1f V   %.0f A   %.0f %%" % [telemetry.battery_voltage, telemetry.motor_current, telemetry.battery_left * 100.0],
		"Wind         %4.1f m/s   aus %.0f°" % [Vector2(wind.x, wind.z).length(), fposmod(rad_to_deg(atan2(-wind.x, wind.z)), 360.0)],
	]))


func show_status(aircraft_name: String, frames_per_second: float) -> void:
	_status.text = "%s  ·  %.0f Bilder/s" % [aircraft_name, frames_per_second]


## Lines of SettingsPanel. A change is also announced for a moment, because the panel is hidden in the FPV picture.
func show_settings(lines: Array) -> void:
	_settings.show_lines(lines)


func show_notice(text: String, duration := NOTICE_TIME) -> void:
	_notice.text = text
	_notice_left = duration


func _process(delta: float) -> void:
	_notice_left -= delta
	_notice.visible = _notice_left > 0.0


func toggle_inav_display(view_kind: String) -> void:
	wants_inav_display[view_kind] = not wants_inav_display[view_kind]
	var file := FileAccess.open(UserFiles.path(CHOICES_FILE), FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(wants_inav_display, "\t"))


## In the FPV picture INAV's display replaces everything else, as in real goggles. From outside the settings stay.
func show_inav_display(view_kind: String, telemetry: Dictionary, battery_capacity_ah: float) -> void:
	inav_display.visible = wants_inav_display[view_kind] and inav_display.is_available()
	for part: Control in [_values, _hint]:
		part.visible = not inav_display.visible and not is_contest
	_hint.visible = _hint.visible and not race_panel.visible  # they would cover each other
	for part: Control in [_status, _settings]:
		part.visible = not inav_display.visible or view_kind != "fpv"
	# In the goggles only the map itself stays, if it is wanted.
	overview_map.visible = overview_map.is_shown or not inav_display.visible or view_kind != "fpv"
	var taken: Array[Rect2] = [overview_map.covered_area()]
	if _settings.visible:
		taken.append(_settings.get_rect())
	inav_display.covered = taken
	_warning.position.y = 170.0 if inav_display.visible else 90.0
	if inav_display.visible:
		inav_display.telemetry = telemetry
		inav_display.battery_capacity_ah = battery_capacity_ah
		inav_display.refresh()


func show_warning(text: String) -> void:
	_warning.text = text


func _place(label: Label, preset: Control.LayoutPreset, offset: Vector2, size: int) -> void:
	label.set_anchors_and_offsets_preset(preset)
	label.position += offset
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.75))
	label.add_theme_constant_override("outline_size", 5)
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Menlo", "Monaco", "monospace"])
	label.add_theme_font_override("font", font)
	add_child(label)
