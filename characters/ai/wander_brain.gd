class_name WanderBrain
extends Node
## Simple AI: stroll to random points around a centre, pause, sometimes run or wave.
## Attach as a child of the Human it controls.

@export var radius := 8.0
@export var center := Vector3.ZERO

var _busy := false
var _pause := randf_range(0.0, 3.0)

@onready var _human: Human = get_parent()


func _ready() -> void:
	_human.arrived.connect(_on_arrived)


func _exit_tree() -> void:
	if _human.arrived.is_connected(_on_arrived):
		_human.arrived.disconnect(_on_arrived)
	_human.stop()


func _physics_process(delta: float) -> void:
	if _busy:
		return
	_pause -= delta
	if _pause > 0.0:
		return
	var angle := randf() * TAU
	var distance := sqrt(randf()) * radius
	var target := center + Vector3(sin(angle), 0.0, cos(angle)) * distance
	_busy = true
	_human.go_to(target, randf() < 0.15)


func _on_arrived(success: bool) -> void:
	_busy = false
	_pause = randf_range(1.5, 5.0)
	if success and randf() < 0.25:
		_human.wave()
