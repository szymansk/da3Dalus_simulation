class_name InavLink
extends RefCounted
## Data exchange with INAV's software-in-the-loop program.
## INAV expects X-Plane at the other end (src/main/target/SITL/sim/xplane.c, INAV 8.0.1), so this speaks X-Plane's
## UDP protocol: INAV subscribes to values with RREF, gets them as RREF packets and answers with DREF packets.

const EARTH_METERS_PER_DEGREE := 111319.5
## Coordinates arrive as 32 bit floats. Close to 0°/0° these resolve centimeters, in Europe only 0.4 m.
const ORIGIN_DEG := 0.5
const PASCAL_PER_INCH_OF_MERCURY := 3386.39
const LONGEST_WAIT_USEC := 2000
const VALUES_PER_PACKET := 60
## INAV answers from a second thread. When its mixer is just at work, a servo still lacks its center of 1500 us
## (flight/servos.c, lines 397 to 448) and would throw the control surface to its stop for one frame.
const UNFINISHED_BELOW := -1.5

var commands := {"aileron": 0.0, "elevator": 0.0, "rudder": 0.0, "throttle": 0.0}
var is_connected := false

var _socket := PacketPeerUDP.new()
var _subscriptions := {}  # INAV's number for a value -> X-Plane's name of it


## Returns the port, or 0 when none could be opened.
func open() -> int:
	return _socket.get_local_port() if _socket.bind(0, "127.0.0.1") == OK else 0


func close() -> void:
	_socket.close()
	is_connected = false


## Sends the measured values. INAV answers each packet with its servo and motor positions.
func send(values: Dictionary) -> void:
	_receive()
	if _subscriptions.is_empty():
		return
	var packet := PackedByteArray()
	for number: int in _subscriptions:
		if not values.has(_subscriptions[number]):
			continue
		if packet.is_empty():
			packet = "RREF,".to_ascii_buffer()
		var at := packet.size()
		packet.resize(at + 8)
		packet.encode_u32(at, number)
		packet.encode_float(at + 4, values[_subscriptions[number]])
		if packet.size() > VALUES_PER_PACKET * 8:
			_socket.put_packet(packet)
			packet = PackedByteArray()
	if not packet.is_empty():
		_socket.put_packet(packet)


## INAV sends the positions it holds when a packet arrives, so asking right before the time step gives fresh ones.
func fetch_commands(values: Dictionary) -> void:
	send(values)
	var start := Time.get_ticks_usec()
	while is_connected and Time.get_ticks_usec() - start < LONGEST_WAIT_USEC:
		if _receive():
			return
		OS.delay_usec(50)


## Reads everything that has arrived. True when a complete set of positions was among it.
func _receive() -> bool:
	var is_complete := false
	while _socket.get_available_packet_count() > 0:
		var packet := _socket.get_packet()
		if packet.size() < 13:
			continue
		if _socket.get_packet_port() > 0:
			_socket.set_dest_address(_socket.get_packet_ip(), _socket.get_packet_port())
		match packet.slice(0, 4).get_string_from_ascii():
			"RREF":
				var number := packet.decode_u32(9)
				if packet.decode_u32(5) > 0:
					_subscriptions[number] = packet.slice(13).get_string_from_ascii()
				else:
					_subscriptions.erase(number)
			"DREF":
				is_connected = true
				is_complete = _take_command(packet.slice(9).get_string_from_ascii().strip_edges(), packet.decode_float(5)) or is_complete
	return is_complete


## INAV counts pitch positive nose down and yaw positive nose left.
func _take_command(value_name: String, value: float) -> bool:
	if value_name.begins_with("sim/joystick/yoke") and value < UNFINISHED_BELOW:
		return value_name == "sim/joystick/yoke_heading_ratio"
	match value_name:
		"sim/cockpit2/engine/actuators/throttle_ratio_all":
			commands.throttle = clampf(value, 0.0, 1.0)
		"sim/joystick/yoke_roll_ratio":
			commands.aileron = clampf(value, -1.0, 1.0)
		"sim/joystick/yoke_pitch_ratio":
			commands.elevator = clampf(-value, -1.0, 1.0)
		"sim/joystick/yoke_heading_ratio":
			commands.rudder = clampf(-value, -1.0, 1.0)
			return true
	return false


## What the sensors and the receiver of the aircraft measure, under X-Plane's names.
static func measurements(pose: Transform3D, velocity: Vector3, telemetry: Dictionary, channels: PackedFloat32Array) -> Dictionary:
	var forward := -pose.basis.z
	var right := pose.basis.x
	var level_right := forward.cross(Vector3.UP).normalized() if absf(forward.y) < 0.9999 else right
	var altitude := pose.origin.y
	var force: Vector3 = telemetry.specific_force_g
	var rates: Vector3 = telemetry.body_rates_deg_s
	var track := fposmod(rad_to_deg(atan2(velocity.x, -velocity.z)), 360.0)
	var values := {
		"sim/flightmodel/position/latitude": ORIGIN_DEG - pose.origin.z / EARTH_METERS_PER_DEGREE,
		"sim/flightmodel/position/longitude": ORIGIN_DEG + pose.origin.x / (EARTH_METERS_PER_DEGREE * cos(deg_to_rad(ORIGIN_DEG))),
		"sim/flightmodel/position/elevation": altitude,
		"sim/flightmodel/position/y_agl": telemetry.height_above_ground,
		"sim/flightmodel/position/local_vx": velocity.x,
		"sim/flightmodel/position/local_vy": velocity.y,
		"sim/flightmodel/position/local_vz": velocity.z,
		"sim/flightmodel/position/groundspeed": Vector2(velocity.x, velocity.z).length(),
		"sim/flightmodel/position/true_airspeed": telemetry.airspeed,
		"sim/flightmodel/position/phi": rad_to_deg(atan2(level_right.cross(right).dot(forward), level_right.dot(right))),
		"sim/flightmodel/position/theta": rad_to_deg(asin(clampf(forward.y, -1.0, 1.0))),
		"sim/flightmodel/position/psi": fposmod(rad_to_deg(atan2(forward.x, -forward.z)), 360.0),
		"sim/flightmodel/position/hpath": track,
		# Measured by an accelerometer. X-Plane counts axial positive to the rear, side to the left and normal up.
		"sim/flightmodel/forces/g_axil": -force.x,
		"sim/flightmodel/forces/g_side": -force.y,
		"sim/flightmodel/forces/g_nrml": -force.z,
		"sim/flightmodel/position/P": rates.x,
		"sim/flightmodel/position/Q": rates.y,
		"sim/flightmodel/position/R": rates.z,
		"sim/weather/barometer_current_inhg": 101325.0 * pow(1.0 - 2.25577e-5 * altitude, 5.25588) / PASCAL_PER_INCH_OF_MERCURY,
		"sim/joystick/has_joystick": 1.0,
	}
	# Order of INAV's channels: aileron, elevator, throttle, rudder, then switches.
	var axes := [2, 1, 57, 3, 58, 59, 60, 61]
	for i in axes.size():
		values["sim/joystick/joy_mapped_axis_value[%d]" % axes[i]] = channels[i]
	return values
