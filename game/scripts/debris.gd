class_name Debris
extends Node3D
## A part that has broken off: falls, tumbles and comes to rest on the ground.

const GRAVITY := 9.81
const BOUNCE := 0.25

var velocity := Vector3.ZERO
var spin := Vector3.ZERO
var drag := 0.04  # 1/m, a flat light part slows down quickly
var clearance := 0.03

var _arena: Arena
var _is_resting := false


func setup(arena: Arena, start_velocity: Vector3, start_spin: Vector3) -> void:
	_arena = arena
	velocity = start_velocity
	spin = start_spin


func advance(delta: float) -> void:
	if _is_resting:
		return
	velocity.y -= GRAVITY * delta
	velocity -= velocity * minf(1.0, drag * velocity.length() * delta)
	position += velocity * delta
	if spin.length() > 0.01:
		basis = Basis(spin.normalized(), spin.length() * delta) * basis
	var ground := _arena.height_at(position.x, position.z) + clearance
	if position.y < ground:
		position.y = ground
		velocity.y = absf(velocity.y) * BOUNCE
		velocity *= Vector3(0.6, 1.0, 0.6)
		spin *= 0.55
		if velocity.length() < 0.6:
			_is_resting = true
