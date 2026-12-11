extends Node3D
# Dev tool: renders the raw character FBX in isolation (no level) from several
# angles, so we can check mesh/skeleton alignment and pick the right scale.
# Usage: godot --path <proj> --resolution 900x700 res://games/duckov/tools/character_view.tscn

const MODEL := "res://games/duckov/art/character/DuckV2_2.fbx"
const SIZE := Vector2i(900, 700)
const SCALE := 80.122
const TARGET_HEIGHT := 1.76

var _frames := 0
var _done := false
var _model: Node3D = null
var _cam: Camera3D = null
var _lo := Vector3(1e9, 1e9, 1e9)
var _hi := Vector3(-1e9, -1e9, -1e9)
var _ground: MeshInstance3D = null
var _env: Environment = null
var _sky_mat: ProceduralSkyMaterial = null


func _ready() -> void:
	var ps := load(MODEL) as PackedScene
	_model = ps.instantiate() as Node3D
	_model.scale = Vector3(SCALE, SCALE, SCALE)
	add_child(_model)

	var world := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var proc := ProceduralSkyMaterial.new()
	_sky_mat = proc
	sky.sky_material = proc
	env.sky = sky
	_env = env
	world.environment = env
	add_child(world)

	var sun := DirectionalLight3D.new()
	sun.position = Vector3(4.0, 8.0, 6.0)
	sun.light_energy = 2.0
	add_child(sun)
	sun.look_at(Vector3.ZERO)
	var fill := DirectionalLight3D.new()
	fill.position = Vector3(-5.0, 3.0, -4.0)
	fill.light_energy = 0.8
	add_child(fill)
	fill.look_at(Vector3.ZERO)

	_cam = Camera3D.new()
	_cam.fov = 45.0
	_cam.near = 0.01
	_cam.far = 500.0
	add_child(_cam)
	_cam.make_current()
	_hide_ao(_model)
	_add_ground()
	_add_reference()


func _hide_ao(n: Node) -> void:
	if n is MeshInstance3D and (n as MeshInstance3D).name.begins_with("FakeAO"):
		n.visible = false
	for c in n.get_children():
		_hide_ao(c)


func _add_ground() -> void:
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(12.0, 12.0)
	mi.mesh = pm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.35, 0.38, 0.42)
	mat.roughness = 1.0
	mi.material_override = mat
	add_child(mi)
	_ground = mi


func _add_reference() -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.12, 1.76, 0.12)
	mi.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.1, 0.1)
	mat.roughness = 0.6
	mi.material_override = mat
	mi.position = Vector3(-0.75, 0.88, 0.0)
	add_child(mi)
	var mi2 := MeshInstance3D.new()
	var bm2 := BoxMesh.new()
	bm2.size = Vector3(0.12, 0.04, 1.0)
	mi2.mesh = bm2
	mi2.material_override = mat
	mi2.position = Vector3(-0.75, 0.02, 0.5)
	add_child(mi2)


