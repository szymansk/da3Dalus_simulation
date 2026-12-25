class_name FlightCamera
extends Camera3D
## Pilot on the ground, chase view and on-board view.

enum View { PILOT, CHASE, ONBOARD }

const EYE_HEIGHT := 1.75
const WIDEST := 62.0
const NARROWEST := 12.0
const WANTED_SHARE := 0.055  # of the picture height the wing span should fill
const NAMES := ["Pilot am Platz", "Verfolger", "An Bord"]

var view := View.PILOT
var is_zooming := true

var _chase_direction := Vector3(0, 0, 1)
var _aim := Vector3.FORWARD


func _ready() -> void:
	near = 0.05
	far = 22000.0


func follow(target: AircraftView, velocity: Vector3, arena: Arena, delta: float) -> void:
	var at := target.global_position
	var share := 1.0 - exp(-delta * 12.0)
	match view:
		View.PILOT:
			var eye := Arena.PILOT_POSITION
			eye.y = arena.height_at(eye.x, eye.z) + EYE_HEIGHT
			global_position = eye
			_aim = _aim.slerp((at - eye).normalized(), share).normalized() if delta > 0.0 else (at - eye).normalized()
			look_at(eye + _aim, Vector3.UP if absf(_aim.y) < 0.999 else Vector3.FORWARD)
			var wanted := WIDEST
			if is_zooming:
				wanted = clampf(rad_to_deg(target.span / maxf(at.distance_to(eye), 1.0)) / WANTED_SHARE, NARROWEST, WIDEST)
			fov = lerpf(fov, wanted, 1.0 - exp(-delta * 3.0))
		View.CHASE:
			if velocity.length() > 2.0:
				var back := (-velocity.normalized() * Vector3(1, 0.5, 1)).normalized()
				_chase_direction = _chase_direction.slerp(back, 1.0 - exp(-delta * 3.0)).normalized() if delta > 0.0 else back
			var eye := at + _chase_direction * target.span * 2.6 + Vector3(0, target.span * 0.7, 0)
			eye.y = maxf(eye.y, arena.height_at(eye.x, eye.z) + 0.3)
			global_position = eye
			look_at(at + Vector3(0, target.span * 0.15, 0))
			fov = 60.0
		View.ONBOARD:
			global_transform = target.global_transform * Transform3D(Basis(Vector3.RIGHT, -0.06), Vector3(0, target.span * 0.16, target.span * 0.12))
			fov = 80.0
