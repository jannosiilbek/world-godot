class_name Car
extends VehicleBody3D
## A drivable car on Jolt vehicle physics: engine, brakes, steering and suspension per wheel.
## The body is the Khronos "Car Concept" glTF (CC-BY 4.0), whose doors, wheels and steering
## wheel are separate meshes; the wheels are wired to VehicleWheel3D nodes at load time.
##
## Drive it by hand (`drive(throttle, steer, brake)`) or let the autopilot take it to a point
## (`drive_to(point)`); `arrived` fires when it has stopped there.

signal arrived(success: bool)
signal occupant_changed(human: Human)

## Wheel node in the model -> whether it steers (front) or drives (rear).
const WHEELS := {
	&"WheelFrontL": true,
	&"WheelFrontR": true,
	&"WheelRearL": false,
	&"WheelRearR": false,
}
const MAX_ENGINE_FORCE := 2600.0  ## N at full throttle
const MAX_BRAKE := 60.0
const MAX_STEER := 0.42  ## rad at the front wheels (more and the tyre leaves the wheel arch)
const STEER_SPEED := 1.6  ## rad/s, how fast the wheels turn
const CRUISE_SPEED := 7.0  ## m/s when driving itself
const ARRIVE_RADIUS := 1.2
const DOOR_OPEN_ANGLE := -deg_to_rad(68.0)  ## negative swings the left door outwards

var occupant: Human

var _throttle := 0.0
var _steer_input := 0.0
var _brake_input := 0.0
var _target: Variant = null  ## Vector3 while driving itself somewhere
var _reverse_until := 0.0
var _door: Node3D
var _steering_wheel: Node3D

@onready var seat: Marker3D = $DriverSeat
@onready var door_spot: Marker3D = $DoorSpot
@onready var _model_root: Node3D = $Model


func _ready() -> void:
	var model := _model_root.get_child(0) as Node3D
	_door = model.find_child("BodyDoorLColor1", true, false) as Node3D
	_steering_wheel = model.find_child("InteriorSteeringCylinder", true, false) as Node3D
	for wheel_name: StringName in WHEELS:
		_build_wheel(model, wheel_name, WHEELS[wheel_name])
	_make_glass_see_through(model)


## The model's glass uses KHR_materials_transmission, which Godot imports as opaque.
## Tinted alpha glass lets you see the driver.
func _make_glass_see_through(model: Node3D) -> void:
	var glass: StandardMaterial3D
	for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		for i in mesh.mesh.get_surface_count():
			var material := mesh.mesh.surface_get_material(i) as BaseMaterial3D
			if material == null or material.resource_name != "Glass":
				continue
			if glass == null:
				glass = StandardMaterial3D.new()
				glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				glass.albedo_color = Color(0.06, 0.08, 0.09, 0.35)
				glass.roughness = 0.05
				glass.metallic_specular = 1.0
				glass.cull_mode = BaseMaterial3D.CULL_DISABLED
			mesh.set_surface_override_material(i, glass)


## Manual driving: throttle -1..1 (negative = reverse), steer -1..1 (positive = left), brake 0..1.
func drive(throttle: float, steer: float, brake_amount := 0.0) -> void:
	_target = null
	_throttle = clampf(throttle, -1.0, 1.0)
	_steer_input = clampf(steer, -1.0, 1.0)
	_brake_input = clampf(brake_amount, 0.0, 1.0)


## Drive itself to a point on the ground and stop there.
func drive_to(point: Vector3) -> void:
	if _target != null:
		arrived.emit(false)
	_target = point
	_reverse_until = 0.0


func park() -> void:
	if _target != null:
		_target = null
		arrived.emit(false)
	_throttle = 0.0
	_steer_input = 0.0
	_brake_input = 1.0


func is_occupied() -> bool:
	return occupant != null


func set_door_open(open: bool) -> Tween:
	var tween := create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tween.tween_property(_door, "rotation:z", DOOR_OPEN_ANGLE if open else 0.0, 0.6)
	return tween


## Walks `human` to the driver's door, opens it, sits them at the wheel and closes it.
func board(human: Human) -> void:
	if occupant:
		return
	for point in _path_to_door(human.global_position):
		human.go_to(point)
		var ok: bool = await human.arrived
		if not ok or occupant:
			return
	await set_door_open(true).finished
	occupant = human
	human.sit_in(seat)
	await get_tree().create_timer(Human.SIT_BLEND_TIME).timeout
	set_door_open(false)
	occupant_changed.emit(human)


## Waypoints around the car to the driver's door, so nobody walks into the bodywork.
func _path_to_door(from: Vector3) -> Array[Vector3]:
	var local := global_transform.affine_inverse() * from
	var door_local := door_spot.position
	var points: Array[Vector3] = []
	if local.x < door_local.x - 0.4:  # not already on the door side
		var end_z := 3.3 if local.z > 0.0 else -3.2  # go round the nearer end
		if absf(local.z) < absf(end_z) + 0.3:
			points.append(
				to_global(Vector3(signf(local.x) * 1.9 if local.x < -0.5 else local.x, 0, end_z))
			)
		points.append(to_global(Vector3(door_local.x, 0, end_z)))
	points.append(door_spot.global_position)
	return points


