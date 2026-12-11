extends SceneTree
## MAP.0 一次性诊断：两份 .scn 产物是不是语义等价的（M-02 复现性）。
## 用法:
##   godot --headless --path . --script res://games/duckov/tools/_map0_scn_cmp.gd -- --a res://x.scn --b res://y.scn
var _a: String = ""
var _b: String = ""


func _init() -> void:
	_a = _arg("--a", "")
	_b = _arg("--b", "")
	if _a.is_empty() or _b.is_empty():
		print("[scn-cmp] 需要 --a 和 --b")
		quit(2)
		return
	var sa := _load(_a)
	var sb := _load(_b)
	if sa == null or sb == null:
		quit(2)
		return
	print("[scn-cmp] 节点数 a=%d b=%d" % [sa.get_node_count(), sb.get_node_count()])
	var diff := 0
	var n := mini(sa.get_node_count(), sb.get_node_count())
	for i in n:
		var na: String = sa.get_node_name(i)
		var nb: String = sb.get_node_name(i)
		if na != nb:
			if diff < 10:
				print("[scn-cmp] #%d 名字不同：%s != %s" % [i, na, nb])
			diff += 1
			continue
		var pa := _props(sa, i)
		var pb := _props(sb, i)
		for k in pa:
			if not pb.has(k):
				if diff < 10:
					print("[scn-cmp] #%d(%s) 只有 a 有属性 %s" % [i, na, k])
				diff += 1
				continue
			if not _same(pa[k], pb[k]):
				if diff < 10:
					print("[scn-cmp] #%d(%s).%s 不同：%s != %s" % [
						i, na, k, _short(pa[k]), _short(pb[k])])
				diff += 1
		for k in pb:
			if not pa.has(k):
				if diff < 10:
					print("[scn-cmp] #%d(%s) 只有 b 有属性 %s" % [i, na, k])
				diff += 1
	print("[scn-cmp] 语义差异 %d 处（%s）" % [diff, "等价" if diff == 0 else "不等价"])
	quit(0)


func _load(p: String) -> SceneState:
	if not FileAccess.file_exists(p):
		print("[scn-cmp] 文件不存在：%s" % p)
		return null
	var raw := load(p)
	if not (raw is PackedScene):
		print("[scn-cmp] 不是 PackedScene：%s" % p)
		return null
	return (raw as PackedScene).get_state()


func _props(st: SceneState, i: int) -> Dictionary:
	var out: Dictionary = {}
	for p in st.get_node_property_count(i):
		out[st.get_node_property_name(i, p)] = st.get_node_property_value(i, p)
	return out


func _same(a: Variant, b: Variant) -> bool:
	if a is ConcavePolygonShape3D and b is ConcavePolygonShape3D:
		return (a as ConcavePolygonShape3D).get_faces() == (b as ConcavePolygonShape3D).get_faces()
	if a is HeightMapShape3D and b is HeightMapShape3D:
		var ha := a as HeightMapShape3D
		var hb := b as HeightMapShape3D
		return ha.map_width == hb.map_width and ha.map_depth == hb.map_depth \
			and ha.map_data == hb.map_data
	if a is MultiMesh and b is MultiMesh:
		return _mm_same(a as MultiMesh, b as MultiMesh)
	if a is Resource and b is Resource:
		return (a as Resource).resource_path == (b as Resource).resource_path \
			and (a as Resource).resource_name == (b as Resource).resource_name
	if a is PackedFloat32Array and b is PackedFloat32Array:
		var fa := a as PackedFloat32Array
		var fb := b as PackedFloat32Array
		if fa.size() != fb.size():
			return false
		for i in fa.size():
			if fa[i] != fb[i]:
				return false
		return true
	if a is PackedVector3Array and b is PackedVector3Array:
		return (a as PackedVector3Array) == (b as PackedVector3Array)
	return a == b


## MultiMesh 比内容不比对象：分两次烘出来的必然是两个不同对象
func _mm_same(a: MultiMesh, b: MultiMesh) -> bool:
	if a.instance_count != b.instance_count or a.visible_instance_count != b.visible_instance_count:
		return false
	if a.transform_format != b.transform_format or a.use_colors != b.use_colors:
		return false
	if a.mesh == null or b.mesh == null or a.mesh.resource_name != b.mesh.resource_name:
		return false
	for i in a.instance_count:
		if a.get_instance_transform(i) != b.get_instance_transform(i):
			return false
	return true


func _short(v: Variant) -> String:
	var s := str(v)
	return s.substr(0, mini(s.length(), 90))


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if (args[i] as String) == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback
