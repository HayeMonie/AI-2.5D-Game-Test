extends SceneTree
const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")
const LevelConfig := preload("res://games/duckov/scripts/level/level_config.gd")
## 掩码分类用的名字正则也取自烘焙脚本（ROAD_NAME / GROUND_NAME）
const BAKE := preload("res://games/duckov/tools/bake_terrain.gd")
## 散布规则的纯规则文件：不依赖 Player / NetSession，`--script` 模式可直接编译。
const RULES := preload("res://games/duckov/scripts/terrain_scatter_rules.gd")
## MAP.0 / M-07 —— 地表掩码与散布规则对拍。
##
## 三件事，全部按 LevelConfig 走，任意 id 都能跑：
##   1) 材质分布：四类地表（路面 / 夯实土 / 草 / 泥）各占多少，余下是裸土；
##   2) mask ↔ 几何 对拍：掩码判"路"的格子里真有路几何吗（精度），
##      有路几何的地方掩码认了吗（召回）；建筑裙边同理；
##   3) 散布密度：拿运行时同一套过滤规则在掩码上实算，近景每 100 m²
##      能长出多少株草、多少块碎石，跟规格区间比。
##
## 用法：
##   godot --headless --path . --script res://games/duckov/tools/terrain_mask_audit.gd -- --all
##   ... -- --level level34 [--strict]
## 报告：tools/_out/level/<id>/mask_audit.csv

const WORLD_MASK := "res://games/duckov/art/level/terrain_mask_world.res"
const CLASS_W := 0.5
## 石头那道"草密就 75% 被挤掉"是概率：按期望值算密度（不是抽一次随机数）
const STONE_EXPECT := true

var _all := false
var _one := ""
var _strict := false
var _ids: Array[String] = []
var _passed := 0
var _failed := 0
var _skipped: Array[String] = []
## 最近一次参照集用的"地基排除"门槛（打印用，见 _geo_grids）
var _ref_share_max := 0.25


func _init() -> void:
	_all = _has("--all")
	_strict = _has("--strict")
	_one = _arg("--level", "")
	if _all:
		for c in LevelRegistry.all():
			_ids.append((c as LevelConfig).id)
	elif not _one.is_empty():
		_ids.append(_one)
	else:
		_ids.append(LevelRegistry.current_id())
	for id in _ids:
		_run_one(id)
	print("[mask] 图=%d 通过=%d 失败=%d 跳过=[%s]" % [
		_ids.size(), _passed, _failed, ", ".join(_skipped)])
	quit(1 if _failed > 0 else 0)


# ---------- 一张图 ----------

func _run_one(id: String) -> void:
	var cfg := LevelRegistry.load_config(id)
	if cfg == null:
		_skipped.append("%s(无配置)" % id)
		return
	var mp := _mask_path(cfg)
	if mp.is_empty():
		_skipped.append("%s(无掩码)" % id)
		return
	var mr: Resource = load(mp) as Resource
	if mr == null or mr.get("image") == null:
		_skipped.append("%s(掩码读不出)" % id)
		return
	var inst := _read_instances(cfg)
	if inst.is_empty():
		_skipped.append("%s(未烘焙/无 instances.csv)" % id)
		return
	var spec := cfg.terrain_spec
	var img: Image = mr.get("image") as Image
	var cell: float = float(mr.get("cell"))
	if cell <= 0.0:
		cell = 1.0
	# 掩码原点（世界坐标）→ 本图局部坐标
	var off := cfg.terrain_offset()
	var ox: float = (mr.get("origin") as Vector2).x - off.x
	var oz: float = (mr.get("origin") as Vector2).y - off.y
	var w: int = img.get_width()
	var h: int = img.get_height()
	var px: PackedByteArray = img.get_data()

	var t0 := Time.get_ticks_msec()
	var dist := _class_share(px, w, h)
	var geo := _geo_grids(inst, w, h, ox, oz, cell, spec)
	var agree: Dictionary = {}
	if geo.has("road"):
		agree["road"] = _agreement(px, geo["road"], w, h, cell, spec.geo_tol, 0)
	if geo.has("built"):
		agree["built"] = _agreement(px, geo["built"], w, h, cell, spec.geo_tol, 1)
	var sc := _scatter_density(px, w, h, spec)
	var rows := _verdicts(spec, dist, agree, sc)
	_write_report(cfg, rows, dist, agree, sc)
	var red := 0
	var yellow := 0
	for r in rows:
		var d: Dictionary = r as Dictionary
		if (d.get("verdict", "") as String) == "红":
			red += 1
		elif (d.get("verdict", "") as String) == "黄":
			yellow += 1
	if _strict:
		red += yellow
	if red > 0:
		_failed += 1
	else:
		_passed += 1
	print("[mask] id=%s 掩码 %dx%d 路=%.0f%% 土=%.0f%% 草=%.0f%% 泥=%.0f%% 裸=%.0f%% %s 草密度=%.0f 石密度=%.2f 红=%d 黄=%d (%.1fs)" % [
		id, w, h, 100.0 * dist["road"], 100.0 * dist["built"], 100.0 * dist["grass"],
		100.0 * dist["mud"], 100.0 * dist["bare"], _agree_text(agree),
		sc["grass"], sc["stone"], red, yellow,
		(Time.get_ticks_msec() - t0) / 1000.0])
	if int(geo.get("n_built_skip", 0)) > 0:
		print("[mask] id=%s 建筑参照集排除地基/地面片 %d 块（投影 > %.0f%% 图幅），参照件 %d 块" % [
			id, int(geo.get("n_built_skip", 0)), 100.0 * _ref_share_max,
			int(geo.get("n_built", 0))])


## 本图掩码优先，没有就退回世界掩码（拼图世界那份）
func _mask_path(cfg: LevelConfig) -> String:
	if FileAccess.file_exists(cfg.terrain_mask_out):
		return cfg.terrain_mask_out
	if FileAccess.file_exists(WORLD_MASK):
		return WORLD_MASK
	return ""


# ---------- 1) 材质分布 ----------

func _class_share(px: PackedByteArray, w: int, h: int) -> Dictionary:
	var sr := 0.0
	var sg := 0.0
	var sb := 0.0
	var sa := 0.0
	var n: int = w * h
	for k in n:
		var i: int = k * 4
		sr += float(px[i])
		sg += float(px[i + 1])
		sb += float(px[i + 2])
		sa += float(px[i + 3])
	var f: float = 1.0 / (255.0 * float(maxi(n, 1)))
	var road: float = sr * f
	var built: float = sg * f
	var grass: float = sb * f
	var mud: float = sa * f
	return {
		"road": road, "built": built, "grass": grass, "mud": mud,
		"bare": maxf(0.0, 1.0 - road - built - grass - mud),
	}


# ---------- 2) 几何占用与对拍 ----------

## 把 instances.csv 里的路 / 建筑栅格化成两张 0/1 图，并算出各自的
## 倒角距离场（单位：格）。掩码是距离场生成的，对拍必须给容差，
## 不能要求"掩码说路的那一格正下方就有路面片"。
func _geo_grids(inst: Array, w: int, h: int, ox: float, oz: float, cell: float,
		spec) -> Dictionary:
	var road := PackedByteArray()
	var built := PackedByteArray()
	road.resize(w * h)
	built.resize(w * h)
	var road_re := RegEx.create_from_string(BAKE.ROAD_NAME)
	var n_road := 0
	var n_built := 0
	var n_built_skip := 0
	# 旧 .tres 里可能没有这个字段（资源化阈值后来加的），取不到就用 spec 的默认值
	var v_share = spec.get("built_ref_share_max")
	var ref_share_max: float = 0.25 if v_share == null else float(v_share)
	_ref_share_max = ref_share_max
	var cells_total: int = maxi(w * h, 1)
	for row in inst:
		var d: Dictionary = row as Dictionary
		var nm: String = d.get("name", "") as String
		var is_road: bool = road_re.search(nm) != null
		var fp: float = float(d.get("footprint", "0"))
		var is_built: bool = ((d.get("category", "") as String) == "structure"
			and (d.get("solid", "") as String) == "Y" and fp >= spec.built_min_footprint)
		if not is_road and not is_built:
			continue
		var i0: int = clampi(int(floor((float(d.get("min_x", "0")) - ox) / cell)), 0, w - 1)
		var i1: int = clampi(int(ceil((float(d.get("max_x", "0")) - ox) / cell)), 0, w - 1)
		var j0: int = clampi(int(floor((float(d.get("min_z", "0")) - oz) / cell)), 0, h - 1)
		var j1: int = clampi(int(ceil((float(d.get("max_z", "0")) - oz) / cell)), 0, h - 1)
		# 地基排除：铺满（或接近铺满）全图的一块"结构件"是地面盒，不是建筑。
		# 不排掉的话参照集 = 全图，built_recall 退化成 built_share（合成图实测
		# 两者逐位吻合），门禁永远只可能黄、不可能真说事。
		if is_built:
			var cover: float = float((i1 - i0 + 1) * (j1 - j0 + 1)) / float(cells_total)
			if cover > ref_share_max:
				n_built_skip += 1
				continue
		for j in range(j0, j1 + 1):
			var base: int = j * w
			for i in range(i0, i1 + 1):
				if is_road:
					road[base + i] = 1
				else:
					built[base + i] = 1
		if is_road:
			n_road += 1
		else:
			n_built += 1
	var out := {}
	if n_road > 0:
		out["road"] = _dist_field(road, w, h)
	if n_built > 0:
		out["built"] = _dist_field(built, w, h)
	out["n_road"] = n_road
	out["n_built"] = n_built
	out["n_built_skip"] = n_built_skip
	return out


## 8 邻域倒角距离场：两遍扫描，返回 {dist(PackedFloat32Array, 单位格), occ}
func _dist_field(occ: PackedByteArray, w: int, h: int) -> Dictionary:
	var INF := 1.0e18
	var d := PackedFloat32Array()
	d.resize(w * h)
	d.fill(INF)
	for j in h:
		var base: int = j * w
		for i in w:
			if occ[base + i] == 1:
				d[base + i] = 0.0
	var d1 := 1.0
	var d2 := 1.41421356
	for j in h:
		for i in w:
			var k: int = i + j * w
			var v: float = d[k]
			if i > 0:
				v = minf(v, d[k - 1] + d1)
			if j > 0:
				v = minf(v, d[k - w] + d1)
				if i > 0:
					v = minf(v, d[k - w - 1] + d2)
				if i + 1 < w:
					v = minf(v, d[k - w + 1] + d2)
			d[k] = v
	for j in range(h - 1, -1, -1):
		for i in range(w - 1, -1, -1):
			var k2: int = i + j * w
			var v2: float = d[k2]
			if i + 1 < w:
				v2 = minf(v2, d[k2 + 1] + d1)
			if j + 1 < h:
				v2 = minf(v2, d[k2 + w] + d1)
				if i + 1 < w:
					v2 = minf(v2, d[k2 + w + 1] + d2)
				if i > 0:
					v2 = minf(v2, d[k2 + w - 1] + d2)
			d[k2] = v2
	return {"dist": d, "occ": occ}


## channel: 0=R 路面, 1=G 夯实土。返回 {precision, recall, n_mask, n_geo}
func _agreement(px: PackedByteArray, geo: Dictionary, w: int, h: int, cell: float,
		tol: float, channel: int) -> Dictionary:
	var dist: PackedFloat32Array = geo.get("dist") as PackedFloat32Array
	var occ: PackedByteArray = geo.get("occ") as PackedByteArray
	var n_mask := 0
	var hit_prec := 0
	var n_geo := 0
	var hit_rec := 0
	var tol_cells: float = tol / maxf(cell, 0.001)
	for k in w * h:
		var weight: float = float(px[k * 4 + channel]) / 255.0
		var on_mask: bool = weight >= CLASS_W
		var on_geo: bool = occ[k] == 1
		if on_mask:
			n_mask += 1
			if dist[k] <= tol_cells:
				hit_prec += 1
		if on_geo:
			n_geo += 1
			if on_mask:
				hit_rec += 1
	return {
		"precision": float(hit_prec) / float(maxi(n_mask, 1)),
		"recall": float(hit_rec) / float(maxi(n_geo, 1)),
		"n_mask": n_mask, "n_geo": n_geo,
	}


# ---------- 3) 散布密度 ----------

## 用运行时同一套过滤函数在掩码上实算通过率，再乘近景密度常量。
## 通过的格子占比 × 每平米株数 = 实际每平米株数。
func _scatter_density(px: PackedByteArray, w: int, h: int, spec) -> Dictionary:
	var stride: int = maxi(1, int(spec.scatter_stride))
	var n := 0
	var gpass := 0.0
	var spass := 0.0
	var blocked_leak := 0
	for j in range(0, h, stride):
		var base: int = j * w
		for i in range(0, w, stride):
			var k: int = base + i
			var c := Color(float(px[k * 4]) / 255.0, float(px[k * 4 + 1]) / 255.0,
				float(px[k * 4 + 2]) / 255.0, float(px[k * 4 + 3]) / 255.0)
			n += 1
			if RULES.pass_grass(c):
				gpass += 1.0
				# 规则自检：路 / 夯实土 / 泥上绝不该长草
				if not RULES.pass_common(c):
					blocked_leak += 1
			# 石头那道是概率保留：按期望计（草密处只留 STONE_KEEP）
			if not RULES.pass_common(c):
				continue
			if c.b > RULES.STONE_GRASS_BLOCK:
				spass += RULES.STONE_KEEP if STONE_EXPECT else 0.0
			else:
				spass += 1.0
	var gd: float = float(RULES.GRASS_DENSITY[0])
	var sd: float = float(RULES.STONE_DENSITY[0])
	return {
		"grass": gd * (gpass / float(maxi(n, 1))) * 100.0,
		"stone": sd * (spass / float(maxi(n, 1))) * 100.0,
		"grass_rate": gpass / float(maxi(n, 1)),
		"stone_rate": spass / float(maxi(n, 1)),
		"samples": n,
		"blocked_leak": blocked_leak,
	}


# ---------- 判定 ----------

func _verdicts(spec, dist: Dictionary, agree: Dictionary, sc: Dictionary) -> Array:
	var rows: Array = []
	rows.append(_row("road_share", dist["road"], spec.road_share_min, spec.road_share_max))
	rows.append(_row("built_share", dist["built"], spec.built_share_min, spec.built_share_max))
	rows.append(_row("grass_share", dist["grass"], spec.grass_share_min, spec.grass_share_max))
	rows.append(_row("mud_share", dist["mud"], spec.mud_share_min, spec.mud_share_max))
	rows.append(_row("bare_share", dist["bare"], 0.0, spec.bare_share_max))
	if agree.has("road"):
		var ar: Dictionary = agree["road"] as Dictionary
		rows.append(_row_min("road_precision", ar["precision"], spec.road_precision_min))
		rows.append(_row_min("road_recall", ar["recall"], spec.road_recall_min))
	if agree.has("built"):
		var ab: Dictionary = agree["built"] as Dictionary
		rows.append(_row_min("built_precision", ab["precision"], spec.built_precision_min))
		rows.append(_row_min("built_recall", ab["recall"], spec.built_recall_min))
	rows.append(_row("grass_density", sc["grass"], spec.grass_density_min, spec.grass_density_max))
	rows.append(_row("stone_density", sc["stone"], spec.stone_density_min, spec.stone_density_max))
	rows.append(_row("scatter_blocked_leak", float(sc["blocked_leak"]), 0.0, 0.0))
	return rows


func _row(name: String, v: float, lo: float, hi: float) -> Dictionary:
	return {"name": name, "value": v, "lo": lo, "hi": hi,
		"verdict": "绿" if (v >= lo and v <= hi) else "红"}


func _row_min(name: String, v: float, lo: float) -> Dictionary:
	return {"name": name, "value": v, "lo": lo, "hi": 1.0,
		"verdict": "绿" if v >= lo else "黄"}


# ---------- 报告 / 工具 ----------

func _write_report(cfg: LevelConfig, rows: Array, dist: Dictionary, agree: Dictionary,
		sc: Dictionary) -> void:
	var abs_dir := cfg.ensure_report_dir()
	var lines: Array[String] = []
	lines.append("metric,value,lo,hi,verdict")
	for r in rows:
		var d: Dictionary = r as Dictionary
		lines.append("%s,%.5f,%.5f,%.5f,%s" % [
			d.get("name", "") as String, float(d.get("value", 0.0)),
			float(d.get("lo", 0.0)), float(d.get("hi", 0.0)), d.get("verdict", "") as String])
	lines.append("# 分布(占比) 路=%.4f 土=%.4f 草=%.4f 泥=%.4f 裸=%.4f" % [
		dist["road"], dist["built"], dist["grass"], dist["mud"], dist["bare"]])
	lines.append("# 散布 采样=%d 草通过率=%.4f 石通过率=%.4f 草密度=%.2f/100m2 石密度=%.3f/100m2" % [
		int(sc["samples"]), sc["grass_rate"], sc["stone_rate"], sc["grass"], sc["stone"]])
	_write("%s/mask_audit.csv" % abs_dir, lines)


func _write(path: String, lines: Array[String]) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_warning("[mask] 写不了：%s" % path)
		return
	for ln in lines:
		f.store_line(ln)
	f.close()


func _read_instances(cfg: LevelConfig) -> Array:
	var p := cfg.report_path("instances.csv")
	if not FileAccess.file_exists(p):
		return []
	var f := FileAccess.open(p, FileAccess.READ)
	if f == null:
		return []
	var head: Array = f.get_csv_line()
	var out: Array = []
	while not f.eof_reached():
		var row: Array = f.get_csv_line()
		if row.size() < head.size():
			continue
		var d: Dictionary = {}
		for i in head.size():
			d[head[i] as String] = row[i] as String
		out.append(d)
	f.close()
	return out


func _agree_text(agree: Dictionary) -> String:
	var parts: Array[String] = []
	for key in ["road", "built"]:
		if not agree.has(key):
			continue
		var d: Dictionary = agree[key] as Dictionary
		parts.append("%s精度=%.2f/召回=%.2f" % [key, d["precision"], d["recall"]])
	return " ".join(parts)


func _has(flag: String) -> bool:
	return OS.get_cmdline_user_args().has(flag)


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if (args[i] as String) == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback
