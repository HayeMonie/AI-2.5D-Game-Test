extends SceneTree
## 一次性生成全部枪械 / 口径 / 弹种 / 配件资源（写成 .tres 落盘）。
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         --script res://games/duckov/tools/gen_weapon_data.gd
##
## 生成完就是普通的 .tres，之后在编辑器里改也行；改坏了再跑一次就覆盖回来。
## 想加新配件 / 新枪 / 新弹种，优先改这里的表格再跑一次 —— 也可以直接手搓
## .tres 丢进 data/ 目录，WeaponRegistry 一样扫得到。

const ART := "res://games/duckov/art/weapons/"
const DIR_CAL := "res://games/duckov/data/calibers"
const DIR_AMMO := "res://games/duckov/data/ammo"
const DIR_ACC := "res://games/duckov/data/attachments"
const DIR_WPN := "res://games/duckov/data/weapons"

const ADD := WeaponDefs.ModMode.ADD
const MUL := WeaponDefs.ModMode.MUL

var _calibers: Dictionary = {}
var _counts := {"caliber": 0, "ammo": 0, "attachment": 0, "weapon": 0}

## ---------------------------------------------------------------- 真相源
## N-03：武器 / 弹种 / 配件的数值改由 docs/ref/data/*.json 驱动；
## 键名映射的出处是 tools/ref/extract_values.py 的 STAT_TO_OURS / VAR_TO_OURS，
## 它们的源头是反编译出来的 ItemSetting_Gun.Stats / CustomDataCollection。
const REF_DIR := "res://docs/ref/data"
## 原作键 -> 我方 WeaponStats 字段；ShootSpeed 要换单位，见 RATE_KEYS。
const KEY_TO_STAT := {
	"Damage": &"damage",
	"ShotCount": &"pellets",
	"ShotAngle": &"shot_angle",
	"BurstCount": &"burst_count",
	"CritRate": &"crit_rate",
	"CritDamageFactor": &"crit_damage_factor",
	"Capacity": &"capacity",
	"ReloadTime": &"reload_time",
	"ReloadSpeedGain": &"reload_speed_gain",
	"BulletSpeed": &"bullet_speed",
	"BulletDistance": &"bullet_distance",
	"DmgOverDistance": &"dmg_over_distance",
	"Penetrate": &"penetrate",
	"ArmorPiercing": &"armor_piercing",
	"ArmorBreak": &"armor_break",
	"DefaultScatter": &"scatter_hip",
	"MaxScatter": &"scatter_hip_max",
	"ScatterGrow": &"scatter_hip_grow",
	"ScatterRecover": &"scatter_hip_recover",
	"DefaultScatterADS": &"scatter_ads",
	"MaxScatterADS": &"scatter_ads_max",
	"ScatterGrowADS": &"scatter_ads_grow",
	"ScatterRecoverADS": &"scatter_ads_recover",
	"ScatterFactor": &"scatter_factor",
	"ScatterFactorADS": &"scatter_factor_ads",
	"RecoilScaleV": &"recoil_v",
	"RecoilScaleH": &"recoil_h",
	"RecoilVMin": &"recoil_v_min",
	"RecoilVMax": &"recoil_v_max",
	"RecoilHMin": &"recoil_h_min",
	"RecoilHMax": &"recoil_h_max",
	"RecoilTime": &"recoil_time",
	"RecoilRecover": &"recoil_recover",
	"RecoilRecoverTime": &"recoil_recover_time",
	"ADSTime": &"ads_time",
	"AdsWalkSpeedMultiplier": &"ads_move_multiplier",
	"ADSAimDistanceFactor": &"ads_aim_distance",
	"MoveSpeedMultiplier": &"move_speed_multiplier",
	"SoundRange": &"sound_range",
	"BleedChance": &"bleed_chance",
	"BuffChance": &"buff_chance",
	"ExplosionDamageMultiplier": &"explosion_damage_multiplier",
	"ExplosionDamage": &"explosion_damage",
	"ExplosionRange": &"explosion_range",
	"DurabilityCost": &"durability_cost",
	"MaxDurability": &"max_durability",
	"Durability": &"durability",
	"Caliber": &"caliber",
	"ShootSpeed": &"rpm"
}
## 原作存每秒射击数，我方存发/分：Add 型要 x60，PercentageAdd 是倍率不受影响。
const RATE_KEYS := ["ShootSpeed"]

var _truth_wpn: Dictionary = {}
var _truth_ammo: Dictionary = {}
var _acc_src: Dictionary = {}
var _hit := {"ammo": 0, "attachment": 0, "weapon": 0}
var _miss := {"ammo": 0, "attachment": 0, "weapon": 0}
var _unmapped: Dictionary = {}



func _initialize() -> void:
	ItemTuning.reload()
	_load_truth()
	for d in [DIR_CAL, DIR_AMMO, DIR_ACC, DIR_WPN]:
		DirAccess.make_dir_recursive_absolute(d)
	_gen_calibers()
	_gen_ammo()
	_gen_attachments()
	_gen_weapons()
	print("[gen] 口径=%d 弹种=%d 配件=%d 武器=%d" % [
		_counts["caliber"], _counts["ammo"], _counts["attachment"], _counts["weapon"]])
	_print_truth_stats()
	print("[gen] done")
	quit()


# ================================================================ 口径

# ================================================================ 真相源

## 读一份反编译抽取出来的真相源 JSON；读不到就返回 null，生成仍然能跑（只是退回手写表）。
func _load_json(file: String) -> Variant:
	var p := "%s/%s" % [REF_DIR, file]
	if not FileAccess.file_exists(p):
		push_warning("[gen] 真相源缺失，退回手写表: %s" % p)
		return null
	var f := FileAccess.open(p, FileAccess.READ)
	var txt := f.get_as_text()
	f.close()
	var j := JSON.new()
	if j.parse(txt) != OK:
		push_error("[gen] 真相源解析失败: %s" % p)
		return null
	return j.data


func _load_truth() -> void:
	var t: Variant = _load_json("numeric_truth.json")
	if t is Dictionary:
		var td := t as Dictionary
		_truth_wpn = td.get("weapon", {}) as Dictionary
		_truth_ammo = td.get("ammo", {}) as Dictionary
	var acc: Variant = _load_json("attachments.json")
	if acc is Array:
		for e in acc as Array:
			var d := e as Dictionary
			_acc_src[String(d.get("id", ""))] = d
	print("[gen] 真相源条目: 武器=%d 弹种=%d 配件=%d" % [
		_truth_wpn.size(), _truth_ammo.size(), _acc_src.size()])


## 弹种：真相源里有的字段直接盖掉手写 TIER_SPEC。
## caliber 是资源引用；explosion_* 走 modifiers（最后由 data/tuning/ammo.tres 定），
## 两边都写会重复叠加，所以这两个跳过。
func _apply_truth_ammo(a: AmmoData) -> void:
	var t := _truth_ammo.get(a.id, {}) as Dictionary
	if t.is_empty():
		_miss["ammo"] += 1
		return
	_hit["ammo"] += 1
	for k in t:
		var key := String(k)
		if key == "caliber" or key.begins_with("explosion_"):
			continue
		var pid := StringName(key)
		if a.get(pid) == null:
			_unmapped[key] = int(_unmapped.get(key, 0)) + 1
			continue
		a.set(pid, float(t[k]))


## 武器：真相源按 wpn_<id> 索引，命中的字段盖掉原型表 + 行内 over。
## 缺源（真相源里没有这把枪）保留原型表，并打点计数，不静默糊过去。
func _apply_truth_weapon(w: WeaponData, s: WeaponStats) -> void:
	var t := _truth_wpn.get("wpn_" + w.id, {}) as Dictionary
	if t.is_empty():
		_miss["weapon"] += 1
		print("[gen] 缺源武器（沿用原型表）: %s" % w.id)
		return
	_hit["weapon"] += 1
	for k in t:
		var key := String(k)
		var pid := StringName(key)
		if not s.has_stat(pid):
			_unmapped[key] = int(_unmapped.get(key, 0)) + 1
			continue
		s.set(pid, float(t[k]))


## 配件：数值改由 attachments.json 的 modifiers 生成，
## 名称 / 槽位 / 模型 / 适配枪型仍走手写表（真相源里没有这些信息）。
func _override_attachment_mods(id: String, a: AttachmentData) -> void:
	var e := _acc_src.get(id, {}) as Dictionary
	if e.is_empty() or String(e.get("status", "")) != "命中":
		_miss["attachment"] += 1
		return
	var built := _mods_from_src(e)
	if built.is_empty():
		_miss["attachment"] += 1
		return
	a.modifiers = built
	_hit["attachment"] += 1


## 原作只有两种加成：Add 是原作原值的绝对增减；PercentageAdd 是百分比，转成倍率 (1 + v)。
## 出处：反编译出来的 CustomDataCollection.ModifierDescription.type。
func _mods_from_src(e: Dictionary) -> Array[StatMod]:
	var out: Array[StatMod] = []
	for m in e.get("modifiers", []) as Array:
		var d := m as Dictionary
		var key := String(d.get("key", ""))
		var v := float(d.get("value", 0.0))
		if key == "OverrideTriggerMode":
			continue  # 改的是射击模式不是数值，仍由 _acc 手写的 fire_mode 决定
		if not KEY_TO_STAT.has(key):
			_unmapped[key] = int(_unmapped.get(key, 0)) + 1
			continue
		var sid: StringName = KEY_TO_STAT[key]
		if String(d.get("type", "Add")) == "PercentageAdd":
			out.append(StatMod.new(sid, MUL, maxf(1.0 + v, 0.0)))
		elif key in RATE_KEYS:
			out.append(StatMod.new(sid, ADD, v * 60.0))
		else:
			out.append(StatMod.new(sid, ADD, v))
	return out


func _print_truth_stats() -> void:
	print("[gen] 真相源命中: 弹种 %d/%d 配件 %d/%d 武器 %d/%d" % [
		_hit["ammo"], _hit["ammo"] + _miss["ammo"],
		_hit["attachment"], _hit["attachment"] + _miss["attachment"],
		_hit["weapon"], _hit["weapon"] + _miss["weapon"]])
	if not _unmapped.is_empty():
		var parts: Array[String] = []
		for k in _unmapped:
			parts.append("%s x%d" % [k, _unmapped[k]])
		parts.sort()
		print("[gen] 未映射的原作键: %s" % ", ".join(parts))


