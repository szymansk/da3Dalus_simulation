class_name Hud
extends CanvasLayer
## Flight data on screen.

var _values := Label.new()
var _status := Label.new()
var _warning := Label.new()
var _hint := Label.new()


func _ready() -> void:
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
	_hint.text = "Esc Menü · R neu starten · C Kamera · Z Zoom · P Pause · F Klappen\nPfeile Quer/Höhe · A/D Seite · W/S Gas · Umschalt volle Ausschläge\nMit INAV: 1 Manuell · 2 Acro · 3 Angle · 4 Höhe · 5 Position · 6 Rückkehr\nJ/L/I/K FPV-Kamera drehen · H gerade · T Kopf oder automatisch folgen"


func show_flight(telemetry: Dictionary, wind: Vector3, distance: float, throttle: float, strength: Variant) -> void:
	var bending := "%.1f Nm" % telemetry.root_moment
	if strength is Dictionary:
		bending = "%.0f %% der Bruchlast" % (100.0 * telemetry.root_moment / strength.ultimate_root_moment_nm)
	_values.text = Menu.with_commas("\n".join([
		"Fahrt        %4.0f km/h" % (telemetry.airspeed * 3.6),
		"Höhe         %4.0f m" % telemetry.height_above_ground,
		"Steigen      %+4.1f m/s" % telemetry.climb_rate,
		"Entfernung   %4.0f m" % distance,
		"Last         %+4.1f g" % telemetry.load_factor,
		"Biegung      %s" % bending,
		"Gas          %4.0f %%   %.0f U/min" % [throttle * 100.0, telemetry.propeller_rpm],
		"Akku         %4.1f V   %.0f A   %.0f %%" % [telemetry.battery_voltage, telemetry.motor_current, telemetry.battery_left * 100.0],
		"Wind         %4.1f m/s   aus %.0f°" % [Vector2(wind.x, wind.z).length(), fposmod(rad_to_deg(atan2(-wind.x, wind.z)), 360.0)],
	]))


func show_status(aircraft_name: String, camera_name: String, control_name: String, frames_per_second: float) -> void:
	_status.text = "%s  ·  %s  ·  %s  ·  %.0f Bilder/s" % [aircraft_name, camera_name, control_name, frames_per_second]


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
