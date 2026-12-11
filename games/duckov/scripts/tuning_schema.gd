class_name TuningSchema
extends RefCounted
## 八张数值配置表"能填哪些字段、每个字段用什么控件编辑"的清单。
## 可视化面板（games/duckov/tools/tuning_editor.gd）照这份清单渲染控件；
## 字段名要和 item_tuning.gd 里的 apply_* 对得上，改一处记得改另一处。

const T_FLOAT := "float"
const T_INT := "int"
const T_STRING := "string"
const T_ENUM := "enum"
const T_CATEGORIES := "categories"

## 元素名，对应 WeaponDefs.Element。
const ELEMENTS := ["NONE", "PHYSICS", "FIRE", "POISON", "ELECTRICITY", "SPACE", "GHOST", "ICE"]


static func _f(key: String, label: String, type := T_FLOAT, lo := -10000.0,
		hi := 10000.0, step := 0.01, hint := "") -> Dictionary:
	return {"key": key, "label": label, "type": type, "min": lo, "max": hi,
		"step": step, "hint": hint}


## 所有物品表都有的通用字段（value / weight / stack / quality 走 _apply_common）。
static func _common() -> Array:
	return [
		_f("value", "单价", T_INT, 0.0, 9999999.0, 1.0),
		_f("weight", "重量 kg", T_FLOAT, 0.0, 999.0, 0.01),
		_f("stack", "堆叠上限", T_INT, 1.0, 9999.0, 1.0),
		_f("quality", "品质 0-5", T_INT, 0.0, 5.0, 1.0),
	] as Array


## 面板主区域固定显示的字段。返回的都是"这张表主要就是调这几个数"。
static func fields(table: String) -> Array:
	# 锈潮 / 后勤两表字段太多且不共用物品字段：主区域留空，全靠下拉按分组添加。
	if table == RustTuning.TABLE or table == LogiTuning.TABLE \
			or table == EconomyTuning.TABLE:
		return []
	var out: Array = []
	match table:
		ItemTuning.ARMOR, ItemTuning.HELMET:
			out = [
				_f("armor", "护甲值", T_FLOAT, 0.0, 30.0, 0.1, "进 2/(armor-穿甲+2) 那条减伤曲线"),
				_f("durability", "耐久", T_FLOAT, 0.0, 9999.0, 1.0),
				_f("move_speed", "移速加成 %", T_FLOAT, -100.0, 100.0, 0.5),
			]
		ItemTuning.BACKPACK:
			out = [
				_f("capacity", "背包格数", T_INT, 0.0, 200.0, 1.0),
				_f("weight_bonus", "负重上限 +kg", T_FLOAT, 0.0, 999.0, 0.5),
				_f("move_speed", "移速加成 %", T_FLOAT, -100.0, 100.0, 0.5),
				_f("durability", "耐久", T_FLOAT, 0.0, 9999.0, 1.0),
			]
		ItemTuning.CONTAINER:
			out = [
				_f("capacity", "格数", T_INT, 1.0, 200.0, 1.0),
				_f("columns", "列数", T_INT, 1.0, 24.0, 1.0),
				_f("categories", "只收哪些分类", T_CATEGORIES, 0.0, 0.0, 0.0,
					"逗号分隔，如 MEDIC,FOOD；空 = 什么都收"),
			]
		ItemTuning.FOOD, ItemTuning.MEDIC:
			out = [
				_f("heal", "回血", T_FLOAT, -9999.0, 9999.0, 1.0),
				_f("energy", "回能量", T_FLOAT, -9999.0, 9999.0, 1.0),
				_f("water", "回水分", T_FLOAT, -9999.0, 9999.0, 1.0),
				_f("time", "使用耗时 秒", T_FLOAT, 0.0, 60.0, 0.1),
				_f("cost", "一次消耗几个", T_INT, 1.0, 99.0, 1.0),
			]
		ItemTuning.AMMO:
			out = [
				_f("dmg", "伤害倍率", T_FLOAT, 0.0, 100.0, 0.01),
				_f("ap", "穿甲", T_FLOAT, 0.0, 50.0, 0.5),
				_f("brk", "碎甲", T_FLOAT, 0.0, 50.0, 0.5),
				_f("pen", "穿透", T_FLOAT, 0.0, 20.0, 1.0),
				_f("speed", "弹速倍率", T_FLOAT, 0.0, 20.0, 0.01),
				_f("range", "射程倍率", T_FLOAT, 0.0, 20.0, 0.01),
				_f("scatter", "散布倍率", T_FLOAT, 0.0, 20.0, 0.01),
				_f("er", "元素占比", T_FLOAT, 0.0, 1.0, 0.01),
				_f("ep", "元素强度", T_FLOAT, 0.0, 9999.0, 0.5),
				_f("bleed", "流血概率", T_FLOAT, 0.0, 1.0, 0.01),
				_f("buff", "异常概率", T_FLOAT, 0.0, 1.0, 0.01),
				_f("elem", "元素", T_ENUM, 0.0, 0.0, 0.0, "NONE / FIRE / POISON …"),
				_f("note", "一句话说明", T_STRING),
				_f("boom", "爆炸伤害", T_FLOAT, 0.0, 9999.0, 1.0, "只有爆炸弹用"),
				_f("radius", "爆炸半径", T_FLOAT, 0.0, 200.0, 0.5),
				_f("fuse", "引信 秒", T_FLOAT, 0.0, 60.0, 0.1),
				# N-20 补齐：原作子弹常量 CritRateGain / CritDamageFactorGain / DurabilityCost
				_f("cr", "暴击率 +", T_FLOAT, 0.0, 1.0, 0.01),
				_f("cdf", "暴击伤害 +", T_FLOAT, 0.0, 20.0, 0.05),
				_f("dc", "每次射击耗耐久", T_FLOAT, 0.0, 20.0, 0.1),
			]
		ItemTuning.WEAPON:
			out = []
	out.append_array(_common())
	return out


