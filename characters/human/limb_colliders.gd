class_name LimbColliders
extends Node
## Solid limbs for a person: one kinematic capsule per body part (head, torso, upper and lower
## arms and legs, hands) that follows the animated skeleton every physics step.
##
## They are AnimatableBody3D, so the animation pushes balls and crates out of the way and a
## door swinging into an arm or a leg is stopped by it, instead of the two passing through.
## The person's own CharacterBody3D capsule still does the walking and standing.

const LAYER := 16  ## physics layer 5, "limbs"
const MASK := 1 | 8  ## world items and car doors

## [from bone, to bone (or "" for a ball at the bone), radius in metres, offset along the bone]
const PARTS: Array[Array] = [
	["Bip01 Spine", "Bip01 Neck", 0.15, 0.0],
	["Bip01 Head", "", 0.11, 0.1],
	["Bip01 L UpperArm", "Bip01 L Forearm", 0.055, 0.0],
	["Bip01 L Forearm", "Bip01 L Hand", 0.045, 0.0],
	["Bip01 L Hand", "", 0.05, 0.07],
	["Bip01 R UpperArm", "Bip01 R Forearm", 0.055, 0.0],
	["Bip01 R Forearm", "Bip01 R Hand", 0.045, 0.0],
	["Bip01 R Hand", "", 0.05, 0.07],
	["Bip01 L Thigh", "Bip01 L Calf", 0.08, 0.0],
	["Bip01 L Calf", "Bip01 L Foot", 0.06, 0.0],
	["Bip01 R Thigh", "Bip01 R Calf", 0.08, 0.0],
	["Bip01 R Calf", "Bip01 R Foot", 0.06, 0.0],
]

var bodies: Array[AnimatableBody3D] = []

var _skeleton: Skeleton3D
var _bones: Array[Vector2i] = []  ## (from, to) bone indices per body; to = -1 for a ball
var _offsets: Array[float] = []
var _final := {}  ## bone -> world position in the final pose (after IK), see _cache_pose


## Builds the bodies for `skeleton`; they live in the world, not under the skeleton.
func build(skeleton: Skeleton3D) -> void:
	_skeleton = skeleton
	for part in PARTS:
		var from := skeleton.find_bone(part[0])
		var to := skeleton.find_bone(part[1]) if part[1] != "" else -1
		if from < 0:
			continue
		var body := AnimatableBody3D.new()
		body.name = String(part[0]).trim_prefix("Bip01 ").replace(" ", "")
		body.top_level = true
		body.sync_to_physics = true
		body.collision_layer = LAYER
		body.collision_mask = MASK
		var shape := CollisionShape3D.new()
		var radius: float = part[2]
		if to < 0:
			var sphere := SphereShape3D.new()
			sphere.radius = radius
			shape.shape = sphere
		else:
			var capsule := CapsuleShape3D.new()
			capsule.radius = radius
			capsule.height = maxf(_length(from, to), radius * 2.0)  # ends at the joints
			shape.shape = capsule
		body.add_child(shape)
		add_child(body)
		bodies.append(body)
		_bones.append(Vector2i(from, to))
		_offsets.append(part[3])
	# Bone poses read outside the skeleton update are the animation's, before IK and other
	# modifiers; the final pose (what you see) is only readable when this signal fires.
	skeleton.skeleton_updated.connect(_cache_pose)
	follow()


## Moves every body onto its bone. Called each physics step by the person.
func follow() -> void:
	for i in bodies.size():
		var from := _bone_position(_bones[i].x)
		var place := Transform3D()
		if _bones[i].y < 0:
			var parent := _bone_position(_skeleton.get_bone_parent(_bones[i].x))
			place.origin = from + (from - parent).normalized() * _offsets[i]
		else:
			var to := _bone_position(_bones[i].y)
			var axis := (to - from).normalized()
			# capsules are along +Y
			var side := axis.cross(Vector3.FORWARD)
			if side.length() < 0.1:
				side = axis.cross(Vector3.RIGHT)
			var basis := Basis(side.normalized(), axis, side.normalized().cross(axis))
			place = Transform3D(basis, (from + to) * 0.5)
		bodies[i].global_transform = place


## Adds or removes a collision exception between every limb and `body`.
func ignore(body: PhysicsBody3D, yes := true) -> void:
	for limb in bodies:
		if yes:
			limb.add_collision_exception_with(body)
		else:
			limb.remove_collision_exception_with(body)


func _cache_pose() -> void:
	for pair in _bones:
		for bone in [pair.x, pair.y, _skeleton.get_bone_parent(pair.x)]:
			if bone >= 0:
				_final[bone] = _skeleton.get_bone_global_pose(bone).origin


## World position of a bone in the final pose, carried along with the skeleton since then.
func _bone_position(bone: int) -> Vector3:
	var local: Vector3 = _final.get(bone, _skeleton.get_bone_global_pose(bone).origin)
	return _skeleton.global_transform * local


func _length(from: int, to: int) -> float:
	return _bone_position(from).distance_to(_bone_position(to))
