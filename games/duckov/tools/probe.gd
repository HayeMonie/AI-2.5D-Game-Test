extends Node3D
# Diagnostic: prints bone XZ positions plus three candidate "centre" measures for
# the character body, all relative to the Player origin.
# Usage: godot --headless --path <proj> res://games/duckov/tools/probe.tscn

const PLAYER := "res://games/duckov/scenes/player.tscn"
const BONES := ["Hip", "Spine.002", "Head", "Tail.001", "Tail.002", "Foot.L.001", "Foot.R.001"]
const PROPS := ["MachineGun", "Sphere", "Capsule", "FakeAO"]

var _skel: Skeleton3D = null


func _ready() -> void:
	var p := (load(PLAYER) as PackedScene).instantiate() as Node3D
	add_child(p)
	var duck := p.get_node("Duck") as Node3D
	_skel = _find(duck, "Skeleton3D") as Skeleton3D
	print("[p] --- bones (x, z) relative to player ---")
	for b in BONES:
		var s := b as String
		var i: int = _skel.find_bone(s)
		if i < 0:
			print("[p] %-12s not found" % s)
			continue
		var w: Vector3 = p.to_local(_skel.global_transform * _skel.get_bone_global_pose(i).origin)
		print("[p] %-12s x=%7.3f  z=%7.3f  y=%6.3f" % [s, w.x, w.z, w.y])

	var lo := Vector2(1e9, 1e9)
	var hi := Vector2(-1e9, -1e9)
	var sa := 0.0
	var sc := Vector2.ZERO
	var vsum := Vector2.ZERO
	var vn := 0
	for n in _all(duck):
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var skip := false
		for pre in PROPS:
			if mi.name.begins_with(pre as String):
				skip = true
		if skip:
			continue
		for t in _tris(mi, p):
			for q in t:
				var v: Vector3 = q as Vector3
				lo = lo.min(Vector2(v.x, v.z))
				hi = hi.max(Vector2(v.x, v.z))
				vsum += Vector2(v.x, v.z)
				vn += 1
			var p0: Vector3 = t[0] as Vector3
			var p1: Vector3 = t[1] as Vector3
			var p2: Vector3 = t[2] as Vector3
			var a: float = absf((p1.x - p0.x) * (p2.z - p0.z) - (p2.x - p0.x) * (p1.z - p0.z)) * 0.5
			sa += a
			sc += a * Vector2((p0.x + p1.x + p2.x) / 3.0, (p0.z + p1.z + p2.z) / 3.0)
	print("[p] --- body (props excluded) ---")
	print("[p] xz extent  min=%s max=%s" % [str(lo), str(hi)])
	print("[p] extent centre      = %s" % str((lo + hi) * 0.5))
	print("[p] area-weighted centroid = %s" % str(sc / sa))
	print("[p] vertex average     = %s" % str(vsum / float(vn)))
	get_tree().quit(0)


func _tris(mi: MeshInstance3D, root: Node3D) -> Array:
	var out: Array = []
	var skinned: bool = mi.skin != null and _skel != null
	var binds: Array = []
	if skinned:
		for b in mi.skin.get_bind_count():
			binds.append(mi.skin.get_bind_pose(b))
	var m: Mesh = mi.mesh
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
		var skel_xf: Transform3D = _skel.global_transform
		var own_xf: Transform3D = mi.global_transform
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
					if bone_of < 0 or bone_of >= _skel.get_bone_count():
						pt += vs[vi] * w
						continue
					var bp: Transform3D = binds[bi] as Transform3D
					pt += (_skel.get_bone_global_pose(bone_of) * bp.affine_inverse() * vs[vi]) * w
			else:
				pt = vs[vi]
			tri.append(root.to_local((skel_xf if use_skin else own_xf) * pt))
			if tri.size() == 3:
				out.append(tri)
				tri = []
	return out


func _all(n: Node) -> Array:
	var out: Array = [n]
	for c in n.get_children():
		out.append_array(_all(c))
	return out


func _find(n: Node, cls: String) -> Node:
	if n.get_class() == cls:
		return n
	for c in n.get_children():
		var r := _find(c, cls)
		if r != null:
			return r
	return null
