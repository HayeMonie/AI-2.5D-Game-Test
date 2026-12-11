class_name TutorialText
extends RefCounted
## TUT.1 教学文案（TU-03）：真相源是
## `games/duckov/data/tutorial/text_zh_en.json`（key → {zh_Hans, en}）。
## 启动时并进 `Loc` 的静态表（R-10 体系），之后 UI 一律 `Loc.t("TUT_xxx")`
## 取词 —— 教学没有第二条取词路径，也没有硬编码文案。主表已有的 key 不覆盖，
## 本体文案永远是权威。

const JSON_PATH := "res://games/duckov/data/tutorial/text_zh_en.json"

static var _merged := false
static var _en: Dictionary = {}


static func ensure() -> void:
	if _merged:
		return
	_merged = true
	var f := FileAccess.open(JSON_PATH, FileAccess.READ)
	if f == null:
		push_warning("[tutorial] 打不开教学文案表 %s" % JSON_PATH)
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if parsed is not Dictionary:
		push_warning("[tutorial] 教学文案表不是 JSON 对象：%s" % JSON_PATH)
		return
	var dict: Dictionary = parsed
	var zh: Dictionary = {}
	for k in dict.keys():
		var row: Dictionary = dict[k]
		zh[k] = str(row.get("zh_Hans", ""))
		_en[k] = str(row.get("en", ""))
	Loc.merge_extra(zh)


## 英文侧（测试 / 审计用：TU-03 要求中英对照齐全）。
static func en(key: String) -> String:
	ensure()
	return str(_en.get(key, ""))


## 全部教学 key（测试用：逐 key 校验 Loc 命中 + en 非空）。
static func keys() -> Array:
	ensure()
	return _en.keys()