## Stops the car, lets the driver out by the door, and returns them.
func leave() -> Human:
	var human := occupant
	if human == null:
		return null
	park()
	occupant = null
	set_door_open(true)
	human.stand_up(get_parent(), door_spot.global_position, global_rotation.y)
	get_tree().create_timer(1.2).timeout.connect(set_door_open.bind(false))
	occupant_changed.emit(null)
	return human


func _physics_process(delta: float) -> void:
	if not occupant:
		engine_force = 0.0
		brake = MAX_BRAKE * 0.5
		steering = move_toward(steering, 0.0, STEER_SPEED * delta)
		return
	if _target != null:
		_autopilot(delta)
	var forward_speed := linear_velocity.dot(global_basis.z)
	# brake when asked, or when the throttle opposes the current direction of travel
	var against := (
		_throttle != 0.0 and signf(_throttle) != signf(forward_speed) and absf(forward_speed) > 0.5
	)
	engine_force = 0.0 if against else _throttle * MAX_ENGINE_FORCE
	brake = MAX_BRAKE * maxf(_brake_input, 1.0 if against else 0.0)
	steering = move_toward(steering, _steer_input * MAX_STEER, STEER_SPEED * delta)
	if _steering_wheel:
		_steering_wheel.rotation.y = -steering * 6.0


## Pure-pursuit style: steer towards the target, ease off for sharp turns and near the end,
## reverse out first when the target is behind and close.
func _autopilot(_delta: float) -> void:
	var local := global_transform.affine_inverse() * (_target as Vector3)
	local.y = 0.0
	var distance := local.length()
	var speed := linear_velocity.dot(global_basis.z)
	if distance < ARRIVE_RADIUS:
		_target = null
		_throttle = 0.0
		_steer_input = 0.0
		_brake_input = 1.0
		if absf(speed) < 0.3:
			arrived.emit(true)
		else:
			_finish_stop.call_deferred()
		return
	var angle := atan2(local.x, local.z)  # 0 = straight ahead, +left
	var now := Time.get_ticks_msec() / 1000.0
	if absf(angle) > 2.2 and distance < 8.0 and _reverse_until == 0.0:
		_reverse_until = now + 2.5
	if now < _reverse_until:
		_throttle = -0.5
		_steer_input = -signf(angle)
		_brake_input = 0.0
		return
	_reverse_until = 0.0
	_steer_input = clampf(angle / MAX_STEER, -1.0, 1.0)
	var wanted := minf(CRUISE_SPEED, distance * 0.8) * clampf(1.2 - absf(angle), 0.35, 1.0)
	if speed < wanted:
		_throttle = clampf((wanted - speed) * 0.6, 0.15, 1.0)
		_brake_input = 0.0
	else:
		_throttle = 0.0
		_brake_input = clampf((speed - wanted) * 0.25, 0.0, 0.6)


func _finish_stop() -> void:
	while absf(linear_velocity.length()) > 0.3 and _target == null:
		await get_tree().physics_frame
	if _target == null:
		arrived.emit(true)


## Puts a VehicleWheel3D at the centre of a wheel and moves the tyre, rim and brake disc under
## it, so they spin and steer with the simulated wheel. Brake pads stay with the body.
func _build_wheel(model: Node3D, wheel_name: StringName, steer: bool) -> void:
	var group := model.find_child(wheel_name, true, false) as Node3D
	if group == null:
		push_error("car model has no " + wheel_name)
		return
	var inv := global_transform.affine_inverse()
	var box := AABB()
	var first := true
	for mesh: MeshInstance3D in group.find_children("*", "MeshInstance3D", true, false):
		if mesh.name.contains("BrakePad"):
			continue
		var b: AABB = inv * mesh.global_transform * mesh.get_aabb()
		box = b if first else box.merge(b)
		first = false
	if group is MeshInstance3D:
		box = box.merge(inv * group.global_transform * (group as MeshInstance3D).get_aabb())
	var wheel := VehicleWheel3D.new()
	wheel.name = wheel_name
	wheel.position = box.get_center()
	wheel.wheel_radius = box.get_center().y  # the model stands on its tyres at y = 0
	wheel.wheel_rest_length = 0.12
	wheel.suspension_travel = 0.18
	wheel.suspension_stiffness = 45.0
	wheel.damping_compression = 0.5
	wheel.damping_relaxation = 0.7
	wheel.wheel_friction_slip = 2.8
	wheel.wheel_roll_influence = 0.15
	wheel.use_as_steering = steer
	wheel.use_as_traction = not steer
	add_child(wheel)
	for pad: Node3D in group.find_children("*BrakePad*", "Node3D", true, false):
		pad.reparent(model, true)
	group.reparent(wheel, true)
	# The model ships with its front wheels turned (yaw, roll); keep only the spin about the axle.
	var spin := group.basis.get_euler().x
	group.basis = Basis(Vector3.RIGHT, spin).scaled(group.basis.get_scale())