func _gen_calibers() -> void:
	# id, 名称, 简称, 具体口径, 弹速, 射程, 超距系数, 寿命, 颜色, 堆叠, 价值
	var rows := [
		["ar", "AR 步枪弹", "AR", "5.56×45 AR 步枪口径", 90.0, 45.0, 0.65, 1.6, Color(1.0, 0.86, 0.42), 60, 6],
		["br", "BR 重型弹", "L", "7.62×51 L 重型步枪口径", 78.0, 60.0, 0.70, 2.0, Color(1.0, 0.80, 0.36), 40, 9],
		["smg", "SMG 小口径弹", "S", "9×19 S 小口径手枪弹", 75.0, 32.0, 0.60, 1.3, Color(0.96, 0.90, 0.52), 90, 4],
		["pst", "PST 手枪弹", "PST", "9×19 PST 手枪口径", 70.0, 28.0, 0.60, 1.2, Color(0.98, 0.92, 0.60), 90, 3],
		["mag", "MAG 反器材弹", "MAG", "12.7×99 MAG 反器材口径", 100.0, 70.0, 0.75, 2.2, Color(1.0, 0.72, 0.30), 30, 14],
		["snp", "SNP 狙击弹", "狙击", "7.62×54R SNP 狙击口径", 115.0, 85.0, 0.80, 2.4, Color(1.0, 0.74, 0.34), 30, 12],
		["sht", "SHT 霰弹", "霰弹", "12 号霰弹", 60.0, 18.0, 0.35, 0.55, Color(1.0, 0.82, 0.48), 40, 5],
		["arr", "ARR 箭矢", "箭", "ARR 箭矢", 55.0, 30.0, 0.80, 2.0, Color(0.86, 0.76, 0.54), 30, 4],
		["rkt", "ROCKET 火箭弹", "火箭", "火箭弹", 45.0, 90.0, 1.00, 5.0, Color(1.0, 0.55, 0.22), 5, 120],
		["gl", "GL 榴弹", "榴弹", "40 mm 榴弹", 40.0, 45.0, 1.00, 4.0, Color(1.0, 0.60, 0.26), 10, 60],
		["flame", "FLAME 燃料", "燃料", "燃烧剂", 30.0, 9.0, 0.50, 0.35, Color(1.0, 0.45, 0.16), 200, 2],
		["thr", "THROW 投掷物", "投掷", "投掷物", 16.0, 25.0, 1.00, 3.0, Color(0.42, 0.52, 0.36), 5, 40],
	]
	for r in rows:
		var c := CaliberData.new()
		c.id = r[0]
		c.display_name = r[1]
		c.short_name = r[2]
		c.description = r[3]
		c.base_bullet_speed = r[4]
		c.base_range = r[5]
		c.base_dmg_over_distance = r[6]
		c.base_bullet_life = r[7]
		c.bullet_color = r[8]
		c.stack_size = r[9]
		c.base_value = r[10]
		_save(c, "%s/%s.tres" % [DIR_CAL, c.id])
		# 存盘后重新加载一份：只有带 resource_path 的资源才会被别的资源引用，
		# 否则会被当成内嵌副本存进去，后面按 resource_path 比对口径就全对不上了。
		_calibers[c.id] = load("%s/%s.tres" % [DIR_CAL, c.id])
		_counts["caliber"] += 1


# ================================================================ 弹种

## 弹种等级 -> 属性。穿甲越高、基础伤害倍率越低，这是鸭科夫的取舍核心。
const TIER_SPEC := {
	WeaponDefs.AmmoTier.RUSTED: {"dmg": 0.72, "ap": 0.0, "speed": 0.90, "range": 0.85, "scatter": 1.25,
		"note": "便宜量大，但枪会飘、打不穿甲"},
	WeaponDefs.AmmoTier.NORMAL: {"dmg": 1.00, "ap": 0.0, "note": "标准弹，什么都打不动但也不亏"},
	WeaponDefs.AmmoTier.PIERCING2: {"dmg": 0.94, "ap": 1.0, "note": "能开一级甲"},
	WeaponDefs.AmmoTier.PIERCING3: {"dmg": 0.92, "ap": 2.0, "note": "能开二级甲"},
	WeaponDefs.AmmoTier.PIERCING4: {"dmg": 0.88, "ap": 3.0, "note": "能开三级甲"},
	WeaponDefs.AmmoTier.PIERCING5: {"dmg": 0.82, "ap": 4.0, "note": "能开四级甲"},
	WeaponDefs.AmmoTier.PIERCING6: {"dmg": 0.76, "ap": 6.0, "pen": 1.0, "note": "能开五级甲，还能穿一个目标"},
	WeaponDefs.AmmoTier.BREAK: {"dmg": 0.90, "ap": 1.0, "brk": 3.0, "note": "打不穿但很快把甲打废"},
	WeaponDefs.AmmoTier.BURN: {"dmg": 0.85, "elem": WeaponDefs.Element.FIRE, "er": 0.50, "ep": 0.35,
		"note": "点燃目标，持续掉血"},
	WeaponDefs.AmmoTier.DUMDUM: {"dmg": 1.35, "ap": 0.0, "bleed": 0.35, "note": "对无甲目标伤害极高，见甲就废"},
	WeaponDefs.AmmoTier.ELECTRIC: {"dmg": 0.80, "elem": WeaponDefs.Element.ELECTRICITY, "er": 0.60,
		"ep": 0.30, "buff": 0.35, "note": "感电，打断目标动作"},
	WeaponDefs.AmmoTier.POISON: {"dmg": 0.78, "elem": WeaponDefs.Element.POISON, "er": 0.60,
		"ep": 0.30, "buff": 0.40, "note": "中毒，持续掉血"},
	WeaponDefs.AmmoTier.SPACE: {"dmg": 0.90, "elem": WeaponDefs.Element.SPACE, "er": 0.70, "ep": 0.25,
		"pen": 2.0, "note": "空间伤害，能连穿两个目标"},
}

## 各口径出哪些弹种。
const CALIBER_TIERS := {
	"ar": [WeaponDefs.AmmoTier.RUSTED, WeaponDefs.AmmoTier.NORMAL, WeaponDefs.AmmoTier.PIERCING2,
		WeaponDefs.AmmoTier.PIERCING3, WeaponDefs.AmmoTier.PIERCING4, WeaponDefs.AmmoTier.PIERCING5,
		WeaponDefs.AmmoTier.PIERCING6, WeaponDefs.AmmoTier.BREAK, WeaponDefs.AmmoTier.BURN,
		WeaponDefs.AmmoTier.DUMDUM, WeaponDefs.AmmoTier.ELECTRIC, WeaponDefs.AmmoTier.POISON,
		WeaponDefs.AmmoTier.SPACE],
	"br": [WeaponDefs.AmmoTier.RUSTED, WeaponDefs.AmmoTier.NORMAL, WeaponDefs.AmmoTier.PIERCING2,
		WeaponDefs.AmmoTier.PIERCING3, WeaponDefs.AmmoTier.PIERCING4, WeaponDefs.AmmoTier.PIERCING5,
		WeaponDefs.AmmoTier.PIERCING6, WeaponDefs.AmmoTier.BREAK, WeaponDefs.AmmoTier.BURN,
		WeaponDefs.AmmoTier.DUMDUM, WeaponDefs.AmmoTier.ELECTRIC, WeaponDefs.AmmoTier.POISON,
		WeaponDefs.AmmoTier.SPACE],
	"smg": [WeaponDefs.AmmoTier.RUSTED, WeaponDefs.AmmoTier.NORMAL, WeaponDefs.AmmoTier.PIERCING2,
		WeaponDefs.AmmoTier.PIERCING3, WeaponDefs.AmmoTier.PIERCING4, WeaponDefs.AmmoTier.PIERCING5,
		WeaponDefs.AmmoTier.PIERCING6, WeaponDefs.AmmoTier.BREAK, WeaponDefs.AmmoTier.BURN,
		WeaponDefs.AmmoTier.DUMDUM, WeaponDefs.AmmoTier.ELECTRIC, WeaponDefs.AmmoTier.POISON,
		WeaponDefs.AmmoTier.SPACE],
	"pst": [WeaponDefs.AmmoTier.RUSTED, WeaponDefs.AmmoTier.NORMAL, WeaponDefs.AmmoTier.PIERCING2,
		WeaponDefs.AmmoTier.PIERCING3, WeaponDefs.AmmoTier.PIERCING4, WeaponDefs.AmmoTier.BREAK,
		WeaponDefs.AmmoTier.BURN, WeaponDefs.AmmoTier.DUMDUM, WeaponDefs.AmmoTier.ELECTRIC,
		WeaponDefs.AmmoTier.POISON],
	"mag": [WeaponDefs.AmmoTier.NORMAL, WeaponDefs.AmmoTier.PIERCING2, WeaponDefs.AmmoTier.PIERCING3,
		WeaponDefs.AmmoTier.PIERCING4, WeaponDefs.AmmoTier.PIERCING5, WeaponDefs.AmmoTier.PIERCING6,
		WeaponDefs.AmmoTier.BREAK, WeaponDefs.AmmoTier.BURN, WeaponDefs.AmmoTier.DUMDUM,
		WeaponDefs.AmmoTier.ELECTRIC, WeaponDefs.AmmoTier.POISON, WeaponDefs.AmmoTier.SPACE],
	"snp": [WeaponDefs.AmmoTier.RUSTED, WeaponDefs.AmmoTier.NORMAL, WeaponDefs.AmmoTier.PIERCING3,
		WeaponDefs.AmmoTier.PIERCING5, WeaponDefs.AmmoTier.PIERCING6, WeaponDefs.AmmoTier.BREAK,
		WeaponDefs.AmmoTier.BURN, WeaponDefs.AmmoTier.DUMDUM, WeaponDefs.AmmoTier.ELECTRIC,
		WeaponDefs.AmmoTier.SPACE],
	"sht": [WeaponDefs.AmmoTier.RUSTED, WeaponDefs.AmmoTier.NORMAL, WeaponDefs.AmmoTier.PIERCING2,
		WeaponDefs.AmmoTier.PIERCING3, WeaponDefs.AmmoTier.BREAK, WeaponDefs.AmmoTier.BURN,
		WeaponDefs.AmmoTier.DUMDUM, WeaponDefs.AmmoTier.ELECTRIC, WeaponDefs.AmmoTier.POISON],
	"arr": [WeaponDefs.AmmoTier.NORMAL, WeaponDefs.AmmoTier.PIERCING2, WeaponDefs.AmmoTier.PIERCING4,
		WeaponDefs.AmmoTier.BURN, WeaponDefs.AmmoTier.POISON],
}


func _gen_ammo() -> void:
	for cid in CALIBER_TIERS:
		var cal := _calibers[cid] as CaliberData
		var idname := cal.short_name
		for tier in CALIBER_TIERS[cid]:
			var spec: Dictionary = TIER_SPEC[tier]
			var a := AmmoData.new()
			a.id = "%s_%d" % [cid, int(tier)]
			a.caliber = cal
			a.tier = tier as WeaponDefs.AmmoTier
			a.display_name = "%s-%s" % [idname, WeaponDefs.ammo_tier_name(a.tier)]
			a.description = spec.get("note", "")
			a.damage_multiplier = float(spec.get("dmg", 1.0))
			a.bullet_speed_multiplier = float(spec.get("speed", 1.0))
			a.range_multiplier = float(spec.get("range", 1.0))
			a.scatter_multiplier = float(spec.get("scatter", 1.0))
			a.armor_piercing = float(spec.get("ap", 0.0))
			a.armor_break = float(spec.get("brk", 0.0))
			a.penetrate = float(spec.get("pen", 0.0))
			a.element = int(spec.get("elem", WeaponDefs.Element.NONE)) as WeaponDefs.Element
			a.element_ratio = float(spec.get("er", 0.0))
			a.element_power = float(spec.get("ep", 0.0))
			a.bleed_chance = float(spec.get("bleed", 0.0))
			a.buff_chance = float(spec.get("buff", 0.0))
			a.bullet_color = a.trail_color()
			_save(a, "%s/%s.tres" % [DIR_AMMO, a.id])
			_counts["ammo"] += 1
	# 火箭弹 / 榴弹 / 燃料 / 投掷物：自成一套
	_add_explosive_ammo("rkt", "rkt_he", WeaponDefs.AmmoTier.HE, "火箭-高爆弹", 240.0, 6.0, 0.0)
	_add_explosive_ammo("gl", "gl_he", WeaponDefs.AmmoTier.HE, "榴弹-高爆弹", 150.0, 4.2, 0.0)
	_add_explosive_ammo("gl", "gl_smoke", WeaponDefs.AmmoTier.SMOKE, "榴弹-烟雾弹", 0.0, 0.0, 2.0)
	_add_explosive_ammo("flame", "flame_fuel", WeaponDefs.AmmoTier.BURN, "燃料-燃烧剂", 0.0, 0.0, 0.0)
	_add_explosive_ammo("thr", "thr_he", WeaponDefs.AmmoTier.HE, "手雷", 180.0, 6.0, 2.5)
	_add_explosive_ammo("thr", "thr_smoke", WeaponDefs.AmmoTier.SMOKE, "烟雾弹", 0.0, 0.0, 2.0)
	_add_explosive_ammo("thr", "thr_gas", WeaponDefs.AmmoTier.GAS, "毒雾弹", 0.0, 0.0, 2.0)
	_add_explosive_ammo("thr", "thr_dynamite", WeaponDefs.AmmoTier.HE, "管状炸弹", 260.0, 7.0, 3.5)


