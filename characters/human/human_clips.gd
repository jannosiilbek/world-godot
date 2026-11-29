class_name HumanClips
extends RefCounted
## Helpers for Rocketbox motion-capture clips.


## Rocketbox locomotion clips carry their forward travel on the root bone (`Bip01`), so a
## looping clip would push the body ahead and snap it back every cycle. This removes the
## linear horizontal drift (keeping sway and bob) and returns the ground speed in m/s,
## which the character's physics then supplies instead.
static func make_in_place(animation: Animation, root_track: NodePath) -> float:
	var track := animation.find_track(root_track, Animation.TYPE_POSITION_3D)
	var count := animation.track_get_key_count(track) if track >= 0 else 0
	if count < 2:
		return 0.0
	var first: Vector3 = animation.track_get_key_value(track, 0)
	var last: Vector3 = animation.track_get_key_value(track, count - 1)
	var t0 := animation.track_get_key_time(track, 0)
	var span := animation.track_get_key_time(track, count - 1) - t0
	if span <= 0.0:
		return 0.0
	var drift := Vector3(last.x - first.x, 0.0, last.z - first.z)
	for i in count:
		var k := (animation.track_get_key_time(track, i) - t0) / span
		var value: Vector3 = animation.track_get_key_value(track, i)
		animation.track_set_key_value(track, i, value - drift * k)
	return drift.length() / span
