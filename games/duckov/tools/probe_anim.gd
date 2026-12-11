extends SceneTree
# Dev tool: dump the animation library tracks to find bone scale/position tracks
# that shrink the character.
# Usage: godot --headless --path <proj> --script res://games/duckov/tools/probe_anim.gd

const LIB := "res://games/duckov/anim/duck_anim_lib.tres"


func _initialize() -> void:
	var lib := load(LIB) as AnimationLibrary
	var names: Array = lib.get_animation_list()
	print("animations: ", str(names))
	for n in names:
		var a: Animation = lib.get_animation(n as String)
		print("--- %s length=%.3f step=%.4f loop=%d tracks=%d" % [
			n as String, a.length, a.step, a.loop_mode, a.get_track_count()])
		for t in a.get_track_count():
			var path := a.track_get_path(t) as NodePath
			var kind := a.track_get_type(t)
			var keys := a.track_get_key_count(t)
			var extra := ""
			if kind == Animation.TYPE_SCALE_3D or kind == Animation.TYPE_POSITION_3D:
				var lo := Vector3(1e9, 1e9, 1e9)
				var hi := Vector3(-1e9, -1e9, -1e9)
				for k in keys:
					var v: Vector3 = a.track_get_key_value(t, k) as Vector3
					lo = lo.min(v)
					hi = hi.max(v)
				extra = " min=%s max=%s" % [str(lo), str(hi)]
			elif kind == Animation.TYPE_ROTATION_3D:
				extra = " quat0=%s" % str(a.track_get_key_value(t, 0))
			print("   track %2d type=%d path=%s keys=%d%s" % [t, kind, str(path), keys, extra])
	quit(0)
