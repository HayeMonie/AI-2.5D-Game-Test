#!/usr/bin/env godot --headless --script
extends SceneTree
## 把素材库里的物品 / buff 图标按名字对应到 warducks 的物品 id 上，
## 烤成统一尺寸的小图写进 art/ui/icons/，并产出两张 id -> res:// 的表。
##
## 用法（在 warducks 根目录）：
##   godot --headless --path . --script res://games/duckov/tools/ui/map_item_icons.gd [--dry]
##
## 素材库只读：这里只 load_from_file 读入、另存进项目，不碰原文件。
## 匹配不到就跳过（item_icons.json 里不出现该 id），UI 侧会退回原来的文字占位。

## 素材库里两个放图的目录：sprites 是 Unity 的 Sprite（名字带 resources__ 前缀 +
## pathID 后缀），textures 是原始 Texture2D（名字带 " @pathID" 后缀）。两边一起索引。
const SRC_DIRS := [
	"D:/GodotProject/GodotAssetPreview/duckov/sprites",
	"D:/GodotProject/GodotAssetPreview/duckov/textures",
]
## 物品表换成了真相源 docs/ref/data/items.json（1580 条，字段 our_id / src）：
## key 必须是游戏里真正在用的物品 id（= data/items/**.tres 的文件名）。旧手工表
## 那套 Item_AR_AK47_Normal 在游戏里不存在，烤出来的图没人引用，七成物品在背包
## 里只能落类别兜底图，于是头盔看起来都一样、护甲看起来都一样。
const ITEMS_JSON := "res://docs/ref/data/items.json"
## 白名单目录：只有这里真有的 id 才配拥有图标
const DIR_ITEMS := "res://games/duckov/data/items"
const OUT_DIR := "res://games/duckov/art/ui/icons"
const OUT_ITEM_JSON := "res://games/duckov/art/ui/item_icons.json"
const OUT_BUFF_JSON := "res://games/duckov/art/ui/buff_icons.json"
const OUT_CAT_JSON := "res://games/duckov/art/ui/cat_icons.json"
## 每个 id 命中的素材原名，给 UI 资产清单 CSV 用（id -> 原画来源）
const REPORT_JSON := "res://tools/_out/ui/icon_source.json"

## 图标统一烤到这个方框里（等比缩放居中，不拉伸）
const ICON_PX := 96
const BUFF_PX := 48

## 与 BuffData 里登记的 id 一一对应（buff_data.gd 的 const ID_*）
const BUFF_IDS := [1, 1001, 1003, 1004, 1021, 1022, 1023, 1024, 1032]

## 类别兜底图：名字实在对不上的（子弹 / 钥匙 / 图腾这类成体系的），
## 整类共用一张代表图，免得背包格子里一片空白。键是 duckov_items.json 的 cat，
## 值是素材库里的名字（按 norm 规则去索引里查，找不到会打 warning）。
const CATEGORY_ICON := {
	"ARMOR": "Armor",
	"HELMET": "Helmet",
	"BACKPACK": "Backpack",
	"WEAPON": "Pfb_WPN_AK47",
	"BULLET": "Bullet",
	"FOOD": "apple",
	"MEDIC": "Medicine_bottle02",
	"KEY": "Key",
	"TOTEM": "Totem",
	"MATERIAL": "MetalSlice",
	"ACCESSORY": "PFB_Glasses",
	"EQUIPMENT": "GasMask01",
	"CONTAINER": "Pfb_PaperBox_01",
	"QUEST": "Quest",
	"OTHER": "Pfb_PaperBox_01",
}

