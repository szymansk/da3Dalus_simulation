class_name TransmitterSetup
extends PanelContainer
## Teaches the simulation which axis of the transmitter does what.

signal finished

const AXES := 10
const NEEDED_TRAVEL := 0.45
const NEEDED_HEAD_TRAVEL := 0.2
const HOLD_TIME := 0.5
const SWITCHES := ["flap", "inav_mode", "inav_autotrim"]
const STEPS := [
	{"text": "Alle Knüppel loslassen, Gas ganz nach unten. Dann Weiter.", "kind": "rest"},
	{"text": "Beide Knüppel mehrmals bis in alle Ecken bewegen, danach wieder in Ruhe stellen (Gas unten). Dann Weiter.", "kind": "range"},
	{"text": "Gas ganz nach oben schieben und halten.", "kind": "move", "function": "throttle"},
	{"text": "Gas wieder nach unten. Querruder ganz nach rechts und halten.", "kind": "move", "function": "aileron"},
	{"text": "Höhenruder ganz ziehen (Knüppel zu dir) und halten.", "kind": "move", "function": "elevator"},
	{"text": "Seitenruder ganz nach rechts und halten.", "kind": "move", "function": "rudder"},
	{"text": "Schalter oder Regler für Klappen betätigen und halten. Ohne Klappenkanal: Weiter.", "kind": "move", "function": "flap", "optional": true},
	{"text": "Head-Tracking: geradeaus schauen, dann den Kopf weit nach rechts drehen und halten. Ohne Head-Tracking: Weiter.", "kind": "move", "function": "head_pan", "optional": true},
	{"text": "Head-Tracking: wieder geradeaus, dann nach oben schauen und halten. Ohne Head-Tracking: Weiter.", "kind": "move", "function": "head_tilt", "optional": true},
	{"text": "Schalter für den INAV-Flugmodus: in die Stellung schalten, die „Rückkehr“ bedeuten soll, und halten. Ohne INAV: Weiter.", "kind": "move", "function": "inav_mode", "optional": true},
	{"text": "Schalter für den INAV-Autotrim: erst auf Aus stellen, dann auf Ein schalten und halten. Ohne Autotrim: Weiter.", "kind": "move", "function": "inav_autotrim", "optional": true},
	{"text": "Fertig. Prüfe die Balken und speichere.", "kind": "done"},
]

var pilot: PilotInput

var _device := -1
var _device_name := ""
var _step := 0
var _rest := PackedFloat32Array()
var _low := PackedFloat32Array()
var _high := PackedFloat32Array()
var _held := 0.0
var _held_axis := -1
var _draft := {}
var _title := Label.new()
var _instruction := Label.new()
var _next := Button.new()
var _only_autotrim := Button.new()
var _raw_bars: Array[ProgressBar] = []
var _function_bars := {}


func _ready() -> void:
	custom_minimum_size = Vector2(620, 0)
	add_theme_stylebox_override("panel", Menu.panel_style())
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	add_child(column)
	_title.add_theme_font_size_override("font_size", 22)
	column.add_child(_title)
	_instruction.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_instruction.custom_minimum_size = Vector2(600, 76)
	_instruction.add_theme_font_size_override("font_size", 19)
	column.add_child(_instruction)
	var grid := GridContainer.new()
	grid.columns = 4
	column.add_child(grid)
	for i in AXES:
		var label := Label.new()
		label.text = "Achse %d" % (i + 1)
		grid.add_child(label)
		_raw_bars.append(_bar(grid))
	var names := {"aileron": "Querruder (rechts +)", "elevator": "Höhenruder (ziehen +)", "throttle": "Gas", "rudder": "Seitenruder (rechts +)", "flap": "Klappen", "head_pan": "Kopf (rechts +)", "head_tilt": "Kopf (oben +)", "inav_mode": "INAV-Modus (Rückkehr +)", "inav_autotrim": "INAV-Autotrim (Ein +)"}
	var results := GridContainer.new()
	results.columns = 2
	column.add_child(results)
	for function: String in names:
		var label := Label.new()
		label.text = names[function]
		results.add_child(label)
		_function_bars[function] = _bar(results)
	var row := HBoxContainer.new()
	column.add_child(row)
	_next.pressed.connect(advance)
	# A transmitter plugged in or switched off while this panel is open.
	pilot.transmitter_changed.connect(func(_name: String) -> void:
		if visible and (pilot.device != _device or pilot.device_name != _device_name):
			begin())
	row.add_child(_next)
	_only_autotrim.text = "Nur Autotrim-Schalter zuordnen"
	_only_autotrim.pressed.connect(_begin_with_autotrim)
	row.add_child(_only_autotrim)
	var restart := Button.new()
	restart.text = "Von vorn"
	restart.pressed.connect(begin)
	row.add_child(restart)
	var close := Button.new()
	close.text = "Abbrechen"
	close.pressed.connect(func() -> void: finished.emit())
	row.add_child(close)


