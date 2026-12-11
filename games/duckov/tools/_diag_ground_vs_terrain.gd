extends SceneTree
## 决定性对比：烘焙出来的地形高度场 vs 原关卡自己的地面网格（同一套 GROUND_NAME 规则）。
## 如果 地形 ≈ 原地面 - 0.05，说明地形是按原地面铺的，没盖住任何东西；
## 如果某些格子地形明显高于原地面，那些地方才是真的被填高了。
## 用法: godot --headless --path <proj> --script res://games/duckov/tools/_diag_ground_vs_terrain.gd

const RENDER := "res://games/duckov/scenes/world_render.scn"
const TERRAIN := "res://games/duckov/scenes/terrain.tscn"
## 和 tools/bake_terrain.gd 里挑地面用的同一条正则
const GROUND_NAME := "(?i)terrain|road|ground|floor|plat|bridge|moulder|polybrush|track|pavement"
const CELL := 20.0

var _done := false


func _process(_d: float) -> bool:
	if _done:
		return true
	_done = true
	_run()
	return true


func _run() -> void:
	var terr := (load(TERRAIN) as PackedScene).instantiate()
	root.add_child(terr)
	var level := (load(RENDER) as PackedScene).instantiate()
	root.add_child(level)
	var data = terr.get("data")
	var rect: Rect2 = data.get("world_rect") as Rect2

	var items: Array[Dictionary] = []
	_collect(level, items)
	print("[gvt] 实例 %d" % items.size())

	var grx := RegEx.create_from_string(GROUND_NAME)
	var buckets := {}
	var n_ground := 0
	for it in items:
		var nm: String = it["name"]
		var mp: String = it["path"]
		if grx.search(nm) == null and grx.search(mp) == null:
			continue
		n_ground += 1
		var ab: AABB = it["aabb"]
		var ix0: int = int(floor(ab.position.x / CELL))
		var ix1: int = int(floor(ab.end.x / CELL))
		var iz0: int = int(floor(ab.position.z / CELL))
		var iz1: int = int(floor(ab.end.z / CELL))
		if (ix1 - ix0) * (iz1 - iz0) > 40000:
			continue
		for ix in range(ix0, ix1 + 1):
			for iz in range(iz0, iz1 + 1):
				var k := "%d,%d" % [ix, iz]
				if not buckets.has(k):
					buckets[k] = []
				(buckets[k] as Array).append(ab)
	print("[gvt] 地面类实例 %d，网格桶 %d" % [n_ground, buckets.size()])

	var n := 0
	var n_noground := 0
	var n_high := 0
	var n_low := 0
	var n_same := 0
	var sum := 0.0
	var sum_low := 0.0
	var n_high_low := 0
	var n_low_low := 0
	var n_same_low := 0
	var worst: Array[Dictionary] = []
	var x: float = rect.position.x
	while x < rect.end.x:
		var z: float = rect.position.y
		while z < rect.end.y:
			var top: float = -1.0e9
			var low: float = 1.0e9
			var found := false
			var key := "%d,%d" % [int(floor(x / CELL)), int(floor(z / CELL))]
			if buckets.has(key):
				for ab in (buckets[key] as Array):
					var a: AABB = ab as AABB
					if x < a.position.x or x > a.end.x or z < a.position.z or z > a.end.z:
						continue
					found = true
					if a.end.y > top:
						top = a.end.y
					if a.end.y < low:
						low = a.end.y
			var h: float = terr.height_at(x, z)
			n += 1
			if not found:
				n_noground += 1
				z += CELL
				continue
			var d: float = h - top
			var dl: float = h - low
			sum += d
			sum_low += dl
			if d > 0.5:
				n_high += 1
				if worst.size() < 24:
					worst.append({"d": d, "p": Vector2(x, z), "h": h, "top": top})
			elif d < -0.5:
				n_low += 1
			else:
				n_same += 1
			if dl > 0.5:
				n_high_low += 1
			elif dl < -0.5:
				n_low_low += 1
			else:
				n_same_low += 1
			z += CELL
		x += CELL
	print("[gvt] 采样 %d 点：无原地面 %d  地形≈地面(|差|<0.5) %d  地形高>0.5m %d  地形低>0.5m %d" % [
		n, n_noground, n_same, n_high, n_low])
	print("[gvt] 按最低一层地面比：地形≈地面 %d  地形高>0.5m %d  地形低>0.5m %d" % [
		n_same_low, n_high_low, n_low_low])
	if n - n_noground > 0:
		print("[gvt] 平均 (地形 - 原地面顶) = %+.3f m" % (sum / float(n - n_noground)))
		print("[gvt] 平均 (地形 - 最低地面顶) = %+.3f m" % (sum_low / float(n - n_noground)))
	worst.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["d"]) > float(b["d"]))
	for w in worst:
		print("[gvt]   地形高出 %+.2f m @ (%.0f, %.0f) 地形%.2f 原地面顶%.2f" % [
			w["d"], (w["p"] as Vector2).x, (w["p"] as Vector2).y, w["h"], w["top"]])

	# 抽查诊断里报"埋掉"的那几个点：原地面对比
	print("[gvt] ---- 抽查点 ----")
	for p in [Vector2(315.0, -350.0), Vector2(481.0, -347.0), Vector2(155.0, -301.0),
			Vector2(227.7, -451.6), Vector2(573.0, -419.0)]:
		var top2 := -1.0e9
		var bot2 := 1.0e9
		var cnt := 0
		var k2 := "%d,%d" % [int(floor(p.x / CELL)), int(floor(p.y / CELL))]
		if buckets.has(k2):
			for ab in (buckets[k2] as Array):
				var a: AABB = ab as AABB
				if p.x < a.position.x or p.x > a.end.x or p.y < a.position.z or p.y > a.end.z:
					continue
				cnt += 1
				if a.end.y > top2:
					top2 = a.end.y
				if a.position.y < bot2:
					bot2 = a.position.y
		print("[gvt]   (%.0f, %.0f) 地形 %.2f  原地面实例 %d 顶 %.2f 底 %.2f" % [
			p.x, p.y, terr.height_at(p.x, p.y), cnt, top2, bot2])
	quit(0)


func _collect(level: Node, out: Array[Dictionary]) -> void:
	var names: PackedStringArray = level.get("group_names") as PackedStringArray
	var counts: PackedInt32Array = level.get("group_counts") as PackedInt32Array
	var tf: PackedFloat32Array = level.get("instance_transforms") as PackedFloat32Array
	var k := 0
	for gi in range(names.size()):
		var mmi := level.get_node_or_null(names[gi]) as MultiMeshInstance3D
		if mmi == null or mmi.multimesh == null or mmi.multimesh.mesh == null:
			k += int(counts[gi])
			continue
		var base: AABB = mmi.multimesh.mesh.get_aabb()
		var path: String = mmi.multimesh.mesh.resource_path
		for _i in range(int(counts[gi])):
			var o: int = k * 12
			k += 1
			if o + 11 >= tf.size():
				continue
			var xf := Transform3D(
				Vector3(tf[o], tf[o + 1], tf[o + 2]),
				Vector3(tf[o + 3], tf[o + 4], tf[o + 5]),
				Vector3(tf[o + 6], tf[o + 7], tf[o + 8]),
				Vector3(tf[o + 9], tf[o + 10], tf[o + 11]))
			out.append({"name": names[gi], "path": path, "aabb": xf * base})
