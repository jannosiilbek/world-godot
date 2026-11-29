class_name Human
extends CharacterBody3D
## A person in the world. Anything can drive one through the same small API
## (move, go_to, stop, jump, wave, sit_in, stand_up): the player's keyboard, an AI brain or a test.
##
## Looks come from a Microsoft Rocketbox avatar (MIT); motion from Rocketbox motion-capture
## clips shared by every avatar of the same rig. Clips are played in place and blended by
## ground speed, so the capsule (physics) and the feet agree.

signal arrived(success: bool)

const CLIP_NAMES: Array[StringName] = [&"idle", &"walk", &"run", &"wave", &"sit"]
const LOOPING: Array[StringName] = [&"idle", &"walk", &"run", &"sit"]
const SIT_BLEND_TIME := 0.8
const ROOT_TRACK := ^"Bip01"
const ACCELERATION := 5.0  ## m/s², how fast a person speeds up or slows down
const TURN_SPEED := 7.0  ## rad/s
const JUMP_SPEED := 4.2
const ARRIVE_RADIUS := 0.3

@export var display_name := "Person"
@export var avatar: PackedScene
@export_enum("male", "female") var clip_set := "male"

var walk_speed := 1.0  ## m/s, measured from the walk clip
var run_speed := 2.7  ## m/s, measured from the run clip

var _wish := Vector3.ZERO
var _wants_run := false
var _target: Variant = null  ## Vector3 while walking somewhere, else null
var _target_run := false
var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")
var _seated := false
var _sit_tween: Tween
var _ik: TwoBoneIK3D  ## seated legs (feet on the pedals)
var _arm_ik: TwoBoneIK3D  ## seated arms (hands on the wheel), see hold_wheel
var _hold_tween: Tween
var _foot_ik: TwoBoneIK3D
var _detour := Vector3.ZERO  ## sideways way round an obstacle, while _detour_time > 0
var _detour_time := 0.0
var _stuck_time := 0.0
var _limbs := LimbColliders.new()
var _ragdoll: Ragdoll
var _grip: HandGrip
var _down := false  ## knocked over, lying as a ragdoll

@onready var _model: Node3D = $Model
@onready var _animation_player: AnimationPlayer = $AnimationPlayer
@onready var _animation_tree: AnimationTree = $AnimationTree


func _ready() -> void:
	var instance := avatar.instantiate() as Node3D
	# Rocketbox faces +Z; Godot's forward is -Z.
	instance.rotate_y(PI)
	_model.add_child(instance)
	_animation_player.root_node = _animation_player.get_path_to(instance)
	_animation_player.add_animation_library(&"", _build_library())
	_animation_tree.tree_root = _build_tree()
	_animation_tree.anim_player = _animation_tree.get_path_to(_animation_player)
	_animation_tree.active = true
	for mesh: MeshInstance3D in instance.find_children("*", "MeshInstance3D", true, false):
		_fix_materials(mesh)
	var skeleton := instance.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	_build_foot_placement(skeleton)
	_ik = _build_ik(
		skeleton, "SeatIK", ["L Thigh", "L Calf", "L Foot", "R Thigh", "R Calf", "R Foot"]
	)
	_arm_ik = _build_ik(
		skeleton,
		"ArmIK",
		["L UpperArm", "L Forearm", "L Hand", "R UpperArm", "R Forearm", "R Hand"],
	)
	_grip = HandGrip.new()
	_grip.name = "HandGrip"
	skeleton.add_child(_grip)
	_ragdoll = Ragdoll.new()
	_ragdoll.name = "Ragdoll"
	skeleton.add_child(_ragdoll)  # last modifier: when active it overrides the rest
	_limbs.name = "Limbs"
	add_child(_limbs)
	_limbs.build(skeleton)


## Feet on the true ground (steps, slopes): a FootPlacer sets the targets, an IK bends the legs.
func _build_foot_placement(skeleton: Skeleton3D) -> void:
	var placer := FootPlacer.new()
	placer.name = "FootPlacer"
	placer.human = self
	_foot_ik = TwoBoneIK3D.new()
	_foot_ik.name = "FootIK"
	_foot_ik.setting_count = 2
	for i in 2:
		var side := "L" if i == 0 else "R"
		var target := Marker3D.new()
		target.name = "Foot%sTarget" % side
		target.top_level = true
		add_child(target)
		placer.targets.append(target)
		var pole := Marker3D.new()  # knees bend forwards
		pole.name = "Knee%sPole" % side
		pole.position = Vector3(0.12 if i == 0 else -0.12, 0.6, -1.5)
		add_child(pole)
		_foot_ik.set_root_bone_name(i, "Bip01 %s Thigh" % side)
		_foot_ik.set_middle_bone_name(i, "Bip01 %s Calf" % side)
		_foot_ik.set_end_bone_name(i, "Bip01 %s Foot" % side)
		_foot_ik.set_target_node(i, target.get_path())
		_foot_ik.set_pole_node(i, pole.get_path())
	skeleton.add_child(placer)
	skeleton.add_child(_foot_ik)


