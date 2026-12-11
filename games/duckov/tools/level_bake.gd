extends SceneTree
## MAP.0 / M-02 —— 参数化烘焙：输入一个 level id，输出这个 id 的两份产物。
##
## 与 bake_level.gd 的关系：bake_level.gd 是"拼图世界"的烘焙器（读
## world_tiles.gd、固定输出 world_render/world_collision），归另一位同事改；
## 本脚本是"量产链路"的烘焙器，id 由 LevelConfig 驱动，产物落在
## `scenes/levels/<id>/`，两者不冲突。
##
## 一条 config 走完的事：
##   拼图     cfg.tiles（偏移 / 剔除框）
##   分类     cfg.mesh_rules（M-03，每条都带 reason，写 nocollision.csv）
##   门洞     cfg.door_spec（M-08，写 doors.csv / carve.csv）
##   碰撞     cfg.collision_spec（M-04，预算 / 分层）
##   出生点   cfg.spawn_spec（M-01，cfg.spawn 有值就直接用）
##   产物     cfg.render_out / cfg.collision_out
##
## 用法:
##   godot --headless --path . --script res://games/duckov/tools/level_bake.gd -- --level level_synth
##   BAKE_DRY=1 同命令行 → 只出报告不写盘

const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")
const LevelConfig := preload("res://games/duckov/scripts/level/level_config.gd")
const LevelField := preload("res://games/duckov/scripts/level/level_field.gd")
const RENDER_SCRIPT := "res://games/duckov/scripts/level_render.gd"
const COLLISION_SCRIPT := "res://games/duckov/scripts/level_collision.gd"

var _cfg: LevelConfig = null
var _dry := false
var _errors: Array[String] = []
## 每个网格实例一份：{name, mesh, xf, ab, tile, cls}
var _inst: Array[Dictionary] = []
var _prisms: Array[AABB] = []
var _prism_meta: Array[Dictionary] = []
var _doors: Array[Dictionary] = []
var _nosolid: Array[Dictionary] = []
var _carves: Array[Dictionary] = []
var _culled := 0
var _dup_tris := 0
var _spawn_pick: Dictionary = {}
var _re_rcarve: RegEx = null
var _re_rskip: RegEx = null
var _re_struct: RegEx = null


func _initialize() -> void:
	_dry = OS.get_environment("BAKE_DRY") == "1"
	var id := _arg("--level", LevelRegistry.current_id())
	_cfg = LevelRegistry.load_config(id)
	if _cfg == null:
		print("[level-bake] FAIL 配置不存在：%s" % LevelRegistry.config_path(id))
		quit(2)
		return
	var t0 := Time.get_ticks_msec()
	_collect()
	_classify()
	_build_prisms()
	var ab := _build_collision()
	var groups := _build_render()
	_write_reports(ab)
	print("[level-bake] id=%s tiles=%d 实例=%d 剔除=%d 分组=%d 碰撞体=%d 三角=%d 门洞=%d 失败=%d 用时=%dms" % [
		_cfg.id, _cfg.tile_count(), _inst.size(), _culled, groups,
		ab.get("bodies", 0) as int, ab.get("tris", 0) as int, _prisms.size(),
		_errors.size(), Time.get_ticks_msec() - t0])
	for e in _errors:
		print("[level-bake] 错误：%s" % e)
	quit(1 if not _errors.is_empty() else 0)


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if (args[i] as String) == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback


# ---------- 1) 拼图：实例化每张 tile 并平移 ----------

