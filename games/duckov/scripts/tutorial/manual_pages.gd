class_name ManualPages
extends RefCounted
## P 键教学手册的页面定义。
##
## 正文不放这里：每页只保存标题、摘要和正文 key，文案统一走
## `data/manual/text_zh_en.json`，由 `ManualText` 并进 Loc。
## `phase` 对应 `data/tutorial/steps.tres` 的教学阶段；空串表示这一页
## 没有可重看的教学片段。

const PAGES := [
	{
		"id": "quick_start",
		"title": "M_P01_TITLE",
		"summary": "M_P01_SUMMARY",
		"phase": "start",
		"sections": ["M_P01_S1", "M_P01_S2", "M_P01_S3", "M_P01_S4"],
	},
	{
		"id": "controls",
		"title": "M_P02_TITLE",
		"summary": "M_P02_SUMMARY",
		"phase": "basics",
		"sections": ["M_P02_S1", "M_P02_S2", "M_P02_S3", "M_P02_S4", "M_P02_S5"],
	},
	{
		"id": "survival",
		"title": "M_P03_TITLE",
		"summary": "M_P03_SUMMARY",
		"phase": "basics",
		"sections": ["M_P03_S1", "M_P03_S2", "M_P03_S3", "M_P03_S4", "M_P03_S5"],
	},
	{
		"id": "combat",
		"title": "M_P04_TITLE",
		"summary": "M_P04_SUMMARY",
		"phase": "combat",
		"sections": ["M_P04_S1", "M_P04_S2", "M_P04_S3", "M_P04_S4", "M_P04_S5"],
	},
	{
		"id": "inventory",
		"title": "M_P05_TITLE",
		"summary": "M_P05_SUMMARY",
		"phase": "items",
		"sections": ["M_P05_S1", "M_P05_S2", "M_P05_S3", "M_P05_S4"],
	},
	{
		"id": "world",
		"title": "M_P06_TITLE",
		"summary": "M_P06_SUMMARY",
		"phase": "world",
		"sections": ["M_P06_S1", "M_P06_S2", "M_P06_S3", "M_P06_S4", "M_P06_S5", "M_P06_S6"],
	},
	{
		"id": "vehicles",
		"title": "M_P07_TITLE",
		"summary": "M_P07_SUMMARY",
		"phase": "world",
		"sections": ["M_P07_S1", "M_P07_S2", "M_P07_S3", "M_P07_S4", "M_P07_S5"],
	},
	{
		"id": "logistics",
		"title": "M_P08_TITLE",
		"summary": "M_P08_SUMMARY",
		"phase": "growth",
		"sections": ["M_P08_S1", "M_P08_S2", "M_P08_S3", "M_P08_S4", "M_P08_S5"],
	},
	{
		"id": "quests",
		"title": "M_P09_TITLE",
		"summary": "M_P09_SUMMARY",
		"phase": "growth",
		"sections": ["M_P09_S1", "M_P09_S2", "M_P09_S3", "M_P09_S4"],
	},
	{
		"id": "online",
		"title": "M_P10_TITLE",
		"summary": "M_P10_SUMMARY",
		"phase": "",
		"sections": ["M_P10_S1", "M_P10_S2", "M_P10_S3", "M_P10_S4", "M_P10_S5"],
	},
]


static func count() -> int:
	return PAGES.size()


static func page(index: int) -> Dictionary:
	if index < 0 or index >= PAGES.size():
		return {}
	return PAGES[index] as Dictionary


static func index_of(id: String) -> int:
	for i in PAGES.size():
		if str((PAGES[i] as Dictionary).get("id", "")) == id:
			return i
	return -1


static func all_text_keys() -> Array[String]:
	var out: Array[String] = []
	for p in PAGES:
		var page_def := p as Dictionary
		out.append(str(page_def.get("title", "")))
		out.append(str(page_def.get("summary", "")))
		for key in page_def.get("sections", []) as Array:
			out.append(str(key))
	return out
