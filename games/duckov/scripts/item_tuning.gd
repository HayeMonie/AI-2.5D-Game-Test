class_name ItemTuning
extends RefCounted
## 数值配置的入口：读 `data/tuning/*.tres`，把里面的参数写回物品 / 枪械 / 弹药。
##
## 八张表：
##   armor 护甲 · helmet 头盔 · backpack 背包 · container 容器 ·
##   food 食物 · medic 药品 · weapon 枪械 · ammo 子弹
##
## 生成器（tools/gen_item_data.gd、tools/gen_weapon_data.gd）在落盘前各调一次
## `apply_*`，所以改配置 -> 重跑生成器 -> 全量 .tres 跟着变。
## 运行时不需要读配置：数值已经烘进资源里了，ItemTuning 只在生成 / 自检时用。

const DIR := "res://games/duckov/data/tuning"

const ARMOR := "armor"
const HELMET := "helmet"
const BACKPACK := "backpack"
const CONTAINER := "container"
const FOOD := "food"
const MEDIC := "medic"
const WEAPON := "weapon"
const AMMO := "ammo"

const NAMES := [ARMOR, HELMET, BACKPACK, CONTAINER, FOOD, MEDIC, WEAPON, AMMO]

## 枪种 -> 配置里的分组键（`by_key`）。
const GUN_TYPE_KEYS := {
	WeaponDefs.GunType.SMG: "SMG",
	WeaponDefs.GunType.SHOTGUN: "SHOTGUN",
	WeaponDefs.GunType.AR: "AR",
	WeaponDefs.GunType.BOLT_SNIPER: "BOLT_SNIPER",
	WeaponDefs.GunType.PISTOL: "PISTOL",
	WeaponDefs.GunType.DMR: "DMR",
	WeaponDefs.GunType.MAGNUM: "MAGNUM",
	WeaponDefs.GunType.LMG: "LMG",
	WeaponDefs.GunType.ROCKET: "ROCKET",
	WeaponDefs.GunType.GRENADE_LAUNCHER: "GRENADE_LAUNCHER",
	WeaponDefs.GunType.FLAMETHROWER: "FLAMETHROWER",
	WeaponDefs.GunType.THROWABLE: "THROWABLE",
	WeaponDefs.GunType.BOW: "BOW",
	WeaponDefs.GunType.MELEE: "MELEE",
}

## 弹种档位 -> 配置里的分组键。
const AMMO_TIER_KEYS := {
	WeaponDefs.AmmoTier.RUSTED: "RUSTED",
	WeaponDefs.AmmoTier.NORMAL: "NORMAL",
	WeaponDefs.AmmoTier.PIERCING2: "PIERCING2",
	WeaponDefs.AmmoTier.PIERCING3: "PIERCING3",
	WeaponDefs.AmmoTier.PIERCING4: "PIERCING4",
	WeaponDefs.AmmoTier.PIERCING5: "PIERCING5",
	WeaponDefs.AmmoTier.PIERCING6: "PIERCING6",
	WeaponDefs.AmmoTier.BREAK: "BREAK",
	WeaponDefs.AmmoTier.BURN: "BURN",
	WeaponDefs.AmmoTier.DUMDUM: "DUMDUM",
	WeaponDefs.AmmoTier.ELECTRIC: "ELECTRIC",
	WeaponDefs.AmmoTier.POISON: "POISON",
	WeaponDefs.AmmoTier.SPACE: "SPACE",
	WeaponDefs.AmmoTier.HE: "HE",
	WeaponDefs.AmmoTier.SMOKE: "SMOKE",
	WeaponDefs.AmmoTier.GAS: "GAS",
}

## 配置里写元素名（字符串），这里翻回枚举。
const ELEMENT_KEYS := {
	"NONE": WeaponDefs.Element.NONE,
	"PHYSICS": WeaponDefs.Element.PHYSICS,
	"FIRE": WeaponDefs.Element.FIRE,
	"POISON": WeaponDefs.Element.POISON,
	"ELECTRICITY": WeaponDefs.Element.ELECTRICITY,
	"SPACE": WeaponDefs.Element.SPACE,
	"GHOST": WeaponDefs.Element.GHOST,
	"ICE": WeaponDefs.Element.ICE,
}

