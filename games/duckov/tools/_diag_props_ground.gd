extends SceneTree
## 只统计"本来站在地面上的小物件"：包围盒够小（不是墙 / 大地块），底面贴着 y≈0。
## 这类东西如果顶面都钻到地形以下，才是真的被地形盖住；地下室 / 楼板上的家具不算。
## 用法: godot --headless --path <proj> --script res://games/duckov/tools/_diag_props_ground.gd

const RENDER := "res://games/duckov/scenes/world_render.scn"
const TERRAIN := "res://games/duckov/scenes/terrain.tscn"
## 物体尺寸上限（米）：超过就不是"摆在地面上的小物件"了
const MAX_SIZE := 6.0
## 底面高度窗口：贴地摆的物件底面基本都落在这个区间
const BOT_LO := -0.60
const BOT_HI := 0.60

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

	var n_all := 0
	var n_ok := 0
	var n_half := 0
	var n_buried := 0
	var n_open := 0
	var n_sheltered_buried := 0
	var hist := {}
	var spawn := Vector2(227.7, -451.6)
	var bands := [100.0, 200.0, 400.0, 800.0, 9999.0]
	var b_all := []
	var b_open := []
	for _b in bands:
		b_all.append(0)
		b_open.append(0)
	var worst: Array[Dictionary] = []
	# 先把所有"大件"（墙 / 楼板 / 屋顶）塞进粗网格，用来判断一个物件本来是不是
	# 就被别的东西罩着（室内 / 桥下），那种就算被地形没入也不算新损失
	var buckets := {}
	for it in items:
		var ab: AABB = it["aabb"]
		var s2: Vector3 = ab.size
		if s2.x < 2.0 or s2.y < 2.0 or s2.z < 2.0:
			continue
		var ix0: int = int(floor(ab.position.x / CELL))
		var ix1: int = int(floor(ab.end.x / CELL))
		var iz0: int = int(floor(ab.position.z / CELL))
		var iz1: int = int(floor(ab.end.z / CELL))
		if (ix1 - ix0) * (iz1 - iz0) > 40000:
			continue
		for ix in range(ix0, ix1 + 1):
			for iz in range(iz0, iz1 + 1):
				var kk := "%d,%d" % [ix, iz]
				if not buckets.has(kk):
					buckets[kk] = []
				(buckets[kk] as Array).append(ab)
	for it in items:
		var ab: AABB = it["aabb"]
		var s: Vector3 = ab.size
		if s.x > MAX_SIZE or s.y > MAX_SIZE or s.z > MAX_SIZE or s.y <= 0.02:
			continue
		var bot: float = ab.position.y
		if bot < BOT_LO or bot > BOT_HI:
			continue
		var c := Vector2(ab.get_center().x, ab.get_center().z)
		if not rect.has_point(c):
			continue
		var h: float = terr.height_at(c.x, c.y)
		n_all += 1
		var dc: float = c.distance_to(spawn)
		for bi in range(bands.size()):
			if dc <= bands[bi]:
				b_all[bi] += 1
				break
		if ab.end.y < h:
			n_buried += 1
			if not _sheltered(buckets, ab, c):
				n_open += 1
				var nm: String = (it["path"] as String).get_file()
				for bi in range(bands.size()):
					if dc <= bands[bi]:
						b_open[bi] += 1
						break
				hist[nm] = int(hist.get(nm, 0)) + 1
				if worst.size() < 30:
					worst.append({"d": h - bot, "p": c, "h": h, "bot": bot, "top": ab.end.y,
					"n": "%s<%s>" % [it["name"], (it["path"] as String).get_file()]})
			else:
				n_sheltered_buried += 1
		elif bot < h:
			n_half += 1
		else:
			n_ok += 1
	print("[pg] 贴地小物件 %d：完整露出 %d  半埋 %d  完全没入地形 %d" % [
		n_all, n_ok, n_half, n_buried])
	print("[pg] 其中\"露天、没被任何大件罩住\"却被地形没入的：%d  (被大件罩住的没入：%d)" % [
		n_open, n_sheltered_buried])
	for bi in range(bands.size()):
		print("[pg] 距出生点 <= %.0f m：贴地小物件 %d，其中露天却被完全没入 %d" % [bands[bi], b_all[bi], b_open[bi]])
	print("[pg] 露天没入按名字分组 top20:")
	var hk := hist.keys()
	hk.sort_custom(func(a: String, b: String) -> bool: return int(hist[a]) > int(hist[b]))
	for i in range(mini(hk.size(), 20)):
		print("[pg]   %-28s %d" % [hk[i], int(hist[hk[i]])])
	worst.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["d"]) > float(b["d"]))
	for w in worst:
		print("[pg]   没入 %.2f m  %-46s @(%.0f, %.0f) 物件[%.2f, %.2f] 地形%.2f" % [
			w["d"], (w["n"] as String).substr(0, mini((w["n"] as String).length(), 46)),
			(w["p"] as Vector2).x, (w["p"] as Vector2).y, w["bot"], w["top"], w["h"]])
	quit(0)


const CELL := 20.0


## 这个物件上方 / 周围有没有大件（屋顶 / 楼板 / 桥面）罩着它
func _sheltered(buckets: Dictionary, ab: AABB, c: Vector2) -> bool:
	var kk := "%d,%d" % [int(floor(c.x / CELL)), int(floor(c.y / CELL))]
	if not buckets.has(kk):
		return false
	var top: float = ab.end.y
	for x in (buckets[kk] as Array):
		var a: AABB = x as AABB
		if c.x < a.position.x or c.x > a.end.x or c.y < a.position.z or c.y > a.end.z:
			continue
		if a.position.y <= top + 0.2 and a.end.y >= top + 0.4:
			return true
	return false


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
