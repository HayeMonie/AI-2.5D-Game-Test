class_name Loc
extends Node
## 本体本地化表（`docs/ref/data/localization_zh_en.csv`，5860 行）的唯一读入口。
##
## 为什么做成一个挂在场景里的 Node 而不是一堆 static：CSV 有 800 KB，
## 每次 `t()` 都去读文件是浪费；而 Godot 没有全局单例配置文件给我们塞进去，
## 所以借 SceneTree 挂一个节点，谁都能 `Loc.of(tree).t(key)` 拿到同一份字典。
## `static _dict` 保证同一次进程里只解析一遍（工具脚本连场景都不用跑）。
##
## 商人名 / 任务名都不硬编码在这里：商人走 `MerchantName_<id>` →
## `Character_<去掉 Merchant_ 前缀>` → 原文 id 的候选链，任务名优先取
## relations 图里的 `_name`（那是设计图上真实写着的标题）。

const GROUP := "loc"
## 真相源：tools/ref 从本体 `LocalizationData` 导出的 key / zh_Hans / en。
const CSV_PATH := "res://docs/ref/data/localization_zh_en.csv"

static var _dict: Dictionary = {}
static var _loaded := false


func _ready() -> void:
	add_to_group(GROUP)
	ensure()


## 场景里那个 Loc 节点；没有就退回静态表（工具脚本常常不挂节点）。
static func of(tree: SceneTree) -> Loc:
	if tree == null:
		return null
	for n in tree.get_nodes_in_group(GROUP):
		var l := n as Loc
		if l != null:
			return l
	return null


## 解析一次 CSV。列是 key,sheet,zh_Hans,en,zh_version,en_version,in_all_languages，
## 我们只要 key 和 zh_Hans 两列；字段里有转义过的 `\\` 和逗号，所以按
## RFC4180 的双引号规则拆，不做 `split(",")`。
static func ensure() -> void:
	if _loaded:
		return
	_loaded = true
	var f := FileAccess.open(CSV_PATH, FileAccess.READ)
	if f == null:
		push_warning("[loc] 打不开本地化表 %s" % CSV_PATH)
		return
	var header := _split_line(f.get_line())
	var i_key := header.find("key")
	var i_zh := header.find("zh_Hans")
	if i_key < 0 or i_zh < 0:
		push_warning("[loc] 本地化表缺 key / zh_Hans 列：%s" % str(header))
		return
	while not f.eof_reached():
		var row := _split_line(f.get_line())
		if row.size() <= maxi(i_key, i_zh):
			continue
		var k := row[i_key]
		if k == "":
			continue
		_dict[k] = _unescape(row[i_zh])
	f.close()
	print("[loc] 本地化条目 %d" % _dict.size())


## 取中文。表里没有就退回 fallback，再没有就退回 key 本身 —— UI 上宁可
## 显示 `Quest_111` 也不要显示空白格。
static func t(key: String, fallback := "") -> String:
	ensure()
	if key != "" and _dict.has(key):
		var s := str(_dict[key])
		if s != "":
			return s
	return fallback if fallback != "" else key


## 商人名候选链：`MerchantName_<id>` → `Character_<id 去掉 Merchant_>` → 原文 id。
## 本体里一半商人只有 Character_ 一条（杰夫 / 佛哥 / 泥巴这些有名有姓的），
## 另一半只有 MerchantName_（售货机 / 武器商人），两条都没有的（Island / Albert）
## 就显示 id 原文，并写进审计。
static func merchant_name(merchant_id: String, display_name_key := "") -> String:
	if display_name_key != "":
		var direct := t(display_name_key, "")
		if direct != display_name_key:
			return direct
	if merchant_id == "":
		return display_name_key
	var a := t("MerchantName_" + merchant_id, "")
	if a != "MerchantName_" + merchant_id:
		return a
	var short := merchant_id
	if short.begins_with("Merchant_"):
		short = short.substr("Merchant_".length())
	var b := t("Character_" + short, "")
	if b != "Character_" + short:
		return b
	return merchant_id


## 这一条本地化有没有（审计用：没有就说明 UI 上会露出原文 id）。
static func has(key: String) -> bool:
	ensure()
	return key != "" and _dict.has(key)


## 追加表（教学 / 活动 / 新系统的增量文案）：把 {key: 文案} 并进静态主表。
## 主表已有的 key 不覆盖 —— 本体导出的文案永远是权威（教学表见
## `games/duckov/data/tutorial/text_zh_en.json`，经 TutorialText.ensure 并入）。
static func merge_extra(extra: Dictionary) -> void:
	ensure()
	for k in extra.keys():
		if not _dict.has(k):
			_dict[k] = extra[k]


static func size() -> int:
	ensure()
	return _dict.size()


## 本体导出时把换行写成 `\\n`、把引号写成 `\\"`，显示前还原一下。
static func _unescape(s: String) -> String:
	return s.replace("\\n", "\n").replace("\\\"", "\"").replace("\\\\", "\\")


## RFC4180 拆行：双引号里的逗号和换行不算分隔符，`""` 表示一个字面引号。
static func _split_line(line: String) -> PackedStringArray:
	var out := PackedStringArray()
	var cur := ""
	var in_quotes := false
	var i := 0
	while i < line.length():
		var c := line[i]
		if in_quotes:
			if c == "\"":
				if i + 1 < line.length() and line[i + 1] == "\"":
					cur += "\""
					i += 1
				else:
					in_quotes = false
			else:
				cur += c
		elif c == "\"":
			in_quotes = true
		elif c == ",":
			out.append(cur)
			cur = ""
		else:
			cur += c
		i += 1
	out.append(cur)
	return out
