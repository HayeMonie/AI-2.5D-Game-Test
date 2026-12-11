extends SceneTree
## 一次性生成全部物品资源（data/items/**.tres）。
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         --script res://games/duckov/tools/gen_item_data.gd
##
## 物品表是 tools/ref/extract_values.py 从鸭科夫本体反编译 dump 里抽出来的
## （docs/ref/data/items.json，1580 条）：名字 / 描述 / 单价 / 重量 / 堆叠 / 品质 /
## 耐久 / 分类全部是本体数值，不是拍脑袋编的。
##
## 枪 / 弹 / 配件这三类在这里反查 data/weapons、data/ammo、data/attachments
## 里已有的资源并挂上引用，保证"背包里那把枪"和"手上那把枪"是同一份数据；
## 反查不到的（本体里那些活动 / Boss 专属件）直接不生成，免得出现
## 装得上却打不响的枪。
##
## 生成完就是普通 .tres，之后在编辑器里改也行；改坏了再跑一次覆盖回来。
## 想加新物品：往 docs/ref/data/items.json 里加一条，或者直接手搓 .tres 丢进
## data/items，ItemRegistry 一样扫得到。
##
## 数值不是写死在这里的：护甲 / 头盔 / 背包 / 容器 / 食物 / 药品 / 枪械 / 子弹
## 八类参数全部从 `data/tuning/*.tres` 读（见 scripts/item_tuning.gd），
## 落盘前按配置盖一遍。改数值 -> 重跑这个脚本 -> 全量 .tres 跟着变。

const DIR_ITEMS := "res://games/duckov/data/items"
## 真相源：tools/ref/extract_values.py 从反编译 dump 抽出来的全量物品表，
## 一条物品一行，1580 条，字段与本体 MonoBehaviour 一一对应。
## 旧的手工表 tools/data/duckov_items.json（1112 条）已经不再作为输入，
## 只留在仓库里给 tools/num/adapt_check.py 当对拍基线。
const JSON_PATH := "res://docs/ref/data/items.json"

const CAT_MAP := {
	"WEAPON": ItemDefs.Category.WEAPON,
	"ACCESSORY": ItemDefs.Category.ACCESSORY,
	"ARMOR": ItemDefs.Category.ARMOR,
	"HELMET": ItemDefs.Category.HELMET,
	"BACKPACK": ItemDefs.Category.BACKPACK,
	"BULLET": ItemDefs.Category.BULLET,
	"EQUIPMENT": ItemDefs.Category.EQUIPMENT,
	"FOOD": ItemDefs.Category.FOOD,
	"MEDIC": ItemDefs.Category.MEDIC,
	"TOTEM": ItemDefs.Category.TOTEM,
	"CONTAINER": ItemDefs.Category.CONTAINER,
	"MATERIAL": ItemDefs.Category.MATERIAL,
	"KEY": ItemDefs.Category.KEY,
	"QUEST": ItemDefs.Category.QUEST,
	"OTHER": ItemDefs.Category.OTHER,
}

const CAT_DIR := {
	"WEAPON": "weapon", "ACCESSORY": "accessory", "ARMOR": "armor",
	"HELMET": "helmet", "BACKPACK": "backpack", "BULLET": "bullet",
	"EQUIPMENT": "equipment", "FOOD": "food", "MEDIC": "medic",
	"TOTEM": "totem", "CONTAINER": "container", "MATERIAL": "material",
	"KEY": "key", "QUEST": "quest", "OTHER": "other",
}

const SLOT_MAP := {
	"PRIMARY": ItemDefs.EquipSlot.PRIMARY,
	"SECONDARY": ItemDefs.EquipSlot.SECONDARY,
	"MELEE": ItemDefs.EquipSlot.MELEE,
	"HELMET": ItemDefs.EquipSlot.HELMET,
	"ARMOR": ItemDefs.EquipSlot.ARMOR,
	"FACEMASK": ItemDefs.EquipSlot.FACEMASK,
	"HEADSET": ItemDefs.EquipSlot.HEADSET,
	"BACKPACK": ItemDefs.EquipSlot.BACKPACK,
}