func _add_explosive_ammo(cid: String, aid: String, tier: int, name: String,
		boom: float, radius: float, fuse: float) -> void:
	var cal := _calibers[cid] as CaliberData
	var a := AmmoData.new()
	a.id = aid
	a.caliber = cal
	a.tier = tier as WeaponDefs.AmmoTier
	a.display_name = name
	a.damage_multiplier = 1.0 if boom > 0.0 else 0.05
	if tier == WeaponDefs.AmmoTier.SMOKE:
		a.description = "落地后放出一片烟雾，挡视线也挡 AI 的索敌"
	elif tier == WeaponDefs.AmmoTier.GAS:
		a.description = "落地后放出毒雾，站在里面持续掉血"
		a.element = WeaponDefs.Element.POISON
		a.element_ratio = 1.0
		a.element_power = 0.5
	elif tier == WeaponDefs.AmmoTier.BURN:
		a.description = "持续喷射的燃烧剂，点燃范围内的目标"
		a.element = WeaponDefs.Element.FIRE
		a.element_ratio = 1.0
		a.element_power = 0.4
	else:
		a.description = "碰上就炸，范围内全体吃伤害"
	a.modifiers = [
		StatMod.new(&"explosion_damage", ADD, boom),
		StatMod.new(&"explosion_range", ADD, radius),
		StatMod.new(&"fuse_time", ADD, fuse),
	]
	a.bullet_color = a.trail_color()
	_save(a, "%s/%s.tres" % [DIR_AMMO, a.id])
	_counts["ammo"] += 1


# ================================================================ 配件

func _gen_attachments() -> void:
	_gen_muzzles()
	_gen_grips()
	_gen_scopes()
	_gen_stocks()
	_gen_magazines()
	_gen_tactical()
	_gen_special()


func _acc(id: String, name: String, desc: String, slot: int, mesh_name: String,
		mods: Array[StatMod], types: Array[int] = [], tag := "", fire_mode := -1) -> void:
	var a := AttachmentData.new()
	a.id = id
	a.display_name = name
	a.description = desc
	a.slot = slot as WeaponDefs.SlotType
	a.mesh = _mesh(mesh_name)
	a.modifiers = mods
	_override_attachment_mods(id, a)
	a.gun_types = types
	a.require_tag = tag
	a.grants_fire_mode = fire_mode
	_save(a, "%s/%s.tres" % [DIR_ACC, id])
	_counts["attachment"] += 1


func _gen_muzzles() -> void:
	var MUZZLE := WeaponDefs.SlotType.MUZZLE
	var AR_LMG := [WeaponDefs.GunType.AR, WeaponDefs.GunType.LMG] as Array[int]
	var SMG := [WeaponDefs.GunType.SMG] as Array[int]
	var SHT := [WeaponDefs.GunType.SHOTGUN] as Array[int]
	var SNP := [WeaponDefs.GunType.BOLT_SNIPER, WeaponDefs.GunType.DMR] as Array[int]
	var PST := [WeaponDefs.GunType.PISTOL, WeaponDefs.GunType.MAGNUM] as Array[int]
	# REC = 制退器（减后坐），SCA = 散布，DAM = 增伤，DIS = 延长枪管，SIL = 消音
	_acc("muzzle_ar_rec_1", "步枪制退器-均衡A", "压一点垂直后坐，代价是枪口更跳横向", MUZZLE,
		"Muzzle_AR_REC_1", [StatMod.new(&"recoil_v", MUL, 0.86), StatMod.new(&"recoil_h", ADD, 0.08)], AR_LMG)
	_acc("muzzle_ar_rec_2", "步枪制退器-均衡B", "垂直后坐压得更多，横向也更多", MUZZLE,
		"Muzzle_AR_REC_2", [StatMod.new(&"recoil_v", MUL, 0.78), StatMod.new(&"recoil_h", ADD, 0.14)], AR_LMG)
	_acc("muzzle_ar_rec_3", "步枪垂直制退器", "专治枪口上跳，横向后坐略微变差", MUZZLE,
		"Muzzle_AR_REC_3", [StatMod.new(&"recoil_v", MUL, 0.70), StatMod.new(&"recoil_h", MUL, 1.12)], AR_LMG)
	_acc("muzzle_ar_rec_4", "步枪水平制退器", "专治左右乱抖，垂直后坐略微变差", MUZZLE,
		"Muzzle_AR_REC_4", [StatMod.new(&"recoil_h", MUL, 0.68), StatMod.new(&"recoil_v", MUL, 1.08)], AR_LMG)
	_acc("muzzle_ar_sca_1", "步枪制退器-散布", "散布收紧一点，后坐控制也顺手补一点", MUZZLE,
		"Muzzle_AR_SCA_1", [StatMod.new(&"scatter_factor", MUL, 0.88), StatMod.new(&"recoil_control", ADD, 0.05)], AR_LMG)
	_acc("muzzle_ar_sca_2", "步枪螺旋制退器", "散布收得很紧，但枪会往上顶", MUZZLE,
		"Muzzle_AR_SCA_2", [StatMod.new(&"scatter_factor", MUL, 0.80), StatMod.new(&"recoil_v", MUL, 1.14)], AR_LMG)
	_acc("muzzle_ar_dam_1", "步枪增伤枪口", "伤害更高，后坐和散布一起变差", MUZZLE,
		"Muzzle_AR_DAM_1", [StatMod.new(&"damage", MUL, 1.09), StatMod.new(&"recoil_v", MUL, 1.12),
			StatMod.new(&"scatter_factor", MUL, 1.06)], AR_LMG)
	_acc("muzzle_ar_dis_1", "步枪延长枪口", "射程和弹速都上去了，转身变笨", MUZZLE,
		"Muzzle_AR_DIS_1", [StatMod.new(&"bullet_distance", MUL, 1.16), StatMod.new(&"bullet_speed", MUL, 1.08),
			StatMod.new(&"move_speed_multiplier", MUL, 0.96)], AR_LMG)
	_acc("muzzle_ar_sil_1", "步枪消音器", "枪声压到很低，稍微收一点散布，也稍微沉一点", MUZZLE,
		"Muzzle_AR_SIL_1", [StatMod.new(&"sound_range", MUL, 0.40), StatMod.new(&"scatter_factor", MUL, 0.95),
			StatMod.new(&"move_speed_multiplier", MUL, 0.97), StatMod.new(&"bullet_distance", MUL, 1.05)], AR_LMG)

	_acc("muzzle_smg_rec_1", "冲锋枪制退器-均衡A", "", MUZZLE, "Muzzle_SMG_REC_1",
		[StatMod.new(&"recoil_v", MUL, 0.86), StatMod.new(&"recoil_h", ADD, 0.06)], SMG)
	_acc("muzzle_smg_rec_2", "冲锋枪制退器-均衡B", "", MUZZLE, "Muzzle_SMG_REC_2",
		[StatMod.new(&"recoil_v", MUL, 0.78), StatMod.new(&"recoil_h", ADD, 0.12)], SMG)
	_acc("muzzle_smg_rec_3", "冲锋枪垂直制退器", "", MUZZLE, "Muzzle_SMG_REC_3",
		[StatMod.new(&"recoil_v", MUL, 0.70), StatMod.new(&"recoil_h", MUL, 1.10)], SMG)
	_acc("muzzle_smg_rec_4", "冲锋枪水平制退器", "", MUZZLE, "Muzzle_SMG_REC_4",
		[StatMod.new(&"recoil_h", MUL, 0.68), StatMod.new(&"recoil_v", MUL, 1.07)], SMG)
	_acc("muzzle_smg_dam_1", "冲锋枪增伤枪口", "", MUZZLE, "Muzzle_SMG_DAM_1",
		[StatMod.new(&"damage", MUL, 1.10), StatMod.new(&"recoil_v", MUL, 1.10)], SMG)
	_acc("muzzle_smg_sil_1", "冲锋枪消音器", "", MUZZLE, "Muzzle_SMG_SIL_1",
		[StatMod.new(&"sound_range", MUL, 0.38), StatMod.new(&"scatter_factor", MUL, 0.94),
			StatMod.new(&"move_speed_multiplier", MUL, 0.97)], SMG)

	_acc("muzzle_sht_rec_1", "霰弹枪制退器-均衡A", "", MUZZLE, "Muzzle_SHT_REC_1",
		[StatMod.new(&"recoil_v", MUL, 0.84), StatMod.new(&"recoil_h", MUL, 0.92)], SHT)
	_acc("muzzle_sht_sca_3", "霰弹枪集束器", "弹丸扇形收窄，远处也能吃到几颗", MUZZLE, "Muzzle_SHT_SCA_3",
		[StatMod.new(&"shot_angle", MUL, 0.72), StatMod.new(&"bullet_distance", MUL, 1.18)], SHT)
	_acc("muzzle_sht_dam_1", "霰弹枪增伤枪口", "", MUZZLE, "Muzzle_SHT_DAM_1",
		[StatMod.new(&"damage", MUL, 1.12), StatMod.new(&"recoil_v", MUL, 1.14)], SHT)
	_acc("muzzle_sht_sil_1", "霰弹枪重型消音器", "", MUZZLE, "Muzzle_SHT_SIL_1",
		[StatMod.new(&"sound_range", MUL, 0.35), StatMod.new(&"shot_angle", MUL, 0.90),
			StatMod.new(&"move_speed_multiplier", MUL, 0.94)], SHT)

	_acc("muzzle_snp_rec_1", "狙击枪制退器-均衡A", "", MUZZLE, "Muzzle_SNP_REC_1",
		[StatMod.new(&"recoil_v", MUL, 0.82), StatMod.new(&"recoil_h", ADD, 0.06)], SNP)
	_acc("muzzle_snp_rec_3", "狙击枪水平制退器", "", MUZZLE, "Muzzle_SNP_REC_3",
		[StatMod.new(&"recoil_h", MUL, 0.66), StatMod.new(&"recoil_v", MUL, 1.05)], SNP)
	_acc("muzzle_snp_sca_1", "狙击枪制退器-散布", "", MUZZLE, "Muzzle_SNP_SCA_1",
		[StatMod.new(&"scatter_factor_ads", MUL, 0.80), StatMod.new(&"scatter_ads", MUL, 0.85)], SNP)
	_acc("muzzle_snp_sca_2", "狙击枪制退器-机动", "保住机动性，散布也收一点", MUZZLE, "Muzzle_SNP_SCA_2",
		[StatMod.new(&"move_speed_multiplier", MUL, 1.05), StatMod.new(&"scatter_factor", MUL, 0.92)], SNP)
	_acc("muzzle_snp_dam_1", "狙击枪增伤枪口", "", MUZZLE, "Muzzle_SNP_DAM_1",
		[StatMod.new(&"damage", MUL, 1.12), StatMod.new(&"recoil_v", MUL, 1.15)], SNP)
	_acc("muzzle_snp_dis_1", "狙击枪延长枪口", "", MUZZLE, "Muzzle_SNP_DIS_1",
		[StatMod.new(&"bullet_distance", MUL, 1.18), StatMod.new(&"bullet_speed", MUL, 1.10),
			StatMod.new(&"move_speed_multiplier", MUL, 0.95)], SNP)
	_acc("muzzle_snp_sil_1", "狙击枪消音器", "", MUZZLE, "Muzzle_SNP_SIL_1",
		[StatMod.new(&"sound_range", MUL, 0.30), StatMod.new(&"scatter_factor_ads", MUL, 0.92)], SNP)

	_acc("muzzle_pst_rec_1", "手枪制退器-均衡A", "", MUZZLE, "Muzzle_PST_REC_1",
		[StatMod.new(&"recoil_v", MUL, 0.85), StatMod.new(&"recoil_h", ADD, 0.05)], PST)
	_acc("muzzle_pst_rec_2", "手枪制退器-均衡B", "", MUZZLE, "Muzzle_PST_REC_2",
		[StatMod.new(&"recoil_v", MUL, 0.76), StatMod.new(&"recoil_h", ADD, 0.10)], PST)
	_acc("muzzle_pst_sca_1", "手枪制退器-散布", "", MUZZLE, "Muzzle_PST_SCA_1",
		[StatMod.new(&"scatter_factor", MUL, 0.86)], PST)
	_acc("muzzle_pst_dam_1", "手枪增伤枪口", "", MUZZLE, "Muzzle_PST_DAM_1",
		[StatMod.new(&"damage", MUL, 1.12), StatMod.new(&"recoil_v", MUL, 1.12)], PST)
	_acc("muzzle_pst_dis_1", "手枪延长枪口", "", MUZZLE, "Muzzle_PST_DIS_1",
		[StatMod.new(&"bullet_distance", MUL, 1.15), StatMod.new(&"bullet_speed", MUL, 1.08)], PST)
	_acc("muzzle_pst_sil_1", "手枪消音器", "", MUZZLE, "Muzzle_PST_SIL_1",
		[StatMod.new(&"sound_range", MUL, 0.32), StatMod.new(&"scatter_factor", MUL, 0.94)], PST)


func _gen_grips() -> void:
	var GRIP := WeaponDefs.SlotType.GRIP
	# 握把在鸭科夫里是"通用件"，所有能装握把的枪都能用
	_acc("grip_all_rec_1", "垂直握把I", "压垂直后坐，最朴素的稳枪件", GRIP, "Acc_Grip_ALL_REC_1",
		[StatMod.new(&"recoil_v", MUL, 0.86), StatMod.new(&"ads_time", ADD, 0.02)])
	_acc("grip_all_rec_2", "水平握把I", "压水平后坐", GRIP, "Acc_Grip_ALL_REC_2",
		[StatMod.new(&"recoil_h", MUL, 0.80), StatMod.new(&"ads_time", ADD, 0.02)])
	_acc("grip_all_rec_3", "平衡握把", "垂直水平一起压一点", GRIP, "Acc_Grip_ALL_REC_3",
		[StatMod.new(&"recoil_v", MUL, 0.90), StatMod.new(&"recoil_h", MUL, 0.90)])
	_acc("grip_all_rec_4", "垂直握把II", "垂直后坐压得更狠，转向变慢", GRIP, "Acc_Grip_ALL_REC_4",
		[StatMod.new(&"recoil_v", MUL, 0.76), StatMod.new(&"aim_turn_speed", MUL, 0.94)])
	_acc("grip_all_rec_5", "水平握把II", "水平后坐压得更狠，转向变慢", GRIP, "Acc_Grip_ALL_REC_5",
		[StatMod.new(&"recoil_h", MUL, 0.70), StatMod.new(&"aim_turn_speed", MUL, 0.94)])
	_acc("grip_all_sca_1", "腰射握把I", "腰射散布收紧", GRIP, "Acc_Grip_ALL_SCA_1",
		[StatMod.new(&"scatter_hip", MUL, 0.86), StatMod.new(&"move_scatter", MUL, 0.90)])
	_acc("grip_all_sca_2", "腰射握把II", "腰射散布收得更紧，机动性掉一点", GRIP, "Acc_Grip_ALL_SCA_2",
		[StatMod.new(&"scatter_hip", MUL, 0.74), StatMod.new(&"move_speed_multiplier", MUL, 0.98)])
	_acc("grip_all_sca_3", "突击握把", "散布和后坐一起收，最贵的通用握把", GRIP, "Acc_Grip_ALL_SCA_3",
		[StatMod.new(&"scatter_factor", MUL, 0.88), StatMod.new(&"recoil_v", MUL, 0.92),
			StatMod.new(&"recoil_h", MUL, 0.92), StatMod.new(&"move_speed_multiplier", MUL, 0.97)])
	_acc("grip_all_ads_1", "快速握把A", "举枪更快", GRIP, "Acc_Grip_ALL_ADS_1",
		[StatMod.new(&"ads_time", MUL, 0.82), StatMod.new(&"move_speed_multiplier", MUL, 1.02)])
	_acc("grip_all_ads_2", "快速握把B", "举枪更快，后坐稍差", GRIP, "Acc_Grip_ALL_ADS_2",
		[StatMod.new(&"ads_time", MUL, 0.72), StatMod.new(&"recoil_v", MUL, 1.06)])


func _gen_scopes() -> void:
	var SCOPE := WeaponDefs.SlotType.SCOPE
	# 倍率越高越准、看得越远，但举枪越慢、跑得越慢
	_acc("scope_reddot", "红点瞄具", "最小的一档，几乎不影响举枪", SCOPE, "Scope_All_RedDot_1",
		[StatMod.new(&"scatter_ads", ADD, -0.18), StatMod.new(&"ads_time", ADD, 0.02),
			StatMod.new(&"ads_aim_distance", MUL, 1.10)])
	_acc("scope_holo", "全息瞄具", "视野开阔，瞄准散布收得更多", SCOPE, "Scope_All_Holo_1",
		[StatMod.new(&"scatter_ads", ADD, -0.25), StatMod.new(&"ads_time", ADD, 0.04),
			StatMod.new(&"ads_aim_distance", MUL, 1.18)])
	_acc("scope_long", "快速瞄具", "举枪最快的一档", SCOPE, "Scope_All_Long_1",
		[StatMod.new(&"ads_time", MUL, 0.70), StatMod.new(&"scatter_ads", ADD, -0.10)])
	_acc("scope_digit", "数字瞄具", "带一点点暴击补正", SCOPE, "Scope_All_Digit_1",
		[StatMod.new(&"scatter_ads", ADD, -0.35), StatMod.new(&"ads_time", ADD, 0.06),
			StatMod.new(&"crit_rate", ADD, 0.03), StatMod.new(&"ads_aim_distance", MUL, 1.25)])
	_acc("scope_2x", "2倍镜", "", SCOPE, "Scope_All_2X_1",
		[StatMod.new(&"scatter_ads", ADD, -0.35), StatMod.new(&"ads_time", ADD, 0.08),
			StatMod.new(&"ads_aim_distance", MUL, 1.32)])
	_acc("scope_4x", "4倍镜", "", SCOPE, "Scope_AR_4X_1",
		[StatMod.new(&"scatter_ads", ADD, -0.50), StatMod.new(&"ads_time", ADD, 0.14),
			StatMod.new(&"ads_aim_distance", MUL, 1.62), StatMod.new(&"move_speed_multiplier", MUL, 0.96)])
	_acc("scope_8x", "8倍镜", "只适合远距离蹲点", SCOPE, "Scope_SNP_8X_1",
		[StatMod.new(&"scatter_ads", ADD, -0.70), StatMod.new(&"ads_time", ADD, 0.22),
			StatMod.new(&"ads_aim_distance", MUL, 2.10), StatMod.new(&"move_speed_multiplier", MUL, 0.92),
			StatMod.new(&"ads_move_multiplier", MUL, 0.85)])


func _gen_stocks() -> void:
	var STOCK := WeaponDefs.SlotType.STOCK
	var SNP := [WeaponDefs.GunType.BOLT_SNIPER, WeaponDefs.GunType.DMR] as Array[int]
	_acc("stock_all_rec_1", "平衡枪托I", "后坐控制 +10%", STOCK, "Stock_ALL_REC_1",
		[StatMod.new(&"recoil_control", ADD, 0.10), StatMod.new(&"recoil_v", MUL, 0.92)])
	_acc("stock_all_rec_2", "平衡枪托II", "后坐控制 +18%，人也更笨一点", STOCK, "Stock_ALL_REC_2",
		[StatMod.new(&"recoil_control", ADD, 0.18), StatMod.new(&"recoil_v", MUL, 0.84),
			StatMod.new(&"move_speed_multiplier", MUL, 0.97)])
	_acc("stock_all_sca_3", "腰射枪托I", "腰射散布收紧", STOCK, "Stock_ALL_SCA_3",
		[StatMod.new(&"scatter_hip", MUL, 0.88), StatMod.new(&"move_scatter", MUL, 0.88)])
	_acc("stock_all_sca_5", "腰射枪托II", "腰射散布收得很紧，机动性掉一点", STOCK, "Stock_ALL_SCA_5",
		[StatMod.new(&"scatter_hip", MUL, 0.76), StatMod.new(&"move_scatter", MUL, 0.76),
			StatMod.new(&"move_speed_multiplier", MUL, 0.97)])
	_acc("stock_all_mov_1", "快速枪托", "跑得快、转得快", STOCK, "Stock_ALL_MOV_1",
		[StatMod.new(&"move_speed_multiplier", MUL, 1.06), StatMod.new(&"aim_turn_speed", MUL, 1.12),
			StatMod.new(&"recoil_v", MUL, 1.06)])
	_acc("stock_all_rel_1", "轻型枪托", "轻，举枪和转向都快", STOCK, "Stock_ALL_REL_1",
		[StatMod.new(&"ads_time", MUL, 0.86), StatMod.new(&"move_speed_multiplier", MUL, 1.03)])
	_acc("stock_snp_sca_4", "狙击枪控制枪托", "专给狙击枪用的重托", STOCK, "Stock_SNP_SCA_4",
		[StatMod.new(&"recoil_control", ADD, 0.22), StatMod.new(&"scatter_factor_ads", MUL, 0.82),
			StatMod.new(&"move_speed_multiplier", MUL, 0.95)], SNP)


