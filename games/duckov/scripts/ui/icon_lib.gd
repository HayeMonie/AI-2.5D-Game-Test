class_name IconLib
extends RefCounted
## 物品 / Buff 图标的取用入口。
## 三张 id -> res:// 的表由 tools/ui/map_item_icons.gd 从素材库（只读）烤出来：
##   item_icons.json  按物品 id 精确对上的图
##   cat_icons.json   对不上号时按类别给的代表图
##   buff_icons.json  按 BuffData 的 id
## 正式美术按物品 id 存于 AUTHORED_DIR，优先于上述自动生成的表。

const AUTHORED_DIR := "res://games/duckov/art/ui/icons/authored"
const ATTACHMENT_DIR := "res://games/duckov/data/visuals/attachment_exteriors_v3/icons"
const ITEM_JSON := "res://games/duckov/art/ui/item_icons.json"
const CAT_JSON := "res://games/duckov/art/ui/cat_icons.json"
const BUFF_JSON := "res://games/duckov/art/ui/buff_icons.json"

static var _authored: Dictionary = {}
static var _item: Dictionary = {}
static var _cat: Dictionary = {}
static var _buff: Dictionary = {}
static var _tex: Dictionary = {}
static var _ready := false


## 仅查物品 id：正式美术优先，再查旧表。类别回退由 for_item 处理。
static func icon_for(id: String) -> Texture2D:
	_ensure()
	if id == "":
		return null
	if _authored.has(id):
		var authored := _tex_of(_authored[id], true)
		if authored != null:
			return authored
	var p := String(_item.get(id, ""))
	if p != "":
		return _tex_of(p)
	return null


## 类别代表图（ItemDefs.Category 的枚举值）。
static func category_icon(category: int) -> Texture2D:
	_ensure()
	var p := String(_cat.get(_category_key(category), ""))
	if p != "":
		return _tex_of(p)
	return null


## 物品图标，取不到再退类别图。
static func for_item(id: String, category: int) -> Texture2D:
	var t := icon_for(id)
	return t if t != null else category_icon(category)


## Buff 图标（BuffData 的 id，整数）。
static func buff_icon(id: int) -> Texture2D:
	_ensure()
	var p := String(_buff.get(str(id), ""))
	if p != "":
		return _tex_of(p)
	return null


# ---------------------------------------------------------------- 内部

## 枚举值 -> 表里的类别名（"ARMOR" / "BULLET" …）
static func _category_key(category: int) -> String:
	var e := ItemDefs.Category as Dictionary
	for k in e.keys():
		if int(e[k]) == category:
			return String(k).to_upper()
	return ""


static func _ensure() -> void:
	if _ready:
		return
	_ready = true
	_index_pngs(AUTHORED_DIR)
	# 模型实拍图用真实物品 ID 命名，覆盖同 ID 的旧图；改枪台 / 背包 / 商店共用。
	_index_pngs(ATTACHMENT_DIR)
	_item = _read(ITEM_JSON)
	_cat = _read(CAT_JSON)
	_buff = _read(BUFF_JSON)


static func _index_pngs(folder: String) -> void:
	# 散文件里可见 .png，导出包里也可能只列出 .png.import / .png.remap。
	var dir := DirAccess.open(folder)
	if dir != null:
		for file in dir.get_files():
			var png := file.trim_suffix(".import").trim_suffix(".remap")
			if png.ends_with(".png"):
				_authored[png.get_basename()] = folder.path_join(png)


static func _read(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		push_warning("[IconLib] 图标表不存在：%s（跑一次 tools/ui/map_item_icons.gd）" % path)
		return {}
	var d := JSON.parse_string(FileAccess.get_file_as_string(path)) as Dictionary
	return {} if d == null else d


static func _tex_of(path: String, authored := false) -> Texture2D:
	if _tex.has(path):
		return _tex[path] as Texture2D
	var t: Texture2D = null
	if authored and FileAccess.file_exists(path):
		# 散文件客户端带 PNG，但 .import 不保证目标缓存已生成。按需解码一次。
		var img := Image.new()
		if img.load_png_from_buffer(FileAccess.get_file_as_bytes(path)) == OK:
			t = ImageTexture.create_from_image(img)
	elif ResourceLoader.exists(path):
		# 导出包里没有 PNG 原文件，交给 Godot 加载已导入的纹理。
		t = load(path) as Texture2D
	elif path.get_extension().to_lower() == "png" and FileAccess.file_exists(path):
		# 占位图还没被编辑器导入时的兜底：直接解码 PNG 成 ImageTexture。
		# 编辑器扫过一遍后 ResourceLoader.exists 会转真，走正式导入通道。
		var img := Image.load_from_file(ProjectSettings.globalize_path(path))
		if img != null:
			t = ImageTexture.create_from_image(img)
	if t != null:
		_tex[path] = t
	return t
