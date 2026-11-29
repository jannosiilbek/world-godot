class_name FootPlacer
extends SkeletonModifier3D
## Keeps feet on the real ground instead of floating above or sinking into it.
##
## The walking capsule glides up stairs on a smooth ramp, so the animation's feet would hover
## over a step or cut into the next one. Each frame this casts a ray under each animated foot
## against the true surfaces (ground, steps, items; not the ramp), moves that foot's IK target
## by the difference, and drops the hips when a foot has to reach down. A TwoBoneIK3D after
## this modifier bends the legs to the targets.

const RAY_MASK := 1 | 32  ## ground and items, step surfaces
const MAX_STEP := 0.35  ## m a foot is moved at most
const SMOOTH := 0.3  ## how fast the hip drop follows, per frame

var human: Human
var targets: Array[Node3D] = []  ## left, right foot IK targets (top-level nodes)

var _feet: Array[int] = []
var _pelvis := -1
var _drop := 0.0


func _ready() -> void:
	var skeleton := get_skeleton()
	_feet = [skeleton.find_bone("Bip01 L Foot"), skeleton.find_bone("Bip01 R Foot")]
	_pelvis = skeleton.find_bone("Bip01 Pelvis")


func _process_modification() -> void:
	var skeleton := get_skeleton()
	if skeleton == null or human == null or targets.size() != 2:
		return
	var planting := not human.is_seated() and human.is_on_floor()
	var lowest := 0.0
	for i in 2:
		var foot := skeleton.global_transform * skeleton.get_bone_global_pose(_feet[i]).origin
		var lift := _ground_under(foot) - human.global_position.y if planting else 0.0
		lift = clampf(lift, -MAX_STEP, MAX_STEP)
		lowest = minf(lowest, lift)
		targets[i].global_position = foot + Vector3(0.0, lift, 0.0)
	_drop = lerpf(_drop, lowest, SMOOTH)
	var pose := skeleton.get_bone_global_pose(_pelvis)
	pose.origin += skeleton.global_basis.inverse() * Vector3(0.0, _drop, 0.0)
	skeleton.set_bone_global_pose(_pelvis, pose)


## Height of the true surface under `point`, or the person's own floor height if none.
func _ground_under(point: Vector3) -> float:
	var space := get_skeleton().get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(
		point + Vector3.UP * 0.5, point + Vector3.DOWN * 0.6, RAY_MASK
	)
	var hit := space.intersect_ray(query)
	return (hit["position"] as Vector3).y if hit else human.global_position.y
