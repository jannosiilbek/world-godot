class_name Car
extends VehicleBody3D
## A drivable car on Jolt vehicle physics: engine, brakes, steering and suspension per wheel.
## The body is the Khronos "Car Concept" glTF (CC-BY 4.0), whose doors, wheels and steering
## wheel are separate meshes; the wheels are wired to VehicleWheel3D nodes at load time.
##
## Drive it by hand (`drive(throttle, steer, brake)`) or let the autopilot take it to a point
## (`drive_to(point)`); `arrived` fires when it has stopped there.
##
## Nothing passes through anything: the driver's door is its own rigid body on a hinge, swung
## by a torque motor, so a person (capsule or limb) in its way stops it. Getting in and out is
## choreographed so the person waits clear of the door's swing while it moves.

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
const WHEEL_GROUND_MARGIN := 0.043  ## m, measured: wheels sat this deep without it

const DOOR_OPEN_ANGLE := -deg_to_rad(80.0)  ## about the hinge; negative swings outwards
const DOOR_MASS := 25.0
const DOOR_STIFFNESS := 500.0  ## N·m per rad of the door motor
const DOOR_DAMPING := 220.0  ## N·m per rad/s
const DOOR_MAX_TORQUE := 180.0  ## a person in the way is stronger than this
const DOOR_SETTLE := 0.04  ## rad from the goal counts as there

## Getting in, in the car's space (x left, y up, z forward). The person stands at WAIT while
## the door swings (outside its arc), steps to ENTRY and gets in through ENTRY_POSES; getting
## out runs them backwards. Each pose is where the hips go, yaw (turned outwards) and lean
## (towards the middle of the car) in degrees, where the feet go, and seconds to get there.
## The roof's edge over the opening is about 1.05 to 1.2 m high at x 0.75 to 0.95, the sill
## 0.25 m, so the head ducks in first and the hips follow. tools/audit_clipping.gd measures
## the whole path against the car's meshes.
const WAIT := Vector3(1.8, 0.0, -1.4)
const ENTRY := Vector3(1.65, 0.0, 0.0)
const SEAT_RECLINE := 16.0  ## degrees the driver leans back into the seat
const HIPS_ABOVE_ROOT := Vector3(0.0, 0.59, -0.06)  ## in the sitting clip, facing +z
const FEET_OUTSIDE := [Vector3(1.86, 0.06, 0.05), Vector3(1.8, 0.06, 0.28)]
const FEET_ON_SILL := [Vector3(1.4, 0.42, 0.25), Vector3(1.35, 0.42, 0.45)]
const FEET_IN := [Vector3(0.35, 0.3, 0.98), Vector3(0.1, 0.3, 0.98)]
const PEDALS := [Vector3(0.13, 0.24, 1.5), Vector3(-0.11, 0.24, 1.5)]
const ENTRY_POSES := [
	[Vector3(1.42, 0.45, 0.1), 70.0, 0.0, FEET_OUTSIDE, 0.9],  # sit down by the opening
	[Vector3(1.45, 0.4, 0.25), 50.0, 45.0, FEET_OUTSIDE, 0.6],  # duck the head in first
	[Vector3(1.22, 0.35, 0.32), 25.0, 45.0, FEET_ON_SILL, 0.8],  # onto the sill, legs up
	[Vector3(0.5, 0.3, 0.62), 0.0, 15.0, FEET_IN, 0.8],  # slide in, legs over the sill
	[Vector3(0.0, 0.31, 0.62), 0.0, 0.0, PEDALS, 0.7, SEAT_RECLINE],  # into the seat, lean back
]

var occupant: Human

var _throttle := 0.0
var _steer_input := 0.0
var _brake_input := 0.0
var _target: Variant = null  ## Vector3 while driving itself somewhere
var _reverse_until := 0.0
var _steering_wheel: Node3D
var _wheel_rest: Basis  ## the steering wheel as modelled, turned from there
var _door: RigidBody3D
var _door_hinge: HingeJoint3D
var _door_closed: Transform3D  ## the door body's closed transform, in the car's space
var _door_goal := 0.0
var _busy := false  ## someone is getting in or out
var _reach: Array[Node3D] = []  ## IK targets for the driver, see Human.sit_in
var _last_velocity := Vector3.ZERO
var _calipers: Array[Array] = []  ## [pad, wheel, pad in the wheel's unsteered frame] (front)

@onready var seat: Marker3D = $DriverSeat
@onready var _model_root: Node3D = $Model