## 变体 / 分类词：两边命名口径不一样（物品叫 Item_AR_AK47，素材叫 Pfb_WPN_AK47），
## 这些词在匹配时一律当噪音丢掉，只留真正区分东西的那几个词。
const NOISE := [
	"item", "items", "pfb", "wpn", "weapon", "ar", "smg", "sr", "mg", "lm", "acc",
	"modual", "graphic", "template", "normal", "gray", "grey", "rust", "blue",
	"red", "green", "gold", "purple", "snow", "default", "lv1", "lv2", "lv3",
	"lv4", "lv5", "lv6", "lv7", "lv8", "01", "02", "03", "04", "05", "06",
	"1", "2", "3", "4", "5", "6", "7", "8", "9", "0",
]

## 太泛的词：只在"素材名和它一模一样"时才认，不许拿它去套别的素材。
const GENERIC := [
	"armor", "helmet", "helmat", "backpack", "bag", "food", "water", "drink",
	"medic", "medical", "ammo", "bullet", "key", "card", "box", "tool", "part",
	"material", "grenade", "mask", "glasses", "clothes", "cloth", "boots",
	"knife", "axe", "bow", "arrow", "shield", "gun", "rifle", "pistol",
	"sniper", "shotgun", "machine", "battery", "fuel", "chip", "coin", "money",
	"cash", "stone", "wood", "metal", "fish", "meat", "book", "map",
]

var _dry := false
var _total_items := 0
## 白名单：游戏里确实存在的物品 id（data/items/**/*.tres 的 stem）
var _allowed: Dictionary = {}
## id -> {src, asset}：这一轮每个图标是从哪个原画烤出来的
var _report: Dictionary = {}
## 归一化后的素材名 -> 绝对路径
var _index: Dictionary = {}
## 归一化后的素材名 -> 原始名（词集合匹配时用）
var _raw: Dictionary = {}
## 归一化后的素材名 -> 切好的词（建索引时算一次，别在匹配循环里反复切）
var _itoks: Dictionary = {}
## 归一化后的素材名 -> 去掉噪音词后的实词（比"多出来几个词"时用）
var _ctoks: Dictionary = {}


func _init() -> void:
	_dry = OS.get_cmdline_args().has("--dry") or OS.get_cmdline_user_args().has("--dry")
	_build_index()
	_scan_allowed_ids()
	var hits := _match_items()
	var buffs := _match_buffs()
	var cats := _bake_categories()
	if not _dry:
		_write_report()
	if not _dry:
		_prune()
	print("[map_item_icons] 物品 %d/%d（%.0f%%）  buff %d/%d  类别 %d%s"
		% [hits, _total_items, 100.0 * float(hits) / maxf(float(_total_items), 1.0),
			buffs, BUFF_IDS.size(), cats, "  [dry]" if _dry else ""])
	quit()


# ---------------------------------------------------------------- 素材索引

func _build_index() -> void:
	for dir in SRC_DIRS:
		var d := DirAccess.open(dir)
		if d == null:
			push_error("[map_item_icons] 打不开素材目录: %s" % dir)
			continue
		d.list_dir_begin()
		var f := d.get_next()
		while f != "":
			if f.ends_with(".png") and not d.current_is_dir():
				var stem := f.get_basename()
				# " @1234"（texture）/ "_1234"（sprite）都是 Unity pathID，一律去掉
				var at := stem.rfind(" @")
				if at > 0:
					stem = stem.substr(0, at)
				if stem.begins_with("resources__"):
					stem = stem.substr("resources__".length())
				stem = _strip_id_suffix(stem)
				var key := _norm(stem)
				if key != "" and not _index.has(key):
					_index[key] = dir + "/" + f
					_raw[key] = stem
				_itoks[key] = _tokens(stem)
				_ctoks[key] = _clean_tokens(_tokens(stem))
			f = d.get_next()
		d.list_dir_end()
	print("[map_item_icons] 素材索引 %d 个名字" % _index.size())


## "Backpack_LV1_6308" -> "Backpack_LV1"；"0_6365" -> "0"
func _strip_id_suffix(s: String) -> String:
	var p := s.rfind("_")
	if p <= 0:
		return s
	var tail := s.substr(p + 1)
	if tail.length() == 0 or tail.length() > 5:
		return s
	for i in tail.length():
		var c := tail[i]
		if c < "0" or c > "9":
			return s
	return s.substr(0, p)