## 枪械可调的字段（WeaponStats 上的浮点字段）。
## 配置里写 `damage` 是绝对值，写 `damage_mul` 是乘区，两者都给就先绝对后乘。
## N-20：这张清单与 `weapon_stats.gd` 的全部数值 @export 一一对应（表现类除外），
## `tools/num/tuning_sources.py` 会逐项核对，少了就判红。
const WEAPON_FIELDS := [
	"damage", "pellets", "rpm", "capacity", "reload_time", "crit_rate",
	"crit_damage_factor", "bullet_speed", "bullet_distance", "dmg_over_distance",
	"bullet_life", "penetrate", "armor_piercing", "armor_break",
	"scatter_hip", "scatter_hip_max", "scatter_hip_grow", "scatter_hip_recover",
	"scatter_ads", "scatter_ads_max", "scatter_ads_grow", "scatter_ads_recover",
	"scatter_factor", "scatter_factor_ads", "move_scatter", "scatter_recover_delay",
	"recoil_v", "recoil_h", "recoil_v_min", "recoil_v_max", "recoil_h_min",
	"recoil_h_max", "recoil_time", "recoil_recover", "recoil_recover_time",
	"recoil_control", "ads_time", "ads_move_multiplier", "ads_aim_distance",
	"aim_turn_speed", "move_speed_multiplier", "sound_range",
	"explosion_damage", "explosion_range", "fuse_time",
	"element_ratio", "element_power", "bleed_chance", "buff_chance",
	"recoil_kick", "recoil_pitch_degrees",
	# N-20 补齐：近战 / 手感 / 耐久三组原先没进清单
	"shot_angle", "burst_count", "reload_speed_gain", "bullet_drop",
	"explosion_damage_multiplier", "swing_arc_degrees", "attack_range",
	"durability_cost", "durability", "max_durability",
]

## 弹药表里不参与调参、纯展示的字段。
const AMMO_FIELDS := [
	"dmg", "ap", "brk", "pen", "speed", "range", "scatter",
	"er", "ep", "elem", "bleed", "buff", "boom", "radius", "fuse",
	"cr", "cdf", "dc", "note",
]

static var _cache: Dictionary = {}


static func reload() -> void:
	_cache.clear()


static func table(name: String) -> TuningTable:
	if _cache.has(name):
		return _cache[name] as TuningTable
	var path := "%s/%s.tres" % [DIR, name]
	var t := load(path) as TuningTable
	if t == null:
		push_warning("[tuning] 读不到配置 %s，这一类别按原样生成" % path)
		t = TuningTable.new()
	_cache[name] = t
	return t


# ---------------------------------------------------------------- 物品

## 把配置写回一件物品。`key` 是分组键（枪械传枪种、弹药传口径），可留空。
## 等级从 id 里认（`armor_lv3_cold` -> 3），护甲 / 头盔 / 背包用得到。
static func apply_item(d: ItemData, key := "") -> void:
	if d == null:
		return
	var level := level_of(d.id)
	var name := ""
	match d.category:
		ItemDefs.Category.ARMOR:
			name = ARMOR
		ItemDefs.Category.HELMET:
			name = HELMET
		ItemDefs.Category.BACKPACK:
			name = BACKPACK
		ItemDefs.Category.CONTAINER:
			name = CONTAINER
		ItemDefs.Category.FOOD:
			name = FOOD
		ItemDefs.Category.MEDIC:
			name = MEDIC
		ItemDefs.Category.WEAPON:
			name = WEAPON
		ItemDefs.Category.BULLET:
			name = AMMO
		_:
			return
	var t := table(name)
	# 表里既没有这一件、也没有它所属的分组 / 等级时，什么都不动
	if not t.has_entry(d.id, level, key):
		return
	var m := t.merged(d.id, level, key)
	_apply_common(d, m)
	match name:
		ARMOR, HELMET:
			_apply_armor(d, m)
		BACKPACK:
			_apply_backpack(d, m)
		CONTAINER:
			_apply_container(d, m)
		FOOD, MEDIC:
			_apply_use(d, m)


## 所有类别共用的字段：单价 / 重量 / 堆叠 / 品质。
static func _apply_common(d: ItemData, m: Dictionary) -> void:
	if m.has("value"):
		d.value = maxi(int(m["value"]), 0)
	if m.has("weight"):
		d.weight = maxf(float(m["weight"]), 0.0)
	if m.has("stack"):
		d.max_stack = maxi(int(m["stack"]), 1)
	if m.has("quality"):
		d.quality = clampi(int(m["quality"]), 0, 5)


static func _apply_armor(d: ItemData, m: Dictionary) -> void:
	var key := CharacterStats.K_HEAD_ARMOR if d.category == ItemDefs.Category.HELMET \
		else CharacterStats.K_BODY_ARMOR
	if m.has("armor"):
		d.armor_value = maxf(float(m["armor"]), 0.0)
		_set_equip_mod(d, key, d.armor_value)
	if m.has("durability"):
		d.max_durability = maxf(float(m["durability"]), 0.0)
		d.durability = d.max_durability
	if m.has("move_speed"):
		d.move_speed_bonus = float(m["move_speed"])
		_set_equip_mod(d, CharacterStats.K_MOVEABILITY, d.move_speed_bonus,
			CharStatMod.ModType.PERCENTAGE_ADD)


static func _apply_backpack(d: ItemData, m: Dictionary) -> void:
	if m.has("capacity"):
		d.capacity_bonus = maxi(int(m["capacity"]), 0)
		_set_equip_mod(d, CharacterStats.K_INVENTORY_CAPACITY, float(d.capacity_bonus))
	if m.has("weight_bonus"):
		d.weight_bonus = maxf(float(m["weight_bonus"]), 0.0)
		_set_equip_mod(d, CharacterStats.K_MAX_WEIGHT, d.weight_bonus)
	if m.has("move_speed"):
		d.move_speed_bonus = float(m["move_speed"])
		_set_equip_mod(d, CharacterStats.K_MOVEABILITY, d.move_speed_bonus,
			CharStatMod.ModType.PERCENTAGE_ADD)
	if m.has("durability"):
		d.max_durability = maxf(float(m["durability"]), 0.0)
		d.durability = d.max_durability


## `categories` 写分类名数组，比如 ["MEDIC"]；空数组 = 什么都收。
static func _apply_container(d: ItemData, m: Dictionary) -> void:
	if m.has("capacity"):
		d.container_capacity = maxi(int(m["capacity"]), 0)
	if m.has("columns"):
		d.container_columns = maxi(int(m["columns"]), 1)
	if m.has("categories"):
		d.container_categories = _categories(m["categories"])


static func _apply_use(d: ItemData, m: Dictionary) -> void:
	if m.has("use_target"):
		d.use_target = clampi(int(m["use_target"]), 0, 1)
	if m.has("heal"):
		d.use_heal = float(m["heal"])
	if m.has("energy"):
		d.use_energy = float(m["energy"])
	if m.has("water"):
		d.use_water = float(m["water"])
	if m.has("time"):
		d.use_time = float(m["time"])
	if m.has("cost"):
		d.use_cost = maxi(int(m["cost"]), 1)
	if m.has("revive_ratio"):
		d.revive_ratio = clampf(float(m["revive_ratio"]), 0.0, 1.0)
	if m.has("remove_buff_ids"):
		var ids: Array[int] = []
		for value in (m["remove_buff_ids"] as Array):
			ids.append(int(value))
		d.remove_buff_ids = ids


# ---------------------------------------------------------------- 枪械 / 弹药

static func apply_weapon(w: WeaponData) -> void:
	if w == null or w.base_stats == null:
		return
	var t := table(WEAPON)
	var key := String(GUN_TYPE_KEYS.get(w.weapon_type, ""))
	if not t.has_entry(w.id, -1, key):
		return
	var m := t.merged(w.id, -1, key)
	var s := w.base_stats
	for f in WEAPON_FIELDS:
		var fname := f as String
		if m.has(fname):
			s.set(fname, float(m[fname]))
		var mul := fname + "_mul"
		if m.has(mul):
			s.set(fname, float(s.get(fname)) * maxf(float(m[mul]), 0.0))
	if m.has("element"):
		s.element = int(ELEMENT_KEYS.get(String(m["element"]).to_upper(),
			WeaponDefs.Element.NONE)) as WeaponDefs.Element


static func apply_ammo(a: AmmoData) -> void:
	if a == null:
		return
	var t := table(AMMO)
	var key := String(AMMO_TIER_KEYS.get(a.tier, ""))
	if not t.has_entry(a.id, -1, key):
		return
	var m := t.merged(a.id, -1, key)
	# 短名沿用 tools/gen_weapon_data.gd 里 TIER_SPEC 的那套，改起来不用重新记名字
	if m.has("dmg"):
		a.damage_multiplier = float(m["dmg"])
	if m.has("speed"):
		a.bullet_speed_multiplier = float(m["speed"])
	if m.has("range"):
		a.range_multiplier = float(m["range"])
	if m.has("scatter"):
		a.scatter_multiplier = float(m["scatter"])
	if m.has("ap"):
		a.armor_piercing = float(m["ap"])
	if m.has("brk"):
		a.armor_break = float(m["brk"])
	if m.has("pen"):
		a.penetrate = float(m["pen"])
	if m.has("er"):
		a.element_ratio = float(m["er"])
	if m.has("ep"):
		a.element_power = float(m["ep"])
	if m.has("bleed"):
		a.bleed_chance = float(m["bleed"])
	if m.has("buff"):
		a.buff_chance = float(m["buff"])
	# N-20 补齐：原作子弹常量里的暴击 / 耐久消耗，原先没进表
	if m.has("cr"):
		a.crit_rate_gain = float(m["cr"])
	if m.has("cdf"):
		a.crit_damage_factor_gain = float(m["cdf"])
	if m.has("dc"):
		a.durability_cost = float(m["dc"])
	if m.has("elem"):
		a.element = int(ELEMENT_KEYS.get(String(m["elem"]).to_upper(),
			WeaponDefs.Element.NONE)) as WeaponDefs.Element
	if m.has("note"):
		a.description = String(m["note"])
	# 爆炸类：伤害 / 半径 / 引信写在 modifiers 上
	if m.has("boom") or m.has("radius") or m.has("fuse"):
		_set_ammo_mod(a, &"explosion_damage", float(m.get("boom", 0.0)))
		_set_ammo_mod(a, &"explosion_range", float(m.get("radius", 0.0)))
		_set_ammo_mod(a, &"fuse_time", float(m.get("fuse", 0.0)))


static func _set_ammo_mod(a: AmmoData, key: StringName, value: float) -> void:
	for sm in a.modifiers:
		var mod := sm as StatMod
		if mod != null and mod.stat == key:
			mod.value = value
			return
	a.modifiers.append(StatMod.new(key, WeaponDefs.ModMode.ADD, value))


# ---------------------------------------------------------------- 工具

## `armor_lv3_cold` -> 3；认不出来返回 -1。
static func level_of(id: String) -> int:
	var at := id.find("_lv")
	if at < 0:
		return -1
	var i := at + 3
	var num := ""
	while i < id.length():
		var c := id.substr(i, 1)
		if c < "0" or c > "9":
			break
		num += c
		i += 1
	return int(num) if num != "" else -1


static func gun_type_key(t: int) -> String:
	return String(GUN_TYPE_KEYS.get(t, ""))


static func ammo_tier_key(t: int) -> String:
	return String(AMMO_TIER_KEYS.get(t, ""))


## 护甲值改了要同步 `equip_mods`：属性系统优先读那份表。
static func _set_equip_mod(d: ItemData, key: StringName, value: float,
		type: int = CharStatMod.ModType.ADD) -> void:
	for m in d.equip_mods:
		var md := m as Dictionary
		if StringName(md.get("stat", &"")) == key:
			md["value"] = value
			md["type"] = type
			return
	d.equip_mods.append({"stat": key, "type": type, "value": value})


static func _categories(v: Variant) -> Array[int]:
	var out: Array[int] = []
	var arr: Array = []
	if v is String:
		arr = String(v).split(",", false)
	elif v is Array:
		arr = v as Array
	if arr.is_empty():
		return out
	var by_name := {}
	for k in ItemDefs.CATEGORY_NAMES:
		by_name[String(ItemDefs.CATEGORY_NAMES[k])] = int(k)
	var by_enum := {
		"WEAPON": ItemDefs.Category.WEAPON, "ARMOR": ItemDefs.Category.ARMOR,
		"HELMET": ItemDefs.Category.HELMET, "BACKPACK": ItemDefs.Category.BACKPACK,
		"BULLET": ItemDefs.Category.BULLET, "MEDIC": ItemDefs.Category.MEDIC,
		"FOOD": ItemDefs.Category.FOOD, "MATERIAL": ItemDefs.Category.MATERIAL,
		"KEY": ItemDefs.Category.KEY, "CONTAINER": ItemDefs.Category.CONTAINER,
	}
	for c in arr:
		var s := String(c).to_upper()
		if by_enum.has(s):
			out.append(int(by_enum[s]))
		elif by_name.has(String(c)):
			out.append(int(by_name[String(c)]))
	return out
