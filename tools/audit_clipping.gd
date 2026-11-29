extends SceneTree
# Clipping audit: runs the main scene through every interaction (walk into a ball, climb the
# stairs, walk round a pillar, get in the car, drive, get out, wander) and measures, every
# physics step, how deep any limb, capsule, door or car overlaps anything else, and the
# driver against the car's visible meshes (tools/audit_car.gd does the car in detail). Prints the
# worst overlaps; anything over ~2 cm is visible clipping.
# godot --headless --path . --script res://tools/audit_clipping.gd
var worst := {}  # "a vs b" -> [depth, time]
var t := 0.0
var main: Node
var car: Car
var ground_rid: RID
var people: Array[Human] = []
var shells := {}  # visible car mesh -> static body copying it (layer 512), for seated checks


func _initialize() -> void:
	change_scene_to_file("res://world/main.tscn")
	for i in 20:
		await process_frame
	main = current_scene
	car = main.get_node("Car") as Car
	ground_rid = (main.get_node("Ground") as CollisionObject3D).get_rid()
	for h in main.get_node("People").get_children():
		people.append(h as Human)
	_build_shells()
	physics_frame.connect(_audit)
	var alex := people[0]
	# a ball in Alex's way
	var ball := main.get_node("Items").find_child("Ball*", false, false) as RigidBody3D
	main.call("_clear_controllers", alex)
	alex.global_position = Vector3(0, 0, 8)
	ball.global_position = Vector3(0, 0.25, 6)
	ball.linear_velocity = Vector3.ZERO
	var ball_start := ball.global_position
	alex.go_to(Vector3(0, 0, 3))
	await create_timer(6.0).timeout
	print("ball moved %.2f m" % ball.global_position.distance_to(ball_start))
	# stairs, then pillar
	alex.global_position = Vector3(6, 0, 2.5)
	alex.go_to(Vector3(6, 1.08, -2.9))
	await create_timer(7.0).timeout
	print("stairs top y %.2f" % alex.global_position.y)
	alex.global_position = Vector3(-5, 0, -0.5)
	alex.go_to(Vector3(-5, 0, -7.5))
	await create_timer(9.0).timeout
	print("pillar: %.2f m from goal" % alex.global_position.distance_to(Vector3(-5, 0, -7.5)))
	# car: board, drive, get out
	main.call("_select", alex)
	main.call("_board", alex)
	var t0 := t
	while not (car.is_occupied() and not car.get("_busy")) and t - t0 < 40.0:
		await physics_frame
	print("boarded in %.1f s, seated %s" % [t - t0, alex.is_seated()])
	car.drive_to(car.to_global(Vector3(0, 0, 14)))
	var done := [false]
	car.arrived.connect(func(_ok: bool) -> void: done[0] = true, CONNECT_ONE_SHOT)
	t0 = t
	while not done[0] and t - t0 < 30.0:
		await physics_frame
	print("drove: arrived %s" % done[0])
	var car_at := car.global_position
	car.leave()
	t0 = t
	while (alex.is_seated() or car.get("_busy")) and t - t0 < 30.0:
		await physics_frame
	print("car moved %.2f m while they got out" % car.global_position.distance_to(car_at))
	print(
		(
			"got out in %.1f s, door %.2f, alex at car-local %s"
			% [t - t0, car.door_angle(), car.to_local(alex.global_position).snappedf(0.01)]
		)
	)
	await create_timer(15.0).timeout  # more wandering
	print("--- worst overlaps (m) ---")
	var keys := worst.keys()
	keys.sort_custom(func(a, b): return worst[a][0] > worst[b][0])
	for k in keys.slice(0, 25):
		print("%.3f  %s  (t=%.1f)" % [worst[k][0], k, worst[k][1]])
	quit()


## Static copies of the car's visible meshes, so the driver can be checked
## against the glass, roof and body panels (the car's own collision is only a rough box).
func _build_shells() -> void:
	var skip := ["Wheel", "Mesh", "BrakePad", "InteriorSeats", "InteriorFloor", "InteriorPedal"]
	var parts := car.get_node("Model").find_children("*", "MeshInstance3D", true, false)
	parts += car.get_node("Door").find_children("*", "MeshInstance3D", true, false)
	for mi: MeshInstance3D in parts:
		if skip.any(func(prefix: String) -> bool: return mi.name.begins_with(prefix)):
			continue
		if mi.get_parent() is VehicleWheel3D or mi.get_parent().get_parent() is VehicleWheel3D:
			continue
		var body := StaticBody3D.new()
		body.name = mi.name
		body.collision_layer = 512
		body.collision_mask = 0
		var shape := CollisionShape3D.new()
		shape.shape = mi.mesh.create_trimesh_shape()
		body.add_child(shape)
		root.add_child(body)
		shells[mi] = body


func _note(key: String, depth: float) -> void:
	if depth > 0.005 and (not worst.has(key) or depth > worst[key][0]):
		worst[key] = [depth, t]


func _collider_name(rid: RID, obj: Object) -> String:
	if obj is Node:
		var n := obj as Node
		return (
			String(n.get_parent().name) + "/" + String(n.name) if n.get_parent() else String(n.name)
		)
	return str(rid)


func _check(
	space: PhysicsDirectSpaceState3D,
	body: CollisionObject3D,
	mask: int,
	label: String,
	skip: Array[RID]
) -> void:
	for owner_id in body.get_shape_owners():
		for i in body.shape_owner_get_shape_count(owner_id):
			var q := PhysicsShapeQueryParameters3D.new()
			q.shape = body.shape_owner_get_shape(owner_id, i)
			q.transform = body.global_transform * body.shape_owner_get_transform(owner_id)
			q.collision_mask = mask
			q.exclude = skip + [body.get_rid(), ground_rid]
			for hit in space.intersect_shape(q, 16):
				var other: Object = hit["collider"]
				q.exclude = [body.get_rid(), ground_rid]
				var rest := space.get_rest_info(q)
				var pts := space.collide_shape(q, 32)
				var depth := 0.0
				for p in range(0, pts.size(), 2):
					depth = maxf(depth, pts[p].distance_to(pts[p + 1]))
				_note(label + " vs " + _collider_name(hit["rid"], other), depth)
				break


func _audit() -> void:
	t += 1.0 / 60.0
	for mi: MeshInstance3D in shells:
		(shells[mi] as StaticBody3D).global_transform = mi.global_transform
	var space := root.get_world_3d().direct_space_state
	# the driver against the car's glass, roof and panels; hands may hold the wheel
	for h in people:
		if h.is_seated():
			for b in (h.get_node("Limbs") as LimbColliders).bodies:
				if not b.name.ends_with("Hand"):
					_check(space, b, 512, "seated %s.%s" % [h.name, b.name], [])