func _norm(s: String) -> String:
	return s.to_lower().replace("_", "").replace("-", "").replace(" ", "")


## 按驼峰 / 下划线切开，连续大写算一个词：
##   Item_AR_AK47_Normal -> [item, ar, ak47, normal]
##   Pfb_WPN_AK47        -> [pfb, wpn, ak47]
func _tokens(s: String) -> PackedStringArray:
	var out: PackedStringArray = []
	var cur := ""
	for i in s.length():
		var c := s[i]
		if c == "_" or c == "-" or c == " ":
			if cur != "":
				out.append(_norm(cur))
				cur = ""
		elif c.to_upper() == c and c.to_lower() != c and cur != "" \
				and cur[cur.length() - 1].to_upper() != cur[cur.length() - 1]:
			out.append(_norm(cur))
			cur = c
		else:
			cur += c
	if cur != "":
		out.append(_norm(cur))
	return out


# ---------------------------------------------------------------- 物品

func _match_items() -> int:
	var text := FileAccess.get_file_as_string(ITEMS_JSON)
	if text == "":
		push_error("[map_item_icons] 读不到 %s" % ITEMS_JSON)
		return 0
	var items := JSON.parse_string(text) as Array
	if items == null:
		push_error("[map_item_icons] %s 不是数组" % ITEMS_JSON)
		return 0
	_total_items = _allowed.size()
	if not _dry:
		DirAccess.make_dir_recursive_absolute(OUT_DIR)

	var out: Dictionary = {}
	var hits := 0
	var misses: Array[String] = []
	for it in items:
		var d := it as Dictionary
		var id := String(d.get("our_id", ""))
		var src := String(d.get("src", ""))
		if id == "" or out.has(id):
			continue
		if not _allowed.is_empty() and not _allowed.has(id):
			continue
		var path := _find_sprite(src)
		## src 对不上时再拿游戏内 id 试一遍：id 里通常带着型号词（wpn_ak47 的
		## ak47），比 Unity 那串 Item_xxx 更容易对上素材库里的 Pfb_WPN_AK47。
		if path == "":
			path = _find_sprite(id)
		if path == "":
			misses.append(src)
			continue
		if _bake(path, OUT_DIR + "/" + id + ".png", ICON_PX):
			out[id] = OUT_DIR + "/" + id + ".png"
			_report[id] = {"src": src, "asset": _raw_of(path)}
			hits += 1
			if _dry and out.size() <= 20:
				print("   %-28s <- %s" % [id, _raw_of(path)])
	if not _dry:
		_write_json(OUT_ITEM_JSON, out)
	if misses.size() > 0:
		print("[map_item_icons] 未命中样例（前 40）: %s" % ", ".join(misses.slice(0, mini(40, misses.size()))))
	return hits


## 三级匹配：整名 -> 前缀 -> 词集合。取不到就返回空串。
func _find_sprite(src: String) -> String:
	if src == "":
		return ""
	for k in _candidate_keys(src):
		if _index.has(k):
			return _index[k]
	for k in _candidate_keys(src):
		if k.length() < 4:
			continue
		for cand in _index.keys():
			var c := String(cand)
			if c.begins_with(k) and c.length() - k.length() <= 6:
				return _index[c]
	# 先按全名匹配；认不出来再把变体词（Quest / Ice / Fire…）也当噪音，
	# 退到"同型号的普通版"图标上 —— 比没有图强。
	var hit := _tokens_match(src, false)
	if hit == "":
		hit = _tokens_match(src, true)
	return hit