## Legs and arms reach for targets (pedals, steering wheel) while seated.
## Order: left leg, right leg, left arm, right arm.
func _build_ik(skeleton: Skeleton3D, ik_name: String, bones: Array) -> TwoBoneIK3D:
	var ik := TwoBoneIK3D.new()
	ik.name = ik_name
	ik.influence = 0.0
	ik.setting_count = 2
	for i in 2:
		ik.set_root_bone_name(i, "Bip01 " + bones[i * 3])
		ik.set_middle_bone_name(i, "Bip01 " + bones[i * 3 + 1])
		ik.set_end_bone_name(i, "Bip01 " + bones[i * 3 + 2])
	skeleton.add_child(ik)
	return ik


## The FBX->glTF export leaves metallic at the glTF default of 1, which renders skin like metal.
func _fix_materials(mesh: MeshInstance3D) -> void:
	for i in mesh.mesh.get_surface_count():
		var material := mesh.mesh.surface_get_material(i) as BaseMaterial3D
		if material == null:
			continue
		material.metallic = 0.0
		material.roughness = 0.6
		if not material.resource_name.contains("opacity"):
			# skin: light wraps softly around the form, with a faint rim like light through skin
			material.diffuse_mode = BaseMaterial3D.DIFFUSE_LAMBERT_WRAP
			material.roughness = 0.55
			material.metallic_specular = 0.35
			material.rim_enabled = true
			material.rim = 0.2
			material.rim_tint = 0.6


## Walk (or run) along a world direction until told otherwise. Zero stops.
func move(direction: Vector3, run := false) -> void:
	_cancel_target()
	_wish = Vector3(direction.x, 0.0, direction.z).normalized()
	_wants_run = run


## Walk to a point; `arrived` fires with true there, or false if interrupted.
func go_to(point: Vector3, run := false) -> void:
	_cancel_target()
	_target = point
	_target_run = run


func stop() -> void:
	move(Vector3.ZERO)


func is_seated() -> bool:
	return _seated


func is_down() -> bool:
	return _down


## Hit hard (by a car): the person goes limp and falls as a ragdoll with `hit_velocity`,
## then gets up again once they've come to rest.
func knock_down(hit_velocity: Vector3) -> void:
	if _seated or _down:
		return
	_down = true
	_wish = Vector3.ZERO
	$Collision.disabled = true
	_ragdoll.start(velocity + hit_velocity, Vector3(randf_range(-3, 3), randf_range(-2, 2), 0))
	_get_up_later()


## A light bump: they're pushed along and keep their feet.
func shove(push_velocity: Vector3) -> void:
	if _seated or _down:
		return
	velocity += Vector3(push_velocity.x, 0.0, push_velocity.z)


func _get_up_later() -> void:
	var lying := 0.0
	var waited := 0.0
	while lying < 1.0 or waited < 2.5:
		await get_tree().physics_frame
		var step := get_physics_process_delta_time()
		waited += step
		lying = lying + step if _ragdoll.is_resting() else 0.0
		if waited > 12.0:
			break
	# stand where the hips lie, facing the way the body points (hips towards head)
	var hips := _ragdoll.hips()
	var head := _ragdoll.bodies[2].global_position
	var along := Vector3(head.x - hips.origin.x, 0.0, head.z - hips.origin.z)
	global_position = Vector3(hips.origin.x, _floor_under(hips.origin), hips.origin.z)
	if along.length() > 0.1:
		rotation.y = atan2(-along.x, -along.z)
	velocity = Vector3.ZERO
	$Collision.disabled = false
	_down = false
	var tween := create_tween()
	tween.tween_property(_ragdoll, "influence", 0.0, 1.1).set_trans(Tween.TRANS_SINE)
	await tween.finished
	_ragdoll.stop()


func _floor_under(point: Vector3) -> float:
	var query := PhysicsRayQueryParameters3D.create(
		point + Vector3.UP, point + Vector3.DOWN * 2.0, 1 | 64
	)
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	return (hit["position"] as Vector3).y if hit else point.y


## Sit down where they stand, becoming part of `seat` (a Node3D the person is moved within
## afterwards with `move_in_seat`). `reach` are IK targets, in order: left foot, right foot,
## left hand, right hand, knee pole, left elbow pole, right elbow pole.
func sit_in(seat: Node3D, reach: Array[Node3D] = []) -> void:
	_cancel_target()
	_wish = Vector3.ZERO
	velocity = Vector3.ZERO
	_seated = true
	$Collision.disabled = true
	var keep := global_transform
	reparent(seat, false)
	global_transform = keep
	if reach.size() >= 7:
		_grip.rim = reach[7] if reach.size() > 7 else null
		for i in 2:
			_ik.set_target_node(i, reach[i].get_path())
			_ik.set_pole_node(i, reach[4].get_path())
			_arm_ik.set_target_node(i, reach[2 + i].get_path())
			_arm_ik.set_pole_node(i, reach[5 + i].get_path())
	_blend_sit(1.0 if reach.size() >= 7 else 0.0, 1.0)


## Seated: put the hands on the wheel (true) or let go (false, before getting out).
func hold_wheel(hold: bool, time := 0.5) -> void:
	if _hold_tween:
		_hold_tween.kill()
	_hold_tween = create_tween().set_parallel().set_trans(Tween.TRANS_SINE)
	_hold_tween.tween_property(_arm_ik, "influence", 1.0 if hold else 0.0, time)
	_hold_tween.tween_property(_grip, "influence", 1.0 if hold else 0.0, time)


## Moves a seated person to `place` (in the seat's space) over `time` seconds.
func move_in_seat(place: Transform3D, time: float) -> Tween:
	var tween := create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tween.tween_property(self, "transform", place, time)
	return tween


## Leave the seat and stand at `spot` (world position) under `parent_node`.
func stand_up(parent_node: Node, spot: Vector3, facing: float) -> void:
	reparent(parent_node, true)
	global_position = spot
	rotation = Vector3(0.0, facing, 0.0)
	velocity = Vector3.ZERO
	$Collision.disabled = false
	_seated = false
	_blend_sit(0.0, 0.0)


## Blends the sitting pose to `to` and the seat IK (feet and hands on their targets) to `ik_to`.
func _blend_sit(ik_to: float, to: float) -> void:
	if _sit_tween:
		_sit_tween.kill()
	_sit_tween = create_tween().set_parallel()
	var from: float = _animation_tree.get(&"parameters/seated/blend_amount")
	_sit_tween.tween_method(
		func(v: float) -> void: _animation_tree.set(&"parameters/seated/blend_amount", v),
		from,
		to,
		SIT_BLEND_TIME
	)
	_sit_tween.tween_property(_ik, "influence", ik_to, SIT_BLEND_TIME)
	if ik_to == 0.0:
		hold_wheel(false)
	_sit_tween.tween_property(_foot_ik, "influence", 1.0 - to, SIT_BLEND_TIME)


func jump() -> void:
	if not _seated and is_on_floor():
		velocity.y = JUMP_SPEED


func wave() -> void:
	if not _seated and is_on_floor() and _ground_speed() < 0.4:
		_animation_tree.set(
			&"parameters/gesture/request", AnimationNodeOneShot.ONE_SHOT_REQUEST_FIRE
		)


func is_moving() -> bool:
	return _ground_speed() > 0.1


func _physics_process(delta: float) -> void:
	_limbs.follow()
	if _seated or _down:
		return
	_follow_target()
	var top := run_speed if _wants_run else walk_speed
	var desired := _wish * top
	var horizontal := Vector3(velocity.x, 0.0, velocity.z)
	var control := 1.0 if is_on_floor() else 0.1
	horizontal = horizontal.move_toward(desired, ACCELERATION * control * delta)
	velocity.x = horizontal.x
	velocity.z = horizontal.z
	if not is_on_floor():
		velocity.y -= _gravity * delta
	move_and_slide()
	_push_bodies()
	_avoid_obstacles(delta)

	if horizontal.length() > 0.05:
		var target_yaw := atan2(-horizontal.x, -horizontal.z)
		rotation.y = lerp_angle(rotation.y, target_yaw, clampf(TURN_SPEED * delta, 0.0, 1.0))
	_animation_tree.set(&"parameters/locomotion/blend_position", _ground_speed())


func _ground_speed() -> float:
	return Vector2(velocity.x, velocity.z).length()