func _gen_magazines() -> void:
	var MAG := WeaponDefs.SlotType.MAGAZINE
	var AR_LMG := [WeaponDefs.GunType.AR, WeaponDefs.GunType.LMG] as Array[int]
	var SMG := [WeaponDefs.GunType.SMG] as Array[int]
	var SHT := [WeaponDefs.GunType.SHOTGUN] as Array[int]
	var SNP := [WeaponDefs.GunType.BOLT_SNIPER, WeaponDefs.GunType.DMR] as Array[int]
	var PST := [WeaponDefs.GunType.PISTOL, WeaponDefs.GunType.MAGNUM] as Array[int]
	# 扩容 = 容量换换弹速度和机动；快速弹匣 = 换弹换容量
	_acc("magazine_ar_cap_1", "步枪扩容弹匣I", "+10 发，换弹慢一点", MAG, "",
		[StatMod.new(&"capacity", ADD, 10.0), StatMod.new(&"reload_time", ADD, 0.20),
			StatMod.new(&"move_speed_multiplier", MUL, 0.99)], AR_LMG)
	_acc("magazine_ar_cap_2", "步枪扩容弹匣II", "+20 发，明显变沉", MAG, "",
		[StatMod.new(&"capacity", ADD, 20.0), StatMod.new(&"reload_time", ADD, 0.40),
			StatMod.new(&"move_speed_multiplier", MUL, 0.97)], AR_LMG)
	_acc("magazine_ar_ads_1", "步枪快速弹匣I", "换弹快 20%，容量 -5", MAG, "",
		[StatMod.new(&"reload_time", MUL, 0.80), StatMod.new(&"capacity", ADD, -5.0)], AR_LMG)
	_acc("magazine_ar_ads_2", "步枪快速弹匣II", "换弹快 32%，容量 -8", MAG, "",
		[StatMod.new(&"reload_time", MUL, 0.68), StatMod.new(&"capacity", ADD, -8.0)], AR_LMG)
	_acc("magazine_smg_cap_1", "冲锋枪扩容弹匣I", "+12 发", MAG, "",
		[StatMod.new(&"capacity", ADD, 12.0), StatMod.new(&"reload_time", ADD, 0.15)], SMG)
	_acc("magazine_smg_cap_2", "冲锋枪扩容弹匣II", "+24 发", MAG, "",
		[StatMod.new(&"capacity", ADD, 24.0), StatMod.new(&"reload_time", ADD, 0.30),
			StatMod.new(&"move_speed_multiplier", MUL, 0.98)], SMG)
	_acc("magazine_smg_ads_1", "冲锋枪快速弹匣", "换弹快 22%，容量 -4", MAG, "",
		[StatMod.new(&"reload_time", MUL, 0.78), StatMod.new(&"capacity", ADD, -4.0)], SMG)
	_acc("magazine_sht_cap_1", "霰弹枪扩容弹匣I", "+2 发", MAG, "",
		[StatMod.new(&"capacity", ADD, 2.0), StatMod.new(&"reload_time", ADD, 0.15)], SHT)
	_acc("magazine_sht_cap_2", "霰弹枪扩容弹匣II", "+4 发", MAG, "",
		[StatMod.new(&"capacity", ADD, 4.0), StatMod.new(&"reload_time", ADD, 0.30)], SHT)
	_acc("magazine_snp_cap_1", "狙击枪扩容弹匣I", "+3 发", MAG, "",
		[StatMod.new(&"capacity", ADD, 3.0), StatMod.new(&"reload_time", ADD, 0.20)], SNP)
	_acc("magazine_snp_ads_1", "狙击枪快速弹匣I", "换弹快 20%，容量 -1", MAG, "",
		[StatMod.new(&"reload_time", MUL, 0.80), StatMod.new(&"capacity", ADD, -1.0)], SNP)
	_acc("magazine_pst_cap_1", "手枪扩容弹匣I", "+6 发", MAG, "",
		[StatMod.new(&"capacity", ADD, 6.0), StatMod.new(&"reload_time", ADD, 0.12)], PST)
	_acc("magazine_pst_ads_1", "手枪快速弹匣I", "换弹快 22%，容量 -2", MAG, "",
		[StatMod.new(&"reload_time", MUL, 0.78), StatMod.new(&"capacity", ADD, -2.0)], PST)


func _gen_tactical() -> void:
	var TEC := WeaponDefs.SlotType.TACTICAL
	# 激光：鸭科夫里是 Tag_TecEquip，装在枪身侧面
	_acc("tec_laser_sca_1", "激光-基础", "腰射散布 -0.6°", TEC, "",
		[StatMod.new(&"scatter_hip", ADD, -0.60), StatMod.new(&"move_scatter", MUL, 0.92)])
	_acc("tec_laser_sca_2", "激光-校准", "散布系数 -12%", TEC, "",
		[StatMod.new(&"scatter_factor", MUL, 0.88), StatMod.new(&"scatter_hip", ADD, -0.30)])
	_acc("tec_laser_ads_1", "激光-机动", "跑动中开枪更准", TEC, "",
		[StatMod.new(&"move_scatter", MUL, 0.62), StatMod.new(&"move_speed_multiplier", MUL, 1.02)])
	_acc("tec_laser_ads_2", "激光-快反", "举枪快，瞄准散布也收", TEC, "",
		[StatMod.new(&"ads_time", MUL, 0.82), StatMod.new(&"scatter_ads", ADD, -0.20)])
	_acc("tec_laser_cit_1", "激光-暴击", "暴击率 +6%", TEC, "",
		[StatMod.new(&"crit_rate", ADD, 0.06)])


func _gen_special() -> void:
	var SPECIAL := WeaponDefs.SlotType.SPECIAL
	var AUTO := WeaponDefs.FireMode.AUTO
	var SEMI := WeaponDefs.FireMode.SEMI
	# 武器专属模组：靠 require_tag 限定只能装在某把枪上
	_acc("special_m14_auto", "M14 全自动模组", "把 M14 改成全自动，后坐和散布一起起飞", SPECIAL, "",
		[StatMod.new(&"rpm", MUL, 2.10), StatMod.new(&"recoil_v", MUL, 1.35),
			StatMod.new(&"scatter_factor", MUL, 1.20)], [], "m14", AUTO)
	_acc("special_sks_precision", "SKS-45 精确模组", "散布收得很紧，伤害也高一点", SPECIAL, "",
		[StatMod.new(&"scatter_factor", MUL, 0.70), StatMod.new(&"damage", MUL, 1.10),
			StatMod.new(&"rpm", MUL, 0.85)], [], "sks")
	_acc("special_rpd_firerate", "RPD 射速模组", "射速上去了，后坐也上去了", SPECIAL, "",
		[StatMod.new(&"rpm", MUL, 1.35), StatMod.new(&"recoil_v", MUL, 1.25)], [], "rpd", AUTO)
	_acc("special_aug_semi", "StG 77 半自动模组", "改成半自动，换来精度", SPECIAL, "",
		[StatMod.new(&"scatter_factor", MUL, 0.72), StatMod.new(&"damage", MUL, 1.08),
			StatMod.new(&"rpm", MUL, 0.55)], [], "aug", SEMI)
	_acc("special_bizon_shotgun", "Bizon-2 霰弹化模组", "一次打出 6 颗弹丸，射程大幅缩水", SPECIAL, "",
		[StatMod.new(&"pellets", ADD, 5.0), StatMod.new(&"shot_angle", ADD, 5.0),
			StatMod.new(&"damage", MUL, 0.62), StatMod.new(&"bullet_distance", MUL, 0.55)], [], "bizon")
	_acc("special_mosin_precision", "Mosin 精确模组", "栓动间隔更短，散布更紧", SPECIAL, "",
		[StatMod.new(&"rpm", MUL, 1.25), StatMod.new(&"scatter_factor_ads", MUL, 0.80)], [], "mosin")
	_acc("special_m700_stabilizer", "M700 稳定模组", "后坐控制 +25%", SPECIAL, "",
		[StatMod.new(&"recoil_control", ADD, 0.25), StatMod.new(&"scatter_ads", MUL, 0.80)], [], "m700")


# ================================================================ 武器

