# Regenerates world/grass/grass_multimesh.res from the Grass node's settings in world/main.tscn.
# godot --path . --script res://tools/build_grass.gd
# (not --headless: the headless renderer keeps no instance data)
extends SceneTree


func _initialize() -> void:
	var main := (load("res://world/main.tscn") as PackedScene).instantiate()
	var grass := main.get_node("Grass") as GrassField
	var mm := grass.build()
	var err := ResourceSaver.save(mm, "res://world/grass/grass_multimesh.res")
	print("grass blades: ", mm.visible_instance_count, " saved: ", error_string(err))
	main.free()
	quit(0 if err == OK else 1)
