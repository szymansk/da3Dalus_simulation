class_name FpvSetup
extends PanelContainer
## Sliders for the FPV camera. The picture behind the panel shows every change at once.

signal finished

var _mount: FpvMount
var _aircraft := {}
var _title := Label.new()
var _sliders := {}
var _labels := {}
var _is_updating := false


func _ready() -> void:
	add_theme_stylebox_override("panel", Menu.panel_style())
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	add_child(column)
	_title.add_theme_font_size_override("font_size", 22)
	column.add_child(_title)
	var grid := GridContainer.new()
	grid.columns = 3
	column.add_child(grid)
	for entry: Array in FpvMount.SETTINGS:
		var label := Label.new()
		label.text = entry[1]
		grid.add_child(label)
		var slider := HSlider.new()
		slider.min_value = entry[3]
		slider.max_value = entry[4]
		slider.step = entry[5]
		slider.custom_minimum_size = Vector2(210, 24)
		slider.value_changed.connect(func(value: float) -> void: _change(entry, value))
		grid.add_child(slider)
		var value_label := Label.new()
		value_label.custom_minimum_size = Vector2(80, 0)
		grid.add_child(value_label)
		_sliders[entry[0]] = slider
		_labels[entry[0]] = value_label
	var hint := Label.new()
	hint.text = "Schwenken und Neigen zum Prüfen: Kopf bewegen oder J/L und I/K, H stellt gerade."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.custom_minimum_size = Vector2(540, 0)
	column.add_child(hint)
	var row := HBoxContainer.new()
	column.add_child(row)
	_add_button(row, "Speichern", func() -> void:
		_mount.save()
		finished.emit())
	_add_button(row, "Vorgabe", func() -> void:
		_mount.values = FpvMount.defaults(_aircraft)
		_show_values())
	_add_button(row, "Abbrechen", cancel)


func begin(mount: FpvMount, aircraft: Dictionary) -> void:
	_mount = mount
	_aircraft = aircraft
	_title.text = "FPV-Kamera: %s" % aircraft.name
	_show_values()


func cancel() -> void:
	_mount.load_for(_aircraft)
	finished.emit()


func _show_values() -> void:
	_is_updating = true
	for entry: Array in FpvMount.SETTINGS:
		_sliders[entry[0]].value = _mount.values[entry[0]]
		_change(entry, _mount.values[entry[0]])
	_is_updating = false


func _change(entry: Array, value: float) -> void:
	_labels[entry[0]].text = "%.0f %s" % [value, entry[2]]
	if not _is_updating:
		_mount.values[entry[0]] = value


func _add_button(row: HBoxContainer, text: String, action: Callable) -> void:
	var button := Button.new()
	button.text = text
	button.pressed.connect(action)
	row.add_child(button)