## 各类枪的模板。每把枪只写和模板不一样的部分。
## 数值按"鸭科夫手感"配：高射速靠散布惩罚，霰弹靠弹丸数，狙击靠射程和衰减。
const ARCHETYPES := {
	WeaponDefs.GunType.SMG: {
		"damage": 17.0, "rpm": 850.0, "capacity": 25.0, "reload_time": 1.8,
		"bullet_speed": 75.0, "bullet_distance": 32.0, "dmg_over_distance": 0.60, "bullet_life": 1.3,
		"scatter_hip": 1.6, "scatter_hip_max": 7.0, "scatter_hip_grow": 0.50, "scatter_hip_recover": 6.5,
		"scatter_ads": 0.9, "scatter_ads_max": 4.0, "scatter_ads_grow": 0.28, "scatter_ads_recover": 8.0,
		"move_scatter": 3.0, "recoil_v": 0.75, "recoil_h": 0.35, "crit_rate": 0.06,
		"crit_damage_factor": 2.0, "ads_time": 0.18, "ads_move_multiplier": 0.68,
		"move_speed_multiplier": 1.05, "sound_range": 38.0,
		"recoil_kick": 0.06, "recoil_pitch_degrees": 2.4, "camera_shake": 0.07,
		"muzzle_flash_time": 0.04, "muzzle_flash_scale": 0.85,
	},
	WeaponDefs.GunType.AR: {
		"damage": 26.0, "rpm": 700.0, "capacity": 30.0, "reload_time": 2.1,
		"bullet_speed": 90.0, "bullet_distance": 45.0, "dmg_over_distance": 0.65, "bullet_life": 1.6,
		"scatter_hip": 1.2, "scatter_hip_max": 6.5, "scatter_hip_grow": 0.55, "scatter_hip_recover": 6.0,
		"scatter_ads": 0.7, "scatter_ads_max": 3.2, "scatter_ads_grow": 0.30, "scatter_ads_recover": 8.0,
		"move_scatter": 3.5, "recoil_v": 1.0, "recoil_h": 0.45, "crit_rate": 0.08,
		"crit_damage_factor": 2.0, "ads_time": 0.22, "ads_move_multiplier": 0.62,
		"move_speed_multiplier": 1.0, "sound_range": 45.0,
		"recoil_kick": 0.09, "recoil_pitch_degrees": 3.5, "camera_shake": 0.09,
		"muzzle_flash_time": 0.05, "muzzle_flash_scale": 1.0,
	},
	WeaponDefs.GunType.LMG: {
		"damage": 28.0, "rpm": 620.0, "capacity": 60.0, "reload_time": 4.5,
		"bullet_speed": 88.0, "bullet_distance": 55.0, "dmg_over_distance": 0.72, "bullet_life": 1.9,
		"scatter_hip": 1.8, "scatter_hip_max": 9.0, "scatter_hip_grow": 0.60, "scatter_hip_recover": 5.0,
		"scatter_ads": 1.1, "scatter_ads_max": 5.0, "scatter_ads_grow": 0.38, "scatter_ads_recover": 7.0,
		"move_scatter": 4.5, "recoil_v": 1.1, "recoil_h": 0.50, "crit_rate": 0.07,
		"crit_damage_factor": 2.0, "ads_time": 0.32, "ads_move_multiplier": 0.50,
		"move_speed_multiplier": 0.92, "sound_range": 55.0,
		"recoil_kick": 0.11, "recoil_pitch_degrees": 4.0, "camera_shake": 0.12,
		"muzzle_flash_time": 0.06, "muzzle_flash_scale": 1.2,
	},
	WeaponDefs.GunType.DMR: {
		"damage": 42.0, "rpm": 330.0, "capacity": 20.0, "reload_time": 2.6,
		"bullet_speed": 95.0, "bullet_distance": 65.0, "dmg_over_distance": 0.72, "bullet_life": 2.0,
		"scatter_hip": 1.6, "scatter_hip_max": 5.5, "scatter_hip_grow": 0.80, "scatter_hip_recover": 5.5,
		"scatter_ads": 0.5, "scatter_ads_max": 2.2, "scatter_ads_grow": 0.35, "scatter_ads_recover": 8.0,
		"move_scatter": 4.0, "recoil_v": 1.5, "recoil_h": 0.50, "crit_rate": 0.12,
		"crit_damage_factor": 2.2, "ads_time": 0.30, "ads_move_multiplier": 0.55,
		"move_speed_multiplier": 0.96, "sound_range": 55.0,
		"recoil_kick": 0.14, "recoil_pitch_degrees": 5.0, "camera_shake": 0.14,
		"muzzle_flash_time": 0.07, "muzzle_flash_scale": 1.2,
	},
	WeaponDefs.GunType.BOLT_SNIPER: {
		"damage": 95.0, "rpm": 55.0, "capacity": 5.0, "reload_time": 3.2,
		"bullet_speed": 120.0, "bullet_distance": 90.0, "dmg_over_distance": 0.80, "bullet_life": 2.6,
		"scatter_hip": 4.0, "scatter_hip_max": 8.0, "scatter_hip_grow": 1.60, "scatter_hip_recover": 5.0,
		"scatter_ads": 0.25, "scatter_ads_max": 1.2, "scatter_ads_grow": 0.50, "scatter_ads_recover": 9.0,
		"move_scatter": 6.0, "recoil_v": 2.6, "recoil_h": 0.60, "crit_rate": 0.20,
		"crit_damage_factor": 2.6, "ads_time": 0.45, "ads_move_multiplier": 0.45,
		"move_speed_multiplier": 0.90, "sound_range": 85.0,
		"recoil_kick": 0.20, "recoil_pitch_degrees": 7.0, "camera_shake": 0.20,
		"muzzle_flash_time": 0.09, "muzzle_flash_scale": 1.6,
	},
	WeaponDefs.GunType.PISTOL: {
		"damage": 20.0, "rpm": 420.0, "capacity": 12.0, "reload_time": 1.5,
		"bullet_speed": 70.0, "bullet_distance": 26.0, "dmg_over_distance": 0.60, "bullet_life": 1.2,
		"scatter_hip": 1.8, "scatter_hip_max": 6.0, "scatter_hip_grow": 0.70, "scatter_hip_recover": 7.0,
		"scatter_ads": 1.0, "scatter_ads_max": 3.5, "scatter_ads_grow": 0.35, "scatter_ads_recover": 8.5,
		"move_scatter": 2.4, "recoil_v": 0.90, "recoil_h": 0.40, "crit_rate": 0.06,
		"crit_damage_factor": 2.0, "ads_time": 0.16, "ads_move_multiplier": 0.75,
		"move_speed_multiplier": 1.10, "sound_range": 32.0,
		"recoil_kick": 0.07, "recoil_pitch_degrees": 3.0, "camera_shake": 0.07,
		"muzzle_flash_time": 0.04, "muzzle_flash_scale": 0.7,
	},
	WeaponDefs.GunType.MAGNUM: {
		"damage": 58.0, "rpm": 240.0, "capacity": 7.0, "reload_time": 2.4,
		"bullet_speed": 95.0, "bullet_distance": 40.0, "dmg_over_distance": 0.70, "bullet_life": 1.6,
		"scatter_hip": 2.2, "scatter_hip_max": 7.0, "scatter_hip_grow": 1.20, "scatter_hip_recover": 6.0,
		"scatter_ads": 1.0, "scatter_ads_max": 3.0, "scatter_ads_grow": 0.60, "scatter_ads_recover": 8.0,
		"move_scatter": 3.0, "recoil_v": 2.0, "recoil_h": 0.70, "crit_rate": 0.10,
		"crit_damage_factor": 2.4, "ads_time": 0.24, "ads_move_multiplier": 0.68,
		"move_speed_multiplier": 1.02, "sound_range": 60.0,
		"recoil_kick": 0.16, "recoil_pitch_degrees": 6.0, "camera_shake": 0.16,
		"muzzle_flash_time": 0.08, "muzzle_flash_scale": 1.3,
	},
	WeaponDefs.GunType.SHOTGUN: {
		"damage": 13.0, "pellets": 8.0, "shot_angle": 6.0, "rpm": 110.0, "capacity": 5.0, "reload_time": 2.6,
		"bullet_speed": 60.0, "bullet_distance": 16.0, "dmg_over_distance": 0.35, "bullet_life": 0.55,
		"scatter_hip": 4.5, "scatter_hip_max": 9.0, "scatter_hip_grow": 1.10, "scatter_hip_recover": 7.0,
		"scatter_ads": 3.0, "scatter_ads_max": 6.5, "scatter_ads_grow": 0.90, "scatter_ads_recover": 8.0,
		"move_scatter": 2.0, "recoil_v": 1.6, "recoil_h": 0.50, "crit_rate": 0.05,
		"crit_damage_factor": 1.8, "ads_time": 0.20, "ads_move_multiplier": 0.70,
		"move_speed_multiplier": 1.0, "sound_range": 50.0,
		"recoil_kick": 0.16, "recoil_pitch_degrees": 5.0, "camera_shake": 0.16,
		"muzzle_flash_time": 0.08, "muzzle_flash_scale": 1.5,
	},
	WeaponDefs.GunType.ROCKET: {
		"damage": 20.0, "rpm": 45.0, "capacity": 1.0, "reload_time": 3.5,
		"bullet_speed": 45.0, "bullet_distance": 90.0, "dmg_over_distance": 1.0, "bullet_life": 5.0,
		"scatter_hip": 1.0, "scatter_hip_max": 2.5, "scatter_hip_grow": 0.60, "scatter_hip_recover": 6.0,
		"scatter_ads": 0.6, "scatter_ads_max": 1.6, "scatter_ads_grow": 0.40, "scatter_ads_recover": 7.0,
		"move_scatter": 1.5, "recoil_v": 2.2, "recoil_h": 0.30, "crit_rate": 0.0,
		"crit_damage_factor": 1.0, "ads_time": 0.40, "ads_move_multiplier": 0.45,
		"move_speed_multiplier": 0.85, "sound_range": 120.0,
		"recoil_kick": 0.30, "recoil_pitch_degrees": 8.0, "camera_shake": 0.35,
		"muzzle_flash_time": 0.16, "muzzle_flash_scale": 2.4, "eject_shell": 0.0,
	},
	WeaponDefs.GunType.GRENADE_LAUNCHER: {
		"damage": 12.0, "rpm": 90.0, "capacity": 6.0, "reload_time": 3.0,
		"bullet_speed": 40.0, "bullet_distance": 45.0, "dmg_over_distance": 1.0, "bullet_life": 4.0,
		"scatter_hip": 2.0, "scatter_hip_max": 4.0, "scatter_hip_grow": 0.80, "scatter_hip_recover": 6.0,
		"scatter_ads": 1.2, "scatter_ads_max": 2.4, "scatter_ads_grow": 0.50, "scatter_ads_recover": 7.0,
		"move_scatter": 2.0, "recoil_v": 1.8, "recoil_h": 0.30, "crit_rate": 0.0,
		"crit_damage_factor": 1.0, "ads_time": 0.30, "ads_move_multiplier": 0.60,
		"move_speed_multiplier": 0.90, "sound_range": 70.0,
		"recoil_kick": 0.20, "recoil_pitch_degrees": 6.0, "camera_shake": 0.20,
		"muzzle_flash_time": 0.12, "muzzle_flash_scale": 1.8,
	},
	WeaponDefs.GunType.FLAMETHROWER: {
		"damage": 9.0, "rpm": 600.0, "capacity": 100.0, "reload_time": 3.0,
		"bullet_speed": 30.0, "bullet_distance": 9.0, "dmg_over_distance": 0.50, "bullet_life": 0.35,
		"scatter_hip": 6.0, "scatter_hip_max": 8.0, "scatter_hip_grow": 0.10, "scatter_hip_recover": 12.0,
		"scatter_ads": 5.0, "scatter_ads_max": 7.0, "scatter_ads_grow": 0.10, "scatter_ads_recover": 12.0,
		"move_scatter": 1.0, "recoil_v": 0.10, "recoil_h": 0.05, "crit_rate": 0.0,
		"crit_damage_factor": 1.0, "ads_time": 0.10, "ads_move_multiplier": 0.85,
		"move_speed_multiplier": 0.94, "sound_range": 30.0,
		"recoil_kick": 0.01, "recoil_pitch_degrees": 0.3, "camera_shake": 0.02,
		"muzzle_flash_time": 0.08, "muzzle_flash_scale": 1.0, "eject_shell": 0.0,
	},
	WeaponDefs.GunType.THROWABLE: {
		"damage": 1.0, "rpm": 60.0, "capacity": 1.0, "reload_time": 1.2,
		"bullet_speed": 16.0, "bullet_distance": 25.0, "dmg_over_distance": 1.0, "bullet_life": 3.0,
		"scatter_hip": 0.5, "scatter_hip_max": 1.0, "scatter_hip_grow": 0.0, "scatter_hip_recover": 20.0,
		"scatter_ads": 0.3, "scatter_ads_max": 0.6, "scatter_ads_grow": 0.0, "scatter_ads_recover": 20.0,
		"move_scatter": 0.5, "recoil_v": 0.0, "recoil_h": 0.0, "crit_rate": 0.0,
		"crit_damage_factor": 1.0, "ads_time": 0.10, "ads_move_multiplier": 1.0,
		"move_speed_multiplier": 1.0, "sound_range": 12.0,
		"recoil_kick": 0.0, "recoil_pitch_degrees": 0.0, "camera_shake": 0.0,
		"muzzle_flash_time": 0.001, "muzzle_flash_scale": 0.0, "eject_shell": 0.0,
	},
	WeaponDefs.GunType.BOW: {
		"damage": 55.0, "rpm": 60.0, "capacity": 1.0, "reload_time": 1.2,
		"bullet_speed": 55.0, "bullet_distance": 30.0, "dmg_over_distance": 0.80, "bullet_life": 2.0,
		"bullet_drop": 9.0,
		"scatter_hip": 1.0, "scatter_hip_max": 3.0, "scatter_hip_grow": 0.30, "scatter_hip_recover": 8.0,
		"scatter_ads": 0.4, "scatter_ads_max": 1.2, "scatter_ads_grow": 0.20, "scatter_ads_recover": 9.0,
		"move_scatter": 2.5, "recoil_v": 1.2, "recoil_h": 0.20, "crit_rate": 0.15,
		"crit_damage_factor": 2.4, "ads_time": 0.35, "ads_move_multiplier": 0.60,
		"move_speed_multiplier": 1.02, "sound_range": 15.0,
		"recoil_kick": 0.10, "recoil_pitch_degrees": 4.0, "camera_shake": 0.10,
		"muzzle_flash_time": 0.001, "muzzle_flash_scale": 0.0, "eject_shell": 0.0,
	},
	WeaponDefs.GunType.MELEE: {
		"damage": 40.0, "rpm": 130.0, "capacity": 1.0, "reload_time": 0.0,
		"bullet_speed": 0.0, "bullet_distance": 2.2, "dmg_over_distance": 1.0, "bullet_life": 0.0,
		"scatter_hip": 0.0, "scatter_hip_max": 0.0, "scatter_hip_grow": 0.0, "scatter_hip_recover": 20.0,
		"scatter_ads": 0.0, "scatter_ads_max": 0.0, "scatter_ads_grow": 0.0, "scatter_ads_recover": 20.0,
		"move_scatter": 0.0, "recoil_v": 0.0, "recoil_h": 0.0, "crit_rate": 0.10,
		"crit_damage_factor": 2.2, "ads_time": 0.05, "ads_move_multiplier": 1.0,
		"move_speed_multiplier": 1.06, "sound_range": 8.0,
		"recoil_kick": 0.05, "recoil_pitch_degrees": 0.0, "camera_shake": 0.05,
		"muzzle_flash_time": 0.001, "muzzle_flash_scale": 0.0, "eject_shell": 0.0,
		"attack_range": 2.2, "swing_arc_degrees": 90.0,
	},
}


