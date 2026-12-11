extends SceneTree
## BUG.51 / BUG.54：Godot 后加 terrain 的绝对高度审计。
##
## 只扫 terrain_height / terrain_mesh / terrain_mask 三份产物；原始关卡
## render / collision 不在扫描范围内（它们由 hash 门禁单独证明未改）。
## 基准面默认 y=0，容差 1 cm。
##
## 用法：
##   godot --headless --path <proj> --script res://games/duckov/tools/terrain_flat_audit.gd -- --all
##   ... -- --all --out=res://tools/_out/terrain_flat_before.json
##
## 退出码：0 = 所有图的高度场 / 网格 ≤1 cm 且掩码覆盖完整；1 = 有超差或缺失。

const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")
const WORLD_HEIGHT := "res://games/duckov/data/terrain_height_world.res"
const WORLD_MESH := "res://games/duckov/art/level/terrain_mesh_world.res"
const WORLD_MASK := "res://games/duckov/art/level/terrain_mask_world.res"
const DEFAULT_OUT := "res://docs/04_开发报告/BUG_截图/BUG-51_地形审计.json"

var _base := 0.0
var _tol := 0.01
var _out := DEFAULT_OUT
var _rows: Array[Dictionary] = []
var _fails := 0


func _initialize() -> void:
	_base = float(_arg("--base", "0.0"))
	_tol = maxf(float(_arg("--tol", "0.01")), 0.000001)
	_out = _arg("--out", DEFAULT_OUT)
	_audit("world", WORLD_HEIGHT, WORLD_MESH, WORLD_MASK)
	for id in LevelRegistry.ids():
		if id == "world":
			continue
		var cfg := LevelRegistry.load_config(id)
		if cfg == null:
			_add_missing(id, "LevelConfig 读不到")
			continue
		_audit(id, cfg.terrain_height_out, cfg.terrain_mesh_out, cfg.terrain_mask_out)
	_write()
	var total := _rows.size()
	print("[flat-audit] 图=%d 通过=%d 失败=%d out=%s" % [
		total, total - _fails, _fails, _out])
	quit(0 if _fails == 0 else 1)


func _audit(id: String, height_path: String, mesh_path: String, mask_path: String) -> void:
	var row := {
		"id": id,
		"height_path": height_path,
		"mesh_path": mesh_path,
		"mask_path": mask_path,
		"ok": false,
		"errors": [],
	}
	var errors: Array = row["errors"]
	var data := load(height_path) if FileAccess.file_exists(height_path) else null
	if data == null:
		errors.append("高度场缺失：%s" % height_path)
		_rows.append(row)
		_fails += 1
		return
	var widths: int = int(data.get("width"))
	var depths: int = int(data.get("depth"))
	var cell := float(data.get("cell_size"))
	var rect: Rect2 = data.get("world_rect")
	var heights: PackedFloat32Array = data.get("heights")
	var hi := {"min": INF, "max": -INF, "sum": 0.0}
	var h_bad := 0
	var h_nan := 0
	var h_worst := 0.0
	var h_worst_at := Vector2(rect.position.x, rect.position.y)
	var h_bad_coords: Array[String] = []
	var h_count: int = mini(heights.size(), widths * depths)
	for k in range(h_count):
		var i: int = k % maxi(widths, 1)
		var j: int = k / maxi(widths, 1)
		var v: float = heights[k]
		if not is_finite(v):
			h_nan += 1
			continue
		hi["min"] = minf(float(hi["min"]), v)
		hi["max"] = maxf(float(hi["max"]), v)
		hi["sum"] = float(hi["sum"]) + v
		var d := absf(v - _base)
		if d > h_worst:
			h_worst_at = Vector2(rect.position.x + float(i) * cell,
				rect.position.y + float(j) * cell)
		h_worst = maxf(h_worst, d)
		if d > _tol:
			h_bad += 1
			if h_bad_coords.size() < 20:
				h_bad_coords.append("%.1f,%.1f" % [
					rect.position.x + float(i) * cell,
					rect.position.y + float(j) * cell])
	if heights.size() != widths * depths:
		errors.append("高度场尺寸不符：%d != %d×%d" % [heights.size(), widths, depths])
	if h_nan > 0:
		errors.append("高度场有 %d 个非有限值" % h_nan)
	if h_bad > 0:
		errors.append("高度场 %d 格偏离基准 >%.3f m，最大 %.4f m" % [h_bad, _tol, h_worst])
	row["height"] = {
		"width": widths, "depth": depths, "cell": cell, "rect": str(rect),
		"min": float(hi["min"]), "max": float(hi["max"]),
		"mean": float(hi["sum"]) / float(maxi(heights.size(), 1)),
		"worst_deviation": h_worst, "bad_cells": h_bad, "nan": h_nan,
		"worst_at": "%.1f,%.1f" % [h_worst_at.x, h_worst_at.y],
		"bad_coords": h_bad_coords,
		"bad_coords_truncated": h_bad > h_bad_coords.size(),
	}

	var mesh := load(mesh_path) as Mesh if FileAccess.file_exists(mesh_path) else null
	if mesh == null:
		errors.append("地形网格缺失：%s" % mesh_path)
	else:
		var m_min := INF
		var m_max := -INF
		var m_verts := 0
		var m_bad := 0
		var m_worst := 0.0
		var m_worst_at := Vector2.INF
		var m_bad_coords: Array[String] = []
		for s in mesh.get_surface_count():
			var arr := mesh.surface_get_arrays(s)
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX] as PackedVector3Array
			if verts == null:
				continue
			m_verts += verts.size()
			for v in verts:
				m_min = minf(m_min, v.y)
				m_max = maxf(m_max, v.y)
				var d2 := absf(v.y - _base)
				if m_worst_at == Vector2.INF:
					m_worst_at = Vector2(v.x, v.z)
				if d2 > m_worst:
					m_worst_at = Vector2(v.x, v.z)
				m_worst = maxf(m_worst, d2)
				if d2 > _tol:
					m_bad += 1
					if m_bad_coords.size() < 20:
						m_bad_coords.append("%.1f,%.1f" % [v.x, v.z])
		if m_verts != widths * depths:
			errors.append("网格顶点数 %d != 高度场 %d" % [m_verts, widths * depths])
		if m_bad > 0:
			errors.append("网格 %d 个顶点偏离基准 >%.3f m，最大 %.4f m" % [m_bad, _tol, m_worst])
		row["mesh"] = {
			"vertices": m_verts, "min": m_min, "max": m_max,
			"worst_deviation": m_worst, "bad_vertices": m_bad,
			"worst_at": "%.1f,%.1f" % [m_worst_at.x, m_worst_at.y],
			"bad_coords": m_bad_coords,
			"bad_coords_truncated": m_bad > m_bad_coords.size(),
		}

	var mask := load(mask_path) if FileAccess.file_exists(mask_path) else null
	if mask == null:
		errors.append("地表掩码缺失：%s" % mask_path)
	else:
		var img = mask.get("image")
		var origin: Vector2 = mask.get("origin")
		var size: Vector2 = mask.get("size")
		var mask_cell := float(mask.get("cell"))
		var covers := origin.x <= rect.position.x + 0.5 and origin.y <= rect.position.y + 0.5 \
			and origin.x + size.x >= rect.end.x - 0.5 \
			and origin.y + size.y >= rect.end.y - 0.5
		if img == null:
			errors.append("掩码没有 image")
		if not covers:
			errors.append("掩码覆盖不足：origin=%s size=%s rect=%s" % [
				str(origin), str(size), str(rect)])
		row["mask"] = {
			"origin": str(origin), "size": str(size), "cell": mask_cell,
			"image": str(img.get_size()) if img != null else "",
			"covers": covers,
		}

	row["ok"] = errors.is_empty()
	if not row["ok"]:
		_fails += 1
	_rows.append(row)
	print("[flat-audit] %-8s %s h=[%.3f,%.3f] bad=%d/%d mesh_bad=%d %s" % [
		id, "PASS" if row["ok"] else "FAIL",
		float((row.get("height", {}) as Dictionary).get("min", 0.0)),
		float((row.get("height", {}) as Dictionary).get("max", 0.0)),
		int((row.get("height", {}) as Dictionary).get("bad_cells", 0)), heights.size(),
		int((row.get("mesh", {}) as Dictionary).get("bad_vertices", 0)),
		"" if errors.is_empty() else "｜" + "；".join(errors)])


func _add_missing(id: String, why: String) -> void:
	_rows.append({"id": id, "ok": false, "errors": [why]})
	_fails += 1
	print("[flat-audit] %-8s FAIL %s" % [id, why])


func _write() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_out.get_base_dir()))
	var f := FileAccess.open(_out, FileAccess.WRITE)
	if f == null:
		print("[flat-audit] 写不了报告：%s" % _out)
		return
	f.store_string(JSON.stringify({
		"base": _base, "tolerance": _tol, "pass": _fails == 0, "rows": _rows,
	}, "\t"))
	f.close()


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		var a := args[i] as String
		if a.begins_with(flag + "="):
			return a.substr(flag.length() + 1)
		if a == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback
