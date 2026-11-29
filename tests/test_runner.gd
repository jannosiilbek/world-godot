# Headless test runner with a real exit code (see .claude/skills/godot-gdscript-headless-testing).
# godot --headless --path . --script res://tests/test_runner.gd
extends SceneTree

const HUMAN_SCENE := preload("res://characters/human/human.tscn")
const TEST_AVATAR := preload("res://characters/human/models/male_adult_08.glb")

const TESTS: Array[StringName] = [
	&"test_walk_clip_is_made_in_place",
	&"test_human_walks_to_a_point",
	&"test_jolt_is_the_physics_engine",
	&"test_person_drives_the_car_to_a_point",
]

var passed := 0
var failed := 0


func _initialize() -> void:
	await process_frame
	for t in TESTS:
		var ok: Variant = await call(t)
		if ok != true:
			failed += 1
			push_error("FAIL %s: did not finish (runtime error?)" % t)
	print("Results: %d passed, %d failed" % [passed, failed])
	quit(1 if failed > 0 else 0)


func check(condition: bool, label: String) -> void:
	if condition:
		passed += 1
	else:
		failed += 1
		push_error("FAIL " + label)


func test_jolt_is_the_physics_engine() -> bool:
	check(
		ProjectSettings.get_setting("physics/3d/physics_engine") == "Jolt Physics",
		"Jolt is the 3D physics engine"
	)
	return true


func test_walk_clip_is_made_in_place() -> bool:
	var scene := (
		(load("res://characters/human/animations/male/walk.glb") as PackedScene).instantiate()
	)
	var player := scene.find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer
	var animation := player.get_animation(player.get_animation_list()[0]).duplicate() as Animation
	scene.free()
	var speed := HumanClips.make_in_place(animation, ^"Bip01")
	check(speed > 0.8 and speed < 1.3, "walk clip speed is a walking pace (got %.2f m/s)" % speed)
	var track := animation.find_track(^"Bip01", Animation.TYPE_POSITION_3D)
	var first: Vector3 = animation.track_get_key_value(track, 0)
	var last: Vector3 = animation.track_get_key_value(
		track, animation.track_get_key_count(track) - 1
	)
	check(
		Vector2(last.x - first.x, last.z - first.z).length() < 0.001,
		"walk loop ends where it starts"
	)
	return true


func test_human_walks_to_a_point() -> bool:
	var ground := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = WorldBoundaryShape3D.new()
	ground.add_child(shape)
	root.add_child(ground)
	var human := HUMAN_SCENE.instantiate() as Human
	human.avatar = TEST_AVATAR
	root.add_child(human)
	var result: Array[bool] = []
	human.arrived.connect(func(ok: bool) -> void: result.append(ok))
	human.go_to(Vector3(0, 0, -3))
	for i in 600:
		await physics_frame
		if not result.is_empty():
			break
	check(result == [true], "arrived signal fired with success")
	check(human.global_position.distance_to(Vector3(0, 0, -3)) < 0.5, "ended near the target")
	human.queue_free()
	ground.queue_free()
	return true


func test_person_drives_the_car_to_a_point() -> bool:
	var ground := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = WorldBoundaryShape3D.new()
	ground.add_child(shape)
	root.add_child(ground)
	var car := (load("res://vehicles/car/car.tscn") as PackedScene).instantiate() as Car
	root.add_child(car)
	var human := HUMAN_SCENE.instantiate() as Human
	human.avatar = TEST_AVATAR
	human.position = Vector3(-4, 0, 1)  # the far side: must walk round the car
	root.add_child(human)
	for i in 60:
		await physics_frame
	car.board(human)
	for i in 900:
		await physics_frame
		if car.is_occupied():
			break
	check(car.is_occupied() and human.is_seated(), "person walked to the door and sat in the car")
	var result: Array[bool] = []
	car.arrived.connect(func(ok: bool) -> void: result.append(ok))
	var goal := Vector3(0, 0, 25)
	car.drive_to(goal)
	for i in 1800:
		await physics_frame
		if not result.is_empty():
			break
	var flat := Vector2(car.global_position.x - goal.x, car.global_position.z - goal.z)
	check(result == [true], "car reports arriving (got %s)" % [result])
	check(flat.length() < 3.0, "car stopped near the goal (%.1f m away)" % flat.length())
	var out := car.leave()
	check(out == human and not human.is_seated(), "driver got out")
	car.queue_free()
	human.queue_free()
	ground.queue_free()
	return true