## 真相源用小写 class 表达大类，这里翻成旧表的大写 cat。
const CLASS_CAT := {
	"weapon": "WEAPON", "bullet": "BULLET", "accessory": "ACCESSORY",
	"armor": "ARMOR", "helmet": "HELMET", "backpack": "BACKPACK",
	"medic": "MEDIC", "food": "FOOD", "key": "KEY", "totem": "TOTEM",
	"container": "CONTAINER", "equipment": "EQUIPMENT", "other": "OTHER",
	"material": "MATERIAL", "quest": "QUEST",
}

## 真相源没有 icon 字段，格子上的字按大类派生（与旧表口径一致）。
const ICON_BY_CAT := {
	"ACCESSORY": "配", "ARMOR": "甲", "BACKPACK": "包", "BULLET": "弹",
	"CONTAINER": "箱", "EQUIPMENT": "装", "FOOD": "食", "HELMET": "盔",
	"KEY": "钥", "MATERIAL": "材", "MEDIC": "药", "OTHER": "杂",
	"QUEST": "任", "TOTEM": "腾", "WEAPON": "枪",
}

const SLOT_BY_CLASS := {"armor": "ARMOR", "helmet": "HELMET", "backpack": "BACKPACK"}

## 容器容量：Item_ContinerL/M/S 与 Item_PaperBox 在真相源里 slots 为空，
## 反编译的 Inventory.defaultCapacity 取值集合是 {1,4,6,10,35,60,64,1000}，
## 没有 25/16/9/4，旧表这几个数是按列数平方手工派的。这里原样保留旧值并标
## 注来源，等找到真值字段再换掉（见 docs/ref/diff/n02_item_diff.md）。
## 有 slots 的（KeyRing / InjectionBag）以 slots 条数为准。
const LEGACY_CONTAINER := {
	"Item_ContinerL": {"cap": 25, "cols": 5, "cats": []},
	"Item_ContinerM": {"cap": 16, "cols": 4, "cats": []},
	"Item_ContinerS": {"cap": 9, "cols": 3, "cats": []},
	"Item_PaperBox": {"cap": 4, "cols": 2, "cats": []},
	"Item_KeyRing": {"cap": 8, "cols": 4, "cats": ["KEY"]},
	"Item_InjectionBag": {"cap": 6, "cols": 3, "cats": ["MEDIC"]},
}
const TAG_TO_CAT := {"Key": "KEY", "Injector": "MEDIC"}

## 本体 CharacterStatTypes.ModType：0 = Add，100 = PercentageAdd
const MOD_TYPE_NAME := {0: "add", 100: "pct_add"}

## 本体里没有对应物品时（我们自己扩的枪 / 弹），按枪种给一套默认身价与重量。
const GUN_FALLBACK := {
	WeaponDefs.GunType.PISTOL: [900.0, 1.1],
	WeaponDefs.GunType.SMG: [1800.0, 2.8],
	WeaponDefs.GunType.SHOTGUN: [1700.0, 3.2],
	WeaponDefs.GunType.AR: [2600.0, 3.5],
	WeaponDefs.GunType.DMR: [3200.0, 4.0],
	WeaponDefs.GunType.LMG: [3600.0, 5.5],
	WeaponDefs.GunType.MAGNUM: [3800.0, 4.6],
	WeaponDefs.GunType.BOLT_SNIPER: [4200.0, 4.5],
	WeaponDefs.GunType.BOW: [900.0, 1.6],
	WeaponDefs.GunType.MELEE: [320.0, 1.0],
	WeaponDefs.GunType.THROWABLE: [420.0, 0.7],
	WeaponDefs.GunType.ROCKET: [6500.0, 6.5],
	WeaponDefs.GunType.GRENADE_LAUNCHER: [5200.0, 3.0],
	WeaponDefs.GunType.FLAMETHROWER: [5000.0, 8.0],
}

