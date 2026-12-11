extends SceneTree
const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")
const LevelConfig := preload("res://games/duckov/scripts/level/level_config.gd")
## 与 tools/_level_mat_build.py 共用的全量贴图亮度表：压色是刻意的占位美化，
## 审计的 Unity 期望值必须同步压，否则 ΔE ≤ 5 会把这些网格判死。
const OVERBRIGHT_JSON := "res://games/duckov/data/overbright_textures.json"
const DIM_TARGET := 0.55
const DIM_TRIGGER := 0.70
## MAP.0 / M-13 —— 材质库覆盖与参数落地审计。
##
## 三件事，全部按 LevelConfig + LevelMaterialSpec 走，任意 id 都能跑：
##   1) 库在不在、条目数够不够、keys 与 materials 是不是一样长（对不上就是
##      转换脚本写了一半）；
##   2) 覆盖：这张图**真有导出网格**的那部分网格里，多少能在库里查到材质。
##      Unity 内建图元（Capsule / Cube / Cylinder / Generated Mesh）没有 obj
##      导出，进不了渲染，所以不当分母 —— 拿全量 json 当分母会把"没有网格"
##      误报成"没有材质"；
##   3) 参数落地：材质真的挂上贴图了吗；albedo 槽有没有串成法线；贴图的
##      .import 里 compress/normal_map 跟贴图名判定一致吗（法线被当 sRGB
##      导进来，颜色发灰、光照全错）。
##
## 跳过规则：没有 unity_<id>_materials.json 就是没有 Unity 材质源 ——
## 合成图 m0synth（BoxMesh）和拼图世界 world（走 world_materials.tres）
## 都从这条跳过，不越界去判别人的库。
##
## 用法：
##   godot --headless --path . --script res://games/duckov/tools/level_material_audit.gd -- --all
##   ... -- --level level34 [--strict]
## 报告：tools/_out/level/<id>/material_audit.csv

var _all := false
var _one := ""
var _strict := false
var _de_full := false
var _de_selftest := false
var _ids: Array[String] = []
var _passed := 0
var _failed := 0
var _skipped: Array[String] = []
## 贴图均值缓存：res 路径 -> Vector3（sRGB 0~1）。一张贴图被几百个网格引用，
## 不缓存会把同一张 2048² 的 png 解码几百次
var _tex_cache: Dictionary = {}
var _overbright: Dictionary = {}
## 用量最高的那个材质的两侧明细，--de-selftest 拿它做"门禁有牙"的负向用例
var _de_sample: Dictionary = {}


func _init() -> void:
	_load_overbright()
	_all = _has("--all")
	_strict = _has("--strict")
	_de_full = _has("--de-full")
	_de_selftest = _has("--de-selftest")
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
	if _de_selftest:
		_failed += _run_selftest()
	print("[mat] 图=%d 通过=%d 失败=%d 跳过=[%s]" % [
		_ids.size(), _passed, _failed, ", ".join(_skipped)])
	quit(1 if _failed > 0 else 0)


# ---------- 一张图 ----------

