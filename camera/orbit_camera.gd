class_name OrbitCamera
extends Node3D
## Third-person orbit camera: follows a target, drag with the mouse to look around,
## scroll to zoom. A SpringArm3D keeps it from clipping into walls.

## What the camera follows. Its own collision bodies are ignored by the spring arm, so the
## camera stops at walls, the car and other people but never at the thing it is looking at.
@export var target: Node3D:
	set(value):
		target = value
		_exclude_target.call_deferred()
@export var height := 1.4
@export var follow_speed := 6.0
@export var min_distance := 1.5
@export var max_distance := 25.0
@export_range(-89.0, 0.0) var min_pitch_deg := -80.0
@export_range(-89.0, 89.0) var max_pitch_deg := 10.0

var _dragging := false
var _press_position := Vector2.ZERO
var _release_position := Vector2.ZERO
var _last_motion := Vector2.ZERO

@onready var camera: Camera3D = $SpringArm3D/Camera3D
@onready var _arm: SpringArm3D = $SpringArm3D


func _process(delta: float) -> void:
	if target:
		var goal := target.global_position + Vector3.UP * height
		global_position = global_position.lerp(goal, clampf(follow_speed * delta, 0.0, 1.0))


func _exclude_target() -> void:
	_arm.clear_excluded_objects()
	if target == null:
		return
	var bodies := target.find_children("*", "CollisionObject3D", true, false)
	if target is CollisionObject3D:
		bodies.append(target)
	for body: CollisionObject3D in bodies:
		_arm.add_excluded_object(body.get_rid())


## True when the last press/release moved enough to be a drag (so it isn't a click or tap).
## Uses positions, not accumulated motion: on touch screens the emulated mouse jumps from
## the previous touch point to the new one, which would otherwise look like a drag.
func was_drag() -> bool:
	return _press_position.distance_to(_release_position) > 12.0


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT or mb.button_index == MOUSE_BUTTON_RIGHT:
			_dragging = mb.pressed
			if mb.pressed:
				_press_position = mb.position
				_last_motion = mb.position
			_release_position = mb.position
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_arm.spring_length = maxf(min_distance, _arm.spring_length * 0.9)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_arm.spring_length = minf(max_distance, _arm.spring_length * 1.1)
	elif event is InputEventMouseMotion and _dragging:
		var mm := event as InputEventMouseMotion
		var step := mm.position - _last_motion  # from the press, not the previous touch point
		_last_motion = mm.position
		rotation.y -= step.x * 0.005
		_arm.rotation.x = clampf(
			_arm.rotation.x - step.y * 0.005, deg_to_rad(min_pitch_deg), deg_to_rad(max_pitch_deg)
		)
