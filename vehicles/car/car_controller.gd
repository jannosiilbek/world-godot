class_name CarController
extends Node
## Keyboard driving for the Car it is a child of: W/S throttle and reverse, A/D steer,
## Space brakes. Does nothing while no key is held, so the autopilot can drive.

var _was_driving := false

@onready var _car: Car = get_parent()


func _physics_process(_delta: float) -> void:
	var input := Input.get_vector(&"move_right", &"move_left", &"move_back", &"move_forward")
	var braking := Input.is_action_pressed(&"jump")
	if input == Vector2.ZERO and not braking:
		if _was_driving:
			_car.drive(0.0, 0.0, 0.15)  # let go of the pedals: roll to a gentle stop
			_was_driving = false
		return
	_was_driving = true
	_car.drive(input.y, input.x, 1.0 if braking else 0.0)