func _gen_weapons() -> void:
	# id, 名称, 类别, 口径, 默认弹, 模型, 备弹, 覆盖
	var rows: Array[Dictionary] = [
		# ---- 冲锋枪 ----
		{"id": "vector9", "name": "Vector 9", "type": WeaponDefs.GunType.SMG, "cal": "smg",
			"ammo": "smg_1", "mesh": "WPN_Vector9", "reserve": 200,
			"over": {"rpm": 950.0, "damage": 17.0, "capacity": 25.0}},
		{"id": "mp5", "name": "MP5", "type": WeaponDefs.GunType.SMG, "cal": "smg",
			"ammo": "smg_1", "mesh": "WPN_MP5", "reserve": 180,
			"over": {"rpm": 800.0, "damage": 19.0, "capacity": 30.0, "scatter_hip": 1.4}},
		{"id": "mpx", "name": "MPX", "type": WeaponDefs.GunType.SMG, "cal": "smg",
			"ammo": "smg_1", "mesh": "WPN_MPX", "reserve": 180,
			"over": {"rpm": 850.0, "damage": 18.0, "capacity": 30.0}},
		{"id": "ppsh", "name": "PPSh", "type": WeaponDefs.GunType.SMG, "cal": "smg",
			"ammo": "smg_1", "mesh": "WPN_PPSH", "reserve": 280,
			"over": {"rpm": 1000.0, "damage": 15.0, "capacity": 35.0, "recoil_v": 0.9, "scatter_hip": 1.9}},
		{"id": "sr3m", "name": "SR-3M", "type": WeaponDefs.GunType.SMG, "cal": "smg",
			"ammo": "smg_1", "mesh": "WPN_SR3M", "reserve": 180,
			"over": {"rpm": 900.0, "damage": 21.0, "capacity": 20.0, "bullet_speed": 80.0}},
		{"id": "mp7", "name": "MP7", "type": WeaponDefs.GunType.SMG, "cal": "smg",
			"ammo": "smg_1", "mesh": "WPN_MP7", "reserve": 200,
			"over": {"rpm": 950.0, "damage": 16.0, "capacity": 30.0, "armor_piercing": 1.0}},
		{"id": "bizon", "name": "Bizon-2", "type": WeaponDefs.GunType.SMG, "cal": "smg",
			"ammo": "smg_1", "mesh": "WPN_PP19Bizon", "reserve": 250, "tag": "bizon",
			"over": {"rpm": 700.0, "damage": 18.0, "capacity": 44.0, "reload_time": 2.4}},
		{"id": "ak74u", "name": "AK-74U", "type": WeaponDefs.GunType.SMG, "cal": "smg",
			"ammo": "smg_1", "mesh": "WPN_AK74U", "reserve": 180,
			"over": {"rpm": 750.0, "damage": 22.0, "capacity": 30.0, "recoil_v": 0.95}},
		{"id": "ump45", "name": "UMP45", "type": WeaponDefs.GunType.SMG, "cal": "smg",
			"ammo": "smg_1", "mesh": "WPN_UMP45", "reserve": 160,
			"over": {"rpm": 620.0, "damage": 26.0, "capacity": 25.0, "scatter_hip": 1.3}},
		# ---- 突击步枪 ----
		{"id": "m4", "name": "M4 突击步枪", "type": WeaponDefs.GunType.AR, "cal": "ar",
			"ammo": "ar_1", "mesh": "WPN_M4", "base_detail": "WPN_M4_BufferTube",
			"reserve": 150,
			"over": {"damage": 26.0, "rpm": 700.0, "capacity": 30.0}},
		{"id": "ak47", "name": "AK-47", "type": WeaponDefs.GunType.AR, "cal": "ar",
			"ammo": "ar_1", "mesh": "WPN_AK47", "reserve": 150,
			"over": {"damage": 31.0, "rpm": 600.0, "capacity": 30.0, "recoil_v": 1.25, "scatter_hip": 1.5}},
		{"id": "ak103", "name": "AK-103", "type": WeaponDefs.GunType.AR, "cal": "ar",
			"ammo": "ar_1", "mesh": "WPN_AK103", "reserve": 150,
			"over": {"damage": 30.0, "rpm": 620.0, "capacity": 30.0, "recoil_v": 1.18}},
		{"id": "adar", "name": "ADAR 2-15", "type": WeaponDefs.GunType.AR, "cal": "ar",
			"ammo": "ar_1", "mesh": "WPN_ADAR", "reserve": 150,
			"over": {"damage": 28.0, "rpm": 500.0, "capacity": 30.0, "scatter_hip": 1.0}},
		{"id": "m16", "name": "M16", "type": WeaponDefs.GunType.AR, "cal": "ar",
			"ammo": "ar_1", "mesh": "WPN_M16", "reserve": 150,
			"over": {"damage": 27.0, "rpm": 650.0, "capacity": 30.0, "bullet_distance": 52.0}},
		{"id": "mcxspear", "name": "MCX Spear", "type": WeaponDefs.GunType.AR, "cal": "ar",
			"ammo": "ar_1", "mesh": "WPN_MCXSpear", "reserve": 140,
			"over": {"damage": 34.0, "rpm": 640.0, "capacity": 25.0, "recoil_v": 1.15}},
		{"id": "mk47", "name": "MK-47", "type": WeaponDefs.GunType.AR, "cal": "ar",
			"ammo": "ar_1", "mesh": "WPN_MK47", "reserve": 140,
			"over": {"damage": 36.0, "rpm": 520.0, "capacity": 25.0, "scatter_hip": 1.1}},
		{"id": "qbz191", "name": "QBZ-191", "type": WeaponDefs.GunType.AR, "cal": "ar",
			"ammo": "ar_1", "mesh": "WPN_QBZ191", "reserve": 150,
			"over": {"damage": 28.0, "rpm": 720.0, "capacity": 30.0, "recoil_v": 0.92}},
		{"id": "auga3", "name": "StG 77A3", "type": WeaponDefs.GunType.AR, "cal": "ar",
			"ammo": "ar_1", "mesh": "WPN_AUGA3", "reserve": 150, "tag": "aug",
			"over": {"damage": 27.0, "rpm": 680.0, "capacity": 30.0, "scatter_hip": 1.15}},
		{"id": "dtmdr556", "name": "DT MDR-556", "type": WeaponDefs.GunType.AR, "cal": "ar",
			"ammo": "ar_1", "mesh": "WPN_DTMDR556", "reserve": 150,
			"over": {"damage": 29.0, "rpm": 700.0, "capacity": 30.0, "bullet_distance": 50.0}},
		{"id": "asval", "name": "AS Val", "type": WeaponDefs.GunType.AR, "cal": "ar",
			"ammo": "ar_1", "mesh": "WPN_ASVAL", "reserve": 140,
			"over": {"damage": 33.0, "rpm": 900.0, "capacity": 20.0, "sound_range": 28.0,
				"bullet_speed": 78.0, "armor_piercing": 1.0}},
		{"id": "vpo136", "name": "VPO-136", "type": WeaponDefs.GunType.AR, "cal": "ar",
			"ammo": "ar_1", "mesh": "WPN_VPO136", "reserve": 120,
			"over": {"damage": 38.0, "rpm": 420.0, "capacity": 10.0, "recoil_v": 1.4}},
		# ---- 轻机枪 ----
		{"id": "rpd", "name": "RPD", "type": WeaponDefs.GunType.LMG, "cal": "ar",
			"ammo": "ar_1", "mesh": "WPN_RPD", "reserve": 300, "tag": "rpd",
			"over": {"damage": 29.0, "rpm": 600.0, "capacity": 60.0}},
		{"id": "rpk16", "name": "RPK-16", "type": WeaponDefs.GunType.LMG, "cal": "ar",
			"ammo": "ar_1", "mesh": "WPN_RPK16", "reserve": 300,
			"over": {"damage": 30.0, "rpm": 640.0, "capacity": 45.0, "recoil_v": 1.05}},
		# ---- 射手步枪 ----
		{"id": "m14", "name": "M14", "type": WeaponDefs.GunType.DMR, "cal": "br",
			"ammo": "br_1", "mesh": "WPN_M14", "reserve": 100, "tag": "m14",
			"over": {"damage": 46.0, "rpm": 300.0, "capacity": 20.0}},
		{"id": "m1a", "name": "M1A", "type": WeaponDefs.GunType.DMR, "cal": "br",
			"ammo": "br_1", "mesh": "WPN_M1A", "reserve": 100,
			"over": {"damage": 48.0, "rpm": 320.0, "capacity": 20.0, "scatter_hip": 1.5}},
		{"id": "sks", "name": "SKS-45", "type": WeaponDefs.GunType.DMR, "cal": "br",
			"ammo": "br_1", "mesh": "WPN_SKS", "reserve": 100, "tag": "sks",
			"over": {"damage": 44.0, "rpm": 280.0, "capacity": 10.0}},
		{"id": "vss", "name": "VSS", "type": WeaponDefs.GunType.DMR, "cal": "br",
			"ammo": "br_1", "mesh": "WPN_VSS", "reserve": 100,
			"over": {"damage": 41.0, "rpm": 400.0, "capacity": 10.0, "sound_range": 20.0,
				"bullet_speed": 72.0, "armor_piercing": 2.0}},
		{"id": "dtmdr762", "name": "DT MDR-762", "type": WeaponDefs.GunType.DMR, "cal": "br",
			"ammo": "br_1", "mesh": "WPN_DTMDR762", "reserve": 100,
			"over": {"damage": 45.0, "rpm": 500.0, "capacity": 20.0}},
		# ---- 栓动狙击枪 ----
		{"id": "m700", "name": "M700", "type": WeaponDefs.GunType.BOLT_SNIPER, "cal": "snp",
			"ammo": "snp_1", "mesh": "WPN_M700", "reserve": 40, "tag": "m700",
			"over": {"damage": 92.0, "rpm": 55.0, "capacity": 5.0}},
		{"id": "mosin", "name": "Mosin-Nagant", "type": WeaponDefs.GunType.BOLT_SNIPER, "cal": "snp",
			"ammo": "snp_1", "mesh": "WPN_Mosin", "reserve": 40, "tag": "mosin",
			"over": {"damage": 105.0, "rpm": 45.0, "capacity": 5.0, "recoil_v": 3.0}},
		{"id": "sv98", "name": "SV98", "type": WeaponDefs.GunType.BOLT_SNIPER, "cal": "snp",
			"ammo": "snp_1", "mesh": "WPN_SV98", "reserve": 40,
			"over": {"damage": 96.0, "rpm": 50.0, "capacity": 10.0}},
		{"id": "vpo215", "name": "VPO-101", "type": WeaponDefs.GunType.BOLT_SNIPER, "cal": "snp",
			"ammo": "snp_1", "mesh": "WPN_VPO215", "reserve": 40,
			"over": {"damage": 88.0, "rpm": 60.0, "capacity": 5.0, "scatter_hip": 3.2}},
		{"id": "m107", "name": "M107", "type": WeaponDefs.GunType.BOLT_SNIPER, "cal": "mag",
			"ammo": "mag_1", "mesh": "WPN_BarrettM1892", "reserve": 30,
			"over": {"damage": 145.0, "rpm": 38.0, "capacity": 5.0, "recoil_v": 3.6,
				"bullet_speed": 105.0, "penetrate": 2.0, "armor_piercing": 4.0}},
		# ---- 霰弹枪 ----
		{"id": "toz66", "name": "TOZ-66", "type": WeaponDefs.GunType.SHOTGUN, "cal": "sht",
			"ammo": "sht_1", "mesh": "WPN_TOZ66", "reserve": 40,
			"over": {"damage": 13.0, "pellets": 8.0, "rpm": 110.0, "capacity": 2.0, "reload_time": 2.6}},
		{"id": "mp155", "name": "MP-155", "type": WeaponDefs.GunType.SHOTGUN, "cal": "sht",
			"ammo": "sht_1", "mesh": "WPN_MP155", "reserve": 40,
			"over": {"damage": 12.0, "pellets": 8.0, "rpm": 130.0, "capacity": 5.0, "reload_time": 2.9}},
		{"id": "toz106", "name": "TOZ-106", "type": WeaponDefs.GunType.SHOTGUN, "cal": "sht",
			"ammo": "sht_1", "mesh": "WPN_TOZ106", "reserve": 40,
			"over": {"damage": 16.0, "pellets": 6.0, "rpm": 100.0, "capacity": 4.0}},
		{"id": "aa12", "name": "AA-12", "type": WeaponDefs.GunType.SHOTGUN, "cal": "sht",
			"ammo": "sht_1", "mesh": "WPN_AA12", "reserve": 60,
			"over": {"damage": 12.0, "pellets": 8.0, "rpm": 300.0, "capacity": 8.0,
				"recoil_v": 1.1, "scatter_hip": 5.2}},
		# ---- 手枪 / 马格南 ----
		{"id": "glick", "name": "Glick", "type": WeaponDefs.GunType.PISTOL, "cal": "pst",
			"ammo": "pst_1", "mesh": "WPN_Glock", "reserve": 120,
			"over": {"damage": 19.0, "rpm": 450.0, "capacity": 15.0}},
		{"id": "pm", "name": "PM", "type": WeaponDefs.GunType.PISTOL, "cal": "pst",
			"ammo": "pst_1", "mesh": "WPN_PM", "reserve": 120,
			"over": {"damage": 18.0, "rpm": 400.0, "capacity": 8.0}},
		{"id": "tt33", "name": "TT-33", "type": WeaponDefs.GunType.PISTOL, "cal": "pst",
			"ammo": "pst_1", "mesh": "WPN_TT33", "reserve": 120,
			"over": {"damage": 24.0, "rpm": 380.0, "capacity": 8.0, "recoil_v": 1.1}},
		{"id": "desert_eagle", "name": "沙漠之鹰", "type": WeaponDefs.GunType.MAGNUM, "cal": "mag",
			"ammo": "mag_1", "mesh": "WPN_DesertEagle", "reserve": 60,
			"over": {"damage": 62.0, "rpm": 250.0, "capacity": 7.0, "armor_piercing": 2.0}},
		{"id": "ash12", "name": "ASh-12", "type": WeaponDefs.GunType.MAGNUM, "cal": "mag",
			"ammo": "mag_1", "mesh": "WPN_Ash_12", "reserve": 60,
			"over": {"damage": 78.0, "rpm": 180.0, "capacity": 10.0, "recoil_v": 2.6,
				"bullet_speed": 80.0, "armor_piercing": 3.0}},
		# ---- 重火力 ----
		{"id": "rpg7", "name": "RPG-7", "type": WeaponDefs.GunType.ROCKET, "cal": "rkt",
			"ammo": "rkt_he", "mesh": "WPN_RPG7", "reserve": 5,
			"over": {"capacity": 1.0}},
		{"id": "gl40", "name": "榴弹发射器", "type": WeaponDefs.GunType.GRENADE_LAUNCHER, "cal": "gl",
			"ammo": "gl_he", "mesh": "WPN_Fireworks", "reserve": 24,
			"over": {"capacity": 6.0}},
		{"id": "flamethrower", "name": "喷火器", "type": WeaponDefs.GunType.FLAMETHROWER, "cal": "flame",
			"ammo": "flame_fuel", "mesh": "WPN_Watergun", "reserve": 400,
			"over": {"capacity": 100.0}},
		# ---- 投掷物 ----
		{"id": "grenade", "name": "手雷", "type": WeaponDefs.GunType.THROWABLE, "cal": "thr",
			"ammo": "thr_he", "mesh": "Grenade01", "reserve": 5, "over": {}},
		{"id": "smoke_grenade", "name": "烟雾弹", "type": WeaponDefs.GunType.THROWABLE, "cal": "thr",
			"ammo": "thr_smoke", "mesh": "Grenade03", "reserve": 4, "over": {}},
		{"id": "gas_grenade", "name": "毒雾弹", "type": WeaponDefs.GunType.THROWABLE, "cal": "thr",
			"ammo": "thr_gas", "mesh": "Grenade03", "reserve": 4, "over": {}},
		{"id": "dynamite", "name": "管状炸弹", "type": WeaponDefs.GunType.THROWABLE, "cal": "thr",
			"ammo": "thr_dynamite", "mesh": "Dynamite01", "reserve": 3, "over": {}},
		# ---- 弓弩 ----
		{"id": "crossbow", "name": "十字弩", "type": WeaponDefs.GunType.BOW, "cal": "arr",
			"ammo": "arr_1", "mesh": "WPN_Crossbow", "reserve": 30,
			"over": {"damage": 62.0, "rpm": 45.0, "bullet_drop": 6.0}},
		{"id": "recurve_bow", "name": "反曲弓", "type": WeaponDefs.GunType.BOW, "cal": "arr",
			"ammo": "arr_1", "mesh": "WPN_AHBow", "reserve": 30,
			"over": {"damage": 48.0, "rpm": 70.0, "bullet_drop": 11.0}},
		# ---- 近战 ----
		{"id": "butcher_knife", "name": "切肉刀", "type": WeaponDefs.GunType.MELEE, "cal": "",
			"ammo": "", "mesh": "WPN_ButcherKnife", "reserve": 0,
			"over": {"damage": 34.0, "rpm": 180.0, "attack_range": 1.7, "swing_arc_degrees": 70.0}},
		{"id": "baton", "name": "电棍", "type": WeaponDefs.GunType.MELEE, "cal": "",
			"ammo": "", "mesh": "WPN_ElectricBaton", "reserve": 0,
			"over": {"damage": 30.0, "rpm": 200.0, "attack_range": 1.9,
				"element": WeaponDefs.Element.ELECTRICITY, "element_ratio": 0.5, "element_power": 0.3}},
		{"id": "salted_fish", "name": "咸鱼", "type": WeaponDefs.GunType.MELEE, "cal": "",
			"ammo": "", "mesh": "WPN_SaltedFish", "reserve": 0,
			"over": {"damage": 44.0, "rpm": 110.0, "attack_range": 2.3, "swing_arc_degrees": 120.0}},
		{"id": "shovel", "name": "铁铲", "type": WeaponDefs.GunType.MELEE, "cal": "",
			"ammo": "", "mesh": "WPN_Shovel02", "reserve": 0,
			"over": {"damage": 52.0, "rpm": 85.0, "attack_range": 2.5, "swing_arc_degrees": 100.0}},
	]
	for r in rows:
		_gen_weapon(r)