## 子弹：口径 -> 本体里的弹名前缀，以及一发多重（本体没给值时用）。
const CAL_DUCK := {
	"ar": "AR", "br": "BR", "smg": "SMG", "pst": "PST", "mag": "MAG",
	"snp": "SNP", "sht": "SHT", "arr": "ARR", "rkt": "Rocket", "gl": "GL",
	"flame": "Flame", "thr": "Thr",
}
const TIER_DUCK := {
	WeaponDefs.AmmoTier.RUSTED: "Rusted",
	WeaponDefs.AmmoTier.NORMAL: "Normal",
	WeaponDefs.AmmoTier.PIERCING2: "Piercing2",
	WeaponDefs.AmmoTier.PIERCING3: "Piercing3",
	WeaponDefs.AmmoTier.PIERCING4: "Piercing4",
	WeaponDefs.AmmoTier.PIERCING5: "Piercing5",
	WeaponDefs.AmmoTier.PIERCING6: "Piercing6",
	WeaponDefs.AmmoTier.BREAK: "Break",
	WeaponDefs.AmmoTier.BURN: "Burn",
	WeaponDefs.AmmoTier.DUMDUM: "Dumdums",
	WeaponDefs.AmmoTier.ELECTRIC: "Electric",
	WeaponDefs.AmmoTier.POISON: "Poison",
	WeaponDefs.AmmoTier.SPACE: "Space",
	WeaponDefs.AmmoTier.HE: "HE",
	WeaponDefs.AmmoTier.SMOKE: "Smoke",
	WeaponDefs.AmmoTier.GAS: "Gas",
}
const ROUND_WEIGHT := {
	"ar": 0.021, "br": 0.030, "smg": 0.014, "pst": 0.012, "mag": 0.060,
	"snp": 0.050, "sht": 0.042, "arr": 0.030, "rkt": 1.600, "gl": 0.600,
	"flame": 0.020, "thr": 0.500,
}

## 配件里名字对不上的（本体叫 Item_Special_AR_AUG_1，我们叫 special_aug_semi）
const ACC_OVERRIDE := {
	"special_aug_semi": "Item_Special_AR_AUG_1",
	"special_rpd_firerate": "Item_Special_AR_RPD_1",
	"special_m14_auto": "Item_Special_BR_M14_1",
	"special_sks_precision": "Item_Special_BR_SKS_1",
	"special_mosin_precision": "Item_Special_SNP_Mosin_1",
	"special_m700_stabilizer": "Item_Special_SNP_M700_1",
	"special_bizon_shotgun": "Item_Special_SMG_Bizon_1",
	"scope_2x": "Item_Scope_All_2X_1",
	"scope_4x": "Item_Scope_All_4X_1",
	"scope_8x": "Item_Scope_SNP_8X_1",
	"scope_digit": "Item_Scope_All_Digit_1",
	"scope_holo": "Item_Scope_All_Holo_1",
	"scope_long": "Item_Scope_All_Long_1",
	"scope_reddot": "Item_Scope_All_RedDot_1",
}

var _rows: Array = []
var _by_src: Dictionary = {}
var _by_norm: Dictionary = {}
var _by_our_id: Dictionary = {}
var _ids: Dictionary = {}
var _dup := 0
var _used: Dictionary = {}
var _counts: Dictionary = {}
var _linked := {"ammo": 0, "weapon": 0, "attachment": 0}
var _fallback := {"ammo": 0, "weapon": 0, "attachment": 0}


func _initialize() -> void:
	_load_table()
	ItemTuning.reload()
	DirAccess.make_dir_recursive_absolute(DIR_ITEMS)
	_clean_items()
	_gen_ammo()
	_gen_weapons()
	_gen_attachments()
	_gen_rest()
	print("[gen_item] 物品=%d  分类=%s" % [_total(), str(_counts)])
	print("[gen_item] 挂上引用：弹=%d 枪=%d 配件=%d；没对上用默认值：弹=%d 枪=%d 配件=%d" % [
		_linked["ammo"], _linked["weapon"], _linked["attachment"],
		_fallback["ammo"], _fallback["weapon"], _fallback["attachment"]])
	print("[gen_item] 重复 id 被跳过：%d" % _dup)
	print("[gen_item] done")
	quit()


func _total() -> int:
	var n := 0
	for k in _counts:
		n += int(_counts[k])
	return n


# ---------------------------------------------------------------- 表

func _load_table() -> void:
	var f := FileAccess.open(JSON_PATH, FileAccess.READ)
	if f == null:
		push_error("[gen_item] 读不到 %s" % JSON_PATH)
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if parsed == null or not (parsed is Array):
		push_error("[gen_item] 物品表不是数组")
		return
	_rows = []
	for r in (parsed as Array):
		_rows.append(_adapt(r as Dictionary))
	for r in _rows:
		var rec: Dictionary = r as Dictionary
		var src := String(rec.get("src", ""))
		_by_src[src] = rec
		_by_norm[_norm(src)] = rec
		var oid := String(rec.get("id", ""))
		if oid != "" and not _by_our_id.has(oid):
			_by_our_id[oid] = rec
	print("[gen_item] 表里 %d 件物品" % _rows.size())


## 真相源的一条记录 -> 旧键字典。后面所有生成逻辑都只认旧键，
## 这样换数据源不用动 _item_from / _find_* 那一堆读取代码。
## 规则和 tools/num/adapt_check.py 的 adapt() 是同一套，改一边就要改另一边。
## SYS.2 / S-06：名字的回退链 中文 → 英文 → our_id。
## items.json 里有 35 条 zh 和 en 都是空串（原作本身就没给名字，
## localization_zh_en.csv 里也查不到对应的 Item_ 键）。以前空串照样被写进
## "name" 键，下游 `rec.get("name", d.id)` 就会拿到 ""，inventory_test 的
## 「每件物品都有名字」一直是红的。回退放在源头，重跑生成器也不会退化。
func _name_of(rec: Dictionary) -> String:
	var zh := String(rec.get("zh", ""))
	if zh != "":
		return zh
	var en := String(rec.get("en", ""))
	if en != "":
		return en
	return String(rec.get("our_id", ""))


func _adapt(rec: Dictionary) -> Dictionary:
	var cls := String(rec.get("class", "other"))
	var cat := String(CLASS_CAT.get(cls, "OTHER"))
	var out := {
		"src": String(rec.get("src", "")),
		"id": String(rec.get("our_id", "")),
		"name": _name_of(rec),
		"desc": String(rec.get("desc_zh", "")),
		"cat": cat,
		"quality": clampi(int(rec.get("quality_ours", 1)), 1, 5),
		"value": maxi(int(rec.get("value", 1)), 1),
		"weight": maxf(float(rec.get("weight", 0.0)), 0.0),
		"stack": maxi(int(rec.get("max_stack", 1)), 1),
		"icon": String(ICON_BY_CAT.get(cat, "杂")),
	}
	# 真相源里通用货币的标签是 Cash，游戏里判定钱的逻辑认的是 Money
	var tags: Array = (rec.get("tags", []) as Array).duplicate()
	if tags.has("Cash") and not tags.has("Money"):
		tags.append("Money")
	out["tags"] = tags
	var dur := _dur_of(rec)
	if dur > 0.0:
		out["durability"] = dur
	var slot := String(SLOT_BY_CLASS.get(cls, ""))
	if cls == "equipment":
		slot = "HEADSET" if String(rec.get("src", "")).contains("Headset") else "FACEMASK"
	if slot != "":
		out["equip_slot"] = slot
	var ar := _armor_of(rec, cls)
	if not is_nan(ar):
		out["armor"] = ar
	var mods: Array = rec.get("char_mods", []) as Array
	for pair in [["capacity", "InventoryCapacity"], ["weight_bonus", "MaxWeight"],
			["move_speed", "Moveability"]]:
		var mv := _mod_value(mods, String(pair[1]))
		if is_nan(mv):
			continue
		out[String(pair[0])] = int(mv) if String(pair[0]) == "capacity" else mv
	if not mods.is_empty():
		var mods_out: Array = []
		for m in mods:
			var md := m as Dictionary
			mods_out.append({
				"key": String(md.get("key", "")),
				"type": String(MOD_TYPE_NAME.get(int(md.get("type", 0)), "add")),
				"value": float(md.get("value", 0.0)),
			})
		out["mods"] = mods_out
	var use: Dictionary = rec.get("usage", {}) as Dictionary
	if not use.is_empty():
		var u := {}
		for pair in [["heal", "heal"], ["energy", "energy"], ["water", "water"],
				["time", "useTime"]]:
			var uv := float(use.get(String(pair[1]), 0.0))
			if uv != 0.0:
				u[String(pair[0])] = uv
		if not u.is_empty():
			out["use"] = u
	var cont := _container_of(rec)
	if not cont.is_empty():
		out["container"] = cont
	if cls == "key":
		out["bound"] = true
	return out


func _dur_of(rec: Dictionary) -> float:
	var c: Dictionary = rec.get("constants", {}) as Dictionary
	if c.has("MaxDurability"):
		return float(c.get("MaxDurability", 0.0))
	var v: Dictionary = rec.get("variables", {}) as Dictionary
	if v.has("MaxDurability"):
		return float(v.get("MaxDurability", 0.0))
	return 0.0


func _armor_of(rec: Dictionary, cls: String) -> float:
	var first := "HeadArmor" if cls == "helmet" else "BodyArmor"
	var second := "BodyArmor" if first == "HeadArmor" else "HeadArmor"
	var mods: Array = rec.get("char_mods", []) as Array
	var v := _mod_value(mods, first)
	if is_nan(v):
		v = _mod_value(mods, second)
	return v


func _mod_value(mods: Array, key: String) -> float:
	for m in mods:
		var md := m as Dictionary
		if String(md.get("key", "")) == key:
			return float(md.get("value", 0.0))
	return NAN


func _container_of(rec: Dictionary) -> Dictionary:
	var src := String(rec.get("src", ""))
	var slots: Array = rec.get("slots", []) as Array
	var cls := String(rec.get("class", ""))
	# 护甲/头盔的 slots 是宝石插槽，不是背包格子；只有 container 类或旧手工容器才输出容器信息。
	if cls != "container" and not LEGACY_CONTAINER.has(src):
		return {}
	var legacy: Dictionary = LEGACY_CONTAINER.get(src, {}) as Dictionary
	if not legacy.is_empty():
		return {
			"cap": slots.size() if not slots.is_empty() else int(legacy.get("cap", 0)),
			"cols": int(legacy.get("cols", 3)),
			"cats": _slot_cats(slots, legacy),
		}
	if slots.is_empty():
		return {}
	return {"cap": slots.size(), "cols": 3, "cats": _slot_cats(slots, {})}


func _slot_cats(slots: Array, legacy: Dictionary) -> Array:
	var cats: Array = []
	for s in slots:
		var sd := s as Dictionary
		for t in (sd.get("require_tags", []) as Array):
			var c := String(TAG_TO_CAT.get(String(t), ""))
			if c != "" and not cats.has(c):
				cats.append(c)
	if cats.is_empty():
		cats = (legacy.get("cats", []) as Array).duplicate()
	return cats


## 只留字母数字，用来做"Item_AR_AK47_Normal" -> "itemarak47normal" 的模糊匹配。
func _norm(s: String) -> String:
	var out := ""
	for c in s.to_lower():
		if c >= "a" and c <= "z":
			out += c
		elif c >= "0" and c <= "9":
			out += c
	return out


## 用真相源里预先对齐好的 our_id 直接取记录；取过的不重复给。
func _by_id_of(oid: String) -> Dictionary:
	if not _by_our_id.has(oid):
		return {}
	var rec: Dictionary = _by_our_id[oid] as Dictionary
	if _used.has(String(rec.get("src", ""))):
		return {}
	_take(rec)
	return rec


## 重跑前清空旧 .tres：真相源重分类过的物品（如 Crown 材料->头盔）
## 否则会在旧目录留下同一个 id 的第二份副本。
func _clean_items() -> void:
	var n := 0
	for f in DirAccess.get_files_at(DIR_ITEMS):
		if f.ends_with(".tres"):
			DirAccess.remove_absolute("%s/%s" % [DIR_ITEMS, f])
			n += 1
	for sub in DirAccess.get_directories_at(DIR_ITEMS):
		var d := "%s/%s" % [DIR_ITEMS, sub]
		for f in DirAccess.get_files_at(d):
			if f.ends_with(".tres"):
				DirAccess.remove_absolute("%s/%s" % [d, f])
				n += 1
	print("[gen_item] 清掉旧 .tres %d 个" % n)


func _take(rec: Dictionary) -> void:
	if rec == null:
		return
	_used[String(rec.get("src", ""))] = true


# ---------------------------------------------------------------- 生成

func _gen_ammo() -> void:
	for a in WeaponRegistry.all_ammo():
		var ammo: AmmoData = a as AmmoData
		var rec := _find_ammo(ammo)
		var d := _item_from(rec)
		d.id = "ammo_%s" % ammo.id
		d.display_name = ammo.display_name
		d.description = ammo.description if ammo.description != "" \
			else "%s，%s" % [ammo.caliber_name(), ammo.tier_name()]
		d.category = ItemDefs.Category.BULLET
		d.ammo = ammo
		d.icon_text = ammo.caliber_name().substr(0, mini(3, ammo.caliber_name().length()))
		d.icon_color = ammo.icon_color
		# 品质以真相源为准：`_item_from(rec)` 已按 rec["quality"] 夹好区间。
		# 只有真相源里查不到这条弹药（fallback）时，才退回「档位 + 1」的自造阶梯。
		# 无条件覆盖会让 16 条弹药的品质偏离原作（N-18 的 full_diff 抓到）。
		if rec.is_empty():
			d.quality = clampi(ammo.tier + 1, 1, 5)
		var stack := 1 if rec.is_empty() else int(rec.get("stack", 1))
		d.max_stack = maxi(stack, ammo.caliber.stack_size if ammo.caliber != null else 1)
		if not rec.is_empty():
			_linked["ammo"] += 1
		else:
			_fallback["ammo"] += 1
			d.value = _ammo_value(ammo)
			d.weight = _ammo_weight(ammo)
			d.max_stack = ammo.caliber.stack_size if ammo.caliber != null else 30
		# 子弹配置：按档位（by_key）或弹 id（by_id）覆盖单价 / 重量 / 堆叠
		ItemTuning.apply_item(d, "" if ammo.caliber == null else String(ammo.caliber.id))
		_save(d, "bullet")


func _find_ammo(ammo: AmmoData) -> Dictionary:
	if ammo == null or ammo.caliber == null:
		return {}
	var direct := _by_id_of("ammo_%s" % ammo.id)
	if not direct.is_empty():
		return direct
	var cal := String(ammo.caliber.id)
	var tier := String(TIER_DUCK.get(ammo.tier, ""))
	if tier == "":
		return {}
	var names: Array = [
		"Item_Bullet_%s_%s" % [String(CAL_DUCK.get(cal, cal.to_upper())), tier],
		"Item_Bullet_%s_%s" % [cal.to_upper(), tier],
	]
	for n in names:
		if _by_src.has(n):
			var rec: Dictionary = _by_src[n] as Dictionary
			_take(rec)
			return rec
	return {}


func _ammo_value(ammo: AmmoData) -> int:
	var base := 3.0 if ammo.caliber == null else float(ammo.caliber.base_value)
	return maxi(int(round(base * (1.0 + 0.45 * float(ammo.tier)))), 1)


func _ammo_weight(ammo: AmmoData) -> float:
	if ammo.caliber == null:
		return 0.02
	return float(ROUND_WEIGHT.get(ammo.caliber.id, 0.02))


func _gen_weapons() -> void:
	for w in WeaponRegistry.weapons():
		var wd: WeaponData = w as WeaponData
		var rec := _find_weapon(wd)
		var d := _item_from(rec)
		d.id = "wpn_%s" % wd.id
		d.display_name = wd.display_name
		d.description = "" if rec.is_empty() else String(rec.get("desc", ""))
		d.category = ItemDefs.Category.WEAPON
		d.weapon = wd
		d.icon_text = "枪" if wd.weapon_type != WeaponDefs.GunType.MELEE else "刃"
		d.equip_slot = ItemDefs.EquipSlot.MELEE \
			if wd.weapon_type == WeaponDefs.GunType.MELEE else ItemDefs.EquipSlot.PRIMARY
		d.max_stack = 1
		if not rec.is_empty():
			_linked["weapon"] += 1
		else:
			_fallback["weapon"] += 1
			var fb: Array = GUN_FALLBACK.get(wd.weapon_type, [2000.0, 3.0]) as Array
			d.value = int(fb[0])
			d.weight = float(fb[1])
			if d.description == "":
				d.description = WeaponDefs.gun_type_name(wd.weapon_type)
		# 枪械配置：按枪种（by_key）或武器 id（by_id）覆盖单价 / 重量
		ItemTuning.apply_item(d, ItemTuning.gun_type_key(wd.weapon_type))
		_save(d, "weapon")


## 本体枪名形如 Item_AR_AK47_Normal / Item_SMG_MP5_Normal，
## 用"武器 id 是不是出现在物品名里"来配对（m4 -> itemarak47normal 这种）。
func _find_weapon(wd: WeaponData) -> Dictionary:
	var direct := _by_id_of("wpn_%s" % wd.id)
	if not direct.is_empty():
		return direct
	var key := _norm(wd.id)
	if key.length() < 3:
		return {}
	for src in _by_src:
		if _used.has(src):
			continue
		if _norm(String(src)).find(key) >= 0:
			var rec: Dictionary = _by_src[src] as Dictionary
			if String(rec.get("cat", "")) != "WEAPON":
				continue
			_take(rec)
			return rec
	return {}


func _gen_attachments() -> void:
	for a in WeaponRegistry.all_attachments():
		var att: AttachmentData = a as AttachmentData
		var rec := _find_attachment(att)
		var d := _item_from(rec)
		d.id = "acc_%s" % att.id
		d.display_name = att.display_name
		d.description = att.description
		d.category = ItemDefs.Category.ACCESSORY
		d.attachment = att
		d.icon_text = WeaponDefs.slot_name(att.slot).substr(0, 1)
		d.max_stack = 1
		d.equip_slot = -1
		if not rec.is_empty():
			_linked["attachment"] += 1
		else:
			_fallback["attachment"] += 1
			d.value = 1200 if att.slot == WeaponDefs.SlotType.SPECIAL else 600
			d.weight = 0.25
		_save(d, "accessory")


func _find_attachment(att: AttachmentData) -> Dictionary:
	var want := ACC_OVERRIDE.get(att.id, "") as String
	if want != "" and _by_src.has(want) and not _used.has(want):
		var rec: Dictionary = _by_src[want] as Dictionary
		_take(rec)
		return rec
	var direct := _by_id_of("acc_%s" % att.id)
	if not direct.is_empty():
		return direct
	# scope_all_2x_1 -> {scope, all, 2x, 1}：物品名里全包含就认
	var parts := att.id.split("_", false)
	for src in _by_src:
		if _used.has(src):
			continue
		var rec: Dictionary = _by_src[src] as Dictionary
		if String(rec.get("cat", "")) != "ACCESSORY":
			continue
		var n := _norm(String(src))
		var ok := true
		for p in parts:
			if n.find(_norm(String(p))) < 0:
				ok = false
				break
		if ok:
			_take(rec)
			return rec
	return {}


## 表里剩下的：护甲 / 头盔 / 背包 / 食物 / 药品 / 钥匙 / 材料 / 容器 / 图腾 …
## 枪弹配件那三类只留挂上引用的，避免生成"装得上打不响"的死物品。
func _gen_rest() -> void:
	for r in _rows:
		var rec: Dictionary = r as Dictionary
		var src := String(rec.get("src", ""))
		if _used.has(src):
			continue
		var cat := String(rec.get("cat", "OTHER"))
		if cat in ["WEAPON", "ACCESSORY", "BULLET"]:
			continue
		var d := _item_from(rec)
		# 其余类别（护甲 / 头盔 / 背包 / 容器 / 食物 / 药品 …）按配置盖一遍
		ItemTuning.apply_item(d, cat)
		_save(d, String(CAT_DIR.get(cat, "other")))


# ---------------------------------------------------------------- 落盘

