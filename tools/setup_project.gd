# Writes project settings (input map, physics, rendering) through the ProjectSettings API so
# project.godot stays in the exact format the editor writes.
# godot --headless --path . --script res://tools/setup_project.gd
extends SceneTree


func _initialize() -> void:
	var s := ProjectSettings
	s.set_setting("application/config/name", "World")
	s.set_setting(
		"application/config/description",
		"A small 3D world with realistic people, Jolt physics and motion-captured animation."
	)
	s.set_setting("application/run/main_scene", "res://world/main.tscn")
	s.set_setting("application/config/features", PackedStringArray(["4.7", "Forward Plus"]))
	s.set_setting("application/config/icon", "res://icon.svg")
	s.set_setting("display/window/size/viewport_width", 1600)
	s.set_setting("display/window/size/viewport_height", 900)
	s.set_setting("display/window/stretch/aspect", "expand")
	s.set_setting("physics/3d/physics_engine", "Jolt Physics")
	s.set_setting("physics/common/physics_ticks_per_second", 60)
	s.set_setting("physics/common/physics_interpolation", true)
	s.set_setting("rendering/anti_aliasing/quality/msaa_3d", 2)
	s.set_setting("rendering/textures/vram_compression/import_etc2_astc", true)
	s.set_setting("rendering/lights_and_shadows/directional_shadow/soft_shadow_filter_quality", 3)
	s.set_setting("debug/gdscript/warnings/untyped_declaration", 1)
	s.set_setting("debug/gdscript/warnings/unsafe_call_argument", 1)
	_action("move_forward", [KEY_W, KEY_UP])
	_action("move_back", [KEY_S, KEY_DOWN])
	_action("move_left", [KEY_A, KEY_LEFT])
	_action("move_right", [KEY_D, KEY_RIGHT])
	_action("run", [KEY_SHIFT])
	_action("jump", [KEY_SPACE])
	_action("wave", [KEY_E])
	_action("release", [KEY_ESCAPE])
	var err := s.save()
	print("saved project.godot: ", error_string(err))
	quit(0 if err == OK else 1)


func _action(action_name: String, keys: Array[int]) -> void:
	var events: Array[InputEvent] = []
	for k in keys:
		var e := InputEventKey.new()
		e.device = -1
		e.physical_keycode = k as Key
		events.append(e)
	ProjectSettings.set_setting("input/" + action_name, {"deadzone": 0.2, "events": events})
