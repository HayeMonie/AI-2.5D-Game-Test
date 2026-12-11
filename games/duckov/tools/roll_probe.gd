extends SceneTree
# Dev tool: measures a clip against the ground so a roll can be tuned with
# numbers instead of guesswork. For every sampled time it prints
#   hip / head / foot bone positions in metres (y up, +Z = model forward)
#   the skinned body AABB (min.y < 0 means the duck sinks through the floor)
# Notes on this build:
#   * AnimationPlayer.play()/seek() does nothing in a SceneTree script, so the
#     bone tracks are interpolated by hand.
#   * get_bone_global_pose() never refreshes here either, so the parent chain is
#     accumulated manually.
#   * node.global_transform() is unavailable until the tree is ready, so the
#     root->skeleton transform is built from local transforms.
#
# Usage: godot --headless --path <proj> --script res://games/duckov/tools/roll_probe.gd

const MODEL := "res://games/duckov/art/character/DuckV2_2.fbx"
const LIB := "res://games/duckov/anim/duck_anim_lib.tres"
const CLIP := "DodgeRoll_Forward"
const CHAR_SCALE := 108.79469
const SAMPLES := 12

var _lo := Vector3(1e9, 1e9, 1e9)
var _hi := Vector3(-1e9, -1e9, -1e9)
var _skel_xf := Transform3D.IDENTITY
var _globals := {}
var _model: Node3D = null
var _skinned_only := false
var _debug_binds := true


func _initialize() -> void:
	var root := Node3D.new()
	root.name = "Root"
	get_root().add_child(root)
	var inst := (load(MODEL) as PackedScene).instantiate() as Node3D
	inst.name = "Duck"
	inst.scale = Vector3(CHAR_SCALE, CHAR_SCALE, CHAR_SCALE)
	root.add_child(inst)
	_model = inst

	var skel := _find(inst, "Skeleton3D") as Skeleton3D
	if skel == null:
		push_error("no skeleton")
		quit(1)
		return
	_skel_xf = _xf_from(root, skel)

	print("=== REST POSE (metres, +Z forward) ===")
	for bone in ["Hip", "Spine.001", "Spine.002", "Head", "Leg.Upper.L", "Foot.L.001",
			"Arm.Upper.L", "Tail.001"]:
		var idx: int = skel.find_bone(bone)
		if idx < 0:
			print("  %-14s MISSING" % bone)
			continue
		var p: Vector3 = _bone(skel, bone)
		print("  %-14s pos=(%6.3f,%6.3f,%6.3f)" % [bone, p.x, p.y, p.z])

	var lib := load(LIB) as AnimationLibrary
	var anim: Animation = lib.get_animation(CLIP)
	if anim == null:
		push_error("clip not found: " + CLIP)
		quit(1)
		return

	print("=== CLIP %s length=%.3f ===" % [CLIP, anim.length])
	print("   t     hip_y  hip_z   head_y head_z   foot_y |  body_min_y body_max_y  body_h")
	for i in SAMPLES + 1:
		var t: float = float(i) / float(SAMPLES) * anim.length
		_apply(anim, skel, t)
		var hip: Vector3 = _bone(skel, "Hip")
		var head: Vector3 = _bone(skel, "Head")
		var foot: Vector3 = _bone(skel, "Foot.L.001")
		var body := _aabb(inst, true)
		var all := _aabb(inst, false)
		print("  %5.3f  %6.3f %6.3f  %6.3f %6.3f  %6.3f | %8.3f %8.3f %8.3f  (all %.3f..%.3f)" % [
			t, hip.y, hip.z, head.y, head.z, foot.y,
			body.position.y, body.position.y + body.size.y, body.size.y,
			all.position.y, all.position.y + all.size.y])
	quit(0)


func _apply(a: Animation, skel: Skeleton3D, t: float) -> void:
	for ti in a.get_track_count():
		var path := a.track_get_path(ti) as NodePath
		if path.get_subname_count() == 0:
			continue
		var bi: int = skel.find_bone(path.get_subname(0) as String)
		if bi < 0:
			continue
		match a.track_get_type(ti):
			Animation.TYPE_POSITION_3D:
				skel.set_bone_pose_position(bi, a.position_track_interpolate(ti, t))
			Animation.TYPE_ROTATION_3D:
				skel.set_bone_pose_rotation(bi, a.rotation_track_interpolate(ti, t))
			Animation.TYPE_SCALE_3D:
				skel.set_bone_pose_scale(bi, a.scale_track_interpolate(ti, t))
	_globals.clear()


