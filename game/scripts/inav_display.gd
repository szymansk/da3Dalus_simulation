class_name InavDisplay
extends Control
## Draws INAV's characters over the picture, with the classic font of the installed INAV Configurator.

const GLYPH := Vector2i(12, 18)
const GLYPHS := 512
const ATLAS_COLUMNS := 32
const GAP := 1  # transparent, so neighbors do not bleed into each other
const BLINK_PERIOD_MSEC := 500

var screen: InavScreen
var telemetry := {}
var battery_capacity_ah := 0.0
var covered: Array[Rect2] = []:  # places of the settings and the map, where nothing is drawn
	set(value):
		if value != covered:
			covered = value
			queue_redraw()

var _font: Texture2D
var _drawn := PackedInt32Array()
var _was_dark := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	resized.connect(queue_redraw)


## True when INAV sends its display and its font is installed.
func is_available() -> bool:
	return screen != null and screen.is_receiving and _load_font()


func refresh() -> void:
	if screen == null or telemetry.is_empty():
		return
	var left: float = telemetry.battery_left
	var shown := screen.with_battery(telemetry.battery_voltage, telemetry.motor_current, (1.0 - left) * battery_capacity_ah * 1000.0, left)
	var is_dark := Time.get_ticks_msec() / BLINK_PERIOD_MSEC % 2 == 1
	if shown != _drawn or (is_dark != _was_dark and screen.is_blinking.has(1)):
		_drawn = shown
		_was_dark = is_dark
		queue_redraw()


func _draw() -> void:
	if _font == null or screen == null or _drawn.is_empty():
		return
	var canvas := Vector2(InavScreen.COLUMNS * GLYPH.x, InavScreen.ROWS * GLYPH.y)
	var magnification := minf(size.x / canvas.x, size.y / canvas.y)
	var origin := (size - canvas * magnification) / 2.0
	for cell in _drawn.size():
		var character := _drawn[cell]
		if character == InavScreen.BLANK or character >= GLYPHS or (_was_dark and screen.is_blinking[cell]):
			continue
		var at := Vector2(cell % InavScreen.COLUMNS * GLYPH.x, cell / InavScreen.COLUMNS * GLYPH.y)
		var place := Rect2(origin + at * magnification, Vector2(GLYPH) * magnification)
		if not covered.any(func(area: Rect2) -> bool: return area.intersects(place)):
			draw_texture_rect_region(_font, place, Rect2(_place_in_atlas(character), GLYPH))


static func _place_in_atlas(character: int) -> Vector2i:
	return Vector2i(character % ATLAS_COLUMNS, character / ATLAS_COLUMNS) * (GLYPH + Vector2i(GAP, GAP))


## Font file of the MAX7456 chip: after the first line one byte per line in binary digits, 64 bytes per character.
## Two bits are one pixel: 00 black, 10 white, anything else transparent.
func _load_font() -> bool:
	if _font:
		return true
	var program := InavFlightController.program()
	if program == "":
		return false
	var path := program.get_base_dir().path_join("..").path_join("../osd/analogue/default.mcm").simplify_path()
	var lines := FileAccess.get_file_as_string(path).replace("\r", "").split("\n", false)
	if lines.size() < 1 + 256 * 64:
		return false
	var image := Image.create_empty(ATLAS_COLUMNS * (GLYPH.x + GAP), GLYPHS / ATLAS_COLUMNS * (GLYPH.y + GAP), false, Image.FORMAT_RGBA8)
	for character in mini(GLYPHS, (lines.size() - 1) / 64):
		var corner := _place_in_atlas(character)
		for i in GLYPH.x * GLYPH.y:
			match lines[1 + character * 64 + i / 4].substr(i % 4 * 2, 2):
				"00":
					image.set_pixelv(corner + Vector2i(i % GLYPH.x, i / GLYPH.x), Color.BLACK)
				"10":
					image.set_pixelv(corner + Vector2i(i % GLYPH.x, i / GLYPH.x), Color.WHITE)
	_font = ImageTexture.create_from_image(image)
	return true
