extends Node3D
## The world: spawns the people, and turns clicks and taps into actions.
##
## - Click/tap a person: select them (keyboard WASD moves them on desktop).
## - Click/tap the ground: the selected person walks there, or the selected car drives there.
## - With a person selected, click/tap the car: they walk to the door, get in and drive.
## - With the car selected, click/tap the car again (or press E): the driver gets out.
## Everyone not selected is handed to a WanderBrain. People are listed in PEOPLE.

const HUMAN := preload("res://characters/human/human.tscn")
const PEOPLE: Array[Dictionary] = [
	{"name": "Alex", "avatar": "male_adult_01", "clips": "male", "at": Vector3(0, 0, 3)},
	{"name": "Sam", "avatar": "male_adult_08", "clips": "male", "at": Vector3(2, 0, 5)},
	{"name": "Robin", "avatar": "female_adult_01", "clips": "female", "at": Vector3(-2, 0, 6)},
	{"name": "Maya", "avatar": "female_adult_08", "clips": "female", "at": Vector3(3, 0, 1)},
]
const HINT_NONE := "Tap a person to take control"

var _selected: Node3D  ## a Human or a Car
var _grass: ShaderMaterial
var _driver: Human  ## who is in the car, if anyone

@onready var _camera: OrbitCamera = $OrbitCamera
@onready var _people: Node3D = $People
@onready var _car: Car = $Car
@onready var _who: Label = $Hud/Who
@onready var _marker: TargetMarker = $TargetMarker


func _ready() -> void:
	for person in PEOPLE:
		var human := HUMAN.instantiate() as Human
		human.name = person["name"]
		human.display_name = person["name"]
		human.avatar = load("res://characters/human/models/%s.glb" % person["avatar"])
		human.clip_set = person["clips"]
		human.position = person["at"]
		_people.add_child(human)
		human.arrived.connect(_on_arrived.bind(human))
		_give_brain(human)
	_car.arrived.connect(_on_arrived.bind(_car))
	_car.occupant_changed.connect(_on_occupant_changed)
	_camera.target = _people.get_child(0)
	_grass = ($Grass as MultiMeshInstance3D).multimesh.mesh.surface_get_material(0)
	_who.text = HINT_NONE


## Tells the grass where people, balls and the car are, so it bends out of their way.
func _process(_delta: float) -> void:
	var pushers := PackedVector4Array()
	for human: Human in get_tree().get_nodes_in_group(&"humans"):
		if not human.is_seated():
			var at := human.global_position
			pushers.append(Vector4(at.x, at.y, at.z, 0.45))
	for ball in get_tree().get_nodes_in_group(&"balls"):
		var at: Vector3 = (ball as Node3D).global_position
		pushers.append(Vector4(at.x, at.y - 0.25, at.z, 0.4))
	for z in [-1.5, 0.0, 1.5]:
		var at := _car.to_global(Vector3(0.0, 0.0, z))
		pushers.append(Vector4(at.x, at.y, at.z, 1.35))
	pushers.resize(24)
	_grass.set_shader_parameter(&"pushers", pushers)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"release"):
		_select(null)
	elif event.is_action_pressed(&"wave") and _selected == _car:
		_car.leave()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and not mb.pressed and not _camera.was_drag():
			_on_pointer(mb.position)


func _on_pointer(screen: Vector2) -> void:
	var hit := _pick(screen)
	if hit.is_empty():
		return
	var collider: Object = hit["collider"]
	if collider is Human:
		var human := collider as Human
		if not human.is_seated():
			_select(human)
	elif collider is Car:
		if _selected is Human and not _car.is_occupied():
			_board(_selected as Human)
		elif _selected == _car:
			_car.leave()
		elif _car.is_occupied():
			_select(_car)
	elif _selected is Human:
		(_selected as Human).go_to(hit["position"])
		_marker.show_at(hit["position"])
	elif _selected == _car and _car.is_occupied():
		_car.drive_to(hit["position"])
		_marker.show_at(hit["position"])


func _pick(screen: Vector2) -> Dictionary:
	var cam := _camera.camera
	var from := cam.project_ray_origin(screen)
	var query := PhysicsRayQueryParameters3D.create(
		from, from + cam.project_ray_normal(screen) * 300.0
	)
	return get_world_3d().direct_space_state.intersect_ray(query)


func _board(human: Human) -> void:
	_clear_controllers(human)
	_who.text = "%s is getting into the car" % human.display_name
	_marker.show_at(_car.door_wait_point())
	_car.board(human)


func _on_occupant_changed(human: Human) -> void:
	_marker.clear()
	if human:
		_driver = human
		_select(_car)
	else:
		# the driver got out and is standing by the door: they are selected again
		var was := _driver
		_driver = null
		if _selected == _car:
			_select(was)


func _on_arrived(success: bool, who: Node3D) -> void:
	if who == _selected and success:
		_marker.clear()


func _select(node: Node3D) -> void:
	if _selected is Human:
		var previous := _selected as Human
		_clear_controllers(previous)
		if not previous.is_seated():
			_give_brain(previous)
	elif _selected == _car:
		_clear_controllers(_car)
	_selected = node
	if node is Human:
		var human := node as Human
		_clear_controllers(human)
		var controller := PlayerController.new()
		controller.camera = _camera.camera
		human.add_child(controller)
		_who.text = "%s · tap the ground to walk, tap the car to drive" % human.display_name
	elif node == _car:
		_car.add_child(CarController.new())
		var driver := _car.occupant.display_name if _car.occupant else ""
		_who.text = "%s is driving · tap the ground to drive there, tap the car to get out" % driver
	else:
		_who.text = HINT_NONE
	if node:
		_camera.target = node


func _give_brain(human: Human) -> void:
	var brain := WanderBrain.new()
	brain.radius = 9.0
	human.add_child(brain)


func _clear_controllers(node: Node) -> void:
	for child in node.get_children():
		if child is WanderBrain or child is PlayerController or child is CarController:
			node.remove_child(child)  # leaves now, so it can't cancel what comes next
			child.queue_free()
