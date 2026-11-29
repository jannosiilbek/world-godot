class_name Human
extends CharacterBody3D
## A person in the world. Anything can drive one through the same small API
## (move, go_to, stop, jump, wave): the player's keyboard, an AI brain or a test.
##
## Looks come from a Microsoft Rocketbox avatar (MIT); motion from Rocketbox motion-capture
## clips shared by every avatar of the same rig. Clips are played in place and blended by
## ground speed, so the capsule (physics) and the feet agree.

signal arrived(success: bool)

const CLIP_NAMES: Array[StringName] = [&"idle", &"walk", &"run", &"wave"]
const LOOPING: Array[StringName] = [&"idle", &"walk", &"run"]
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


func jump() -> void:
	if is_on_floor():
		velocity.y = JUMP_SPEED


func wave() -> void:
	if is_on_floor() and _ground_speed() < 0.4:
		_animation_tree.set(
			&"parameters/gesture/request", AnimationNodeOneShot.ONE_SHOT_REQUEST_FIRE
		)


func is_moving() -> bool:
	return _ground_speed() > 0.1


func _physics_process(delta: float) -> void:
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
	# arrive at a walk, and ease off in the last metre so the stop isn't abrupt
	_wants_run = _target_run and to.length() > 2.0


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

	var tree := AnimationNodeBlendTree.new()
	tree.add_node(&"locomotion", locomotion)
	tree.add_node(&"wave", wave_node)
	tree.add_node(&"gesture", gesture)
	tree.connect_node(&"gesture", 0, &"locomotion")
	tree.connect_node(&"gesture", 1, &"wave")
	tree.connect_node(&"output", 0, &"gesture")
	return tree
