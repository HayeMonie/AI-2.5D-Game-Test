class_name TuningRef
extends RefCounted
## R-24：数值面板「参照值 / 偏差%」两列的取值口径。
##
## 三列视图要的是「原作值 vs 当前值」，但原作数值（R-21 的 numeric_truth.json）
## 不一定已经抽出来。所以这里定了一条**会降级、并且把降级写在标签上**的口径链：
##
##   1. 原作真值  docs/ref/data/numeric_truth.json   -> 列头写「原作值」
##   2. 基线快照  docs/ref/data/godot_values.json    -> 列头写「基线值(快照)」
##   3. 继承基线  未覆盖时上层 / 生成器默认的值      -> 列头写「基线值(继承)」
##
## 前两级按 `numeric_diff.py` 的类目口径索引：category -> 条目 id -> 字段名。
## 查不到就返回空字典，面板那一格显示「—」，绝不拿假数冒充原作值。

const TRUTH_PATH := "res://docs/ref/data/numeric_truth.json"
const BASELINE_PATH := "res://docs/ref/data/godot_values.json"

const S_TRUTH := "原作值"
const S_SNAPSHOT := "基线值(快照)"
const S_INHERIT := "基线值(继承)"

## tuning 表名 -> numeric_diff 的类目（见 tools/ref/numeric_diff.py 的 CATEGORIES）
const CAT := {
	"weapon": "weapon",
	"ammo": "ammo",
	"armor": "item",
	"helmet": "item",
	"backpack": "item",
	"container": "item",
	"food": "item",
	"medic": "item",
}

## null = 还没读过；false = 读过但没有；Dictionary = 有
static var _truth: Variant = null
static var _base: Variant = null


static func _read(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	var j := JSON.new()
	if j.parse(f.get_as_text()) != OK:
		push_warning("[tuning_ref] JSON 解析失败：%s" % path)
		return null
	return j.data


## 取一次并缓存；没有就记成 false，免得每帧碰磁盘。
static func _lookup(which: String) -> Variant:
	var cached: Variant = _truth if which == "truth" else _base
	if cached == null:
		cached = _read(TRUTH_PATH if which == "truth" else BASELINE_PATH)
		if cached == null:
			cached = false
		if which == "truth":
			_truth = cached
		else:
			_base = cached
	return cached


static func has_truth() -> bool:
	return _lookup("truth") is Dictionary


static func has_snapshot() -> bool:
	return _lookup("base") is Dictionary


## 面板列头该写什么：有原作真值就写「原作值」，没有就退到快照 / 继承。
static func source_label() -> String:
	if has_truth():
		return S_TRUTH
	if has_snapshot():
		return S_SNAPSHOT
	return S_INHERIT


## 给状态栏用的一句话口径说明。
static func source_note() -> String:
	if has_truth():
		return "参照列 = 原作真值（docs/ref/data/numeric_truth.json）"
	if has_snapshot():
		return "参照列 = 基线快照（docs/ref/data/godot_values.json）；" \
			+ "原作真值尚未抽出，偏差只说明「离冻结基线漂移多少」"
	return "参照列 = 继承基线（本条不覆盖时的上层值）；原作真值与基线快照都还没有"


## 查参照值。返回 {"value": Variant, "source": String}；查不到返回空字典。
## entry 是条目 id / 分组键；分组与等级条目在真值表里找不到，属正常。
static func ref_value(table: String, entry: String, field: String) -> Dictionary:
	var cat := str(CAT.get(table, ""))
	if cat == "" or entry == "":
		return {}
	for which in ["truth", "base"]:
		var d: Variant = _lookup(which)
		if not (d is Dictionary):
			continue
		var by_cat: Variant = (d as Dictionary).get(cat, null)
		if not (by_cat is Dictionary):
			continue
		var by_id: Variant = (by_cat as Dictionary).get(entry, null)
		if not (by_id is Dictionary):
			continue
		var row := by_id as Dictionary
		if not row.has(field):
			continue
		return {"value": row[field],
				"source": S_TRUTH if which == "truth" else S_SNAPSHOT}
	return {}


## 偏差百分比：参照为空 / 非数值 / 为 0 时返回 null（面板显示 —）。
static func dev_pct(ref: Variant, cur: Variant) -> Variant:
	if ref == null or cur == null:
		return null
	if not (ref is float or ref is int):
		return null
	if not (cur is float or cur is int):
		return null
	var a := float(ref)
	var b := float(cur)
	if is_zero_approx(a):
		return null
	return (b - a) / a * 100.0


## 把偏差渲染成带符号的百分比串；超容差加个「!」。
static func dev_text(pct: Variant, tol: float) -> String:
	if pct == null:
		return "—"
	var p := float(pct)
	var s := "%+.2f%%" % p
	return (s + " !") if absf(p) > tol else s


## 测试与自检用：忘掉缓存重读（磁盘上的真值换了要能生效）。
static func forget() -> void:
	_truth = null
	_base = null