func _bone(skel: Skeleton3D, bone: String) -> Vector3:
	var idx: int = skel.find_bone(bone)
	if idx < 0:
		return Vector3.ZERO
	return _skel_xf * _global(skel, idx).origin


func _global(skel: Skeleton3D, idx: int) -> Transform3D:
	if _globals.has(idx):
		return _globals[idx] as Transform3D
	var p: int = skel.get_bone_parent(idx)
	var g: Transform3D = skel.get_bone_pose(idx)
	if p >= 0:
		g = _global(skel, p) * g
	_globals[idx] = g
	return g


var _rests := {}


func _rest_global(skel: Skeleton3D, idx: int) -> Transform3D:
	if _rests.has(idx):
		return _rests[idx] as Transform3D
	var p: int = skel.get_bone_parent(idx)
	var g: Transform3D = skel.get_bone_rest(idx)
	if p >= 0:
		g = _rest_global(skel, p) * g
	_rests[idx] = g
	return g


func _aabb(root_node: Node3D, skinned_only: bool) -> AABB:
	var skel := _find(root_node, "Skeleton3D") as Skeleton3D
	_lo = Vector3(1e9, 1e9, 1e9)
	_hi = Vector3(-1e9, -1e9, -1e9)
	_skel_xf = (root_node as Node3D).transform * _xf_from(root_node, skel)
	_collect(root_node, Transform3D.IDENTITY, skel, skinned_only)
	return AABB(_lo, _hi - _lo)


func _collect(n: Node, parent_xf: Transform3D, skel: Skeleton3D, skinned_only: bool) -> void:
	var n3 := n as Node3D
	var xf: Transform3D = parent_xf * n3.transform
	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		if mi.name.begins_with("FakeAO"):
			return
		if skinned_only and mi.skin == null:
			return
		var m := mi.mesh
		if m == null:
			return
		var binds: Array = []
		if mi.skin != null:
			for b in mi.skin.get_bind_count():
				binds.append(mi.skin.get_bind_pose(b))
			if _debug_binds:
				_debug_binds = false
				var names: Array = []
				for b in mini(mi.skin.get_bind_count(), 8):
					var bb: int = mi.skin.get_bind_bone(b)
					names.append((skel.get_bone_name(bb) if bb >= 0 else "?" ) + "#" + str(bb))
				print("[debug] %s bind_count=%d bind_bones=%s" % [
					mi.name, mi.skin.get_bind_count(), str(names)])
		for s in m.get_surface_count():
			var arrs: Array = m.surface_get_arrays(s)
			var vs: PackedVector3Array = arrs[Mesh.ARRAY_VERTEX] as PackedVector3Array
			var bs := PackedInt32Array()
			var ws := PackedFloat32Array()
			if arrs[Mesh.ARRAY_BONES] != null:
				bs = arrs[Mesh.ARRAY_BONES] as PackedInt32Array
				ws = arrs[Mesh.ARRAY_WEIGHTS] as PackedFloat32Array
			var use_skin: bool = mi.skin != null and bs.size() > 0
			for i in vs.size():
				var v: Vector3 = vs[i]
				var p := Vector3.ZERO
				if use_skin:
					var base := i * 4
					for k in 4:
						var w: float = ws[base + k] if ws.size() > base + k else 0.0
						if w <= 0.0:
							continue
						var bi: int = bs[base + k]
						# This build's imported Skin has bind_bones == -1 everywhere, so the
						# surface bone indices ARE the skeleton bone indices and the bind
						# pose is the bone's rest global transform.
						var bone_of: int = bi
						if bone_of < 0 or bone_of >= skel.get_bone_count():
							p += v * w
							continue
						var pose: Transform3D = _global(skel, bone_of)
						p += ((pose * _rest_global(skel, bone_of).affine_inverse()) * v) * w
				else:
					p = v
				var wv: Vector3 = (xf if not use_skin else _skel_xf) * p
				_lo = _lo.min(wv)
				_hi = _hi.max(wv)
	for c in n.get_children():
		_collect(c, xf, skel, skinned_only)


# Transform from `from` (exclusive) down to `target` (inclusive).
func _xf_from(from: Node, target: Node) -> Transform3D:
	var chain: Array = []
	var cur := target
	while cur != null and cur != from:
		chain.append(cur)
		cur = cur.get_parent()
	var xf := Transform3D.IDENTITY
	for i in range(chain.size() - 1, -1, -1):
		xf = xf * (chain[i] as Node3D).transform
	return xf


func _find(root_node: Node, cls: String) -> Node:
	if root_node.get_class() == cls:
		return root_node
	for c in root_node.get_children():
		var r := _find(c, cls)
		if r != null:
			return r
	return null