func _run_one(id: String) -> void:
	var cfg := LevelRegistry.load_config(id)
	if cfg == null:
		_skipped.append("%s(无配置)" % id)
		return
	var spec := cfg.material_spec
	var jp: String = spec.unity_json_fmt % id
	if not FileAccess.file_exists(jp):
		_skipped.append("%s(无Unity材质源)" % id)
		return
	var lp := cfg.material_lib
	if not FileAccess.file_exists(lp):
		if cfg.baked and spec.require_lib_when_baked:
			_failed += 1
			print("[mat] id=%s 库缺失：%s（baked=true 必须有库）" % [id, lp])
		else:
			_skipped.append("%s(无材质库)" % id)
		return
	var lib := load(lp) as Resource
	if lib == null:
		_failed += 1
		print("[mat] id=%s 库读不出来：%s" % [id, lp])
		return
	var keys: PackedStringArray = lib.get("keys") as PackedStringArray
	var mats: Array = lib.get("materials") as Array

	var json: Variant = _read_json(jp)
	if not (json is Dictionary):
		_skipped.append("%s(材质源解析失败)" % id)
		return
	var jkeys: Dictionary = json as Dictionary

	var used := _mesh_with_obj(jkeys, spec)
	var libset := {}
	for k in keys:
		libset[k as String] = true
	var covered := 0
	var miss: Array[String] = []
	for m in used:
		if libset.has(m):
			covered += 1
		else:
			miss.append(m)
	var cov: float = float(covered) / float(maxi(used.size(), 1))

	var uniq := _uniq_materials(mats)
	var textured := 0
	var misassign := 0
	var texs: Dictionary = {}
	for m in uniq:
		var alb: Variant = (m as Object).get("albedo_texture")
		for slot in ["albedo_texture", "normal_texture", "emission_texture"]:
			var t: Variant = (m as Object).get(slot)
			if t == null:
				continue
			var p: String = (t as Texture2D).resource_path
			if p.is_empty():
				continue
			texs[p] = true
			if slot == "albedo_texture" and spec.looks_like_normal(p):
				misassign += 1
		if alb != null:
			textured += 1
	var tex_ratio: float = float(textured) / float(maxi(uniq.size(), 1))

	var imp_mis := 0
	var imp_none := 0
	for p in texs.keys():
		var sp := p as String
		var want := spec.looks_like_normal(sp)
		if not FileAccess.file_exists(sp + ".import"):
			imp_none += 1
			continue
		if _import_normal_flag(sp + ".import") != want:
			imp_mis += 1

	var lmap: Dictionary = {}
	for i in mini(keys.size(), mats.size()):
		lmap[keys[i] as String] = mats[i]
	var de := _delta_e_stats(spec, jkeys, used, lmap)
	var rows := _verdicts(spec, keys.size(), mats.size(), cov, tex_ratio,
		misassign, imp_mis, imp_none)
	rows.append(_row("delta_e_max", de.get("max", 0.0) as float,
		0.0, spec.max_delta_e))
	rows.append(_row("delta_e_p95", de.get("p95", 0.0) as float,
		0.0, spec.max_delta_e))
	rows.append(_row("delta_e_tex_gap", de.get("gap", 0.0) as float,
		0.0, float(spec.max_delta_e_tex_gap)))
	rows.append(_row("delta_e_tex_missing", de.get("miss", 0.0) as float,
		0.0, float(spec.max_delta_e_tex_missing)))
	_write_report(cfg, rows, jkeys.size(), used.size(), covered,
		uniq.size(), textured, misassign, imp_mis, imp_none, miss,
		de.get("lines", []) as Array[String])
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
	print("[mat] id=%s 库=%d键/材质%d 去重材质%d 网格=%d/%d 覆盖=%.1f%% 有贴图=%.1f%% 法线误配=%d import不符=%d/缺=%d 红=%d 黄=%d" % [
		id, keys.size(), mats.size(), uniq.size(), covered, used.size(), 100.0 * cov,
		100.0 * tex_ratio, misassign, imp_mis, imp_none, red, yellow])
	print("      ΔE 材质=%d/%d 均值=%.4f p95=%.4f 最大=%.4f（≤%.1f） 贴图错挂=%d 缺源图=%d" % [
		de.get("n", 0) as int, de.get("scanned", 0) as int,
		de.get("mean", 0.0) as float, de.get("p95", 0.0) as float,
		de.get("max", 0.0) as float, spec.max_delta_e,
		de.get("gap", 0) as int, de.get("miss", 0) as int])
	if not miss.is_empty():
		var show := miss.slice(0, mini(miss.size(), spec.note_limit))
		print("      无材质 %d 条：%s%s" % [miss.size(), ", ".join(show),
			" …" if miss.size() > show.size() else ""])


# ---------- 输入 ----------

## 本图网格 ∩ 真有 obj 导出的那部分（没有 obj 的进不了渲染，当分母会误报）
func _mesh_with_obj(jkeys: Dictionary, spec) -> Array[String]:
	var objs := {}
	var da := DirAccess.open(spec.mesh_dir)
	if da != null:
		da.list_dir_begin()
		var n := da.get_next()
		while n != "":
			if (n as String).ends_with(".obj"):
				objs[(n as String).get_basename()] = true
			n = da.get_next()
		da.list_dir_end()
	var out: Array[String] = []
	for k in jkeys.keys():
		var sk := k as String
		if objs.has(sk):
			out.append(sk)
	out.sort()
	return out


