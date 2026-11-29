# Headless test runner with a real exit code (see .claude/skills/godot-gdscript-headless-testing).
# godot --headless --path . --script res://tests/test_runner.gd
extends SceneTree

const HUMAN_SCENE := preload("res://characters/human/human.tscn")
const TEST_AVATAR := preload("res://characters/human/models/male_adult_08.glb")
const CAR_SCENE := preload("res://vehicles/car/car.tscn")

const TESTS: Array[StringName] = [
	&"test_walk_clip_is_made_in_place",
	&"test_human_walks_to_a_point",
	&"test_jolt_is_the_physics_engine",
	&"test_person_drives_the_car_to_a_point",
	&"test_a_person_in_the_way_stops_the_door",
	&"test_limbs_follow_the_skeleton",
	&"test_person_climbs_the_stairs",
	&"test_person_walks_round_a_pillar",
	&"test_a_car_knocks_a_person_down",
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
	var car := CAR_SCENE.instantiate() as Car
	root.add_child(car)
	var human := HUMAN_SCENE.instantiate() as Human
	human.avatar = TEST_AVATAR
	human.position = Vector3(-4, 0, 1)  # the far side: must walk round the car
	root.add_child(human)
	for i in 60:
		await physics_frame
	var seated: Array[Human] = []
	car.occupant_changed.connect(func(who: Human) -> void: seated.append(who))
	car.board(human)
	for i in 1500:
		await physics_frame
		if not seated.is_empty():
			break
	check(car.is_occupied() and human.is_seated(), "person walked to the door and sat in the car")
	check(absf(car.door_angle()) < 0.05, "door is closed again")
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
	var door := car.get_node("Door") as Node3D
	var hinge := car.to_local(door.global_position)
	check(hinge.distance_to(Vector3(1.22, 0.72, 1.12)) < 0.1, "closed door came along (%s)" % hinge)
	var out := car.leave()
	for i in 1800:
		await physics_frame
		if not human.is_seated() and absf(car.door_angle()) < 0.05 and i > 60:
			break
	check(out == human and not human.is_seated(), "driver got out")
	var clear := car.to_local(human.global_position)
	check(clear.x > 1.4, "driver stands clear of the door (x %.2f)" % clear.x)
	check(absf(car.door_angle()) < 0.05, "door closed behind them (%.2f)" % car.door_angle())
	car.queue_free()
	human.queue_free()
	ground.queue_free()
	return true


func test_a_person_in_the_way_stops_the_door() -> bool:
	var ground := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = WorldBoundaryShape3D.new()
	ground.add_child(shape)
	root.add_child(ground)
	var car := CAR_SCENE.instantiate() as Car
	root.add_child(car)
	var human := HUMAN_SCENE.instantiate() as Human
	human.avatar = TEST_AVATAR
	human.position = Vector3(2.1, 0, 0.3)  # right in the door's swing
	root.add_child(human)
	for i in 30:
		await physics_frame
	var opened: bool = await car.swing_door(true, 2.0)
	check(not opened, "door did not report fully open")
	var angle := absf(car.door_angle())
	check(angle > 0.05 and angle < 0.8, "door stopped against the person (%.2f rad)" % angle)
	check(human.global_position.distance_to(Vector3(2.1, 0, 0.3)) < 0.15, "person was not shoved")
	car.queue_free()
	human.queue_free()
	ground.queue_free()
	return true


func test_limbs_follow_the_skeleton() -> bool:
	var human := HUMAN_SCENE.instantiate() as Human
	human.avatar = TEST_AVATAR
	root.add_child(human)
	for i in 10:
		await physics_frame
	var limbs := human.get_node("Limbs") as LimbColliders
	check(limbs.bodies.size() == 12, "12 limb bodies (got %d)" % limbs.bodies.size())
	var head := limbs.bodies[1]
	check(
		head.global_position.y > 1.5, "head body is at head height (%.2f)" % head.global_position.y
	)
	var top := limbs.bodies[0]
	for body in limbs.bodies:
		if body.global_position.y > top.global_position.y:
			top = body
	var height := top.global_position.y - human.global_position.y
	check(height < 2.0, "no limb floats above the person (%s %.2f)" % [top.name, height])
	human.queue_free()
	return true


## Walks `human` to `goal` among `items` on flat ground; returns where they ended up.
func _walk_among(items: Array[Node3D], start: Vector3, goal: Vector3) -> Vector3:
	var ground := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = WorldBoundaryShape3D.new()
	ground.add_child(shape)
	root.add_child(ground)
	for item in items:
		root.add_child(item)
	var human := HUMAN_SCENE.instantiate() as Human
	human.avatar = TEST_AVATAR
	human.position = start
	root.add_child(human)
	for i in 10:
		await physics_frame
	human.go_to(goal)
	for i in 900:
		await physics_frame
		if human.global_position.distance_to(goal) < 0.4:
			break
	var end := human.global_position
	human.queue_free()
	for item in items:
		item.queue_free()
	ground.queue_free()
	return end


func test_person_climbs_the_stairs() -> bool:
	var stairs := (load("res://items/stairs/stairs.tscn") as PackedScene).instantiate() as Node3D
	var top := (load("res://items/block/block.tscn") as PackedScene).instantiate() as Node3D
	top.position = Vector3(0, 0, -2.92)
	var end: Vector3 = await _walk_among([stairs, top], Vector3(0, 0, 2), Vector3(0, 1.08, -2.8))
	check(end.y > 1.0, "reached the top of the stairs (y %.2f)" % end.y)
	return true


func test_person_walks_round_a_pillar() -> bool:
	var pillar := (load("res://items/pillar/pillar.tscn") as PackedScene).instantiate() as Node3D
	var end: Vector3 = await _walk_among([pillar], Vector3(0, 0, 3), Vector3(0, 0, -3))
	check(
		end.distance_to(Vector3(0, 0, -3)) < 0.5,
		"got past the pillar (%.2f m off)" % end.distance_to(Vector3(0, 0, -3))
	)
	return true


func test_a_car_knocks_a_person_down() -> bool:
	var ground := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = WorldBoundaryShape3D.new()
	ground.add_child(shape)
	root.add_child(ground)
	var car := CAR_SCENE.instantiate() as Car
	root.add_child(car)
	var victim := HUMAN_SCENE.instantiate() as Human
	victim.avatar = TEST_AVATAR
	victim.position = Vector3(0, 0, 10)
	root.add_child(victim)
	var driver := HUMAN_SCENE.instantiate() as Human  # never added: just makes the car drivable
	car.occupant = driver
	for i in 30:
		await physics_frame
	car.drive(1.0, 0.0)
	for i in 300:
		await physics_frame
		if victim.is_down():
			break
	check(victim.is_down(), "hit at speed, the person falls as a ragdoll")
	car.drive(0.0, 0.0, 1.0)
	var start := victim.global_position
	for i in 900:
		await physics_frame
		if not victim.is_down():
			break
	check(not victim.is_down(), "they get back up")
	check(victim.global_position.distance_to(start) > 1.0, "and were thrown along by the car")
	car.occupant = null
	driver.free()
	car.queue_free()
	victim.queue_free()
	ground.queue_free()
	return true