func _collect() -> void:
	for ti in _cfg.tile_count():
		var path := _cfg.tile_scene(ti)
		if not FileAccess.file_exists(path):
			_errors.append("源场景不存在：%s" % path)
			continue
		var ps := load(path)
		if not (ps is PackedScene):
			_errors.append("源场景不是 PackedScene：%s" % path)
			continue
		var root := (ps as PackedScene).instantiate()
		var base := Transform3D(Basis.IDENTITY, _cfg.tile_offset(ti))
		var cull := _cfg.tile_cull(ti)
		var found: Array[Dictionary] = []
		_walk(root, Transform3D.IDENTITY, found)
		for f in found:
			var local: Transform3D = f["xf"] as Transform3D
			var mi: MeshInstance3D = f["node"] as MeshInstance3D
			var mesh: Mesh = mi.mesh
			if mesh == null:
				continue
			var lab: AABB = local * mesh.get_aabb()
			if cull != Rect2() and not cull.has_point(Vector2(lab.get_center().x, lab.get_center().z)):
				_culled += 1
				continue
			var xf := base * local
			_inst.append({
				"name": mi.name, "mesh": mesh, "xf": xf,
				"ab": xf * mesh.get_aabb(), "tile": ti,
			})
		print("[level-bake] 拼图：tile#%d %s -> 累计实例 %d" % [
			ti, _cfg.tile_name(ti), _inst.size()])
		root.free()


func _walk(n: Node, xf: Transform3D, out: Array[Dictionary]) -> void:
	var nx := xf
	if n is Node3D:
		nx = xf * (n as Node3D).transform
	if n is MeshInstance3D:
		out.append({"node": n, "xf": nx})
	for c in n.get_children():
		_walk(c, nx, out)


# ---------- 2) 分类（M-03） ----------

func _classify() -> void:
	for i in _inst.size():
		var d: Dictionary = _inst[i]
		var cls: Dictionary = _cfg.mesh_rules.collision_of(d["name"] as String, (d["ab"] as AABB).size)
		d["cls"] = cls
		_inst[i] = d
		if not (cls["solid"] as bool):
			_nosolid.append({
				"name": d["name"], "category": cls["category_name"],
				"reason": cls["reason"], "footprint": cls["footprint"],
			})


# ---------- 3) 门洞 prism（M-08） ----------

func _build_prisms() -> void:
	var ds: Resource = _cfg.door_spec
	for d in _inst:
		var cls: Dictionary = d["cls"] as Dictionary
		if (cls["category_name"] as String) != "door":
			continue
		var ab: AABB = d["ab"] as AABB
		var s: Vector3 = ab.size
		var w := maxf(s.x, s.z)
		var t := minf(s.x, s.z)
		var h := s.y
		var keep: bool = (w >= ds.door_min_w and w <= ds.door_max_w
			and h >= ds.door_min_h and h <= ds.door_max_h and t <= ds.door_max_t)
		if not keep:
			_doors.append({"name": d["name"], "w": w, "h": h, "t": t, "keep": false,
				"box": AABB()})
			continue
		var cw := clampf(w + 2.0 * ds.carve_w_pad, ds.carve_min_w, ds.carve_w_max)
		var ch := clampf(ds.carve_h, ds.carve_h, ds.carve_h_max)
		var ct := clampf(t + 2.0 * ds.carve_pad, t, ds.carve_t_max)
		var bottom: float = ab.position.y + ds.carve_bottom - ds.carve_under
		var box := AABB()
		box.position = Vector3(ab.get_center().x - cw * 0.5, bottom, ab.get_center().z - cw * 0.5)
		box.size = Vector3(cw, ch + ds.carve_under, cw)
		# 薄的那一边按厚度方向拉长，保证切穿双层墙；宽的这边用 cw
		if s.x <= s.z:
			box.position.x = ab.get_center().x - ct * 0.5
			box.size.x = ct
		else:
			box.position.z = ab.get_center().z - ct * 0.5
			box.size.z = ct
		_prisms.append(box)
		_prism_meta.append({"name": d["name"], "floor": ab.position.y})
		_doors.append({"name": d["name"], "w": w, "h": h, "t": t, "keep": true, "box": box})


## 与该实例 AABB 相交的 prism 下标
func _prisms_for(ab: AABB) -> Array[int]:
	var out: Array[int] = []
	if _prisms.is_empty():
		return out
	var grown := ab.grow(_cfg.door_spec.carve_pad as float)
	for i in _prisms.size():
		if (_prisms[i] as AABB).intersects(grown):
			out.append(i)
	return out


# ---------- 4) 碰撞层（M-04） ----------