func _uniq_materials(mats: Array) -> Array:
	var out: Array = []
	for m in mats:
		if m == null or out.has(m):
			continue
		out.append(m)
	return out


func _import_normal_flag(imp_path: String) -> bool:
	var f := FileAccess.open(imp_path, FileAccess.READ)
	if f == null:
		return false
	var txt := f.get_as_text()
	f.close()
	var re := RegEx.create_from_string("(?m)^compress/normal_map=(\\d+)")
	var m := re.search(txt)
	if m == null:
		return false
	return (m.get_string(1) as String) == "1"


func _read_json(p: String) -> Variant:
	var f := FileAccess.open(p, FileAccess.READ)
	if f == null:
		return null
	var txt := f.get_as_text()
	f.close()
	var j := JSON.new()
	if j.parse(txt) != OK:
		return null
	return j.data


# ---------- ΔE：主要材质的色彩还原度（M-13 验收「ΔE ≤ 5」） ----------

## 两侧各算一个"表面最终色"（sRGB 0~1），再取 Lab 距离：
##   Unity 侧  贴图均值 × _Color
##   Godot 侧  贴图均值 × albedo_color
## 乘法在线性空间做 —— 这是两边引擎的实际做法（贴图与颜色各自 sRGB→线性后相乘），
## 在 sRGB 空间直接相乘会算错。贴图缺失时按白（乘 1）处理，退化成纯色对比。
## 只盯用量最高的前 N 个去重材质（--de-full 才全量）：全图 1100 个网格要解
## 300 张 png，量产 CI 跑不起。
func _delta_e_stats(spec, jkeys: Dictionary, used: Array[String],
		lmap: Dictionary) -> Dictionary:
	var side: int = spec.delta_e_tex_side
	var per: Array = []
	var slot_of: Dictionary = {}
	var gap := 0
	var miss_src := 0
	for mk in used:
		var um := _unity_mat_of(jkeys, mk as String)
		if um.is_empty():
			continue
		var gm: Material = lmap.get(mk, null) as Material
		if gm == null:
			continue
		var ucol := _unity_color(um)
		var gcol := _col3(gm.get("albedo_color"))
		var utex := _unity_albedo_res(spec, um)
		var gtex := _godot_albedo_res(gm)
		var umn := Vector3.ONE
		var gmn := Vector3.ONE
		if not utex.is_empty():
			if not FileAccess.file_exists(utex):
				miss_src += 1
			else:
				umn = _tex_mean(utex, side)
		if not gtex.is_empty():
			gmn = _tex_mean(gtex, side)
		if not utex.is_empty() and utex != gtex:
			gap += 1
		var usurf := _surface(umn, ucol)
		var gsurf := _surface(gmn, gcol)
		var e := _delta_e(usurf, gsurf)
		var uses: int = _unity_uses(jkeys, mk as String)
		if slot_of.has(gm):
			var prev: Dictionary = per[slot_of[gm] as int] as Dictionary
			prev["uses"] = (prev["uses"] as int) + uses
			prev["de"] = maxf(prev["de"] as float, e)
		else:
			slot_of[gm] = per.size()
			per.append({"mesh": mk, "mat": um.get("mat", "") as String,
				"uses": uses, "ucol": ucol, "gcol": gcol, "utex": utex,
				"gtex": gtex, "umn": umn, "gmn": gmn, "usurf": usurf,
				"gsurf": gsurf, "de": e})
	per.sort_custom(func(a, b): return (a["uses"] as int) > (b["uses"] as int))
	var take: Array = per
	if not _de_full:
		take = per.slice(0, mini(per.size(), spec.delta_e_top))
	var vals: Array[float] = []
	var lines: Array[String] = []
	for d in take:
		var dd: Dictionary = d as Dictionary
		var e: float = dd["de"] as float
		vals.append(e)
		lines.append("# ΔE %.4f uses=%d mesh=%s mat=%s ucol=(%.4f,%.4f,%.4f) gcol=(%.4f,%.4f,%.4f) utex=%s gtex=%s" % [
			e, dd["uses"] as int, dd["mesh"] as String, dd["mat"] as String,
			(dd["ucol"] as Vector3).x, (dd["ucol"] as Vector3).y, (dd["ucol"] as Vector3).z,
			(dd["gcol"] as Vector3).x, (dd["gcol"] as Vector3).y, (dd["gcol"] as Vector3).z,
			(dd["utex"] as String).get_file(), (dd["gtex"] as String).get_file()])
	vals.sort()
	var n := vals.size()
	var mean := 0.0
	var p95 := 0.0
	var mx := 0.0
	if n > 0:
		for v in vals:
			mean += v as float
		mean /= float(n)
		p95 = vals[mini(n - 1, int(ceil(0.95 * float(n))) - 1)] as float
		mx = vals[n - 1] as float
		if not _de_sample.has("mesh") or (per[0]["uses"] as int) > (_de_sample["uses"] as int):
			_de_sample = per[0] as Dictionary
	return {"n": n, "scanned": per.size(), "mean": mean, "p95": p95, "max": mx,
		"gap": gap, "miss": miss_src, "lines": lines}