func _follow_target() -> void:
	if _target == null:
		return
	var to: Vector3 = (_target as Vector3) - global_position
	to.y = 0.0
	if to.length() < ARRIVE_RADIUS:
		_target = null
		_wish = Vector3.ZERO
		arrived.emit(true)
		return
	_wish = to.normalized()
	if _detour_time > 0.0:
		_wish = (_detour * 0.85 + _wish * 0.15).normalized()
	# arrive at a walk, and ease off in the last metre so the stop isn't abrupt
	_wants_run = _target_run and to.length() > 2.0


## A ball or crate in the way gets nudged along, as a foot would, instead of stopping them.
func _push_bodies() -> void:
	for i in get_slide_collision_count():
		var hit := get_slide_collision(i)
		var body := hit.get_collider() as RigidBody3D
		if body == null:
			continue
		var push := -hit.get_normal()
		push.y = 0.0
		var speed := maxf(_ground_speed(), 0.5)
		body.apply_impulse(
			push.normalized() * speed * body.mass * 0.6, hit.get_position() - body.global_position
		)


## Walking into a pillar, a wall or the car head-on: step sideways round it for a moment,
## towards the side the target is on. Give up on a target after a long time without progress.
func _avoid_obstacles(delta: float) -> void:
	_detour_time -= delta
	if _target == null:
		_stuck_time = 0.0
		return
	_stuck_time = _stuck_time + delta if _ground_speed() < 0.2 else 0.0
	if _stuck_time > 4.0:
		_cancel_target()
		_wish = Vector3.ZERO
		return
	if _stuck_time < 0.3 or _detour_time > 0.0:
		return  # still moving: sliding and climbing take care of it
	for i in get_slide_collision_count():
		var normal := get_slide_collision(i).get_normal()
		normal.y = 0.0
		if normal.length() < 0.5:
			continue
		normal = normal.normalized()
		var to: Vector3 = (_target as Vector3) - global_position
		if to.normalized().dot(normal) > -0.5:
			continue  # glancing: sliding along it already works
		var side := Vector3(normal.z, 0.0, -normal.x)
		_detour = side if side.dot(to) >= 0.0 else -side
		_detour_time = 0.8


func _cancel_target() -> void:
	if _target != null:
		_target = null
		arrived.emit(false)


## Loads the clip set, puts every clip in place and measures its ground speed.
func _build_library() -> AnimationLibrary:
	var library := AnimationLibrary.new()
	for clip in CLIP_NAMES:
		var path := "res://characters/human/animations/%s/%s.glb" % [clip_set, clip]
		var source := (load(path) as PackedScene).instantiate()
		var player := (
			source.find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer
		)
		var animation := (
			player.get_animation(player.get_animation_list()[0]).duplicate() as Animation
		)
		source.free()
		animation.loop_mode = Animation.LOOP_LINEAR if clip in LOOPING else Animation.LOOP_NONE
		var speed := HumanClips.make_in_place(animation, ROOT_TRACK)
		if clip == &"walk":
			walk_speed = speed
		elif clip == &"run":
			run_speed = speed
		library.add_animation(clip, animation)
	return library


## idle -> walk -> run blended by ground speed, with a one-shot slot for gestures.
func _build_tree() -> AnimationNodeBlendTree:
	var locomotion := AnimationNodeBlendSpace1D.new()
	locomotion.min_space = 0.0
	locomotion.max_space = run_speed
	for point: Array in [[&"idle", 0.0], [&"walk", walk_speed], [&"run", run_speed]]:
		var node := AnimationNodeAnimation.new()
		node.animation = point[0]
		locomotion.add_blend_point(node, point[1], -1, point[0])

	var wave_node := AnimationNodeAnimation.new()
	wave_node.animation = &"wave"
	var gesture := AnimationNodeOneShot.new()
	gesture.fadein_time = 0.3
	gesture.fadeout_time = 0.4

	var sit_node := AnimationNodeAnimation.new()
	sit_node.animation = &"sit"
	var seated := AnimationNodeBlend2.new()

	var tree := AnimationNodeBlendTree.new()
	tree.add_node(&"locomotion", locomotion)
	tree.add_node(&"wave", wave_node)
	tree.add_node(&"gesture", gesture)
	tree.add_node(&"sit", sit_node)
	tree.add_node(&"seated", seated)
	tree.connect_node(&"gesture", 0, &"locomotion")
	tree.connect_node(&"gesture", 1, &"wave")
	tree.connect_node(&"seated", 0, &"gesture")
	tree.connect_node(&"seated", 1, &"sit")
	tree.connect_node(&"output", 0, &"seated")
	return tree
