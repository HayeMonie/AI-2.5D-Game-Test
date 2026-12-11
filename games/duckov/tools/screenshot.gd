extends Node3D
# Dev tool: renders the game into an offscreen SubViewport and saves three PNGs:
#   _shot.png       - the in-game camera view (55 deg pitch follow cam)
#   _shot_top.png   - 250 m straight-down overview of the level
#   _shot_close.png - close-up of the character
# Usage: godot --path <proj> --resolution 1280x720 res://games/duckov/tools/screenshot.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const WARMUP := 150
const SIZE := Vector2i(1280, 720)

var _frames := 0
var _t0 := 0
var _done := false
var _vp: SubViewport = null
var _game: Node = null


func _ready() -> void:
	_t0 = Time.get_ticks_msec()
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	var packed := load(MAIN) as PackedScene
	_game = packed.instantiate()
	_vp.add_child(_game)


func _process(_delta: float) -> void:
	_frames += 1
	if _frames < WARMUP or _done:
		return
	_done = true
	var player := _game.get_node("Player") as Player
	var cam := _game.get_node("Camera3D") as Camera3D
	await _two_frames()
	_save("res://games/duckov/tools/_shot.png")

	cam.set_process(false)
	cam.far = 3000.0
	cam.global_position = player.global_position + Vector3(0.0, 250.0, 0.0)
	cam.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	await _two_frames()
	_save("res://games/duckov/tools/_shot_top.png")

	cam.rotation_degrees = Vector3.ZERO
	var duck := player.get_node("ModelPivot/Duck") as Node
	if duck == null:
		duck = player as Node
	var duck_ab := world_aabb(duck)
	print("[duck] world aabb pos=%s size=%s" % [str(duck_ab.position), str(duck_ab.size)])
	print("[duck] player pos=%s cam pos=%s dist=%.2f" % [
		str(player.global_position), str(cam.global_position),
		cam.global_position.distance_to(player.global_position)])
	var dc := duck_ab.get_center()
	var dr: float = max(duck_ab.size.x, max(duck_ab.size.y, duck_ab.size.z)) * 0.5
	cam.global_position = dc + Vector3(1.0, 0.45, 1.0).normalized() * dr * 3.4
	cam.look_at(dc, Vector3.UP)
	await _two_frames()
	_save("res://games/duckov/tools/_shot_close.png")

	var ms := Time.get_ticks_msec() - _t0
	print("[shot] frames=%d elapsed_ms=%d avg_fps=%.1f" % [
		_frames, ms, float(_frames) * 1000.0 / float(maxi(ms, 1))])
	get_tree().quit(0)


func _two_frames() -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw


func _all_nodes(n: Node) -> Array:
	var out: Array = [n]
	for c in n.get_children():
		out.append_array(_all_nodes(c))
	return out


# World-space AABB that matches what the GPU draws: skinned meshes are posed with
# bone matrices, BoneAttachment3D nodes snap to their bone.
func world_aabb(root_node: Node) -> AABB:
	var skel := _find(root_node, "Skeleton3D") as Skeleton3D
	var skel_xf := skel.global_transform if skel != null else Transform3D.IDENTITY
	_lo = Vector3(1e9, 1e9, 1e9)
	_hi = Vector3(-1e9, -1e9, -1e9)
	_collect(root_node, skel, skel_xf)
	return AABB(_lo, _hi - _lo)


var _lo := Vector3(1e9, 1e9, 1e9)
var _hi := Vector3(-1e9, -1e9, -1e9)


func _collect(n: Node, skel: Skeleton3D, skel_xf: Transform3D) -> void:
	var n3 := n as Node3D
	var xf: Transform3D = n3.global_transform
	if n is BoneAttachment3D and skel != null:
		var idx: int = (n as BoneAttachment3D).bone_idx
		if idx >= 0 and idx < skel.get_bone_count():
			xf = skel_xf * skel.get_bone_global_pose(idx)
	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		if not mi.visible:
			return
		var m := mi.mesh
		var skinned: bool = mi.skin != null and skel != null
		var binds: Array = []
		if skinned:
			for b in mi.skin.get_bind_count():
				binds.append(mi.skin.get_bind_pose(b))
		if m != null:
			for s in m.get_surface_count():
				var arrs: Array = m.surface_get_arrays(s)
				var vs: PackedVector3Array = arrs[Mesh.ARRAY_VERTEX] as PackedVector3Array
				var bs := PackedInt32Array()
				var ws := PackedFloat32Array()
				if arrs[Mesh.ARRAY_BONES] != null:
					bs = arrs[Mesh.ARRAY_BONES] as PackedInt32Array
					ws = arrs[Mesh.ARRAY_WEIGHTS] as PackedFloat32Array
				var skinned_surf: bool = skinned and bs.size() > 0
				for i in vs.size():
					var v: Vector3 = vs[i]
					var p := Vector3.ZERO
					if skinned_surf:
						var base := i * 4
						for k in 4:
							var w: float = ws[base + k] if ws.size() > base + k else 0.0
							if w <= 0.0:
								continue
							var bi: int = bs[base + k]
							var bone_of: int = mi.skin.get_bind_bone(bi) if bi < binds.size() else -1
							if bone_of < 0 or bone_of >= skel.get_bone_count():
								p += v * w
								continue
							var bp: Transform3D = binds[bi] as Transform3D
							var pose: Transform3D = skel.get_bone_global_pose(bone_of)
							p += (pose * bp.affine_inverse() * v) * w
					else:
						p = v
					var xf_use: Transform3D = xf if not skinned_surf else skel_xf
					var wv: Vector3 = xf_use * p
					_lo = _lo.min(wv)
					_hi = _hi.max(wv)
	for c in n.get_children():
		_collect(c, skel, skel_xf)


func _find(root_node: Node, cls: String) -> Node:
	if root_node.get_class() == cls:
		return root_node
	for c in root_node.get_children():
		var r := _find(c, cls)
		if r != null:
			return r
	return null


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	print("[shot] %s err=%d" % [path, img.save_png(path)])