func _ready() -> void:
	var model := _model_root.get_child(0) as Node3D
	_steering_wheel = model.find_child("InteriorSteeringCylinder", true, false) as Node3D
	_wheel_rest = _steering_wheel.basis
	for wheel_name: StringName in WHEELS:
		_build_wheel(model, wheel_name, WHEELS[wheel_name])
	_make_glass_see_through(model)
	_build_door(model.find_child("BodyDoorLColor1", true, false) as Node3D)
	_build_reach_targets()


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


## Turns the door mesh (whose origin is the hinge, with the hinge along its local Z) into a
## rigid body. Closed, it is frozen to the car; open, it hangs on a HingeJoint3D.
func _build_door(mesh: Node3D) -> void:
	_door = RigidBody3D.new()
	_door.name = "Door"
	_door.mass = DOOR_MASS
	_door.collision_layer = 8
	_door.collision_mask = 1 | 2 | 16  # world, people, limbs
	_door.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	_door.freeze = true
	_door.can_sleep = false
	add_child(_door)
	var hinge := mesh.global_transform.orthonormalized()
	_door.global_transform = hinge
	_door_closed = _door.transform
	mesh.reparent(_door, true)
	# collision follows the door's real shape: one convex hull per part (panel, trim, window,
	# mirror), so it touches exactly what you see
	for part: MeshInstance3D in (
		[mesh as MeshInstance3D] + mesh.find_children("*", "MeshInstance3D")
	):
		var to_body := hinge.affine_inverse() * part.global_transform
		var hull := ConvexPolygonShape3D.new()
		hull.points = to_body * part.mesh.create_convex_shape(true, true).points
		var shape := CollisionShape3D.new()
		shape.shape = hull
		_door.add_child(shape)
	add_collision_exception_with(_door)


func _build_reach_targets() -> void:
	var names := ["FootL", "FootR", "HandL", "HandR", "KneePole", "ElbowPoleL", "ElbowPoleR"]
	var places := [
		PEDALS[0],
		PEDALS[1],
		Vector3.ZERO,
		Vector3.ZERO,
		Vector3(0, 0.6, 1.8),
		Vector3(0.8, 0.1, 0.7),
		Vector3(-0.8, 0.1, 0.7)
	]
	for i in names.size():
		var marker := Marker3D.new()
		marker.name = names[i]
		add_child(marker)
		marker.position = places[i]
		_reach.append(marker)
	# hands on the rim at a quarter to three, just outside it, turning with the wheel
	var rim := _model_root.get_child(0).find_child("InteriorSteeringWheel02", true, false)
	var to_car := global_transform.affine_inverse()  # measure in the car's space, not the world's
	var ring_box: AABB = (
		to_car * (rim as MeshInstance3D).global_transform * (rim as MeshInstance3D).get_aabb()
	)
	var rim_middle := to_global(ring_box.get_center())
	var across := global_basis.x * (ring_box.size.x * 0.5 - 0.01)  # the rim runs through the fist
	for i in 2:
		var hand := _reach[2 + i]
		# the hand bone is the wrist: keep it a palm's length behind the rim, on the driver's side
		var behind := _steering_wheel.global_basis.y.normalized() * 0.08
		hand.global_position = rim_middle + (across if i == 0 else -across) + behind
		hand.reparent(_steering_wheel, true)
	var rim_center := Marker3D.new()
	rim_center.name = "RimCenter"
	add_child(rim_center)
	rim_center.global_position = rim_middle
	rim_center.reparent(_steering_wheel, true)
	_reach.append(rim_center)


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


## Where someone getting in walks to first, in world space.
func door_wait_point() -> Vector3:
	return to_global(WAIT)


## Swings the door and waits until it is there; false if it was blocked for `patience` seconds.
func swing_door(open: bool, patience := 6.0) -> bool:
	_door_goal = DOOR_OPEN_ANGLE if open else 0.0
	if _door.freeze:
		_door.freeze = false
		_door_hinge = HingeJoint3D.new()
		_door_hinge.name = "DoorHinge"
		add_child(_door_hinge)
		_door_hinge.global_transform = _door.global_transform
		_door_hinge.set_flag(HingeJoint3D.FLAG_USE_LIMIT, true)
		# the joint measures the angle the other way round from door_angle()
		_door_hinge.set_param(HingeJoint3D.PARAM_LIMIT_LOWER, -0.02)
		_door_hinge.set_param(HingeJoint3D.PARAM_LIMIT_UPPER, -DOOR_OPEN_ANGLE + 0.05)
		_door_hinge.node_a = _door_hinge.get_path_to(self)
		_door_hinge.node_b = _door_hinge.get_path_to(_door)
	var waited := 0.0
	while absf(door_angle() - _door_goal) > DOOR_SETTLE:
		await get_tree().physics_frame
		waited += get_physics_process_delta_time()
		if waited > patience:
			return false
	if not open:
		_latch_door()
	return true


