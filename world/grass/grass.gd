@tool
class_name GrassField
extends MultiMeshInstance3D
## Scatters grass blades over a square around the origin in one draw call.
## The blades are generated once (`build()`), saved to `grass_multimesh.res` by
## tools/build_grass.gd, and only loaded at runtime: scattering 48k blades in GDScript
## takes tens of seconds in a web build.

@export var size := 40.0  ## metres per side
@export var density := 30.0  ## blades per square metre
@export var blade_height := 0.2
@export var blade_width := 0.009
@export var keep_out: Array[AABB] = []  ## areas with no grass (stairs, platforms)


func _ready() -> void:
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gi_mode = GeometryInstance3D.GI_MODE_DISABLED


## Generates the blades. Called by tools/build_grass.gd; the result is saved as a resource.
func build() -> MultiMesh:
	var count := int(size * size * density)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = _blade_mesh()
	mm.instance_count = count
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var placed := 0
	for i in count:
		var p := Vector3(
			rng.randf_range(-size, size) * 0.5, 0.0, rng.randf_range(-size, size) * 0.5
		)
		if _blocked(p):
			continue
		# thin out towards the edge so the field fades into the ground texture
		var edge := Vector2(p.x, p.z).length() / (size * 0.5)
		if rng.randf() < smoothstep(0.75, 1.05, edge):
			continue
		var s := rng.randf_range(0.6, 1.4)
		var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(1.0, s, 1.0))
		basis = basis.rotated(
			Vector3(rng.randf() - 0.5, 0, rng.randf() - 0.5).normalized(), rng.randf() * 0.25
		)
		mm.set_instance_transform(placed, Transform3D(basis, p))
		mm.set_instance_custom_data(placed, Color(rng.randf(), 0, 0, 0))
		placed += 1
	mm.visible_instance_count = placed
	return mm


func _blocked(p: Vector3) -> bool:
	for box in keep_out:
		if box.has_point(Vector3(p.x, box.position.y + 0.01, p.z)):
			return true
	return false


## A tapered blade: 3 segments, narrowing to a point.
func _blade_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rows := 3
	var pts: Array[Vector3] = []
	var uvs: Array[Vector2] = []
	for r in rows + 1:
		var t := float(r) / rows
		var w := blade_width * (1.0 - t)
		pts.append(Vector3(-w, t * blade_height, 0.0))
		pts.append(Vector3(w, t * blade_height, 0.0))
		uvs.append(Vector2(0, t))
		uvs.append(Vector2(1, t))
	for r in rows:
		var a := r * 2
		for idx in [a, a + 2, a + 1, a + 1, a + 2, a + 3]:
			st.set_uv(uvs[idx])
			st.set_normal(Vector3(0, 0.6, 0.8).normalized())
			st.add_vertex(pts[idx])
	var mesh := st.commit()
	var mat := ShaderMaterial.new()
	mat.shader = load("res://world/grass/grass.gdshader")
	mesh.surface_set_material(0, mat)
	return mesh
