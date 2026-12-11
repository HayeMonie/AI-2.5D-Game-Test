class_name ManualText
extends RefCounted
## P 键教学手册的文案表。
##
## 与 `TutorialText` 同一套约定：JSON 的 key -> {zh_Hans, en}，启动时并进
## `Loc` 的静态表；UI 一律 `Loc.t(key)` 取词，不在面板里硬编码长文案。

const JSON_PATH := "res://games/duckov/data/manual/text_zh_en.json"

static var _merged := false
static var _en: Dictionary = {}


static func ensure() -> void:
	if _merged:
		return
	_merged = true
	var f := FileAccess.open(JSON_PATH, FileAccess.READ)
	if f == null:
		push_warning("[manual] 打不开手册文案表 %s" % JSON_PATH)
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if parsed is not Dictionary:
		push_warning("[manual] 手册文案表不是 JSON 对象：%s" % JSON_PATH)
		return
	var dict: Dictionary = parsed
	var zh: Dictionary = {}
	for k in dict.keys():
		var row: Dictionary = dict[k]
		zh[k] = str(row.get("zh_Hans", ""))
		_en[k] = str(row.get("en", ""))
	Loc.merge_extra(zh)


## 英文侧（测试 / 审计用：保证中英 key 一一对应）。
static func en(key: String) -> String:
	ensure()
	return str(_en.get(key, ""))


static func keys() -> Array:
	ensure()
	return _en.keys()


static func has_key(key: String) -> bool:
	ensure()
	return _en.has(key)