## Closes the door, waiting for whoever is in the way to move.
func _close_door() -> void:
	while not await swing_door(false, 2.0):
		await get_tree().create_timer(0.5).timeout


## The door's angle about its hinge, 0 closed, DOOR_OPEN_ANGLE fully open.
func door_angle() -> float:
	var now := transform.affine_inverse() * _door.global_transform
	var turn := _door_closed.basis.inverse() * now.basis
	return turn.get_euler().z


func _door_speed() -> float:
	return (_door.angular_velocity - angular_velocity).dot(_door.global_basis.z)


## Closed: lock the door to the body (frozen, no joint), so it rides along without flapping.
func _latch_door() -> void:
	_door.freeze = true
	_door.global_transform = global_transform * _door_closed
	if _door_hinge:
		_door_hinge.queue_free()
		_door_hinge = null


## Torque motor: springs the door towards its goal angle, limited so anything in the way wins.
func _drive_door() -> void:
	if _door.freeze:
		# A frozen rigid body does not follow its moving parent by itself: carry it along.
		_door.global_transform = global_transform * _door_closed
		return
	var error := _door_goal - door_angle()
	var torque := clampf(
		DOOR_STIFFNESS * error - DOOR_DAMPING * _door_speed(), -DOOR_MAX_TORQUE, DOOR_MAX_TORQUE
	)
	_door.apply_torque(_door.global_basis.z.normalized() * torque)


## Walks `human` round to the driver's door, opens it, and gets them in and sitting at the wheel.
func board(human: Human) -> void:
	if occupant or _busy:
		return
	_busy = true
	for point in _path_to(human.global_position, WAIT):
		human.go_to(point)
		var ok: bool = await human.arrived
		if not ok:
			_busy = false
			return
	if not await swing_door(true):
		await _close_door()  # someone was in the way: try again later
		_busy = false
		return
	human.go_to(to_global(ENTRY))
	if not await human.arrived:
		await _close_door()
		_busy = false
		return
	occupant = human
	_set_feet(FEET_OUTSIDE)
	human.sit_in(seat, _reach)
	for pose: Array in ENTRY_POSES:
		await _move_driver(human, pose)
	human.hold_wheel(true)
	await _close_door()
	_busy = false
	occupant_changed.emit(human)


## Stops the car, lets the driver out, walks them clear of the door and closes it.
func leave() -> Human:
	var human := occupant
	if human == null or _busy:
		return null
	_get_out(human)
	return human


func _get_out(human: Human) -> void:
	_busy = true
	park()
	while linear_velocity.length() > 0.3:
		await get_tree().physics_frame
	while not await swing_door(true, 2.0):  # wait for whoever is outside to move
		await get_tree().create_timer(0.5).timeout
	while _someone_near(to_global(ENTRY), human):  # and room to stand up there
		await get_tree().create_timer(0.3).timeout
	human.hold_wheel(false)
	await get_tree().create_timer(0.5).timeout
	for i in range(ENTRY_POSES.size() - 2, -1, -1):  # from the seat back out to the sill
		await _move_driver(human, ENTRY_POSES[i])
	# shuffle out to ENTRY still facing out, then stand up facing that way
	var out_yaw := deg_to_rad(ENTRY_POSES[0][1])
	var turn := Basis(Vector3.UP, out_yaw)
	await human.move_in_seat(_in_seat(ENTRY + turn * HIPS_ABOVE_ROOT, out_yaw, 0.0), 0.6).finished
	occupant = null
	var facing := global_basis * (turn * Vector3.BACK)
	human.stand_up(get_parent(), to_global(ENTRY), atan2(-facing.x, -facing.z))
	occupant_changed.emit(null)
	human.go_to(to_global(WAIT))
	await human.arrived
	await _close_door()
	_busy = false


func _someone_near(point: Vector3, besides: Human) -> bool:
	for other: Human in get_tree().get_nodes_in_group(&"humans"):
		if other != besides and other.global_position.distance_to(point) < 0.9:
			return true
	return false


## Moves the seated person and their feet to `pose` (see ENTRY_POSES) together.
func _move_driver(human: Human, pose: Array) -> void:
	var time: float = pose[4]
	_tween_feet(pose[3], time)
	var recline: float = pose[5] if pose.size() > 5 else 0.0
	var place := _in_seat(pose[0], deg_to_rad(pose[1]), deg_to_rad(pose[2]), deg_to_rad(recline))
	await human.move_in_seat(place, time).finished


