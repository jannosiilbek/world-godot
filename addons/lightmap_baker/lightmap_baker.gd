@tool
extends EditorPlugin
## Godot has no CLI for lightmap baking, so this editor plugin drives the editor's own
## "Bake Lightmaps" button. It only acts when the editor is started with BAKE_LIGHTMAPS=1:
##   BAKE_LIGHTMAPS=1 godot --editor --path .
## It opens the main scene, bakes, saves and quits. Needs a GPU, so it runs on a dev machine;
## the baked .lmbake is committed so CI and the web build use it as-is.

const SCENE_DEFAULT := "res://world/main.tscn"


func _enter_tree() -> void:
	if OS.get_environment("BAKE_LIGHTMAPS") != "1":
		return
	_bake.call_deferred()


func _bake() -> void:
	await get_tree().create_timer(3.0).timeout
	var scene := (
		OS.get_environment("BAKE_SCENE")
		if OS.get_environment("BAKE_SCENE") != ""
		else SCENE_DEFAULT
	)
	EditorInterface.open_scene_from_path(scene)
	await get_tree().create_timer(2.0).timeout
	var root := EditorInterface.get_edited_scene_root()
	var lightmap := root.find_child("LightmapGI", true, false) as LightmapGI
	if lightmap == null:
		_finish(1, "no LightmapGI in " + scene)
		return
	EditorInterface.edit_node(lightmap)
	await get_tree().create_timer(1.0).timeout
	var button := _find_bake_button(EditorInterface.get_base_control())
	if button == null:
		_finish(1, "Bake Lightmaps button not found")
		return
	var data_path := scene.get_basename() + ".lmbake"
	var before := (
		FileAccess.get_modified_time(data_path) if FileAccess.file_exists(data_path) else 0
	)
	button.pressed.emit()
	for i in 1200:  # up to 10 minutes
		await get_tree().create_timer(0.5).timeout
		var now := (
			FileAccess.get_modified_time(data_path) if FileAccess.file_exists(data_path) else 0
		)
		if lightmap.light_data != null and now != before:
			break
		var problem := _visible_dialog_text(get_tree().root)
		if problem != "":
			_finish(1, "editor reported: " + problem)
			return
		var picker := _visible_file_dialog(get_tree().root)
		if picker:
			# first bake of a scene: the editor asks where to save the .lmbake
			var path := scene.get_basename() + ".lmbake"
			print("LIGHTMAP_BAKER: saving light data to ", path)
			picker.file_selected.emit(path)
			picker.hide()
	if lightmap.light_data == null:
		_finish(1, "bake produced no light data")
		return
	EditorInterface.save_scene()
	await get_tree().create_timer(2.0).timeout
	_finish(0, "baked " + str(lightmap.light_data.resource_path))


func _find_bake_button(node: Node) -> Button:
	if (
		node is Button
		and (node as Button).text.contains("Bake Lightmaps")
		and (node as Button).is_visible_in_tree()
	):
		return node
	for child in node.get_children():
		var found := _find_bake_button(child)
		if found:
			return found
	return null


func _visible_file_dialog(node: Node) -> EditorFileDialog:
	if node is EditorFileDialog and (node as EditorFileDialog).visible:
		return node
	for child in node.get_children():
		var found := _visible_file_dialog(child)
		if found:
			return found
	return null


func _dump_texts(node: Node) -> void:
	for n in (
		node.find_children("*", "Label", true, false)
		+ node.find_children("*", "RichTextLabel", true, false)
	):
		var t: String = n.get("text")
		if (
			(n as Control).is_visible_in_tree()
			and t.length() > 8
			and (
				t.contains("ight")
				or t.contains("UV")
				or t.contains("mesh")
				or t.contains("bake")
				or t.contains("Bake")
			)
		):
			print("LIGHTMAP_BAKER text: ", t.replace("\n", " "))
	for w in node.get_tree().root.get_children():
		if w is Window and (w as Window).visible:
			print("LIGHTMAP_BAKER window: ", (w as Window).title)


func _visible_dialog_text(node: Node) -> String:
	if node is AcceptDialog and (node as AcceptDialog).visible:
		return (node as AcceptDialog).dialog_text
	for child in node.get_children():
		var t := _visible_dialog_text(child)
		if t != "":
			return t
	return ""


func _finish(code: int, message: String) -> void:
	print("LIGHTMAP_BAKER: ", message)
	get_tree().quit(code)