func _candidate_keys(src: String) -> PackedStringArray:
	var out: PackedStringArray = []
	var base := _norm(src)
	out.append(base)
	var core := ""
	for t in _tokens(src):
		if t in NOISE:
			continue
		core += t
	if core != "" and core != base:
		out.append(core)
	out.append(base + "s")
	if base.ends_with("s"):
		out.append(base.substr(0, base.length() - 1))
	return out


## 变体词：本体有专属图标时用专属的，没有才按这些词退到基础型号。
const VARIANTS := [
	"quest", "ice", "fire", "poison", "space", "storm", "boss", "gold", "silver",
	"blood", "dark", "light", "big", "small", "old", "new", "rare", "special",
]


## 词集合匹配：素材名包含 src 的全部实词，且多出来的词越少越好。
## 单个泛词（armor / food…）只有素材名恰好也是这一个词时才认，
## 免得拿"护甲"的图去套所有带 armor 的东西。
func _tokens_match(src: String, drop_variants: bool) -> String:
	var want: Array = []
	for t in _tokens(src):
		if t in NOISE or t.length() < 3 or _all_digits(t):
			continue
		if drop_variants and t in VARIANTS:
			continue
		want.append(t)
	if want.is_empty():
		return ""
	# 只认一个词时收紧：泛词必须严丝合缝（extra==0），短词直接不要
	var solo_generic := false
	if want.size() == 1:
		var w := String(want[0])
		if w.length() < 3:
			return ""
		solo_generic = w in GENERIC
	var best := ""
	var best_extra := 99
	for cand in _index.keys():
		var have: PackedStringArray = _itoks[cand]
		var missing := false
		for w in want:
			if not have.has(w):
				missing = true
				break
		if missing:
			continue
		var have_clean: PackedStringArray = _ctoks[cand]
		var extra := have_clean.size() - want.size()
		if extra < 0:
			continue
		if want.size() == 1 and extra > 2:
			continue
		if solo_generic and extra != 0:
			continue
		if want.size() >= 2 and extra > 2:
			continue
		if extra < best_extra:
			best_extra = extra
			best = _index[cand]
	return best


func _all_digits(s: String) -> bool:
	for i in s.length():
		var c := s[i]
		if c < "0" or c > "9":
			return false
	return s.length() > 0


## 词集合比大小用的"实词表"：素材名这边也要把噪音词删掉。
## 否则 pfb / acc / item 这类前缀会被算进"多出来的词"里，像
## Pfb_WPN_TOZ66_Fire（对应 Item_SHT_TOZ66）就因为 extra 超标被刷掉。
func _clean_tokens(toks: PackedStringArray) -> PackedStringArray:
	var out: PackedStringArray = []
	for t in toks:
		if t in NOISE or t.length() < 3 or _all_digits(t):
			continue
		out.append(t)
	return out


## 按素材原名直接查索引：先整名，再前缀。
func _find_asset(stem: String) -> String:
	var k := _norm(stem)
	if k == "":
		return ""
	if _index.has(k):
		return _index[k]
	for cand in _index.keys():
		if String(cand).begins_with(k):
			return _index[cand]
	return ""


# ---------------------------------------------------------------- 类别兜底

func _bake_categories() -> int:
	if not _dry:
		DirAccess.make_dir_recursive_absolute(OUT_DIR)
	var out: Dictionary = {}
	for cat in CATEGORY_ICON.keys():
		var want := String(CATEGORY_ICON[cat])
		var path := _find_asset(want)
		if path == "":
			push_warning("[map_item_icons] 类别兜底图没找到素材: %s -> %s" % [cat, want])
			continue
		var dest := OUT_DIR + "/cat_%s.png" % String(cat).to_lower()
		if _bake(path, dest, ICON_PX):
			out[cat] = dest
	if not _dry:
		_write_json(OUT_CAT_JSON, out)
	return out.size()


## 反查：路径 -> 素材原始名（打日志用）
func _raw_of(path: String) -> String:
	for k in _index.keys():
		if _index[k] == path:
			return String(_raw[k])
	return path.get_file()