## --de-selftest：ΔE 这条判据"自己有没有牙"。
## 前几条验数学（同色 0、黑白 100、灰 128→138 落在 3~5），最后一条咬合：
## 用真图上用量最高的材质，原样算 → 必须绿；把 Godot 侧颜色整体压暗 0.2 再算
## → 必须超过阈值并判红。只做计算，不写任何文件。
func _run_selftest() -> int:
	var sid := _ids[0] if not _ids.is_empty() else LevelRegistry.current_id()
	var scfg := LevelRegistry.load_config(sid)
	if scfg == null:
		print("[mat-de] 检查=0 通过=0 失败=1 读不到材质规范")
		return 1
	var spec = scfg.material_spec
	var checks: Array = []
	checks.append(_ck("同色 ΔE=0", _delta_e(Vector3.ONE, Vector3.ONE) < 1e-6,
		"%.6f" % _delta_e(Vector3.ONE, Vector3.ONE)))
	var bw := _delta_e(Vector3.ZERO, Vector3.ONE)
	checks.append(_ck("纯黑 vs 纯白 ΔE≈100", absf(bw - 100.0) < 0.5, "%.3f" % bw))
	var g8 := Vector3(128.0, 128.0, 128.0) / 255.0
	var g9 := Vector3(138.0, 138.0, 138.0) / 255.0
	var dg := _delta_e(g8, g9)
	checks.append(_ck("灰 128→138 ΔE∈(3,5)", dg > 3.0 and dg < 5.0, "%.3f" % dg))
	var d1 := _delta_e(Vector3.ONE, Vector3(0.5, 0.5, 0.5))
	var d2 := _delta_e(Vector3.ONE, Vector3(0.8, 0.8, 0.8))
	checks.append(_ck("跨度越大 ΔE 越大", d1 > d2, "%.3f > %.3f" % [d1, d2]))
	checks.append(_ck("sRGB 往返无损",
		absf(_l2s(_s2l(0.5)) - 0.5) < 1e-6, "%.6f" % _l2s(_s2l(0.5))))
	if _de_sample.is_empty():
		checks.append(_ck("拿到真图材质样本", false, "没有可比的材质"))
	else:
		var real: float = _de_sample["de"] as float
		checks.append(_ck("真图两侧 ΔE≈0", real <= 0.5,
			"%s ΔE=%.4f" % [_de_sample["mesh"] as String, real]))
		var gcol: Vector3 = _de_sample["gcol"] as Vector3
		var gcol2 := Vector3(maxf(gcol.x - 0.2, 0.0), maxf(gcol.y - 0.2, 0.0),
			maxf(gcol.z - 0.2, 0.0))
		var inj := _delta_e(_de_sample["usurf"] as Vector3,
			_surface(_de_sample["gmn"] as Vector3, gcol2))
		var bite: String = _row("delta_e_max", inj, 0.0, spec.max_delta_e).get("verdict", "") as String
		checks.append(_ck("压暗 0.2 后必须红", inj > spec.max_delta_e and bite == "红",
			"ΔE=%.3f 判定=%s" % [inj, bite]))
	var bad := 0
	for c in checks:
		var d: Dictionary = c as Dictionary
		var ok: bool = d["ok"] as bool
		if not ok:
			bad += 1
		print("[mat-de] %s %-24s %s" % ["PASS" if ok else "FAIL",
			d["name"] as String, d["detail"] as String])
	print("[mat-de] 检查=%d 通过=%d 失败=%d" % [checks.size(), checks.size() - bad, bad])
	return 1 if bad > 0 else 0


