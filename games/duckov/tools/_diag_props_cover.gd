extends SceneTree
## 针对性诊断：截图里那几样东西（白色条桌 / 箱子 / 车 / 树）到底有没有被后加的地形埋掉。
## 判据只有一个：物体包围盒底面 y 和该点地形高度 h 的差 bottom_gap = y_min - h。
##   bottom_gap < -0.25  -> 底都陷进地形 25cm 以上 = 真被埋
##   bottom_gap >  0.75  -> 悬空（这种肯定看得见，不算被埋）
## 用法: godot --headless --path <proj> --script res://games/duckov/tools/_diag_props_cover.gd

const RENDER := "res://games/duckov/scenes/world_render.scn"
const TERRAIN := "res://games/duckov/scenes/terrain.tscn"

const SPAWN := Vector2(227.7, -451.6)
const NEAR := 300.0

## 分类：名字 -> 正则。注意排除 Streetlamp（"Streetlamp" 里含 "tree"）
const CATS := {
	"桌/台 bench|table": "(?i)(bench|table)",
	"箱/盒 box|crate": "(?i)(box|crate|case|barrel|container)",
	"车 car|vehicle|truck": "(?i)(car|vehicle|truck|jeep|bus)",
	"树 tree(非 lamp)": "(?i)tree",
	"路灯 lamp": "(?i)(lamp|street)",
}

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
	if data == null:
		print("[diag] 地形没有高度场数据")
		quit(1)
		return
	var rect: Rect2 = data.get("world_rect") as Rect2
	print("[diag] 高度场矩形 %s cell=%.1f" % [str(rect), float(data.get("cell_size"))])

	var items: Array[Dictionary] = []
	_collect(level, items)
	print("[diag] 烘焙层实例 %d 个" % items.size())

	for cat in CATS:
		var rx := RegEx.create_from_string(CATS[cat])
		var n := 0
		var n_buried := 0
		var n_half := 0
		var n_float := 0
		var n_ok := 0
		var n_out := 0
		var worst: Array[Dictionary] = []
		var near_rows: Array[String] = []
		for it in items:
			var nm: String = it["name"]
			var mp: String = it["path"]
			if cat == "树 tree(非 lamp)":
				if rx.search(nm) == null and rx.search(mp) == null:
					continue
				var lamp := RegEx.create_from_string("(?i)(lamp|street)")
				if lamp.search(nm) != null or lamp.search(mp) != null:
					continue
			elif rx.search(nm) == null and rx.search(mp) == null:
				continue
			n += 1
			var ab: AABB = it["aabb"]
			var label: String = nm
			if not mp.is_empty():
				label = "%s<%s>" % [nm, mp.get_file()]
			var c := Vector2(ab.get_center().x, ab.get_center().z)
			if not rect.has_point(c):
				n_out += 1
				continue
			var h: float = terr.height_at(c.x, c.y)
			var gap: float = ab.position.y - h
			var tag := "ok"
			if ab.end.y < h - 0.25:
				tag = "埋掉"
				n_buried += 1
			elif gap < -0.25:
				tag = "半埋"
				n_half += 1
			elif gap > 0.75:
				tag = "悬空"
				n_float += 1
			else:
				n_ok += 1
			var d: float = c.distance_to(SPAWN)
			if tag == "埋掉" and worst.size() < 12:
				worst.append({"d": d, "name": label, "c": c, "y0": ab.position.y,
					"y1": ab.end.y, "h": h, "gap": gap})
			if d < NEAR and near_rows.size() < 14:
				near_rows.append("[diag]     %-4s %-46s 中心(%.0f,%.0f) 底%.2f 顶%.2f 地形%.2f 底差%+.2f" % [
					tag, label.substr(0, mini(label.length(), 46)), c.x, c.y,
					ab.position.y, ab.end.y, h, gap])
		print("[diag] == %s : 合计 %d （矩形外 %d）" % [cat, n, n_out])
		print("[diag]    埋掉 %d  半埋 %d  悬空 %d  正常 %d" % [n_buried, n_half, n_float, n_ok])
		for r in near_rows:
			print(r)
		worst.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return float(a["d"]) < float(b["d"]))
		for w in worst:
			print("[diag]    最差埋掉 %-46s 中心(%.0f,%.0f) 底%.2f 顶%.2f 地形%.2f 底差%+.2f 距出生点%.0f" % [
				(w["name"] as String).substr(0, mini((w["name"] as String).length(), 46)),
				(w["c"] as Vector2).x, (w["c"] as Vector2).y, w["y0"], w["y1"], w["h"], w["gap"], w["d"]])
	quit(0)


func _collect(level: Node, out: Array[Dictionary]) -> void:
	var names: PackedStringArray = level.get("group_names") as PackedStringArray
	var counts: PackedInt32Array = level.get("group_counts") as PackedInt32Array
	var tf: PackedFloat32Array = level.get("instance_transforms") as PackedFloat32Array
	if names.is_empty() or tf.is_empty():
		print("[diag] 烘焙层没有数据")
		return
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
