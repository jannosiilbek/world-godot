class_name HandGrip
extends SkeletonModifier3D
## Closes both hands around a steering-wheel rim held at a quarter to three: turns each hand
## so the palm faces the rim's centre with the fingers pointing forward over the rim, then
## curls the fingers and thumb round it.
## Runs after the arm IK has put the wrists by the rim; `influence` fades it in and out.

const FINGERS := ["Finger1", "Finger2", "Finger3", "Finger4"]
const CURL := [deg_to_rad(55.0), deg_to_rad(75.0)]  ## base and tip joints
const THUMB_CURL := [deg_to_rad(25.0), deg_to_rad(35.0)]

var rim: Node3D  ## at the rim's centre; its -Y points away from the driver (wheel axis)

var _hands: Array[int] = []
var _palm_sign: Array[float] = []  ## makes (fingers x thumb side) point out of the palm


func _ready() -> void:
	influence = 0.0
	var skeleton := get_skeleton()
	for side in ["L", "R"]:
		var hand := skeleton.find_bone("Bip01 %s Hand" % side)
		_hands.append(hand)
		# In the rest (T) pose the palms face down: use that to fix the normal's sign.
		var frame := _frame_rest(skeleton, hand, side)
		var palm_world := skeleton.global_basis * frame[1]
		_palm_sign.append(-1.0 if palm_world.y > 0.0 else 1.0)


func _process_modification() -> void:
	if rim == null or influence <= 0.0:
		return
	var skeleton := get_skeleton()
	var to_world := skeleton.global_transform
	var axis := -rim.global_basis.y.normalized()  # away from the driver, along the column
	for i in 2:
		var side := "L" if i == 0 else "R"
		var hand := _hands[i]
		var world := to_world * skeleton.get_bone_global_pose(hand)
		var now := _frame(skeleton, hand, side, _palm_sign[i])
		# palm towards the rim's centre (in the wheel's plane), fingers round the rim
		var inward := rim.global_position - world.origin
		inward = (inward - axis * inward.dot(axis)).normalized()
		var want := Basis(axis, inward, axis.cross(inward))
		var have := Basis(now[0], now[1], now[0].cross(now[1]))
		world.basis = want * have.inverse() * world.basis
		skeleton.set_bone_global_pose(hand, to_world.affine_inverse() * world)
		for finger in FINGERS:
			_curl(skeleton, "Bip01 %s %s" % [side, finger], CURL)
		_curl(skeleton, "Bip01 %s Finger0" % side, THUMB_CURL)


## Bends a finger's joints about their own Z axis: the curl axis of a Rocketbox (3ds Max
## Biped) finger, as its motion capture of a closed hand shows, on both hands.
func _curl(skeleton: Skeleton3D, base: String, angles: Array) -> void:
	var bone := skeleton.find_bone(base)
	for angle: float in angles:
		if bone < 0:
			return
		var rotation := skeleton.get_bone_pose_rotation(bone) * Quaternion(Vector3.BACK, angle)
		skeleton.set_bone_pose_rotation(bone, rotation)
		var children := skeleton.get_bone_children(bone)
		bone = children[0] if children.size() > 0 else -1


## [direction of the fingers, out of the palm] in world space for the current pose.
func _frame(skeleton: Skeleton3D, hand: int, side: String, sign: float) -> Array[Vector3]:
	var at := func(name: String) -> Vector3:
		return (
			skeleton.global_transform
			* skeleton.get_bone_global_pose(skeleton.find_bone("Bip01 %s %s" % [side, name])).origin
		)
	var wrist: Vector3 = (skeleton.global_transform * skeleton.get_bone_global_pose(hand)).origin
	var fingers: Vector3 = (at.call("Finger2") as Vector3) - wrist
	var across: Vector3 = (at.call("Finger1") as Vector3) - (at.call("Finger4") as Vector3)
	var palm := (fingers.cross(across) * sign).normalized()
	fingers = (fingers - palm * fingers.dot(palm)).normalized()
	return [fingers, palm]


func _frame_rest(skeleton: Skeleton3D, hand: int, side: String) -> Array[Vector3]:
	var at := func(bone: int) -> Vector3: return skeleton.get_bone_global_rest(bone).origin
	var fingers: Vector3 = at.call(skeleton.find_bone("Bip01 %s Finger2" % side)) - at.call(hand)
	var across: Vector3 = (
		at.call(skeleton.find_bone("Bip01 %s Finger1" % side))
		- at.call(skeleton.find_bone("Bip01 %s Finger4" % side))
	)
	return [fingers.normalized(), fingers.cross(across).normalized()]
