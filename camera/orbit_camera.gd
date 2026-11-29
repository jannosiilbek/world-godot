class_name OrbitCamera
extends Node3D
## Third-person orbit camera: follows a target, drag with the mouse to look around,
## scroll to zoom. A SpringArm3D keeps it from clipping into walls.

@export var target: Node3D
@export var height := 1.4
@export var follow_speed := 6.0
@export var min_distance := 1.5
@export var max_distance := 25.0
@export_range(-89.0, 0.0) var min_pitch_deg := -80.0
@export_range(-89.0, 89.0) var max_pitch_deg := 10.0

var _dragging := false
var _drag_moved := 0.0

@onready var camera: Camera3D = $SpringArm3D/Camera3D
@onready var _arm: SpringArm3D = $SpringArm3D


func _process(delta: float) -> void:
	if target:
		var goal := target.global_position + Vector3.UP * height
		global_position = global_position.lerp(goal, clampf(follow_speed * delta, 0.0, 1.0))


## True when the last mouse release ended a drag (so it shouldn't count as a click).
func was_drag() -> bool:
	return _drag_moved > 6.0


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT or mb.button_index == MOUSE_BUTTON_RIGHT:
			_dragging = mb.pressed
			if mb.pressed:
				_drag_moved = 0.0
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_arm.spring_length = maxf(min_distance, _arm.spring_length * 0.9)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_arm.spring_length = minf(max_distance, _arm.spring_length * 1.1)
	elif event is InputEventMouseMotion and _dragging:
		var mm := event as InputEventMouseMotion
		_drag_moved += mm.relative.length()
		rotation.y -= mm.relative.x * 0.005
		_arm.rotation.x = clampf(
			_arm.rotation.x - mm.relative.y * 0.005,
			deg_to_rad(min_pitch_deg),
			deg_to_rad(max_pitch_deg)
		)