func _build_collision() -> Dictionary:
	var out_root := Node3D.new()
	out_root.name = "%sCollision" % _cfg.id
	out_root.set_script(load(COLLISION_SCRIPT))
	var col: Node = out_root
	var cs_spec: Resource = _cfg.collision_spec
	var shape_of: Dictionary = {}
	var bodies := 0
	var tri_stored := 0
	var tri_cov := 0
	var skipped := 0
	var carved_bodies := 0
	var cells: Dictionary = {}
	var level_ab := AABB()
	var first := true

	for d in _inst:
		var cls: Dictionary = d["cls"] as Dictionary
		if not (cls["solid"] as bool):
			continue
		var mesh: Mesh = d["mesh"] as Mesh
		var xf: Transform3D = d["xf"] as Transform3D
		var ab: AABB = d["ab"] as AABB
		level_ab = ab if first else level_ab.merge(ab)
		first = false
		var near := _prisms_for(ab)
		var shape: ConcavePolygonShape3D = null
		var tris := 0
		var body_xf := xf
		if near.is_empty():
			var key := mesh.get_instance_id()
			if not shape_of.has(key):
				var faces := _faces_of(mesh)
				var ded := _dedup(faces)
				_dup_tris += ded[1] as int
				var sh := ConcavePolygonShape3D.new()
				sh.set_faces(ded[0] as PackedVector3Array)
				shape_of[key] = {"shape": sh, "tris": (ded[0] as PackedVector3Array).size() / 3}
				tri_stored += (ded[0] as PackedVector3Array).size() / 3
			var entry: Dictionary = shape_of[key] as Dictionary
			shape = entry["shape"] as ConcavePolygonShape3D
			tris = entry["tris"] as int
			if shape == null or tris == 0:
				_nosolid.append({"name": d["name"], "category": cls["category_name"],
					"reason": "nofaces", "footprint": cls["footprint"]})
				skipped += 1
				continue
		else:
			var world := PackedVector3Array()
			_append_world(mesh, xf, world)
			var before := world.size() / 3
			var kept := _carve(world, near)
			if kept.size() < 3:
				_nosolid.append({"name": d["name"], "category": cls["category_name"],
					"reason": "carved_away", "footprint": cls["footprint"]})
				skipped += 1
				continue
			shape = ConcavePolygonShape3D.new()
			shape.set_faces(kept)
			tris = kept.size() / 3
			tri_stored += tris
			body_xf = Transform3D.IDENTITY
			carved_bodies += 1
			_carves.append({"name": d["name"], "before": before, "after": tris,
				"dropped": before - tris, "prisms": near.size()})

		var body := StaticBody3D.new()
		body.name = "B%d_%s" % [bodies, _safe_name(d["name"] as String)]
		body.set_meta("src_mesh", d["name"])
		body.transform = body_xf
		body.collision_layer = (cs_spec.dynamic_collision_layer if cs_spec.is_dynamic(d["name"] as String)
			else cs_spec.static_collision_layer) as int
		var csn := CollisionShape3D.new()
		csn.name = "S"
		csn.shape = shape
		body.add_child(csn)
		out_root.add_child(body)
		body.owner = out_root
		csn.owner = out_root
		bodies += 1
		tri_cov += tris
		var cell := Vector2i(int(floor(ab.get_center().x / cs_spec.chunk_size as float)),
			int(floor(ab.get_center().z / cs_spec.chunk_size as float)))
		cells[cell] = true

	var spawn := _pick_spawn()
	col.set("collision_triangles", tri_stored)
	col.set("collision_bodies", bodies)
	col.set("collision_coverage_triangles", tri_cov)
	col.set("collision_chunks", cells.size())
	col.set("level_min_y", level_ab.position.y)
	col.set("level_max_y", level_ab.end.y)
	col.set("spawn_position", spawn)
	if not cs_spec.in_budget(tri_stored):
		_errors.append("碰撞三角超预算：%d > %d" % [tri_stored, cs_spec.tri_budget])
	_save(out_root, _cfg.collision_out)
	print("[level-bake] 碰撞：体=%d 三角=%d 覆盖=%d 跳过=%d 开凿=%d 分块=%d spawn=%s" % [
		bodies, tri_stored, tri_cov, skipped, carved_bodies, cells.size(), str(spawn)])
	return {"bodies": bodies, "tris": tri_stored, "aabb": level_ab, "spawn": spawn}


# ---------- 5) 渲染层 ----------