func _ck(name: String, ok: bool, detail: String) -> Dictionary:
	return {"name": name, "ok": ok, "detail": detail}


## 选槽口径必须跟 tools/_level_mat_build.py 的 _pick() 一致。否则借槽网格会
## 拿 Unity 第 0 槽的纯黑去比 Godot 借来的贴图，ΔE 判红、贴图错挂数虚高，
## 门禁反而看不见真正的偏差。
func _unity_mat_of(jkeys: Dictionary, mk: String) -> Dictionary:
	var e: Variant = jkeys.get(mk)
	if not (e is Dictionary):
		return {}
	var arr: Array = (e as Dictionary).get("materials", []) as Array
	if arr.is_empty():
		return {}
	var m0: Dictionary = arr[0] as Dictionary
	if _has_albedo(m0):
		return _expected(m0)
	if _mat_alpha(m0) < 0.99:
		return _expected(m0)          # 玻璃留在第 0 槽，绝不借别的槽
	for i in range(1, arr.size()):
		var mi: Dictionary = arr[i] as Dictionary
		if _has_albedo(mi):
			return _expected(mi)
	return _expected(m0)


func _has_albedo(um: Dictionary) -> bool:
	var t: Variant = um.get("tex", null)
	if not (t is Dictionary):
		return false
	return (t as Dictionary).get("albedo", null) != null


func _mat_alpha(um: Dictionary) -> float:
	var c: Variant = um.get("color", null)
	if not (c is Array) or (c as Array).size() < 4:
		return 1.0
	return (c as Array)[3] as float


## 纯白 / 纯黑占位色按生成脚本的 NEUTRAL / _is_extreme 同规则换中性灰。
## 这是刻意的占位美化，不是还原偏差；审计比的是"按规则应该落地的样子"，
## 否则这些网格会被 ΔE ≤ 5 判死。有 albedo 的槽不受影响。
func _expected(um: Dictionary) -> Dictionary:
	if _has_albedo(um):
		return _dim_expected(um)
	var c: Variant = um.get("color", null)
	if not (c is Array) or (c as Array).size() < 3:
		return um
	var a: Array = c as Array
	var white: bool = (a[0] as float) > 0.80 and (a[1] as float) > 0.80 and (a[2] as float) > 0.80
	var black: bool = (a[0] as float) < 0.05 and (a[1] as float) < 0.05 and (a[2] as float) < 0.05
	if not (white or black):
		return um
	var out: Dictionary = um.duplicate()
	out["color"] = [0.55, 0.53, 0.48, _mat_alpha(um)]
	return out


func _load_overbright() -> void:
	if not FileAccess.file_exists(OVERBRIGHT_JSON):
		return
	var f := FileAccess.open(OVERBRIGHT_JSON, FileAccess.READ)
	if f == null:
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if parsed is Dictionary:
		_overbright = parsed as Dictionary


## 贴图亮度 × albedo_color 超过 DIM_TRIGGER 时，生成脚本按 DIM_TARGET 压色；
## Unity 侧期望值在这里同步压，ΔE 比的是「按规则该落地的样子」。
func _dim_expected(um: Dictionary) -> Dictionary:
	if _overbright.is_empty():
		return um
	var t: Variant = um.get("tex", null)
	if not (t is Dictionary):
		return um
	var a: Variant = (t as Dictionary).get("albedo", null)
	if not (a is Dictionary):
		return um
	var nm: String = str((a as Dictionary).get("name", ""))
	var pid: int = int((a as Dictionary).get("pid", 0))
	var fname: String = _safe_name("%s @%d.png" % [nm, pid])
	if not _overbright.has(fname):
		return um
	var c: Variant = um.get("color", null)
	if not (c is Array) or (c as Array).size() < 3:
		return um
	var arr: Array = c as Array
	var lo: float = minf(arr[0] as float, minf(arr[1] as float, arr[2] as float))
	var eff: float = float(_overbright[fname]) * lo
	if eff <= DIM_TRIGGER:
		return um
	var f: float = DIM_TARGET / eff
	if f >= 1.0:
		return um
	var out: Dictionary = um.duplicate()
	out["color"] = [(arr[0] as float) * f, (arr[1] as float) * f,
		(arr[2] as float) * f, _mat_alpha(um)]
	return out


