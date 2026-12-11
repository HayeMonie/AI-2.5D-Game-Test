class_name WeaponRegistry
extends RefCounted
## 数据目录 -> 资源索引。
##
## 直接在运行时扫 `data/calibers`、`data/ammo`、`data/attachments`、
## `data/weapons` 里的 .tres，所以加新配件 / 新枪 / 新弹种只要丢文件，
## 不需要在任何地方注册一遍。

const ROOT := "res://games/duckov/data"
const DIR_CALIBERS := ROOT + "/calibers"
const DIR_AMMO := ROOT + "/ammo"
const DIR_ATTACHMENTS := ROOT + "/attachments"
const DIR_WEAPONS := ROOT + "/weapons"

## 数据没有放在 PackedScene 里，缓存一次就够；需要热重载时调 reload()。
static var _calibers: Array[CaliberData] = []
static var _ammo: Array[AmmoData] = []
static var _attachments: Array[AttachmentData] = []
static var _weapons: Array[WeaponData] = []
static var _loaded := false


static func reload() -> void:
	_loaded = false
	_calibers.clear()
	_ammo.clear()
	_attachments.clear()
	_weapons.clear()
	ensure_loaded()


static func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	_load_dir(DIR_CALIBERS, _calibers, &"CaliberData")
	_load_dir(DIR_AMMO, _ammo, &"AmmoData")
	_load_dir(DIR_ATTACHMENTS, _attachments, &"AttachmentData")
	_load_dir(DIR_WEAPONS, _weapons, &"WeaponData")
	# 弹药先按穿甲等级排，列表里从差到好
	_ammo.sort_custom(func(a: AmmoData, b: AmmoData) -> bool:
		if a.caliber != b.caliber:
			return a.caliber_name() < b.caliber_name()
		return a.tier < b.tier)
	print("[registry] calibers=%d ammo=%d attachments=%d weapons=%d" % [
		_calibers.size(), _ammo.size(), _attachments.size(), _weapons.size()])
	if _weapons.is_empty() or _ammo.is_empty():
		push_warning("[registry] 武器/弹药表为空：检查导出包 .tres.remap 是否被扫描器识别")


static func _load_dir(path: String, sink: Array, expect: StringName) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		push_warning("[registry] 目录不存在: %s" % path)
		return
	for file in dir.get_files():
		var name := file
		if name.ends_with(".tres.remap"):
			# 同 ItemRegistry：导出包只留 .tres.remap，真资源在 .godot/exported。
			name = name.trim_suffix(".remap")
		elif not name.ends_with(".tres") or name.ends_with(".uid"):
			continue
		var res := _load_tres(path + "/" + name)
		if res == null:
			continue
		if not _is_kind_of(res, expect):
			push_warning("[registry] %s 不是 %s，跳过" % [name, String(expect)])
			continue
		sink.append(res)
	for sub in dir.get_directories():
		_load_dir(path + "/" + sub, sink, expect)


## 散文件包 load .tres；导出包里 load() 不跟随 remap 时，
## 解析 .tres.remap 文本里的 path= 指向的二进制 .res。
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


static func _is_kind_of(res: Resource, expect: StringName) -> bool:
	return res.get_class() == String(expect) or res.is_class(String(expect)) \
		or (res.get_script() != null and (res.get_script() as Script).get_global_name() == expect)


# ---------------------------------------------------------------- 查询

static func calibers() -> Array[CaliberData]:
	ensure_loaded()
	return _calibers


static func all_ammo() -> Array[AmmoData]:
	ensure_loaded()
	return _ammo


static func all_attachments() -> Array[AttachmentData]:
	ensure_loaded()
	return _attachments


static func weapons() -> Array[WeaponData]:
	ensure_loaded()
	return _weapons


static func caliber_by_id(id: String) -> CaliberData:
	for c in calibers():
		if c.id == id:
			return c
	return null


static func ammo_by_id(id: String) -> AmmoData:
	for a in all_ammo():
		if a.id == id:
			return a
	return null


static func attachment_by_id(id: String) -> AttachmentData:
	for a in all_attachments():
		if a.id == id:
			return a
	return null


static func weapon_by_id(id: String) -> WeaponData:
	for w in weapons():
		if w.id == id:
			return w
	return null


## 某个口径下的全部弹种。
static func ammo_for_caliber(cal: CaliberData) -> Array[AmmoData]:
	if cal == null:
		return []
	var out: Array[AmmoData] = []
	for a in all_ammo():
		if a.caliber != null and a.caliber.resource_path == cal.resource_path:
			out.append(a)
	return out


## 某把枪能用的弹种（先按白名单，再按口径）。
static func ammo_for_weapon(w: WeaponData) -> Array[AmmoData]:
	if w == null:
		return []
	if not w.ammo_whitelist.is_empty():
		return w.ammo_whitelist
	var out: Array[AmmoData] = []
	for a in all_ammo():
		if w.accepts_ammo(a):
			out.append(a)
	return out


## 某把枪某槽位能装什么（已过滤类别 / 专属标签）。
static func attachments_for_slot(w: WeaponData, slot: int) -> Array[AttachmentData]:
	if w == null:
		return []
	var out: Array[AttachmentData] = []
	for a in all_attachments():
		if a.slot != slot:
			continue
		if a.fits(w.weapon_type, w.get_slots(), w.gun_tag):
			out.append(a)
	out.sort_custom(func(x: AttachmentData, y: AttachmentData) -> bool:
		return x.display_name < y.display_name)
	return out


## 建一把"出厂状态"的枪。
static func build_weapon(w: WeaponData) -> GunBuild:
	var b := GunBuild.new(w)
	if w != null and b.ammo == null:
		var list := ammo_for_weapon(w)
		for a in list:
			if a.tier == WeaponDefs.AmmoTier.NORMAL:
				b.set_ammo(a)
				break
		if b.ammo == null and not list.is_empty():
			b.set_ammo(list[0])
	return b
