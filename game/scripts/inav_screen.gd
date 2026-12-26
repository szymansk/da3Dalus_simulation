class_name InavScreen
extends RefCounted
## The characters INAV puts over the video picture (its OSD), received the way digital video goggles get them.
## INAV sends them as "MSP DisplayPort" (src/main/io/displayport_msp_osd.c, INAV 8.0.1).

const COLUMNS := 50
const ROWS := 18
## UART3, set up for this in InavFlightController.
const PORT := 5762
const MSP_API_VERSION := 1
const MSP_DISPLAYPORT := 182
## INAV stops drawing when the goggles have been silent for a second.
const HEARTBEAT_INTERVAL := 0.25
enum Command { HEARTBEAT, RELEASE, CLEAR, WRITE, DRAW }
const BLINK := 1 << 6
const BLANK := 0x20
const VOLT := 0x1f
const AMPERE := 0x6a
const MILLIAMPERE_HOURS := 0x99
const BATTERY_FULL := 0x63
const BATTERY_EMPTY := 0x69
const DIGIT_BEFORE_POINT := 0xa1
const DIGIT_AFTER_POINT := 0xb1

var characters := PackedInt32Array()  # INAV's number of each character, row by row
var is_blinking := PackedByteArray()
var is_changed := false
var is_receiving := false

var _next_characters := PackedInt32Array()
var _next_blinking := PackedByteArray()
var _stream := StreamPeerTCP.new()
var _received := PackedByteArray()
var _until_heartbeat := 0.0


func _init() -> void:
	_clear()
	_show()


func close() -> void:
	_stream.disconnect_from_host()
	_received.clear()
	is_receiving = false
	_clear()
	_show()


func update(delta: float) -> void:
	_stream.poll()
	match _stream.get_status():
		StreamPeerTCP.STATUS_CONNECTED:
			_until_heartbeat -= delta
			if _until_heartbeat <= 0.0:
				_until_heartbeat = HEARTBEAT_INTERVAL
				_stream.put_data(PackedByteArray([0x24, 0x4d, 0x3c, 0, MSP_API_VERSION, MSP_API_VERSION]))
			var count := _stream.get_available_bytes()
			if count > 0:
				_received.append_array(_stream.get_data(count)[1])
				_read()
		StreamPeerTCP.STATUS_CONNECTING:
			pass
		_:
			_stream = StreamPeerTCP.new()
			_stream.connect_to_host("127.0.0.1", PORT)


## MSP version 1: "$M>", length, function, content, exclusive or of all from the length on.
func _read() -> void:
	var at := 0
	while at + 6 <= _received.size():
		if _received[at] != 0x24 or _received[at + 1] != 0x4d:
			at += 1
			continue
		var length := _received[at + 3]
		if at + length + 6 > _received.size():
			break
		var checksum := 0
		for i in range(at + 3, at + 5 + length):
			checksum ^= _received[i]
		if checksum != _received[at + 5 + length]:
			at += 1
			continue
		if _received[at + 4] == MSP_DISPLAYPORT and length > 0:
			take(_received.slice(at + 5, at + 5 + length))
		at += length + 6
	_received = _received.slice(at)


func take(content: PackedByteArray) -> void:
	match content[0]:
		Command.CLEAR, Command.RELEASE:
			_clear()
		Command.WRITE:
			if content.size() < 5 or content[1] >= ROWS:
				return
			for i in range(4, content.size()):
				var column := content[2] + i - 4
				if column >= COLUMNS:
					break
				var cell := content[1] * COLUMNS + column
				_next_characters[cell] = content[i] | (content[3] & 3) << 8
				_next_blinking[cell] = 1 if content[3] & BLINK else 0
		Command.DRAW:
			_show()
			is_receiving = true


func _clear() -> void:
	_next_characters.resize(ROWS * COLUMNS)
	_next_characters.fill(BLANK)
	_next_blinking.resize(ROWS * COLUMNS)
	_next_blinking.fill(0)


func _show() -> void:
	if characters != _next_characters or is_blinking != _next_blinking:
		characters = _next_characters.duplicate()
		is_blinking = _next_blinking.duplicate()
		is_changed = true


## The simulated firmware always measures 16.8 V and no current. The fields stay where INAV puts them and get
## the values of the simulated battery.
func with_battery(voltage: float, current: float, used_mah: float, left: float) -> PackedInt32Array:
	var shown := characters.duplicate()
	for cell in shown.size():
		match characters[cell]:
			VOLT:
				_write_number(shown, cell, voltage)
			AMPERE:
				_write_number(shown, cell, current)
			MILLIAMPERE_HOURS:
				_write_number(shown, cell, used_mah, 0)
			_:
				if characters[cell] >= BATTERY_FULL and characters[cell] <= BATTERY_EMPTY:
					shown[cell] = BATTERY_FULL + roundi((1.0 - clampf(left, 0.0, 1.0)) * (BATTERY_EMPTY - BATTERY_FULL))
	return shown


## Right-aligned in front of the unit. INAV's font has digits with half a decimal point, so the point needs no room.
static func _write_number(cells: PackedInt32Array, unit_cell: int, value: float, decimals := 1) -> void:
	var digits := str(roundi(maxf(value, 0.0) * pow(10.0, decimals))).lpad(decimals + 1, "0")
	var width := 0
	while width < 5 and (unit_cell - width) % COLUMNS > 0:
		var before := cells[unit_cell - width - 1]
		if not (before == BLANK or before == 0x2e or (before >= 0x30 and before <= 0x39) or (before >= DIGIT_BEFORE_POINT and before < DIGIT_BEFORE_POINT + 10) or (before >= DIGIT_AFTER_POINT and before < DIGIT_AFTER_POINT + 10)):
			break
		width += 1
	for i in maxi(width, digits.length()):
		var cell := unit_cell - 1 - i
		if i >= width and width > 0 and cells[cell] != BLANK:
			break
		var character := BLANK
		if i < digits.length():
			character = digits.unicode_at(digits.length() - 1 - i)
			if decimals > 0 and i == decimals - 1:
				character += DIGIT_AFTER_POINT - 0x30
			elif decimals > 0 and i == decimals:
				character += DIGIT_BEFORE_POINT - 0x30
		cells[cell] = character
