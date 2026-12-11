extends SceneTree
## MAP.0 临时诊断：两份 ArrayMesh 资源逐顶点对拍（world 共享产物回归用）。
## 用途：确认重跑烘焙后的 mesh_world 与回归前的备份在几何上是否等价
## （Godot 新版保存时会多写 mesh_sdf 等字段，字节不同不代表几何变了）。
##   -- --a res://games/duckov/art/level/terrain_mesh_world.res \
##      --b res://tools/_out/_map0_bak/terrain_mesh_world.res
var _a := ""
var _b := ""


func _init() -> void:
	_a = _arg("--a", "")
	_b = _arg("--b", "")


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if (args[i] as String) == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback


func _stat(mesh: ArrayMesh) -> Dictionary:
	var d := {
		"surfaces": mesh.get_surface_count(),
		"verts": 0,
		"idx": 0,
		"aabb": AABB(),
		"sum": 0.0,
		"max_abs_y": 0.0,
	}
	var aabb := AABB()
	var sum := 0.0
	var verts := 0
	var idx := 0
	var max_abs_y := 0.0
	var first := true
	for s in mesh.get_surface_count():
		var arr := mesh.surface_get_arrays(s)
		var p: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var ii: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		verts += p.size()
		idx += ii.size()
		for v in p:
			if first:
				aabb = AABB(v, Vector3.ZERO)
				first = false
			else:
				aabb = aabb.expand(v)
			sum += v.y
			max_abs_y = max(max_abs_y, absf(v.y))
	d["verts"] = verts
	d["idx"] = idx
	d["aabb"] = aabb
	d["sum"] = sum
	d["max_abs_y"] = max_abs_y
	return d


func _initialize() -> void:
	var A = load(_a)
	var B = load(_b)
	if A == null or B == null:
		print("[mesh-cmp] read-fail %s / %s" % [_a, _b])
		quit(2)
		return
	var sa := _stat(A)
	var sb := _stat(B)
	print("[mesh-cmp] a surfaces=%d verts=%d idx=%d sum_y=%.3f max|y|=%.3f aabb=%s" % [
		sa["surfaces"], sa["verts"], sa["idx"], sa["sum"], sa["max_abs_y"], str(sa["aabb"])])
	print("[mesh-cmp] b surfaces=%d verts=%d idx=%d sum_y=%.3f max|y|=%.3f aabb=%s" % [
		sb["surfaces"], sb["verts"], sb["idx"], sb["sum"], sb["max_abs_y"], str(sb["aabb"])])
	var same := true
	for k in ["surfaces", "verts", "idx", "max_abs_y"]:
		if sa[k] != sb[k]:
			same = false
			print("[mesh-cmp] DIFF %s: %s vs %s" % [k, str(sa[k]), str(sb[k])])
	var dy: float = absf(sa["sum"] - sb["sum"])
	print("[mesh-cmp] sum_y diff = %.6f (over %d verts)" % [dy, sa["verts"]])
	var box_a: AABB = sa["aabb"]
	var box_b: AABB = sb["aabb"]
	if box_a.position.distance_to(box_b.position) > 0.001 or box_a.size.distance_to(box_b.size) > 0.001:
		same = false
		print("[mesh-cmp] DIFF aabb")
	print("[mesh-cmp] GEOMETRY %s" % ("SAME" if same else "DIFFERENT"))
	quit(0 if same else 1)