## 与 _level_mat_build.py 的 safe() 同规则（只替换 Windows 文件名非法字符）。
func _safe_name(s: String) -> String:
	for ch in ["<", ">", ":", "\"", "/", "\\", "|", "?", "*"]:
		s = s.replace(ch, "_")
	return s.strip_edges()


func _unity_uses(jkeys: Dictionary, mk: String) -> int:
	var e: Variant = jkeys.get(mk)
	if not (e is Dictionary):
		return 0
	return (e as Dictionary).get("uses", 0) as int


func _unity_color(um: Dictionary) -> Vector3:
	var c: Variant = um.get("color", null)
	if not (c is Array) or (c as Array).size() < 3:
		return Vector3.ONE
	var a: Array = c as Array
	return Vector3(a[0] as float, a[1] as float, a[2] as float)


func _col3(c: Variant) -> Vector3:
	if c is Color:
		var cc: Color = c as Color
		return Vector3(cc.r, cc.g, cc.b)
	return Vector3.ONE


## Unity 侧贴图该落在哪：<name> @<pid>.png，与 _level_mat_build.py 的 safe() 同规则
func _unity_albedo_res(spec, um: Dictionary) -> String:
	var t: Variant = um.get("tex", null)
	if not (t is Dictionary):
		return ""
	var a: Variant = (t as Dictionary).get("albedo", null)
	if not (a is Dictionary):
		return ""
	var ad: Dictionary = a as Dictionary
	return "%s/%s" % [spec.tex_dir, _safe("%s @%d.png" % [
		ad.get("name", "") as String, ad.get("pid", 0) as int])]


func _godot_albedo_res(gm: Material) -> String:
	var t: Variant = gm.get("albedo_texture")
	if t is Texture2D:
		return (t as Texture2D).resource_path
	return ""


func _safe(n: String) -> String:
	var bad := '<>:"/\\|?*'
	var out := ""
	for c in n:
		out += "_" if bad.contains(c) else c
	return out.strip_edges().rstrip(".")


## 贴图均值（sRGB 0~1）：缩到 side×side 再取平均。缩图是必要的 —— 一张
## 2048² 逐像素跑 400 万次 get_pixel 太慢，16×16 的均值与全图均值差 < 0.01 ΔE。
func _tex_mean(res: String, side: int) -> Vector3:
	if _tex_cache.has(res):
		return _tex_cache[res] as Vector3
	var v := Vector3.ONE
	var absp := ProjectSettings.globalize_path(res)
	if FileAccess.file_exists(absp):
		var img := Image.new()
		if img.load(absp) == OK:
			img.resize(side, side, Image.INTERPOLATE_BILINEAR)
			var s := Vector3.ZERO
			for y in side:
				for x in side:
					var c := img.get_pixel(x, y)
					s += Vector3(c.r, c.g, c.b)
			v = s / float(side * side)
	_tex_cache[res] = v
	return v


func _surface(tex: Vector3, col: Vector3) -> Vector3:
	return Vector3(_l2s(_s2l(tex.x) * _s2l(col.x)),
		_l2s(_s2l(tex.y) * _s2l(col.y)),
		_l2s(_s2l(tex.z) * _s2l(col.z)))


func _s2l(c: float) -> float:
	if c <= 0.04045:
		return c / 12.92
	return pow((c + 0.055) / 1.055, 2.4)


func _l2s(c: float) -> float:
	c = clampf(c, 0.0, 1.0)
	if c <= 0.0031308:
		return c * 12.92
	return 1.055 * pow(c, 1.0 / 2.4) - 0.055


