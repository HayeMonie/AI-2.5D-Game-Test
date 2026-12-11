extends SceneTree
## 一次性诊断：烘焙出来的地形高度场，和原关卡物体（建筑 / 集装箱 / 草地 / 树）
## 的上下关系。回答"地形是不是把原物体盖住了 / 原物体是不是浮在地形上"。
##
## 用法: godot --headless --path <proj> --script res://games/duckov/tools/_diag_terrain_cover.gd

const RENDER := "res://games/duckov/scenes/world_render.scn"
const TERRAIN := "res://games/duckov/scenes/terrain.tscn"
const WORLD_TILES := preload("res://games/duckov/scripts/world_tiles.gd")

## 出生点（rust_zones_world.tres 的 spawn）与"近景"半径
const SPAWN := Vector2(227.7, -451.6)
const NEAR := 250.0
## 判定阈值（米）：顶部低于地形这么多算埋掉；底部高出地形这么多算悬空
const BURIED := 0.25
const FLOATING := 0.75
## 植被类名（用来单独看草 / 树这类"地表层"物件）
const PLANT := "(?i)tree|grass|bush|plant|vege|shrub|leaf|branch|fern|weed|crop"

var _done := false


func _process(_delta: float) -> bool:
	if _done:
		return true
	_done = true
	_audit()
	return true


func _audit() -> void:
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
	var wr: Rect2 = WORLD_TILES.world_rect()
	print("[diag] 高度场矩形 %s  格距 %.1f  %dx%d" % [
		str(rect), float(data.get("cell_size")), int(data.get("width")), int(data.get("depth"))])
	print("[diag] world_tiles 矩形 %s" % str(wr))

	var items: Array[Dictionary] = []
	_collect(level, items)
	print("[diag] 关卡渲染层网格实例 %d 个" % items.size())

	var all := AABB()
	var n_out := 0
	var n_buried := 0
	var n_partial := 0
	var n_float := 0
	var n_ok := 0
	var n_plant := 0
	var plants: Array[Dictionary] = []
	var near_rows: Array[String] = []
	var out_rows: Array[String] = []
	var plant_rx := RegEx.create_from_string(PLANT)

	for it in items:
		var ab: AABB = it["aabb"] as AABB
		var nm: String = it["name"] as String
		var mp: String = it["path"] as String
		if all.size == Vector3.ZERO:
			all = ab
		else:
			all = ab.merge(all)
		var c := Vector2(ab.get_center().x, ab.get_center().z)
		var is_plant: bool = plant_rx.search(nm) != null or plant_rx.search(mp) != null
		if is_plant:
			n_plant += 1
		if not rect.has_point(c):
			n_out += 1
			if out_rows.size() < 25:
				out_rows.append("[diag]   界外 %-34s 中心(%.0f, %.0f) y[%.2f, %.2f]" % [
					_short(nm), c.x, c.y, ab.position.y, ab.end.y])
			continue
		var h: float = terr.height_at(c.x, c.y)
		var d: float = c.distance_to(SPAWN)
		var tag := "ok"
		if ab.end.y < h - BURIED:
			tag = "埋掉"
			n_buried += 1
		elif ab.position.y < h - BURIED and ab.end.y < h + 0.15:
			tag = "半埋"
			n_partial += 1
		elif ab.position.y > h + FLOATING:
			tag = "悬空"
			n_float += 1
		else:
			n_ok += 1
		if is_plant and plants.size() < 40:
			plants.append({"d": d, "name": _short(nm), "c": c,
				"y0": ab.position.y, "y1": ab.end.y, "h": h, "tag": tag})
		if d < NEAR and tag != "ok" and near_rows.size() < 40:
			near_rows.append("[diag]   近景%-4s %-30s 中心(%.0f, %.0f) 物体y[%.2f, %.2f] 地形%.2f" % [
				tag, _short(nm), c.x, c.y, ab.position.y, ab.end.y, h])

	print("[diag] 渲染层整体 AABB %s" % str(all))
	print("[diag] 分类: 地形矩形外 %d  埋掉 %d  半埋 %d  悬空 %d  正常 %d（植被类 %d）" % [
		n_out, n_buried, n_partial, n_float, n_ok, n_plant])
	print("[diag] ---- 地形矩形外的物件（前 25） ----")
	for r in out_rows:
		print(r)
	print("[diag] ---- 出生点 %.0f m 内异常物件（前 40） ----" % NEAR)
	for r in near_rows:
		print(r)
	print("[diag] ---- 植被类物件（按离出生点距离，前 40） ----")
	plants.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["d"]) < float(b["d"]))
	for p in plants:
		print("[diag]   %-6s %-30s 中心(%.0f, %.0f) 距%.0f 物体y[%.2f, %.2f] 地形%.2f" % [
			p["tag"], p["name"], (p["c"] as Vector2).x, (p["c"] as Vector2).y,
			p["d"], p["y0"], p["y1"], p["h"]])
	quit(0)


## 渲染层是按网格分组的 MultiMesh，所以要把每个实例变换都摊开成一条 AABB。
## 渲染层是按网格分组的 MultiMesh，而烘出来的实例变换存在 LevelRender 脚本的
## instance_transforms 里（MultiMesh 自己的 buffer 是空的，读出来全是单位矩阵），
## 所以按 group_names / group_counts 顺序把变换一段段取出来。
func _collect(level: Node, out: Array[Dictionary]) -> void:
	var names: PackedStringArray = level.get("group_names") as PackedStringArray
	var counts: PackedInt32Array = level.get("group_counts") as PackedInt32Array
	var tf: PackedFloat32Array = level.get("instance_transforms") as PackedFloat32Array
	if names.is_empty() or tf.is_empty():
		print("[diag] 渲染层没有烘焙数据（group_names=%d transforms=%d）" % [
			names.size(), tf.size()])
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


func _short(s: String) -> String:
	s = s.replace("MeshInstance3D", "MI")
	return s.substr(0, mini(s.length(), 34))
