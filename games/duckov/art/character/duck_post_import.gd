@tool
extends EditorScenePostImport
# DuckV2_2.fbx keeps its geometry ~0.177 units behind the file's root node.
# player.tscn scales the model by 108.79, so that gap turns into 19.3 metres and
# the instance has to be pushed +19.3 m along +Z to look centred -- which leaves
# the Duck node's own pivot (its rotate gizmo) 19.3 m in front of the bird.
# Baking the re-centring into the import instead lets Duck's transform stay a
# pure scale, so the node origin sits on the model's central vertical axis with
# the feet on y = 0.
#
# The horizontal centre comes from the rig, not from a bounding box: the Hip bone
# sits at the character's core, while the AABB / area centroid get dragged up to
# a third of a metre forward by the outstretched wing, the beak and the slung
# gun, which parks the pivot in front of the bird's chest.
# Vertical placement: every body vertex goes down until the feet rest on y = 0.

const PIVOT_BONE := "Hip"
# decorative / held meshes that must not influence the ground contact
const GROUND_SKIP := ["FakeAO"]
## The fbx carries Unity material names but no textures, so every surface lands
## in Godot as an untextured default material. The real setups live next to the
## fbx as DuckV2_2_<Unity material name>.material.tres; hook them up here.
const MAT_PATTERN := "res://games/duckov/art/character/DuckV2_2_%s.material.tres"


func _post_import(scene: Node) -> Object:
	var art := scene.get_node_or_null("Art") as Node3D
	var body := scene.get_node_or_null("Art/DuckV2_2") as Node3D
	var skel := _find(scene, "Skeleton3D") as Skeleton3D
	if art == null or body == null or skel == null:
		push_warning("[duckov] post-import: unexpected duck hierarchy, left untouched")
		return scene

	var hip: int = skel.find_bone(PIVOT_BONE)
	if hip < 0:
		push_warning("[duckov] post-import: no %s bone, left untouched" % PIVOT_BONE)
		return scene
	var skel_xf := _xf_from(scene, skel)
	var pivot: Vector3 = skel_xf * skel.get_bone_global_pose(hip).origin

	var min_y := 1e9
	var found := false
	for n in _walk(scene):
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		if _skipped(mi.name):
			continue
		found = true
		var own_xf := _xf_from(scene, mi)
		for t in _triangles(mi, skel, skel_xf, own_xf):
			for q in t:
				var v: Vector3 = q as Vector3
				min_y = minf(min_y, v.y)
	if not found:
		push_warning("[duckov] post-import: no duck geometry found, left untouched")
		return scene

	var shift := Vector3(-pivot.x, -min_y, -pivot.z)
	var t: Transform3D = body.transform
	t.origin += art.transform.basis.inverse() * shift
	body.transform = t
	_apply_materials(scene)
	print("[duckov] post-import: pivot on %s%s shift=%s" % [PIVOT_BONE, str(pivot), str(shift)])
	return scene


func _apply_materials(scene: Node) -> void:
	var cache := {}
	var missing := {}
	var applied := 0
	for n in _walk(scene):
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var mesh: Mesh = mi.mesh
		for s in mesh.get_surface_count():
			var sm := mesh.surface_get_material(s)
			if sm == null:
				continue
			var nm: String = sm.resource_name
			if nm == "":
				continue
			if not cache.has(nm):
				var path := MAT_PATTERN % nm
				cache[nm] = load(path) as Material if ResourceLoader.exists(path) else null
				if cache[nm] == null:
					missing[nm] = true
			var mat := cache[nm] as Material
			if mat != null:
				mi.set_surface_override_material(s, mat)
				applied += 1
	print("[duckov] post-import: materials applied=%d missing=%s" % [applied, str(missing.keys())])


func _skipped(name: String) -> bool:
	for p in GROUND_SKIP:
		var s := p as String
		if name.begins_with(s):
			return true
	return false


func _triangles(mi: MeshInstance3D, skel: Skeleton3D, skel_xf: Transform3D, own_xf: Transform3D) -> Array:
	var out: Array = []
	var m: Mesh = mi.mesh
	var skinned: bool = mi.skin != null
	var binds: Array = []
	if skinned:
		for b in mi.skin.get_bind_count():
			binds.append(mi.skin.get_bind_pose(b))
	for s in m.get_surface_count():
		var arrs: Array = m.surface_get_arrays(s)
		var vs: PackedVector3Array = arrs[Mesh.ARRAY_VERTEX] as PackedVector3Array
		var idx: PackedInt32Array = arrs[Mesh.ARRAY_INDEX] as PackedInt32Array
		var bs := PackedInt32Array()
		var ws := PackedFloat32Array()
		if arrs[Mesh.ARRAY_BONES] != null:
			bs = arrs[Mesh.ARRAY_BONES] as PackedInt32Array
			ws = arrs[Mesh.ARRAY_WEIGHTS] as PackedFloat32Array
		var use_skin: bool = skinned and bs.size() > 0
		var count: int = idx.size() if idx.size() > 0 else vs.size()
		var tri: Array = []
		for k in count:
			var vi: int = idx[k] if idx.size() > 0 else k
			var pt := Vector3.ZERO
			if use_skin:
				var base: int = vi * 4
				for b in 4:
					var w: float = ws[base + b] if ws.size() > base + b else 0.0
					if w <= 0.0:
						continue
					var bi: int = bs[base + b]
					var bone_of: int = mi.skin.get_bind_bone(bi) if bi < binds.size() else -1
					if bone_of < 0 or bone_of >= skel.get_bone_count():
						pt += vs[vi] * w
						continue
					var bp: Transform3D = binds[bi] as Transform3D
					pt += (skel.get_bone_global_pose(bone_of) * bp.affine_inverse() * vs[vi]) * w
			else:
				pt = vs[vi]
			tri.append((skel_xf if use_skin else own_xf) * pt)
			if tri.size() == 3:
				out.append(tri)
				tri = []
	return out


func _xf_from(root: Node, n: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur: Node = n
	while cur != null and cur != root:
		var n3 := cur as Node3D
		if n3 != null:
			xf = n3.transform * xf
		cur = cur.get_parent()
	return xf


func _walk(n: Node) -> Array:
	var out: Array = [n]
	for c in n.get_children():
		out.append_array(_walk(c))
	return out


func _find(n: Node, cls: String) -> Node:
	if n.get_class() == cls:
		return n
	for c in n.get_children():
		var r := _find(c, cls)
		if r != null:
			return r
	return null