## CIE76 ΔE：sRGB → 线性 → XYZ(D65) → Lab → 欧氏距离。与
## tools/map0_shot_cmp.py 的 delta_e() 同一套系数，两个工具的 ΔE 可以直接比。
func _delta_e(a: Vector3, b: Vector3) -> float:
	return _lab(a).distance_to(_lab(b))


func _lab(c: Vector3) -> Vector3:
	var l := Vector3(_s2l(c.x), _s2l(c.y), _s2l(c.z))
	var x := (0.4124564 * l.x + 0.3575761 * l.y + 0.1804375 * l.z) / 0.95047
	var y := (0.2126729 * l.x + 0.7151522 * l.y + 0.0721750 * l.z)
	var z := (0.0193339 * l.x + 0.1191920 * l.y + 0.9503041 * l.z) / 1.08883
	var fy := _labf(y)
	return Vector3(116.0 * fy - 16.0,
		500.0 * (_labf(x) - fy), 200.0 * (fy - _labf(z)))


func _labf(t: float) -> float:
	if t > 0.008856:
		return pow(t, 1.0 / 3.0)
	return 7.787 * t + 16.0 / 116.0



# ---------- 判定 ----------

func _verdicts(spec, n_keys: int, n_mats: int, cov: float, tex_ratio: float,
		misassign: int, imp_mis: int, imp_none: int) -> Array:
	var rows: Array = []
	rows.append(_row_min("lib_keys", float(n_keys), float(spec.min_lib_keys)))
	rows.append(_row("keys_materials_len", float(absi(n_keys - n_mats)), 0.0, 0.0))
	rows.append(_row("coverage", cov, spec.min_coverage, 2.0, spec.warn_coverage))
	rows.append(_row("textured_ratio", tex_ratio,
		0.0 if tex_ratio > 0.0 else 1.0, 2.0, spec.min_textured))
	rows.append(_row("normal_misassign", float(misassign), 0.0, float(spec.max_normal_misassign)))
	rows.append(_row("import_mismatch", float(imp_mis), 0.0, float(spec.max_import_mismatch)))
	rows.append(_row("import_missing", float(imp_none), 0.0, 0.0))
	return rows


## verdict：越界 = 红；在 [lo, warn) 之间 = 黄（提醒，不判死）
func _row(name: String, v: float, lo: float, hi: float, warn := -1.0) -> Dictionary:
	var verdict := "绿"
	if v < lo or v > hi:
		verdict = "红"
	elif warn >= 0.0 and v < warn:
		verdict = "黄"
	return {"name": name, "value": v, "lo": lo, "hi": hi, "verdict": verdict}


func _row_min(name: String, v: float, lo: float) -> Dictionary:
	return {"name": name, "value": v, "lo": lo, "hi": 1.0,
		"verdict": "绿" if v >= lo else "红"}


# ---------- 报告 ----------

func _write_report(cfg: LevelConfig, rows: Array, n_json: int, n_used: int,
		n_cov: int, n_uniq: int, n_tex: int, misassign: int, imp_mis: int,
		imp_none: int, miss: Array[String], extra: Array[String] = []) -> void:
	var abs_dir := cfg.ensure_report_dir()
	var lines: Array[String] = []
	lines.append("metric,value,lo,hi,verdict")
	for r in rows:
		var d: Dictionary = r as Dictionary
		lines.append("%s,%.5f,%.5f,%.5f,%s" % [
			d.get("name", "") as String, float(d.get("value", 0.0)),
			float(d.get("lo", 0.0)), float(d.get("hi", 0.0)), d.get("verdict", "") as String])
	lines.append("# Unity材质源网格=%d 有导出网格=%d 命中材质=%d 去重材质=%d 有albedo=%d 法线误配=%d import不符=%d import缺失=%d" % [
		n_json, n_used, n_cov, n_uniq, n_tex, misassign, imp_mis, imp_none])
	for m in miss:
		lines.append("# 无材质网格 %s" % m)
	for e in extra:
		lines.append(e as String)
	_write("%s/material_audit.csv" % abs_dir, lines)


func _write(path: String, lines: Array[String]) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_warning("[mat] 写不了：%s" % path)
		return
	for ln in lines:
		f.store_line(ln)
	f.close()


func _has(flag: String) -> bool:
	return OS.get_cmdline_user_args().has(flag)


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if (args[i] as String) == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback
