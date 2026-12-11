class_name ItemRegistry
extends RefCounted
## 物品目录 -> 资源索引。和 WeaponRegistry 一个路子：运行时扫
## `data/items/**.tres`，所以加新物品只要丢文件，不需要在任何地方注册一遍。

const ROOT := "res://games/duckov/data/items"
const FORKLAND_CORE := preload("res://games/duckov/data/levels/forkland_energy_core.tres")

static var _items: Array[ItemData] = []
static var _loaded := false


static func reload() -> void:
	_loaded = false
	_items.clear()
	ensure_loaded()


static func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	_scan_dir(ROOT)
	_dedupe_by_id()
	print("[item_registry] items=%d" % _items.size())
	if _items.is_empty():
		push_warning("[item_registry] 物品表为空：检查导出包 .tres.remap 是否被扫描器识别")


## 同一 ID 可能同时出现在旧 `accessory/` 与新 `attachment/modular/` 两套资源里。
## 查找一直按首次出现命中，这里只去掉重复列表项，保持 `item_by_id()` 的结果不变，
## 同时让下拉框 / 遍历不再出现同名双份。
static func _dedupe_by_id() -> void:
	var seen := {}
	var out: Array[ItemData] = []
	for it in _items:
		if it == null or it.id == "" or seen.has(it.id):
			continue
		seen[it.id] = true
		out.append(it)
	_items = out


static func _scan_dir(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		push_warning("[item_registry] 目录不存在: %s" % path)
		return
	for file in dir.get_files():
		var name := file
		if name.ends_with(".tres.remap"):
			# 导出包（.pck）把 .tres 换成 .tres.remap，真资源在
			# .godot/exported/**/*.res；只认 .tres 会让权威侧拿到空表。
			name = name.trim_suffix(".remap")
		elif not name.ends_with(".tres"):
			continue
		var res := _load_tres(path + "/" + name)
		if res == null:
			continue
		if not _is_item(res):
			push_warning("[item_registry] %s 不是 ItemData，跳过" % name)
			continue
		_items.append(res as ItemData)
	for sub in dir.get_directories():
		_scan_dir(path + "/" + sub)


## 散文件包直接 load .tres；导出包里若 load() 没跟随 remap，
## 就读 .tres.remap 文本里的 path= 指向的二进制 .res。
static func _load_tres(res_path: String) -> Resource:
	var res := load(res_path)
	if res != null:
		return res
	var f := FileAccess.open(res_path + ".remap", FileAccess.READ)
	if f == null:
		return null
	var text := f.get_as_text()
	f.close()
	for line in text.split("\n"):
		var s := line.strip_edges()
		if not s.begins_with("path="):
			continue
		var target := s.substr(5).strip_edges().trim_prefix("\"").trim_suffix("\"")
		if target != "":
			return load(target)
	return null


static func _is_item(res: Resource) -> bool:
	if res is ItemData:
		return true
	var sc := res.get_script() as Script
	return sc != null and sc.get_global_name() == &"ItemData"


static func items() -> Array[ItemData]:
	ensure_loaded()
	return _items


static func item_by_id(id: String) -> ItemData:
	# The raid creates the one core on the authority; it never enters random loot.
	if id == "energy_core" and ProjectSettings.get_setting("map0/level_id", "world") == "forkland":
		return FORKLAND_CORE
	for i in items():
		if i.id == id:
			return i
	return null


static func items_by_category(cat: int) -> Array[ItemData]:
	var out: Array[ItemData] = []
	for i in items():
		if i.category == cat:
			out.append(i)
	return out


## 弹药 / 枪械 / 配件 <-> 物品 的互相查找，靠 resource_path 比对。
static func item_for_ammo(ammo: AmmoData) -> ItemData:
	if ammo == null:
		return null
	for i in items():
		if i.ammo != null and i.ammo.resource_path == ammo.resource_path:
			return i
	return null


static func item_for_weapon(w: WeaponData) -> ItemData:
	if w == null:
		return null
	for i in items():
		if i.weapon != null and i.weapon.resource_path == w.resource_path:
			return i
	return null


static func item_for_attachment(a: AttachmentData) -> ItemData:
	if a == null:
		return null
	for i in items():
		if i.attachment != null and i.attachment.resource_path == a.resource_path:
			return i
	return null


## 按分类过滤（鸭科夫的 ItemFilter 一行就是一个过滤条件）。
static func filter_items(cat: int) -> Array[ItemData]:
	if cat < 0:
		return items()
	var out: Array[ItemData] = []
	for i in items():
		if i.category == cat:
			out.append(i)
	return out
