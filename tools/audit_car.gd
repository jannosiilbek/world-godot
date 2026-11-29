extends SceneTree
# Car fit audit: measures getting in, sitting, driving and getting out against the car's
# visible meshes (glass, roof, door trim, steering wheel), the tyres against the wheel arches
# (rays from the axle) and the ground (lowest tyre vertex). Prints the worst overlaps;
# over ~2 to 3 cm is visible. Hands touching the wheel rim are contact, not clipping.
# godot --headless --path . --script res://tools/audit_car.gd
var car: Car
var human: Human
var shells := {}
var worst := {}
var t := 0.0
var phase := "walk"
var hulls := {}
var lowest := {}
var tyre_verts := {}


func _initialize() -> void:
	var ground := StaticBody3D.new()
	var gs := CollisionShape3D.new()
	gs.shape = WorldBoundaryShape3D.new()
	ground.add_child(gs)
	root.add_child(ground)
	car = (load("res://vehicles/car/car.tscn") as PackedScene).instantiate() as Car
	root.add_child(car)
	human = (load("res://characters/human/human.tscn") as PackedScene).instantiate() as Human
	human.avatar = load("res://characters/human/models/male_adult_01.glb")
	human.position = Vector3(3, 0, -4)
	root.add_child(human)
	for i in 20:
		await physics_frame
	var skip := ["Wheel", "Mesh", "BrakePad", "InteriorSeats", "InteriorPedal", "Axles"]
	var parts := car.get_node("Model").find_children("*", "MeshInstance3D", true, false)
	parts += car.get_node("Door").find_children("*", "MeshInstance3D", true, false)
	for mi: MeshInstance3D in parts:
		if skip.any(func(p: String) -> bool: return mi.name.begins_with(p)):
			continue
		var body := StaticBody3D.new()
		body.name = mi.name
		body.collision_layer = 512
		body.collision_mask = 0
		var cs := CollisionShape3D.new()
		cs.shape = mi.mesh.create_trimesh_shape()
		body.add_child(cs)
		root.add_child(body)
		shells[mi] = body
	physics_frame.connect(_audit)
	car.board(human)
	while not (car.is_occupied() and not car.get("_busy")):
		await physics_frame
		phase = "in:" + _where()
	phase = "seated"
	car.drive(0.6, 1.0)
	await create_timer(2.0).timeout
	car.drive(0.6, -1.0)
	await create_timer(2.0).timeout
	car.park()
	await create_timer(1.0).timeout
	car.leave()
	while human.is_seated() or car.get("_busy"):
		await physics_frame
		phase = "out:" + _where()
	print("lowest tyre point while driving: ", lowest)
	var keys := worst.keys()
	keys.sort_custom(func(a, b): return worst[a] > worst[b])
	for k in keys.slice(0, 30):
		print("%.3f  %s" % [worst[k], k])
	quit()


func _where() -> String:
	if not human.is_seated():
		return "walking"
	var p := car.to_local(human.global_position)
	return "x%.1f" % p.x


func _audit() -> void:
	t += 1.0 / 60.0
	if phase == "seated":
		for w: VehicleWheel3D in car.find_children("*", "VehicleWheel3D", true, false):
			for mi: MeshInstance3D in w.find_children("*", "MeshInstance3D", true, false):
				if mi.name.begins_with("Mesh"):
					if not tyre_verts.has(mi):
						tyre_verts[mi] = mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
					var low := 9.0
					for i in range(0, tyre_verts[mi].size(), 5):
						low = minf(low, (mi.global_transform * tyre_verts[mi][i]).y)
					lowest[w.name] = minf(lowest.get(w.name, 9.0), low)
			# arch: rays from the axle outwards in the wheel's plane, at three widths
			var space0 := root.get_world_3d().direct_space_state
			var axle := w.global_basis.x.normalized()
			var up := w.global_basis.y.normalized()
			var fwd := axle.cross(up).normalized()
			for side in [-0.1, 0.0, 0.1]:
				for k in 24:
					var a := TAU * k / 24.0
					var dir := (up * cos(a) + fwd * sin(a)).normalized()
					if dir.dot(car.global_basis.y) < -0.2:
						continue  # towards the ground
					var from: Vector3 = w.global_position + axle * side
					var q := PhysicsRayQueryParameters3D.create(
						from, from + dir * w.wheel_radius, 512
					)
					q.hit_back_faces = true
					var hit := space0.intersect_ray(q)
					if hit:
						var d: float = w.wheel_radius - 0.043 - from.distance_to(hit["position"])
						var key := "tyre %s into %s" % [w.name, hit["collider"].name]
						if d > 0.005 and d > worst.get(key, 0.0):
							worst[key] = d
	for mi: MeshInstance3D in shells:
		(shells[mi] as StaticBody3D).global_transform = mi.global_transform
	var space := root.get_world_3d().direct_space_state
	for b in (human.get_node("Limbs") as LimbColliders).bodies:
		if b.name.ends_with("Hand") and phase == "seated":
			continue
		_check(space, b.get_child(0).shape, b.global_transform, 512, "%s %s" % [phase, b.name])


func _check(
	space: PhysicsDirectSpaceState3D, shape: Shape3D, xf: Transform3D, mask: int, label: String
) -> void:
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.transform = xf
	q.collision_mask = mask
	for hit in space.intersect_shape(q, 8):
		var q2 := PhysicsShapeQueryParameters3D.new()
		q2.shape = shape
		q2.transform = xf
		q2.collision_mask = mask
		q2.exclude = []
		var pts := space.collide_shape(q2, 64)
		var depth := 0.0
		for k in range(0, pts.size(), 2):
			depth = maxf(depth, pts[k].distance_to(pts[k + 1]))
		var key := "%s vs %s" % [label, hit["collider"].name]
		if depth > 0.005 and depth > worst.get(key, 0.0):
			worst[key] = depth
