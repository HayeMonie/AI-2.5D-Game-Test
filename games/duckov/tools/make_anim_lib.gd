extends SceneTree
# Pack the six DuckV2_2 clips into one AnimationLibrary so player.tscn can
# reference them as a single resource.
# Usage: godot --headless --path <proj> --script res://games/duckov/tools/make_anim_lib.gd

const OUT := "res://games/duckov/anim/duck_anim_lib.tres"
const CLIPS := {
	"Idle": "res://games/duckov/anim/idle.tres",
	"Walk_Forward": "res://games/duckov/anim/walk_forward.tres",
	"Walk_Backward": "res://games/duckov/anim/walk_backward.tres",
	"Walk_Left": "res://games/duckov/anim/walk_left.tres",
	"Walk_Right": "res://games/duckov/anim/walk_right.tres",
	"DodgeRoll_Forward": "res://games/duckov/anim/dodgeroll_forward.tres",
}


func _initialize() -> void:
	var lib := AnimationLibrary.new()
	for name in CLIPS:
		var path: String = CLIPS[name]
		var anim := load(path) as Animation
		if anim == null:
			push_error("cannot load " + path)
			quit(1)
			return
		anim.resource_name = name
		var err := lib.add_animation(name, anim)
		if err != OK:
			push_error("add_animation failed: " + name)
			quit(1)
			return
		print("  + %-20s len=%.2f loop=%d tracks=%d" % [
			name, anim.length, anim.loop_mode, anim.get_track_count()])
	var err := ResourceSaver.save(lib, OUT)
	if err != OK:
		push_error("save failed (err=%d)" % err)
		quit(1)
		return
	print("saved %s (%d animations)" % [OUT, lib.get_animation_list().size()])
	quit(0)