## 可额外添加的字段。枪械表字段太多（WeaponStats 上几十个 + 各自的乘区），
## 主区域空白，靠下拉按需添加，避免一打开就是上百行。
## 锈潮表同理，但按分组给（`group` 为空时给全部分组的并集，只用于 find）。
static func optional(table: String, group := "") -> Array:
	var out: Array = []
	if table == LogiMatsTuning.TABLE:
		var lg: Array = [group] if group != "" else LogiMatsTuning.group_keys()
		var ls := {}
		for g in lg:
			for k in LogiMatsTuning.field_keys(str(g)):
				var key := str(k)
				if ls.has(key):
					continue
				ls[key] = true
				out.append(_f(key, LogiMatsTuning.label_of(key),
					T_FLOAT, 0.0, 100000.0, 0.01))
		return out
	match table:
		ItemTuning.WEAPON:
			for f in ItemTuning.WEAPON_FIELDS:
				var fname := str(f)
				out.append(_f(fname, fname + "（绝对值）"))
			for f in ItemTuning.WEAPON_FIELDS:
				var fname := str(f)
				out.append(_f(fname + "_mul", fname + "（乘区，1 = 不动）",
					T_FLOAT, 0.0, 100.0, 0.01))
			out.append(_f("element", "元素", T_ENUM))
		RustTuning.TABLE:
			var groups: Array = [group] if group != "" else RustTuning.group_keys()
			var seen := {}
			for g in groups:
				for k in RustTuning.field_keys(str(g)):
					var key := str(k)
					if seen.has(key):
						continue
					seen[key] = true
					out.append(_f(key, RustTuning.label_of(key),
						T_FLOAT, 0.0, 10000.0, 0.01))
		LogiTuning.TABLE:
			var lgroups: Array = [group] if group != "" else LogiTuning.group_keys()
			var lseen := {}
			for g in lgroups:
				for k in LogiTuning.field_keys(str(g)):
					var key := str(k)
					if lseen.has(key):
						continue
					lseen[key] = true
					out.append(_f(key, LogiTuning.label_of(key),
						T_FLOAT, 0.0, 10000.0, 0.01))
		EconomyTuning.TABLE:
			var egroups: Array = [group] if group != "" else EconomyTuning.group_keys()
			var eseen := {}
			for g in egroups:
				for k in EconomyTuning.field_keys(str(g)):
					var key := str(k)
					if eseen.has(key):
						continue
					eseen[key] = true
					out.append(_f(key, EconomyTuning.label_of(key),
						T_FLOAT, 0.0, 10000.0, 0.01))
	return out


## 有合法分组键的表：枪械按枪种、子弹按弹种档位。
static func group_keys(table: String) -> PackedStringArray:
	match table:
		LogiMatsTuning.TABLE:
			return LogiMatsTuning.group_keys()
		RustTuning.TABLE:
			return RustTuning.group_keys()
		LogiTuning.TABLE:
			return LogiTuning.group_keys()
		EconomyTuning.TABLE:
			return EconomyTuning.group_keys()
		ItemTuning.WEAPON:
			var out: PackedStringArray = []
			for k in ItemTuning.GUN_TYPE_KEYS:
				out.append(str(ItemTuning.GUN_TYPE_KEYS[k]))
			out.sort()
			return out
		ItemTuning.AMMO:
			var out2: PackedStringArray = []
			for k in ItemTuning.AMMO_TIER_KEYS:
				out2.append(str(ItemTuning.AMMO_TIER_KEYS[k]))
			out2.sort()
			return out2
	return PackedStringArray()


## 这张表能不能按等级建条目（护甲 / 头盔 / 背包有等级梯度）。
static func supports_level(table: String) -> bool:
	if table == RustTuning.TABLE or table == LogiTuning.TABLE \
			or table == EconomyTuning.TABLE:
		return false
	return table == ItemTuning.ARMOR or table == ItemTuning.HELMET \
		or table == ItemTuning.BACKPACK


## 找不到元信息的字段（多半是手写在 .tres 里的），兜底当浮点处理。
static func fallback_field(key: String) -> Dictionary:
	return _f(key, key)


## 在 fields + optional 里找字段元信息。
static func find(table: String, key: String) -> Dictionary:
	for f in fields(table):
		var fd := f as Dictionary
		if str(fd["key"]) == key:
			return fd
	for f in optional(table):
		var fd := f as Dictionary
		if str(fd["key"]) == key:
			return fd
	return {}
