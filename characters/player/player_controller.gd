class_name PlayerController
extends Node
## Drives a Human from the keyboard, relative to the camera: WASD/arrows move, Shift runs,
## Space jumps, E waves. Attach as a child of the Human it controls.

var camera: Camera3D

var _steering := false  ## keys are moving the person (so releasing them stops)

@onready var _human: Human = get_parent()


func _physics_process(_delta: float) -> void:
	var input := Input.get_vector(&"move_left", &"move_right", &"move_forward", &"move_back")
	if input == Vector2.ZERO:
		# only stop what the keys started: a tap-to-move walk keeps going
		if _steering:
			_steering = false
			_human.stop()
		return
	_steering = true
	var basis := camera.global_basis if camera else Basis.IDENTITY
	var forward := Vector3(-basis.z.x, 0.0, -basis.z.z).normalized()
	var right := Vector3(basis.x.x, 0.0, basis.x.z).normalized()
	_human.move(right * input.x - forward * input.y, Input.is_action_pressed(&"run"))


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"jump"):
		_human.jump()
	elif event.is_action_pressed(&"wave"):
		_human.wave()
