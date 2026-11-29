extends Node3D
## The world: spawns the people, lets you click one to take control, and hands everyone else
## to a WanderBrain. People are defined in PEOPLE; add one by adding a line.

const HUMAN := preload("res://characters/human/human.tscn")
const PEOPLE: Array[Dictionary] = [
	{"name": "Alex", "avatar": "male_adult_01", "clips": "male", "at": Vector3(0, 0, 3)},
	{"name": "Sam", "avatar": "male_adult_08", "clips": "male", "at": Vector3(2, 0, 5)},
	{"name": "Robin", "avatar": "female_adult_01", "clips": "female", "at": Vector3(-2, 0, 6)},
	{"name": "Maya", "avatar": "female_adult_08", "clips": "female", "at": Vector3(3, 0, 1)},
]

var _selected: Human

@onready var _camera: OrbitCamera = $OrbitCamera
@onready var _people: Node3D = $People
@onready var _who: Label = $Hud/Who


func _ready() -> void:
	for person in PEOPLE:
		var human := HUMAN.instantiate() as Human
		human.name = person["name"]
		human.display_name = person["name"]
		human.avatar = load("res://characters/human/models/%s.glb" % person["avatar"])
		human.clip_set = person["clips"]
		human.position = person["at"]
		_people.add_child(human)
		_give_brain(human)
	_camera.target = _people.get_child(0)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"release"):
		_select(null)
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and not mb.pressed and not _camera.was_drag():
			_select(_human_at(mb.position))


## The person under a screen position, using a physics ray against their capsules.
func _human_at(screen: Vector2) -> Human:
	var cam := _camera.camera
	var from := cam.project_ray_origin(screen)
	var query := PhysicsRayQueryParameters3D.create(
		from, from + cam.project_ray_normal(screen) * 200.0
	)
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	return hit.get("collider") as Human if hit else null


func _select(human: Human) -> void:
	if _selected:
		_clear_controllers(_selected)
		_give_brain(_selected)
	_selected = human
	if human:
		_clear_controllers(human)
		var controller := PlayerController.new()
		controller.camera = _camera.camera
		human.add_child(controller)
		_camera.target = human
	_who.text = "Controlling %s" % human.display_name if human else "Click a person to take control"


func _give_brain(human: Human) -> void:
	var brain := WanderBrain.new()
	brain.radius = 9.0
	human.add_child(brain)


func _clear_controllers(human: Human) -> void:
	for child in human.get_children():
		if child is WanderBrain or child is PlayerController:
			child.queue_free()