func _item_from(rec: Dictionary) -> ItemData:
	var d := ItemData.new()
	if rec == null or rec.is_empty():
		return d
	d.id = String(rec.get("id", ""))
	d.display_name = String(rec.get("name", d.id))
	d.description = String(rec.get("desc", ""))
	d.category = int(CAT_MAP.get(String(rec.get("cat", "OTHER")), ItemDefs.Category.OTHER))
	d.quality = clampi(int(rec.get("quality", 1)), 1, 5)
	d.value = maxi(int(rec.get("value", 1)), 1)
	d.weight = maxf(float(rec.get("weight", 0.1)), 0.0)
	d.max_stack = maxi(int(rec.get("stack", 1)), 1)
	d.icon_text = String(rec.get("icon", "杂"))
	var tags: Array = rec.get("tags", []) as Array
	for t in tags:
		d.tags.append(String(t))
	if rec.has("durability"):
		d.max_durability = float(rec.get("durability", 0.0))
		d.durability = d.max_durability
	if rec.has("equip_slot"):
		d.equip_slot = int(SLOT_MAP.get(String(rec.get("equip_slot")), -1))
	if rec.has("armor"):
		d.armor_value = float(rec.get("armor", 0.0))
	if rec.has("capacity"):
		d.capacity_bonus = int(rec.get("capacity", 0))
	if rec.has("weight_bonus"):
		d.weight_bonus = float(rec.get("weight_bonus", 0.0))
	if rec.has("move_speed"):
		d.move_speed_bonus = float(rec.get("move_speed", 0.0))
	# 本体 Item.modifiers（target = Character）原样搬过来：护甲值 / 背包格数 /
	# 负重 / 元素抗性 / 抗寒 … 全在这张表里，属性系统以它为准。
	var mods: Array = rec.get("mods", []) as Array
	for m in mods:
		var md := m as Dictionary
		var type := CharStatMod.ModType.ADD
		match String(md.get("type", "add")):
			"pct_add":
				type = CharStatMod.ModType.PERCENTAGE_ADD
			"pct_mul":
				type = CharStatMod.ModType.PERCENTAGE_MULTIPLY
		d.equip_mods.append({
			"stat": StringName(md.get("key", "")),
			"type": type,
			"value": float(md.get("value", 0.0)),
		})
	if rec.has("use"):
		var u: Dictionary = rec.get("use", {}) as Dictionary
		d.use_heal = float(u.get("heal", 0.0))
		d.use_energy = float(u.get("energy", 0.0))
		d.use_water = float(u.get("water", 0.0))
		d.use_time = float(u.get("time", 0.0))
	if rec.has("container"):
		var c: Dictionary = rec.get("container", {}) as Dictionary
		d.container_capacity = int(c.get("cap", 0))
		d.container_columns = maxi(int(c.get("cols", 3)), 1)
		var cats: Array = c.get("cats", []) as Array
		for k in cats:
			d.container_categories.append(int(CAT_MAP.get(String(k), -1)))
	if bool(rec.get("bound", false)):
		d.bound = true
	# Tag_Sticky（本体 `Item.Tags` 里的 "Sticky"）：受保护物品，卖不掉也丢不掉。
	# 之前这一栏没人认领，`ShopService.sell` 的 sticky 分支等于死代码；源表里
	# 确实打了这个 tag 的物品，照搬过来就能让拒售这条规则真的生效。
	for t in d.tags:
		if String(t) == "Sticky":
			d.sticky = true
			break
	return d


func _save(d: ItemData, subdir: String) -> void:
	if d == null or d.id == "":
		return
	if _ids.has(d.id):
		_dup += 1
		return
	_ids[d.id] = true
	var dir := "%s/%s" % [DIR_ITEMS, subdir]
	DirAccess.make_dir_recursive_absolute(dir)
	var path := "%s/%s.tres" % [dir, _safe_name(d.id)]
	var err := ResourceSaver.save(d, path)
	if err != OK:
		push_error("[gen_item] 存盘失败 %s（%d）" % [path, err])
		return
	_counts[subdir] = int(_counts.get(subdir, 0)) + 1


func _safe_name(id: String) -> String:
	return id.replace("/", "_").replace(":", "_")