func _build_render() -> int:
	var out_root := Node3D.new()
	out_root.name = "%sRender" % _cfg.id
	out_root.set_script(load(RENDER_SCRIPT))
	var render: Node = out_root
	var ds: Resource = _cfg.door_spec
	_re_rcarve = RegEx.create_from_string(ds.render_carve_regex as String)
	_re_rskip = RegEx.create_from_string(ds.render_carve_skip_regex as String)
	var groups: Dictionary = {}
	var order: Array = []
	var next_key := 0

	for d in _inst:
		var mesh: Mesh = d["mesh"] as Mesh
		var xf: Transform3D = d["xf"] as Transform3D
		var carved: Mesh = _render_carved(d)
		var key: int
		if carved != null:
			mesh = carved
			xf = Transform3D.IDENTITY
			key = -1 - next_key
			next_key += 1
		else:
			key = mesh.get_instance_id()
		if not groups.has(key):
			groups[key] = {"mesh": mesh, "xforms": []}
			order.append(key)
		(groups[key] as Dictionary)["xforms"].append(xf)

	var names := PackedStringArray()
	var counts := PackedInt32Array()
	var transforms := PackedFloat32Array()
	var aabbs := PackedFloat32Array()
	var total := 0
	for i in order.size():
		var g: Dictionary = groups[order[i]] as Dictionary
		var mesh: Mesh = g["mesh"] as Mesh
		var xforms: Array = g["xforms"] as Array
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = mesh
		mm.instance_count = xforms.size()
		var group_ab := AABB()
		for j in xforms.size():
			var xf: Transform3D = xforms[j] as Transform3D
			_push_transform(transforms, xf)
			var b: AABB = xf * mesh.get_aabb()
			group_ab = b if j == 0 else group_ab.merge(b)
		var node_name := "G%d" % i
		names.append(node_name)
		counts.append(xforms.size())
		for v in [group_ab.position.x, group_ab.position.y, group_ab.position.z,
				group_ab.size.x, group_ab.size.y, group_ab.size.z]:
			aabbs.append(v as float)
		var mmi := MultiMeshInstance3D.new()
		mmi.name = node_name
		mmi.multimesh = mm
		out_root.add_child(mmi)
		mmi.owner = out_root
		total += xforms.size()

	render.set("group_names", names)
	render.set("group_counts", counts)
	render.set("instance_transforms", transforms)
	render.set("group_aabbs", aabbs)
	# M-01：材质库随关卡走。新图的产物自带 <id>_materials.tres，运行时
	# level_render.gd 优先读它；留空就退回脚本里的 level34 常量（历史产物）。
	render.set("material_lib", _cfg.material_lib)
	_save(out_root, _cfg.render_out)
	print("[level-bake] 渲染：分组=%d 实例=%d" % [order.size(), total])
	return order.size()


## 渲染层也开门洞：碰撞开了画面没开 = 撞在看不见的墙上
func _render_carved(d: Dictionary) -> Mesh:
	if _prisms.is_empty():
		return null
	var nm: String = d["name"] as String
	if _re_rskip.search(nm) != null or _re_rcarve.search(nm) == null:
		return null
	var cls: Dictionary = d["cls"] as Dictionary
	if not (cls["solid"] as bool):
		return null
	var near := _prisms_for(d["ab"] as AABB)
	if near.is_empty():
		return null
	var mesh: Mesh = d["mesh"] as Mesh
	var world := PackedVector3Array()
	_append_world(mesh, d["xf"] as Transform3D, world)
	var kept := _carve(world, near)
	if kept.size() >= world.size():
		return null
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var k := 0
	while k + 2 < kept.size():
		st.add_vertex(kept[k])
		st.add_vertex(kept[k + 1])
		st.add_vertex(kept[k + 2])
		k += 3
	st.generate_normals()
	var m := st.commit()
	if m != null and not mesh.resource_path.is_empty():
		# 运行时生成的网格没有 resource_path，材质键靠 meta 传下去
		m.set_meta("mat_key", mesh.resource_path)
	return m


# ---------- 6) 出生点（M-01 / spawn_spec） ----------

