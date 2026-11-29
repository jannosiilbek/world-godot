class_name Ragdoll
extends SkeletonModifier3D
## A ragdoll for a Rocketbox person, built in metres from the current pose when it starts:
## one rigid body per body part (hips, chest, head, upper and lower arms and legs) joined
## like a body (cone-twist at hips, shoulders and neck, hinges at knees and elbows).
##
## While `influence` is 1 the bodies drive the skeleton, so the person falls, tumbles and
## lands under Jolt physics. Godot's own PhysicalBone3D can't be used here: the Rocketbox
## skeleton is in centimetres under a 0.01 scale, which physics bodies don't support.

const LAYER := 128  ## physics layer 8, "ragdolls"
const MASK := 1 | 4 | 8 | 32 | 64  ## world, cars, doors, steps, walk surfaces
const MASS := 75.0  ## kg, shared out by PARTS

## [bone, bone it reaches to (or "" for a ball), radius m, share of mass, parent part index,
##  joint: "cone" (swing degrees, twist degrees) or "hinge" (min degrees, max degrees)]
const PARTS: Array[Array] = [
	["Bip01 Pelvis", "Bip01 Spine1", 0.14, 0.18, -1, "", 0.0, 0.0],
	["Bip01 Spine1", "Bip01 Neck", 0.15, 0.24, 0, "cone", 30.0, 25.0],
	["Bip01 Head", "", 0.11, 0.08, 1, "cone", 45.0, 50.0],
	["Bip01 L UpperArm", "Bip01 L Forearm", 0.055, 0.03, 1, "cone", 80.0, 40.0],
	["Bip01 L Forearm", "Bip01 L Finger2", 0.045, 0.025, 3, "hinge", 0.0, 140.0],
	["Bip01 R UpperArm", "Bip01 R Forearm", 0.055, 0.03, 1, "cone", 80.0, 40.0],
	["Bip01 R Forearm", "Bip01 R Finger2", 0.045, 0.025, 5, "hinge", 0.0, 140.0],
	["Bip01 L Thigh", "Bip01 L Calf", 0.08, 0.1, 0, "cone", 70.0, 30.0],
	["Bip01 L Calf", "Bip01 L Foot", 0.06, 0.07, 7, "hinge", 0.0, 140.0],
	["Bip01 R Thigh", "Bip01 R Calf", 0.08, 0.1, 0, "cone", 70.0, 30.0],
	["Bip01 R Calf", "Bip01 R Foot", 0.06, 0.07, 9, "hinge", 0.0, 140.0],
]

var bodies: Array[RigidBody3D] = []

var _bones: Array[int] = []
var _offsets: Array[Transform3D] = []  ## bone's world transform in its body's space
var _joints: Array[Joint3D] = []


func _ready() -> void:
	influence = 0.0


func is_falling() -> bool:
	return not bodies.is_empty()


## Builds the bodies on the current (visible) pose and lets them go with `velocity`.
func start(velocity: Vector3, spin := Vector3.ZERO) -> void:
	if is_falling():
		return
	var skeleton := get_skeleton()
	for part in PARTS:
		var bone := skeleton.find_bone(part[0])
		var from := _world(bone)
		var to: Vector3
		if part[1] == "":  # the head: a ball reaching on along the neck
			var neck := _world(skeleton.get_bone_parent(bone)).origin
			to = from.origin + (from.origin - neck).normalized() * 0.2
		else:
			to = _world(skeleton.find_bone(part[1])).origin
		var body := _make_body(from.origin, to, part[2], MASS * float(part[3]))
		body.name = String(part[0]).trim_prefix("Bip01 ").replace(" ", "")
		bodies.append(body)
		_bones.append(bone)
		_offsets.append(body.global_transform.affine_inverse() * from)
		body.linear_velocity = velocity
		body.angular_velocity = spin
		if part[4] >= 0:
			_join(bodies[part[4]], body, from.origin, part)
	for a in bodies:  # parts don't collide with each other
		for b in bodies:
			if a != b:
				a.add_collision_exception_with(b)
	influence = 1.0


## Removes the bodies; the animation takes over again.
func stop() -> void:
	for joint in _joints:
		joint.queue_free()
	for body in bodies:
		body.queue_free()
	_joints.clear()
	bodies.clear()
	_bones.clear()
	_offsets.clear()
	influence = 0.0


## Where the hips are, on the ground, and which way the body lies (for getting up).
func hips() -> Transform3D:
	return bodies[0].global_transform if is_falling() else Transform3D()


func is_resting() -> bool:
	for body in bodies:
		if body.linear_velocity.length() > 0.15:
			return false
	return true


func _process_modification() -> void:
	if not is_falling():
		return
	var skeleton := get_skeleton()
	var to_skeleton := skeleton.global_transform.affine_inverse()
	for i in bodies.size():  # PARTS run parent before child, so children land on parents
		var world := bodies[i].global_transform * _offsets[i]
		skeleton.set_bone_global_pose(_bones[i], to_skeleton * world)


func _world(bone: int) -> Transform3D:
	var skeleton := get_skeleton()
	return skeleton.global_transform * skeleton.get_bone_global_pose(bone)


func _make_body(from: Vector3, to: Vector3, radius: float, mass: float) -> RigidBody3D:
	var body := RigidBody3D.new()
	body.top_level = true
	body.mass = mass
	body.collision_layer = LAYER
	body.collision_mask = MASK
	body.linear_damp = 0.1
	body.angular_damp = 0.8
	body.continuous_cd = true
	var axis := (to - from).normalized()
	var side := axis.cross(Vector3.FORWARD)
	if side.length() < 0.1:
		side = axis.cross(Vector3.RIGHT)
	side = side.normalized()
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = radius
	capsule.height = maxf(from.distance_to(to), radius * 2.0)
	shape.shape = capsule
	body.add_child(shape)
	add_child(body)
	body.global_transform = Transform3D(Basis(side, axis, side.cross(axis)), (from + to) * 0.5)
	return body


func _join(parent: RigidBody3D, child: RigidBody3D, at: Vector3, part: Array) -> void:
	var joint: Joint3D
	var axis := (child.global_position - at).normalized()
	if part[5] == "hinge":
		var hinge := HingeJoint3D.new()
		hinge.set_flag(HingeJoint3D.FLAG_USE_LIMIT, true)
		hinge.set_param(HingeJoint3D.PARAM_LIMIT_LOWER, deg_to_rad(-float(part[7])))
		hinge.set_param(HingeJoint3D.PARAM_LIMIT_UPPER, deg_to_rad(float(part[6])))
		joint = hinge
		# hinge about the body's sideways axis
		var side := child.global_basis.x
		add_child(joint)
		joint.global_transform = Transform3D(
			Basis(side.cross(axis), axis, side).orthonormalized(), at
		)
	else:
		var cone := ConeTwistJoint3D.new()
		cone.set_param(ConeTwistJoint3D.PARAM_SWING_SPAN, deg_to_rad(float(part[6])))
		cone.set_param(ConeTwistJoint3D.PARAM_TWIST_SPAN, deg_to_rad(float(part[7])))
		joint = cone
		# the cone opens along +X of the joint: point it down the child bone
		add_child(joint)
		var up := axis.cross(Vector3.FORWARD)
		if up.length() < 0.1:
			up = axis.cross(Vector3.RIGHT)
		joint.global_transform = Transform3D(
			Basis(axis, up.normalized(), axis.cross(up.normalized())).orthonormalized(), at
		)
	joint.node_a = joint.get_path_to(parent)
	joint.node_b = joint.get_path_to(child)
	_joints.append(joint)