# ---------------------------------------------------------------- buff

func _match_buffs() -> int:
	var out: Dictionary = {}
	if not _dry:
		DirAccess.make_dir_recursive_absolute(OUT_DIR)
	for id in BUFF_IDS:
		var stem := _norm("%04d_buff_" % id)
		var hit := ""
		for cand in _index.keys():
			if String(cand).begins_with(stem):
				hit = _index[cand]
				break
		if hit == "":
			continue
		var dest := OUT_DIR + "/buff_%d.png" % id
		if _bake(hit, dest, BUFF_PX):
			out[str(id)] = dest
	if not _dry:
		_write_json(OUT_BUFF_JSON, out)
	return out.size()


# ---------------------------------------------------------------- 烤图

## 等比缩放塞进 box×box 的方框，居中，四周透明；写入 dest。
func _bake(src_path: String, dest: String, box: int) -> bool:
	if _dry:
		return true
	var img: Image = Image.load_from_file(src_path)
	if img == null or img.is_empty():
		return false
	img.convert(Image.FORMAT_RGBA8)
	var s := float(box) / float(maxi(img.get_width(), img.get_height()))
	var w := maxi(1, int(round(float(img.get_width()) * s)))
	var h := maxi(1, int(round(float(img.get_height()) * s)))
	img.resize(w, h, Image.INTERPOLATE_LANCZOS)
	var out := Image.create(box, box, false, Image.FORMAT_RGBA8)
	out.fill(Color(0, 0, 0, 0))
	out.blit_rect(img, Rect2i(0, 0, w, h), Vector2i((box - w) / 2, (box - h) / 2))
	return out.save_png(dest) == OK


func _scan_allowed_ids() -> void:
	var d := DirAccess.open(DIR_ITEMS)
	if d == null:
		push_error("[map_item_icons] cannot open %s" % DIR_ITEMS)
		return
	d.list_dir_begin()
	var sub := d.get_next()
	while sub != "":
		if d.current_is_dir() and not sub.begins_with("."):
			var sd := DirAccess.open(DIR_ITEMS + "/" + sub)
			if sd != null:
				for f in sd.get_files():
					if f.ends_with(".tres"):
						_allowed[f.get_basename()] = true
		sub = d.get_next()
	d.list_dir_end()
	print("[map_item_icons] allowed item ids %d" % _allowed.size())


func _write_report() -> void:
	DirAccess.make_dir_recursive_absolute(REPORT_JSON.get_base_dir())
	_write_json(REPORT_JSON, _report)


func _write_json(path: String, data: Dictionary) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_error("[map_item_icons] 写不了 %s" % path)
		return
	f.store_string(JSON.stringify(data, "\t"))
	f.close()
	print("[map_item_icons] 已写出 %s（%d 条）" % [path, data.size()])


## 清掉这一轮没再产出的旧图（改过匹配规则后会留下一堆没人引用的 png）
func _prune() -> void:
	var keep: Dictionary = {}
	for j in [OUT_ITEM_JSON, OUT_BUFF_JSON, OUT_CAT_JSON]:
		var txt := FileAccess.get_file_as_string(String(j))
		if txt == "":
			continue
		var d := JSON.parse_string(txt) as Dictionary
		if d == null:
			continue
		for v in d.values():
			keep[String(v).get_file()] = true
	var d := DirAccess.open(OUT_DIR)
	if d == null:
		return
	d.list_dir_begin()
	var f := d.get_next()
	var n := 0
	while f != "":
		if not d.current_is_dir() and (f.ends_with(".png") or f.ends_with(".import")) \
				and not keep.has(f) and not keep.has(f.get_basename()):
			d.remove(f)
			n += 1
		f = d.get_next()
	d.list_dir_end()
	if n > 0:
		print("[map_item_icons] 清掉旧图 %d 个文件" % n)