## cfg.spawn 有值就直接用；否则用高度场挑一块"站得住、头顶不压"的平地
## 挑的算法在 LevelField 里，与 level_audit.gd 的可达性审计同源。
func _pick_spawn() -> Vector3:
	var sp: Vector3 = _cfg.spawn
	_spawn_pick = {"tier": "config", "cells": 0, "checked": 0}
	if sp != Vector3.ZERO:
		return sp
	var ss: Resource = _cfg.spawn_spec
	var cell: float = maxf(1.0, ss.neighbor as float)
	var center: Vector2 = _cfg.effective_world_rect().get_center()
	# 地形一并压进去：地面不在碰撞产物里，只有实例 AABB 的话露天区域没有
	# 地面，探测器只能在屋顶上挑点（level10 曾经挑到 y=14.6 的屋顶）。
	var field := LevelField.build(_inst, cell, true, _cfg.terrain_height(),
		_cfg.terrain_offset(), _cfg.terrain_rect(), _cfg.effective_world_rect(),
		_prisms)
	_spawn_pick = LevelField.pick_spawn(field, ss, center)
	var tier: String = _spawn_pick.get("tier", "none") as String
	if tier == "none":
		_errors.append("出生点探测失败：高度场一格地面都没有（参与实例 %d）" % [
			field.get("solid_instances", 0) as int])
		return Vector3.ZERO
	if tier != "flat_clear":
		# 放宽档不是错，但要在报告里看得见：俯视图 / 出生点校验会认这个数。
		# 真想钉死出生点，在 <id>.tres 里填 spawn，别指望探测器猜。
		print("[level-bake] 出生点用放宽档 %s：平地档没找到，建议 cfg.spawn 显式填" % tier)
	return _spawn_pick.get("pos", Vector3.ZERO) as Vector3


# ---------- 7) 三角面工具 ----------

func _faces_of(mesh: Mesh) -> PackedVector3Array:
	var out := PackedVector3Array()
	_append_world(mesh, Transform3D.IDENTITY, out)
	return out


func _append_world(mesh: Mesh, xf: Transform3D, out: PackedVector3Array) -> void:
	for s in range(mesh.get_surface_count()):
		var arrays: Array = mesh.surface_get_arrays(s)
		var verts := arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array
		if verts == null or verts.is_empty():
			continue
		var idx := arrays[Mesh.ARRAY_INDEX] as PackedInt32Array
		if idx != null and idx.size() >= 3:
			var i := 0
			while i + 2 < idx.size():
				out.append(xf * verts[idx[i]])
				out.append(xf * verts[idx[i + 1]])
				out.append(xf * verts[idx[i + 2]])
				i += 3
		elif verts.size() >= 3:
			var j := 0
			while j + 2 < verts.size():
				out.append(xf * verts[j])
				out.append(xf * verts[j + 1])
				out.append(xf * verts[j + 2])
				j += 3


## 按顶点量化去重，返回 [faces, 重复数]
func _dedup(faces: PackedVector3Array) -> Array:
	var seen: Dictionary = {}
	var out := PackedVector3Array()
	var dup := 0
	var eps: float = 1000.0 / maxf(0.001, _cfg.audit_spec.overlap_eps as float)
	var i := 0
	while i + 2 < faces.size():
		var k := "%d,%d,%d|%d,%d,%d|%d,%d,%d" % [
			int(faces[i].x * eps), int(faces[i].y * eps), int(faces[i].z * eps),
			int(faces[i + 1].x * eps), int(faces[i + 1].y * eps), int(faces[i + 1].z * eps),
			int(faces[i + 2].x * eps), int(faces[i + 2].y * eps), int(faces[i + 2].z * eps)]
		if seen.has(k):
			dup += 1
		else:
			seen[k] = true
			out.append(faces[i])
			out.append(faces[i + 1])
			out.append(faces[i + 2])
		i += 3
	return [out, dup]


## 按门洞 prism 剔除三角；碰盒的大三角先细分，免得"一面墙两个三角"开不出洞
func _carve(faces: PackedVector3Array, prism_idx: Array[int]) -> PackedVector3Array:
	var boxes: Array[AABB] = []
	for i in prism_idx:
		var b: AABB = _prisms[i]
		var bottom: float = minf(b.position.y, (_prism_meta[i] as Dictionary)["floor"] as float) \
			- (_cfg.door_spec.carve_under as float)
		boxes.append(AABB(Vector3(b.position.x, bottom, b.position.z),
			Vector3(b.size.x, b.end.y - bottom, b.size.z)))
	var out := PackedVector3Array()
	var i := 0
	while i + 2 < faces.size():
		_emit_tri(faces[i], faces[i + 1], faces[i + 2], boxes, 0, out)
		i += 3
	return out


func _emit_tri(a: Vector3, b: Vector3, c: Vector3, boxes: Array[AABB], depth: int,
		out: PackedVector3Array) -> void:
	var tab := AABB(a, Vector3.ZERO)
	tab = tab.expand(b)
	tab = tab.expand(c)
	var hit := false
	for bx in boxes:
		if (bx as AABB).intersects(tab):
			hit = true
			break
	if not hit:
		_push_tri(a, b, c, out)
		return
	# 近水平的是地板 / 天花，留着：把门口地板开穿会掉进虚空
	var n := (b - a).cross(c - a)
	if absf(n.y) > 0.5 * n.length():
		_push_tri(a, b, c, out)
		return
	var cen := (a + b + c) / 3.0
	for bx2 in boxes:
		if (bx2 as AABB).has_point(cen):
			return
	var ds: Resource = _cfg.door_spec
	if depth >= (ds.carve_max_depth as int):
		_push_tri(a, b, c, out)
		return
	var ab: Vector3 = b - a
	var bc: Vector3 = c - b
	var ca: Vector3 = a - c
	var longest := 0.0
	if ab.length() >= bc.length() and ab.length() >= ca.length():
		longest = ab.length()
	elif bc.length() >= ca.length():
		longest = bc.length()
	else:
		longest = ca.length()
	if longest <= (ds.carve_max_edge as float):
		_push_tri(a, b, c, out)
		return
	if ab.length() >= bc.length() and ab.length() >= ca.length():
		var m := (a + b) * 0.5
		_emit_tri(a, m, c, boxes, depth + 1, out)
		_emit_tri(m, b, c, boxes, depth + 1, out)
	elif bc.length() >= ca.length():
		var m2 := (b + c) * 0.5
		_emit_tri(a, b, m2, boxes, depth + 1, out)
		_emit_tri(a, m2, c, boxes, depth + 1, out)
	else:
		var m3 := (c + a) * 0.5
		_emit_tri(a, b, m3, boxes, depth + 1, out)
		_emit_tri(m3, b, c, boxes, depth + 1, out)


func _push_tri(a: Vector3, b: Vector3, c: Vector3, out: PackedVector3Array) -> void:
	out.append(a)
	out.append(b)
	out.append(c)


func _push_transform(out: PackedFloat32Array, xf: Transform3D) -> void:
	for v in [xf.basis.x.x, xf.basis.x.y, xf.basis.x.z,
			xf.basis.y.x, xf.basis.y.y, xf.basis.y.z,
			xf.basis.z.x, xf.basis.z.y, xf.basis.z.z,
			xf.origin.x, xf.origin.y, xf.origin.z]:
		out.append(v as float)


func _safe_name(raw: String) -> String:
	var re := RegEx.create_from_string("[^A-Za-z0-9_]")
	return re.sub(raw, "_", true).substr(0, 40)


# ---------- 8) 产物与报告 ----------

func _save(root: Node, path: String) -> void:
	_cfg.ensure_output_dirs()
	if _dry:
		print("[level-bake] DRY 不写盘：%s" % path)
		# 也要 free：碰撞体在 SceneTree 之外也已经占了物理 RID，不释放会
		# 在退出时报 RID 泄漏，CI 的退出码会被它带歪
		root.free()
		return
	var ps := PackedScene.new()
	ps.pack(root)
	var e := ResourceSaver.save(ps, path)
	if e != OK:
		_errors.append("写盘失败(%d)：%s" % [e, path])
	else:
		print("[level-bake] 产物 %s (%.2f MB)" % [
			path, float(FileAccess.get_size(path)) / 1048576.0])
	root.free()