func _gen_weapon(r: Dictionary) -> void:
	var w := WeaponData.new()
	w.id = r["id"]
	w.display_name = r["name"]
	w.weapon_type = int(r["type"]) as WeaponDefs.GunType
	w.gun_tag = String(r.get("tag", ""))
	var cal_id := String(r["cal"])
	if cal_id != "":
		w.caliber = _calibers[cal_id] as CaliberData
	var ammo_id := String(r["ammo"])
	if ammo_id != "":
		w.default_ammo = load("%s/%s.tres" % [DIR_AMMO, ammo_id]) as AmmoData
	w.weapon_mesh = _mesh(String(r["mesh"]))
	var base_detail := String(r.get("base_detail", ""))
	if base_detail != "":
		w.base_detail_mesh = _mesh(base_detail)
	w.reserve_ammo = int(r["reserve"])

	var s := WeaponStats.new()
	var base: Dictionary = ARCHETYPES[w.weapon_type]
	for k in base:
		s.set(StringName(k), base[k])
	for k in (r.get("over", {}) as Dictionary):
		s.set(StringName(k), r["over"][k])
	s.crit_rate = maxf(s.crit_rate, 0.0)
	w.base_stats = s

	var modes := WeaponDefs.default_fire_modes(w.weapon_type)
	if w.weapon_type == WeaponDefs.GunType.SHOTGUN:
		modes = [WeaponDefs.FireMode.PUMP] as Array[int]
	if w.id == "aa12":
		modes = [WeaponDefs.FireMode.AUTO] as Array[int]
	w.fire_modes = modes
	w.default_fire_mode = modes[0] as WeaponDefs.FireMode
	if w.weapon_type == WeaponDefs.GunType.DMR and w.id == "dtmdr762":
		w.fire_modes = [WeaponDefs.FireMode.SEMI, WeaponDefs.FireMode.AUTO] as Array[int]
		w.default_fire_mode = WeaponDefs.FireMode.AUTO
	w.slots = WeaponDefs.default_slots(w.weapon_type)
	# 专属模组槽：只有挂了 tag 的枪才有东西可装
	if w.gun_tag != "" and WeaponDefs.SlotType.SPECIAL not in w.slots:
		w.slots.append(WeaponDefs.SlotType.SPECIAL)
	_save(w, "%s/%s.tres" % [DIR_WPN, w.id])
	_counts["weapon"] += 1


# ================================================================ 工具

func _mesh(name: String) -> Mesh:
	if name == "":
		return null
	var path := ART + name + ".obj"
	if not ResourceLoader.exists(path):
		push_warning("[gen] 模型不存在: %s" % path)
		return null
	return load(path) as Mesh



## 落盘前最后盖一遍真相源：手调表（data/tuning/*.tres）只能改真相源没覆盖到的项，
## 覆盖到的以反编译原值为准，否则 num_diff 对不上原作。
func _apply_truth_last(res: Resource) -> void:
	if res is AmmoData:
		_apply_truth_ammo(res as AmmoData)
	elif res is WeaponData:
		var w := res as WeaponData
		if w.base_stats != null:
			_apply_truth_weapon(w, w.base_stats)


func _save(res: Resource, path: String) -> void:
	# 落盘前按 `data/tuning/weapon.tres` / `ammo.tres` 盖一遍数值：
	# 枪械按枪种 + 武器 id，子弹按弹种档位 + 弹 id。
	if res is WeaponData:
		ItemTuning.apply_weapon(res as WeaponData)
	elif res is AmmoData:
		ItemTuning.apply_ammo(res as AmmoData)
	# 真相源是最后一道：手调表只能改真相源没覆盖到的项
	_apply_truth_last(res)
	var err := ResourceSaver.save(res, path)
	if err != OK:
		push_error("[gen] 保存失败 %s (code %d)" % [path, err])
