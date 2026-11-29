# Scripted demo for screenshots: a person walks to the car, gets in, and drives to a point.
# godot --path . --script res://tools/demo_drive.gd --write-movie /tmp/demo/f.png --fixed-fps 30
extends SceneTree


func _initialize() -> void:
	change_scene_to_file("res://world/main.tscn")
	for i in 30:
		await process_frame
	var main := current_scene
	var car := main.get_node("Car") as Car
	var alex := main.get_node("People/Alex") as Human
	main.call("_select", alex)
	await create_timer(1.0).timeout
	main.call("_board", alex)
	await car.occupant_changed
	await create_timer(1.0).timeout
	car.drive_to(Vector3(8, 0, 14))
	await create_timer(9.0).timeout
	car.drive_to(Vector3(-8, 0, 2))
	await create_timer(9.0).timeout
	quit()