func _write_reports(ab: Dictionary) -> void:
	var dir := _cfg.ensure_report_dir()
	var lines: Array[String] = []
	# 注意：box 不能整坨 str() 写进来。Vector3 的 str() 形如 "(1.0, 2.0, 3.0)"，
	# 逗号会把整行列数顶歪（曾经 box_min/box_max 两列就是这样全表错位的）。
	# 所以只写 6 个裸数字，审计侧按列号读。
	lines.append("name,w,h,t,keep,min_x,min_y,min_z,max_x,max_y,max_z")
	for d in _doors:
		var box: AABB = d["box"] as AABB
		lines.append("%s,%.3f,%.3f,%.3f,%s,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f" % [
			d["name"], d["w"] as float, d["h"] as float, d["t"] as float,
			"Y" if (d["keep"] as bool) else "N",
			box.position.x, box.position.y, box.position.z,
			box.end.x, box.end.y, box.end.z])
	_write("%s/doors.csv" % dir, lines)

	lines = ["name,category,reason,footprint"]
	for d in _nosolid:
		lines.append("%s,%s,%s,%.3f" % [d["name"], d["category"], d["reason"],
			d["footprint"] as float])
	_write("%s/nocollision.csv" % dir, lines)

	lines = ["name,tris_before,tris_after,dropped,prisms"]
	for d in _carves:
		lines.append("%s,%d,%d,%d,%d" % [d["name"], d["before"] as int, d["after"] as int,
			d["dropped"] as int, d["prisms"] as int])
	_write("%s/carve.csv" % dir, lines)

	# M-03 的分类证据：每一个实例一行，审计（level_audit.gd）不再重新实例化
	# 源场景，直接读这张表。改名"误分类"时也是这份清单。
	lines = ["name,tile,category,reason,solid,footprint,min_x,min_y,min_z,max_x,max_y,max_z"]
	for d in _inst:
		var cls: Dictionary = d["cls"] as Dictionary
		var iab: AABB = d["ab"] as AABB
		lines.append("%s,%d,%s,%s,%s,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f" % [
			d["name"], d["tile"] as int, cls["category_name"], cls["reason"],
			"Y" if (cls["solid"] as bool) else "N", cls["footprint"] as float,
			iab.position.x, iab.position.y, iab.position.z,
			iab.end.x, iab.end.y, iab.end.z])
	_write("%s/instances.csv" % dir, lines)

	var la: AABB = ab.get("aabb", AABB()) as AABB
	var manifest := {
		"id": _cfg.id,
		"tiles": _cfg.tile_count(),
		"tile_names": _tile_names(),
		"instances": _inst.size(),
		"culled": _culled,
		"prisms": _prisms.size(),
		"doors_kept": _count_doors(true),
		"doors_dropped": _count_doors(false),
		"collision_bodies": ab.get("bodies", 0),
		"collision_triangles": ab.get("tris", 0),
		"tri_budget": _cfg.collision_spec.tri_budget,
		"overlap_duplicates": _dup_tris,
		"spawn": _v3(ab.get("spawn", Vector3.ZERO) as Vector3),
		"spawn_tier": _spawn_pick.get("tier", ""),
		"spawn_field_cells": _spawn_pick.get("cells", 0),
		"level_aabb": {"min": _v3(la.position), "max": _v3(la.end)},
		"render_out": _cfg.render_out,
		"collision_out": _cfg.collision_out,
		"rules": _cfg.mesh_rules.summary(),
	}
	var f := FileAccess.open("%s/bake_manifest.json" % dir, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(manifest, "\t"))
		f.close()
	print("[level-bake] 报告 -> %s" % dir)


func _tile_names() -> Array[String]:
	var out: Array[String] = []
	for i in _cfg.tile_count():
		out.append(_cfg.tile_name(i))
	return out


func _count_doors(keep: bool) -> int:
	var n := 0
	for d in _doors:
		if (d["keep"] as bool) == keep:
			n += 1
	return n


func _v3(v: Vector3) -> Array:
	return [v.x, v.y, v.z]


func _write(path: String, lines: Array[String]) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		_errors.append("报告写不出来：%s" % path)
		return
	f.store_string("\n".join(lines) + "\n")
	f.close()
