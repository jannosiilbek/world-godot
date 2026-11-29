class_name TargetMarker
extends MeshInstance3D
## A soft ring on the ground showing where you sent someone; fades out when they arrive.

var _tween: Tween


func _ready() -> void:
	var ring := TorusMesh.new()
	ring.inner_radius = 0.32
	ring.outer_radius = 0.4
	ring.rings = 32
	ring.ring_segments = 6
	mesh = ring
	scale = Vector3(1.0, 0.15, 1.0)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 1.0, 1.0, 0.85)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material_override = mat
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	visible = false


func show_at(point: Vector3) -> void:
	global_position = point + Vector3.UP * 0.03
	visible = true
	transparency = 0.0
	if _tween:
		_tween.kill()
	_tween = create_tween().set_loops()
	_tween.tween_property(self, "scale", Vector3(1.15, 0.15, 1.15), 0.5)
	_tween.tween_property(self, "scale", Vector3(1.0, 0.15, 1.0), 0.5)


func clear() -> void:
	if _tween:
		_tween.kill()
	_tween = create_tween()
	_tween.tween_property(self, "transparency", 1.0, 0.3)
	_tween.tween_callback(hide)