## A place for the person in the seat's space, from where the hips go (car space), the yaw
## the lean towards the middle of the car and how far they lean back.
func _in_seat(hips: Vector3, yaw: float, lean: float, recline := 0.0) -> Transform3D:
	var turn := Basis(Vector3.BACK, lean) * Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, -recline)
	var car_space := Transform3D(turn * seat.transform.basis, hips - turn * HIPS_ABOVE_ROOT)
	return seat.transform.affine_inverse() * car_space


func _set_feet(places: Array) -> void:
	for i in 2:
		_reach[i].position = places[i]


func _tween_feet(places: Array, time: float) -> void:
	var tween := create_tween().set_parallel().set_trans(Tween.TRANS_SINE)
	for i in 2:
		tween.tween_property(_reach[i], "position", places[i], time)


## Waypoints around the car to `goal` (car space), so nobody walks into the bodywork.
func _path_to(from: Vector3, goal: Vector3) -> Array[Vector3]:
	var local := global_transform.affine_inverse() * from
	var points: Array[Vector3] = []
	if local.x < goal.x - 0.4:  # not already on the door side
		var end_z := 3.3 if local.z > 0.0 else -3.2  # go round the nearer end
		if absf(local.z) < absf(end_z) + 0.3:
			points.append(
				to_global(Vector3(signf(local.x) * 1.9 if local.x < -0.5 else local.x, 0, end_z))
			)
		points.append(to_global(Vector3(goal.x, 0, end_z)))
	points.append(to_global(goal))
	return points


## Turns the steering wheel about its column, from its modelled pose: up to ±53°, so the
## hands stay on the rim.
func _turn_steering_wheel() -> void:
	_steering_wheel.basis = _wheel_rest * Basis(Vector3.UP, -steering * 2.2)


func _process(_delta: float) -> void:
	_turn_steering_wheel()
	for caliper in _calipers:
		var wheel := caliper[1] as VehicleWheel3D
		var knuckle := Transform3D(Basis(Vector3.UP, steering), to_local(wheel.global_position))
		(caliper[0] as Node3D).global_transform = global_transform * knuckle * caliper[2]


func _physics_process(delta: float) -> void:
	_drive_door()
	_hit_people()
	if not occupant or _busy:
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
	_turn_steering_wheel()


## Someone the car runs into is knocked down (or, slowly, pushed aside). A person's walking
## capsule is kinematic and stops the car dead for that step, so the car gets back what a
## 75 kg body would really have taken from it.
func _hit_people() -> void:
	for body in get_colliding_bodies():
		var human := body as Human
		if human == null or human.is_seated() or human.is_down():
			continue
		var speed := (_last_velocity - human.velocity).length()
		if speed > 1.5:
			human.knock_down(_last_velocity * 0.9 + Vector3.UP * speed * 0.15)
			linear_velocity = _last_velocity * (mass / (mass + 75.0))
		else:
			human.shove(_last_velocity)
	_last_velocity = linear_velocity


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
## How far the tyre reaches below the axle (the car's X axis through `center`), measured on
## the vertices straight under it: the contact patch, not caliper or rim bits sticking out.
func _tyre_radius(group: Node3D, inv: Transform3D, center: Vector3) -> float:
	var radius := 0.0
	for mesh: MeshInstance3D in group.find_children("*", "MeshInstance3D", true, false):
		var to_car := inv * mesh.global_transform
		var vertices: PackedVector3Array = mesh.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		for v in vertices:
			var p := to_car * v - center
			if absf(p.z) < 0.04:
				radius = maxf(radius, -p.y)
	return radius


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
	# The tyre's real radius, plus the margin Jolt keeps between a wheel cast and the ground:
	# without it the wheels sit that much into the road.
	wheel.wheel_radius = _tyre_radius(group, inv, box.get_center()) + WHEEL_GROUND_MARGIN
	wheel.wheel_rest_length = 0.12
	wheel.suspension_travel = 0.1
	wheel.suspension_stiffness = 80.0
	wheel.damping_compression = 0.5
	wheel.damping_relaxation = 0.7
	wheel.wheel_friction_slip = 2.8
	wheel.wheel_roll_influence = 0.05
	wheel.use_as_steering = steer
	wheel.use_as_traction = not steer
	add_child(wheel)
	for pad: Node3D in group.find_children("*BrakePad*", "Node3D", true, false):
		pad.reparent(model, true)
		if steer:  # the caliper turns with the wheel (but doesn't spin), or it cuts the rim
			var unsteered := Transform3D(Basis(), wheel.position)
			_calipers.append(
				[pad, wheel, unsteered.affine_inverse() * (inv * pad.global_transform)]
			)
	group.reparent(wheel, true)
	# The model ships with its front wheels turned (yaw, roll); keep only the spin about the axle.
	var spin := group.basis.get_euler().x
	group.basis = Basis(Vector3.RIGHT, spin).scaled(group.basis.get_scale())