func begin() -> void:
	_device = pilot.device
	_device_name = pilot.device_name
	_step = 0
	_draft = {}
	_title.text = "Sender einrichten: %s" % (pilot.device_name if pilot.device >= 0 else "kein Sender gefunden")
	_show_step()


## Keeps everything else of a transmitter that is already set up.
func _begin_with_autotrim() -> void:
	begin()
	_draft = pilot.profile.duplicate(true)
	_draft.erase("inav_autotrim")
	_rest = _read_axes()
	_low = _rest.duplicate()
	_high = _rest.duplicate()
	for i in STEPS.size():
		if STEPS[i].get("function", "") == "inav_autotrim":
			_step = i
	_show_step()


func advance() -> void:
	var values := _read_axes()
	match STEPS[_step].kind:
		"rest":
			_rest = values
			_low = values.duplicate()
			_high = values.duplicate()
		"range":
			_rest = values
		"done":
			pilot.save_profile(_draft)
			finished.emit()
			return
	_step += 1
	_show_step()


func _show_step() -> void:
	_held = 0.0
	_held_axis = -1
	var step: Dictionary = STEPS[_step]
	_instruction.text = step.text if pilot.device >= 0 else "Sender per USB anschließen, einschalten und am Sender „USB Joystick“ wählen. Wird er nicht erkannt: Kabel mit Datenleitung verwenden."
	_only_autotrim.visible = _step == 0 and pilot.device >= 0 and not pilot.profile.is_empty()
	_next.text = "Speichern" if step.kind == "done" else "Weiter"
	_next.disabled = pilot.device < 0 or (step.kind == "move" and not step.get("optional", false))


func _process(delta: float) -> void:
	if not is_visible_in_tree() or pilot.device < 0:
		return
	var values := _read_axes()
	for i in AXES:
		_raw_bars[i].value = values[i]
	if _step >= 1:
		for i in AXES:
			_low[i] = minf(_low[i], values[i])
			_high[i] = maxf(_high[i], values[i])
	for function: String in _function_bars:
		_function_bars[function].value = PilotInput.normalized(values[_draft[function].axis], _draft[function]) if _draft.has(function) else 0.0
	if STEPS[_step].kind == "move":
		_watch_for_move(values, delta)


func _watch_for_move(values: PackedFloat32Array, delta: float) -> void:
	var best := -1
	var is_head: bool = STEPS[_step].function in PilotInput.HEAD_FUNCTIONS
	var travel := NEEDED_HEAD_TRAVEL if is_head else NEEDED_TRAVEL
	for i in AXES:
		var is_taken := false
		for function: String in _draft:
			is_taken = is_taken or _draft[function].axis == i
		if not is_taken and absf(values[i] - _rest[i]) > travel:
			travel = absf(values[i] - _rest[i])
			best = i
	if best < 0 or best != _held_axis:
		_held_axis = best
		_held = 0.0
		return
	_held += delta
	if _held < HOLD_TIME:
		return
	var function: String = STEPS[_step].function
	var direction := signf(values[best] - _rest[best])
	if function in SWITCHES and _rest[best] == 0.0:
		# The switch had not reported its position before it moved: take the full range of a channel.
		_low[best] = minf(_low[best], -1.0)
		_high[best] = maxf(_high[best], 1.0)
	# Throttle and flaps have no neutral position: the middle of the travel counts as center.
	var center := (_low[best] + _high[best]) / 2.0 if function == "throttle" or function in SWITCHES else _rest[best]
	_draft[function] = {"axis": best, "low": _low[best], "center": center, "high": _high[best], "direction": direction}
	if is_head:
		# The channel itself is the angle: keep its scale instead of stretching it to the travel seen here.
		_draft[function].low = _rest[best] - 1.0
		_draft[function].high = _rest[best] + 1.0
	_step += 1
	_show_step()


func _read_axes() -> PackedFloat32Array:
	var values := PackedFloat32Array()
	for i in AXES:
		values.append(Input.get_joy_axis(pilot.device, i))
	return values


func _bar(parent: Control) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.min_value = -1.0
	bar.max_value = 1.0
	bar.step = 0.001
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(200, 14)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	parent.add_child(bar)
	return bar