func _process(_delta: float) -> void:
	_frames += 1
	if _frames < 20 or _done:
		return
	_done = true
	var aabb := compute_aabb(_model, false, false)
	print("[view] aabb pos=%s size=%s" % [str(aabb.position), str(aabb.size)])
	var c0 := aabb.get_center()
	_model.position = Vector3(-c0.x, -aabb.position.y, -c0.z)
	print("[view] model moved to %s -> height=%.3f m at scale %.3f" % [
		str(_model.position), aabb.size.y, SCALE])
	var local_pos: Vector3 = aabb.position / SCALE
	var local_size: Vector3 = aabb.size / SCALE
	var local_center: Vector3 = local_pos + local_size * 0.5
	var st: float = TARGET_HEIGHT / local_size.y
	print("[view] local aabb pos=%s size=%s" % [str(local_pos), str(local_size)])
	print("[view] PLAYER.TSCN Duck: scale=%.5f position=(%.5f, %.5f, %.5f)" % [
		st, -local_center.x * st, -local_pos.y * st, -local_center.z * st])
	var c := aabb.get_center()
	var r: float = max(aabb.size.x, max(aabb.size.y, aabb.size.z)) * 0.5
	c = Vector3(0.0, aabb.size.y * 0.5, 0.0)
	var views := {
		"front": Vector3(0.0, 0.15, 1.0),
		"side": Vector3(1.0, 0.15, 0.0),
		"top": Vector3(0.0, 1.0, 0.15),
		"close": Vector3(0.6, 0.35, 0.9),
	}
	for key in views:
		var dir: Vector3 = views[key] as Vector3
		var dist: float = (r * 1.5) if key == "close" else r * 3.2
		_cam.global_position = c + dir.normalized() * dist
		_cam.look_at(c, Vector3.UP)
		await _two_frames()
		_save("res://games/duckov/tools/_char_%s.png" % key)
	_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	_cam.size = 1.1
	_ground.visible = false
	var magenta := Color(1.0, 0.0, 1.0)
	_sky_mat.sky_top_color = magenta
	_sky_mat.sky_horizon_color = magenta
	_sky_mat.ground_horizon_color = magenta
	_sky_mat.ground_bottom_color = magenta
	_cam.global_position = Vector3(6.0, aabb.size.y * 0.5, 0.0)
	_cam.look_at(Vector3(0.0, aabb.size.y * 0.5, 0.0), Vector3.UP)
	await _two_frames()
	_save("res://games/duckov/tools/_char_measure.png")
	print("[view] done")
	get_tree().quit(0)


func _two_frames() -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw


func _save(path: String) -> void:
	var img := get_viewport().get_texture().get_image()
	print("[view] %s err=%d" % [path, img.save_png(path)])


# Walks the subtree and returns the AABB in this node's local space, skinning
# vertices with bone weights so skinned meshes land where they are drawn.
func compute_aabb(root_node: Node, use_bind_direct: bool, include_ao: bool) -> AABB:
	var skel := _find(root_node, "Skeleton3D") as Skeleton3D
	var skel_xf := _xf_to(root_node, skel) if skel != null else Transform3D.IDENTITY
	_lo = Vector3(1e9, 1e9, 1e9)
	_hi = Vector3(-1e9, -1e9, -1e9)
	_collect(root_node, Transform3D.IDENTITY, skel, skel_xf, use_bind_direct, include_ao)
	return AABB(_lo, _hi - _lo)


func _collect(n: Node, parent_xf: Transform3D, skel: Skeleton3D, skel_xf: Transform3D,
		use_bind_direct: bool, include_ao: bool) -> void:
	var n3 := n as Node3D
	var xf: Transform3D = parent_xf * n3.transform
	if n is BoneAttachment3D and skel != null:
		var ba := n as BoneAttachment3D
		var idx: int = ba.bone_idx
		if idx >= 0 and idx < skel.get_bone_count():
			xf = skel_xf * skel.get_bone_global_pose(idx)
	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		if include_ao or not mi.name.begins_with("FakeAO"):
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
								var bp: Transform3D = binds[bi] as Transform3D
								if bone_of < 0 or bone_of >= skel.get_bone_count():
									p += v * w
									continue
								var pose: Transform3D = skel.get_bone_global_pose(bone_of)
								var mtx: Transform3D = pose * (bp if use_bind_direct else bp.affine_inverse())
								p += (mtx * v) * w
						else:
							p = v
						var xf_use: Transform3D = xf if not skinned_surf else skel_xf
						var wv: Vector3 = xf_use * p
						_lo = _lo.min(wv)
						_hi = _hi.max(wv)
	for c in n.get_children():
		_collect(c, xf, skel, skel_xf, use_bind_direct, include_ao)


func _xf_to(from: Node, target: Node) -> Transform3D:
	var chain: Array = [target]
	var cur := target
	while cur != from and cur.get_parent() != null:
		cur = cur.get_parent()
		chain.append(cur)
	var xf := Transform3D.IDENTITY
	for i in range(chain.size() - 1, -1, -1):
		var n3 := chain[i] as Node3D
		xf = xf * n3.transform
	return xf


func _find(root_node: Node, cls: String) -> Node:
	if root_node.get_class() == cls:
		return root_node
	for c in root_node.get_children():
		var r := _find(c, cls)
		if r != null:
			return r
	return null
