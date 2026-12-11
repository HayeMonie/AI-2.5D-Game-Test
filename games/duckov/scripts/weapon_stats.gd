class_name WeaponStats
extends Resource
## 一把枪"结算后"的全部数值。对应逃离鸭科夫里的 `Stat_*` / `Var_*` 属性表
## （解包 `Localization/*.csv` 的 Properties 页能读到全部属性名）。
##
## 结算顺序固定为：枪械基础值 -> 弹种加成 -> 配件加成（先加后乘）。
## 之后统一夹一遍合理区间，避免配件叠出负数射速之类的怪值。

# ---------------------------------------------------------------- 输出

@export_group("输出")
## 单发基础伤害 Stat_Damage
@export var damage := 25.0
## 一次击发打出去几颗弹丸（霰弹）Stat_ShotCount
@export var pellets := 1.0
## 霰弹扇形半角（度）Stat_ShotAngle
@export var shot_angle := 0.0
## 射速（发/分钟）Stat_ShootSpeed
@export var rpm := 600.0
## 点射一次打几发 Stat_BurstCount
@export var burst_count := 3.0
## 暴击率 Stat_CritRate
@export var crit_rate := 0.05
## 暴击伤害倍率 Stat_CritDamageFactor
@export var crit_damage_factor := 2.0

@export_group("弹匣")
## 弹匣容量 Stat_Capacity
@export var capacity := 30.0
## 换弹时间（秒）Stat_ReloadTime
@export var reload_time := 2.0
## 换弹速度加成 Stat_ReloadSpeedGain
@export var reload_speed_gain := 0.0

@export_group("弹道")
## 弹速（米/秒）Stat_BulletSpeed
@export var bullet_speed := 90.0
## 有效射程（米）Stat_BulletDistance
@export var bullet_distance := 40.0
## 超距后伤害系数 Stat_DmgOverDistance
@export var dmg_over_distance := 0.65
## 弹丸存活时间（秒）
@export var bullet_life := 1.6
## 单位穿透：能穿过几个目标 Stat_Penetrate
@export var penetrate := 0.0
## 重力下坠（米/秒²），0 = 贴水平面直飞（俯视默认）
@export var bullet_drop := 0.0
## 穿甲等级 Stat_ArmorPiercing
@export var armor_piercing := 0.0
## 护甲破坏 Stat_ArmorBreak
@export var armor_break := 0.0

@export_group("散布（腰射）")
## 腰射基础散布（度）Stat_DefaultScatter
@export var scatter_hip := 2.0
## 腰射最大散布 Stat_MaxScatter
@export var scatter_hip_max := 7.0
## 每发累积 Stat_ScatterGrow
@export var scatter_hip_grow := 0.55
## 停火后回收速度（度/秒）Stat_ScatterRecover
@export var scatter_hip_recover := 6.0

@export_group("散布（瞄准）")
## 瞄具初始散布 Stat_DefaultScatterADS
@export var scatter_ads := 1.0
## 瞄准最大散布 Stat_MaxScatterADS
@export var scatter_ads_max := 3.5
## Stat_ScatterGrowADS
@export var scatter_ads_grow := 0.30
## Stat_ScatterRecoverADS
@export var scatter_ads_recover := 8.0

@export_group("散布（总系数）")
## 腰射散布总系数 Stat_ScatterFactor
@export var scatter_factor := 1.0
## 瞄准散布总系数 Stat_ScatterFactorADS
@export var scatter_factor_ads := 1.0
## 移动中额外散布（度，按速度比例给）
@export var move_scatter := 3.0
## 停火到开始收散布的延迟（秒）
@export var scatter_recover_delay := 0.12

@export_group("后坐力")
## 垂直后坐 Stat_RecoilScaleV
@export var recoil_v := 1.0
## 水平后坐 Stat_RecoilScaleH
@export var recoil_h := 0.45
## Stat_RecoilVMin / VMax
@export var recoil_v_min := 0.6
@export var recoil_v_max := 1.6
## Stat_RecoilHMin / HMax
@export var recoil_h_min := 0.25
@export var recoil_h_max := 0.8
## 后坐持续 Stat_RecoilTime
@export var recoil_time := 0.09
## 后坐回复速度 Stat_RecoilRecover
@export var recoil_recover := 6.0
## 回复起始时间 Stat_RecoilRecoverTime
@export var recoil_recover_time := 0.06
## 后坐控制 Stat_RecoilControl（0~1，越大枪越稳）
@export var recoil_control := 0.0

@export_group("操控")
## 瞄准时间 Stat_ADSTime
@export var ads_time := 0.22
## 瞄准移动系数 Stat_AdsWalkSpeedMultiplier
@export var ads_move_multiplier := 0.62
## 瞄准距离系数 Stat_ADSAimDistanceFactor
@export var ads_aim_distance := 1.25
## 瞄准转向速度 Stat_AimTurnSpeed
@export var aim_turn_speed := 18.0
## 移动速度系数 Stat_MoveSpeedMultiplier / Moveability
@export var move_speed_multiplier := 1.0
## 枪声传播距离 Stat_SoundRange
@export var sound_range := 45.0

@export_group("结构")
## 人机工效（0~100）：影响 ADS、转向、腰射与移速。
@export var ergonomics := 100.0
## 可靠性（0~100）：越低越容易触发轻故障。
@export var reliability := 100.0
## 由 reliability 派生的每发轻故障率，不直接作者配置。
@export var jam_chance := 0.0

@export_group("爆炸")
## 爆炸伤害 Var_ExplosionDamage
@export var explosion_damage := 0.0
## 爆炸半径 Var_ExplosionRange
@export var explosion_range := 0.0
## 爆炸伤害系数 Stat_ExplosionDamageMultiplier（原作原值，N-03 落库）
@export var explosion_damage_multiplier := 1.0
## 引信时间（秒）
@export var fuse_time := 0.0

@export_group("异常")
## 元素类型（没有弹药时，近战/喷火器自己也带元素）
@export var element: WeaponDefs.Element = WeaponDefs.Element.NONE
## 元素伤害占比（0~1），其余部分仍算物理伤害
@export var element_ratio := 0.0
## 元素强度加成
@export var element_power := 0.0
## 流血概率 Stat_BleedChance
@export var bleed_chance := 0.0
## 负面效果概率 Stat_BuffChance
@export var buff_chance := 0.0

@export_group("手感")
## 枪身回弹位移（米）
@export var recoil_kick := 0.09
## 抬枪口角度（度）
@export var recoil_pitch_degrees := 3.5
## 镜头抖动
@export var camera_shake := 0.09
## 枪口焰持续时间
@export var muzzle_flash_time := 0.05
## 枪口焰大小
@export var muzzle_flash_scale := 1.0
## 是否抛壳
@export var eject_shell := 1.0
## 近战挥砍弧度（度）
@export var swing_arc_degrees := 90.0
## 近战攻击距离（米）
@export var attack_range := 2.2
## 耐久消耗 Var_DurabilityCost
@export var durability_cost := 1.0

@export_group("耐久")
## 当前耐久 Var_Durability（原作原值）
@export var durability := 100.0
## 耐久上限 Constant_MaxDurability（原作原值）
@export var max_durability := 100.0

# ---------------------------------------------------------------- 属性表

## 属性元数据：id -> 显示名 / 分组 / 显示格式 / 是否越小越好。
## 改枪面板和属性对比都靠这张表遍历，加新属性只要在这里补一行。
static func fields() -> Array[Dictionary]:
	return FIELDS


const FIELDS: Array[Dictionary] = [
	{"id": &"damage", "name": "伤害", "group": "输出", "fmt": "%.1f", "better": 1},
	{"id": &"rpm", "name": "射速", "group": "输出", "fmt": "%.0f", "unit": "发/分", "better": 1},
	{"id": &"pellets", "name": "弹丸数", "group": "输出", "fmt": "%.0f", "better": 1},
	{"id": &"shot_angle", "name": "扇形角", "group": "输出", "fmt": "%.1f", "unit": "°", "better": 1},
	{"id": &"burst_count", "name": "点射数", "group": "输出", "fmt": "%.0f", "better": 0},
	{"id": &"crit_rate", "name": "暴击率", "group": "输出", "fmt": "%.0f%%", "scale": 100.0, "better": 1},
	{"id": &"crit_damage_factor", "name": "暴击倍率", "group": "输出", "fmt": "%.2f", "unit": "×", "better": 1},
	{"id": &"armor_piercing", "name": "穿甲等级", "group": "输出", "fmt": "%.0f", "better": 1},
	{"id": &"armor_break", "name": "护甲破坏", "group": "输出", "fmt": "%.0f", "better": 1},
	{"id": &"penetrate", "name": "单位穿透", "group": "输出", "fmt": "%.0f", "better": 1},

	{"id": &"capacity", "name": "弹匣容量", "group": "弹匣", "fmt": "%.0f", "better": 1},
	{"id": &"reload_time", "name": "换弹时间", "group": "弹匣", "fmt": "%.2f", "unit": "s", "better": -1},
	{"id": &"reload_speed_gain", "name": "换弹速度", "group": "弹匣", "fmt": "%.0f%%", "scale": 100.0, "better": 1},

	{"id": &"bullet_speed", "name": "弹速", "group": "弹道", "fmt": "%.0f", "unit": "m/s", "better": 1},
	{"id": &"bullet_distance", "name": "射程", "group": "弹道", "fmt": "%.0f", "unit": "m", "better": 1},
	{"id": &"dmg_over_distance", "name": "超距伤害", "group": "弹道", "fmt": "%.0f%%", "scale": 100.0, "better": 1},
	{"id": &"bullet_life", "name": "弹丸寿命", "group": "弹道", "fmt": "%.2f", "unit": "s", "better": 1},
	{"id": &"bullet_drop", "name": "弹道下坠", "group": "弹道", "fmt": "%.1f", "better": -1},

	{"id": &"scatter_hip", "name": "腰射散布", "group": "散布", "fmt": "%.2f", "unit": "°", "better": -1},
	{"id": &"scatter_hip_max", "name": "腰射散布上限", "group": "散布", "fmt": "%.2f", "unit": "°", "better": -1},
	{"id": &"scatter_hip_grow", "name": "每发累积", "group": "散布", "fmt": "%.2f", "unit": "°", "better": -1},
	{"id": &"scatter_hip_recover", "name": "散布回收", "group": "散布", "fmt": "%.1f", "unit": "°/s", "better": 1},
	{"id": &"scatter_ads", "name": "瞄准散布", "group": "散布", "fmt": "%.2f", "unit": "°", "better": -1},
	{"id": &"scatter_ads_max", "name": "瞄准散布上限", "group": "散布", "fmt": "%.2f", "unit": "°", "better": -1},
	{"id": &"scatter_factor", "name": "散布系数", "group": "散布", "fmt": "%.2f", "unit": "×", "better": -1},
	{"id": &"scatter_factor_ads", "name": "瞄准散布系数", "group": "散布", "fmt": "%.2f", "unit": "×", "better": -1},
	{"id": &"move_scatter", "name": "移动散布惩罚", "group": "散布", "fmt": "%.2f", "unit": "°", "better": -1},

	{"id": &"recoil_v", "name": "垂直后坐", "group": "后坐", "fmt": "%.2f", "better": -1},
	{"id": &"recoil_h", "name": "水平后坐", "group": "后坐", "fmt": "%.2f", "better": -1},
	{"id": &"recoil_control", "name": "后坐控制", "group": "后坐", "fmt": "%.0f%%", "scale": 100.0, "better": 1},
	{"id": &"recoil_recover", "name": "后坐回复", "group": "后坐", "fmt": "%.1f", "better": 1},

	{"id": &"ads_time", "name": "瞄准时间", "group": "操控", "fmt": "%.2f", "unit": "s", "better": -1},
	{"id": &"ads_move_multiplier", "name": "瞄准移速", "group": "操控", "fmt": "%.2f", "unit": "×", "better": 1},
	{"id": &"ads_aim_distance", "name": "瞄准距离", "group": "操控", "fmt": "%.2f", "unit": "×", "better": 1},
	{"id": &"aim_turn_speed", "name": "瞄准转向", "group": "操控", "fmt": "%.0f", "better": 1},
	{"id": &"move_speed_multiplier", "name": "移动速度", "group": "操控", "fmt": "%.2f", "unit": "×", "better": 1},
	{"id": &"sound_range", "name": "枪声距离", "group": "操控", "fmt": "%.0f", "unit": "m", "better": -1},
	{"id": &"ergonomics", "name": "人机工效", "group": "结构", "fmt": "%.0f", "better": 1},
	{"id": &"reliability", "name": "可靠性", "group": "结构", "fmt": "%.0f", "better": 1},

	{"id": &"explosion_damage", "name": "爆炸伤害", "group": "爆炸", "fmt": "%.0f", "better": 1},
	{"id": &"explosion_range", "name": "爆炸半径", "group": "爆炸", "fmt": "%.1f", "unit": "m", "better": 1},

	{"id": &"element_ratio", "name": "元素占比", "group": "异常", "fmt": "%.0f%%", "scale": 100.0, "better": 1},
	{"id": &"element_power", "name": "元素强度", "group": "异常", "fmt": "%.0f%%", "scale": 100.0, "better": 1},
	{"id": &"bleed_chance", "name": "流血概率", "group": "异常", "fmt": "%.0f%%", "scale": 100.0, "better": 1},
	{"id": &"buff_chance", "name": "异常概率", "group": "异常", "fmt": "%.0f%%", "scale": 100.0, "better": 1},

	{"id": &"attack_range", "name": "攻击距离", "group": "近战", "fmt": "%.1f", "unit": "m", "better": 1},
	{"id": &"swing_arc_degrees", "name": "挥砍弧度", "group": "近战", "fmt": "%.0f", "unit": "°", "better": 1},
	{"id": &"explosion_damage_multiplier", "name": "爆炸伤害系数", "group": "爆炸", "fmt": "%.2f", "unit": "×", "better": 1},
	{"id": &"max_durability", "name": "耐久上限", "group": "耐久", "fmt": "%.0f", "better": 1},
	{"id": &"durability", "name": "当前耐久", "group": "耐久", "fmt": "%.0f", "better": 1},
]

## 夹到合理区间的上下限，防止配件叠出负数 / 无穷大。
const CLAMPS := {
	&"damage": Vector2(0.1, 2000.0),
	&"rpm": Vector2(10.0, 3000.0),
	&"pellets": Vector2(1.0, 40.0),
	&"shot_angle": Vector2(0.0, 45.0),
	&"burst_count": Vector2(1.0, 10.0),
	&"crit_rate": Vector2(0.0, 1.0),
	&"crit_damage_factor": Vector2(1.0, 8.0),
	&"armor_piercing": Vector2(0.0, 10.0),
	&"armor_break": Vector2(0.0, 10.0),
	&"penetrate": Vector2(0.0, 10.0),
	&"capacity": Vector2(1.0, 400.0),
	&"reload_time": Vector2(0.15, 15.0),
	&"reload_speed_gain": Vector2(-0.9, 5.0),
	&"bullet_speed": Vector2(1.0, 800.0),
	&"bullet_distance": Vector2(1.0, 400.0),
	&"dmg_over_distance": Vector2(0.05, 1.0),
	&"bullet_life": Vector2(0.05, 20.0),
	&"bullet_drop": Vector2(0.0, 40.0),
	&"scatter_hip": Vector2(0.0, 45.0),
	&"scatter_hip_max": Vector2(0.0, 60.0),
	&"scatter_hip_grow": Vector2(0.0, 20.0),
	&"scatter_hip_recover": Vector2(0.0, 90.0),
	&"scatter_ads": Vector2(0.0, 45.0),
	&"scatter_ads_max": Vector2(0.0, 60.0),
	&"scatter_ads_grow": Vector2(0.0, 20.0),
	&"scatter_ads_recover": Vector2(0.0, 90.0),
	&"scatter_factor": Vector2(0.05, 5.0),
	&"scatter_factor_ads": Vector2(0.05, 5.0),
	&"move_scatter": Vector2(0.0, 40.0),
	&"scatter_recover_delay": Vector2(0.0, 2.0),
	&"recoil_v": Vector2(0.0, 12.0),
	&"recoil_h": Vector2(0.0, 12.0),
	&"recoil_v_min": Vector2(0.0, 12.0),
	&"recoil_v_max": Vector2(0.0, 12.0),
	&"recoil_h_min": Vector2(0.0, 12.0),
	&"recoil_h_max": Vector2(0.0, 12.0),
	&"recoil_time": Vector2(0.01, 1.0),
	&"recoil_recover": Vector2(0.1, 40.0),
	&"recoil_recover_time": Vector2(0.0, 1.0),
	&"recoil_control": Vector2(0.0, 0.95),
	&"ads_time": Vector2(0.02, 2.0),
	&"ads_move_multiplier": Vector2(0.1, 2.0),
	&"ads_aim_distance": Vector2(0.5, 4.0),
	&"aim_turn_speed": Vector2(1.0, 60.0),
	&"move_speed_multiplier": Vector2(0.2, 2.5),
	&"sound_range": Vector2(0.0, 400.0),
	&"ergonomics": Vector2(0.0, 100.0),
	&"reliability": Vector2(0.0, 100.0),
	&"jam_chance": Vector2(0.0, 0.08),
	&"explosion_damage": Vector2(0.0, 5000.0),
	&"explosion_range": Vector2(0.0, 40.0),
	&"fuse_time": Vector2(0.0, 20.0),
	&"element_ratio": Vector2(0.0, 1.0),
	&"element_power": Vector2(-1.0, 5.0),
	&"bleed_chance": Vector2(0.0, 1.0),
	&"buff_chance": Vector2(0.0, 1.0),
	&"recoil_kick": Vector2(0.0, 1.0),
	&"recoil_pitch_degrees": Vector2(0.0, 30.0),
	&"camera_shake": Vector2(0.0, 1.0),
	&"muzzle_flash_time": Vector2(0.005, 1.0),
	&"muzzle_flash_scale": Vector2(0.0, 5.0),
	&"eject_shell": Vector2(0.0, 1.0),
	&"swing_arc_degrees": Vector2(10.0, 360.0),
	&"attack_range": Vector2(0.3, 12.0),
	&"durability_cost": Vector2(0.0, 20.0),
	&"durability": Vector2(0.0, 100000.0),
	&"max_durability": Vector2(0.0, 100000.0),
	&"explosion_damage_multiplier": Vector2(0.0, 100.0),
}

# ---------------------------------------------------------------- 结算

func clone_stats() -> WeaponStats:
	var s := WeaponStats.new()
	s.copy_from(self)
	return s


func copy_from(other: WeaponStats) -> void:
	if other == null:
		return
	for id in _all_ids():
		set(id, other.get(id))


## 所有数值字段的 id。脚本类没法走 ClassDB，只能问实例自己的属性表。
func _all_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	var seen := {}
	for p in get_property_list():
		var name := p["name"] as StringName
		if seen.has(name):
			continue
		if name in [&"script", &"resource_name", &"resource_local_to_scene", &"resource_path"]:
			continue
		var t := p["type"] as int
		if t != TYPE_FLOAT and t != TYPE_INT and t != TYPE_BOOL:
			continue
		seen[name] = true
		out.append(name)
	return out


## 按 StatMod 应用一条加成。未知属性名会被忽略（新属性不写进 FIELDS 也能生效）。
func apply_mod(mod) -> void:
	if mod == null:
		return
	var id := StringName(mod.stat)
	if id not in _all_ids():
		push_warning("[weapon_stats] 未知属性: %s" % String(id))
		return
	var v := float(get(id))
	if mod.mode == WeaponDefs.ModMode.MUL:
		set(id, v * float(mod.value))
	else:
		set(id, v + float(mod.value))


func has_stat(id: StringName) -> bool:
	return id in _all_ids()


# ---------------------------------------------------------------- 单位换算
## 原作内部单位 -> 我方运行时单位。
##
## data/**/*.tres 一律存「原作原值」（这样才能和 docs/ref/data/numeric_truth.json
## 逐字段对拍，见 N-05），换算只在结算出口做一次，别处不要自己除。
##
## 出处（反编译）：
##   ItemAgent_Gun.cs:316-341  散布 = DefaultScatter * ScatterFactor
##   ItemAgent_Gun.cs:343-350  恢复 = ScatterRecover * ScatterGrow * ShootSpeed
##   InputManager.cs:866       后坐 = Random(RecoilVMin, RecoilVMax) * RecoilScaleV
const SCATTER_REF := 8.0     # 原作 DefaultScatter*ScatterFactor 中位数 ≈ 10 -> 我方腰射散布 ≈ 1.25°
const RECOIL_REF := 40.0     # 原作 RecoilScaleV 中位数 40.5 -> 我方 ≈ 1.0
const RECOVER_REF := 100.0   # 原作 RecoilRecover 中位数 550 -> 我方 ≈ 5.5 度/秒


## 把「原作原值」这份属性换算成 weapon.gd 能直接用的运行时单位。
## 只有 GunBuild 的结算出口调用；对已经换算过的属性再调一次会失真。
func to_runtime_units() -> void:
	var shoot_speed := maxf(rpm, 1.0) / 60.0
	var grow_hip := scatter_hip_grow * scatter_factor
	var grow_ads := scatter_ads_grow * scatter_factor_ads
	scatter_hip = scatter_hip * scatter_factor / SCATTER_REF
	scatter_hip_max = scatter_hip_max * scatter_factor / SCATTER_REF
	scatter_hip_grow = grow_hip / SCATTER_REF
	scatter_ads = scatter_ads * scatter_factor_ads / SCATTER_REF
	scatter_ads_max = scatter_ads_max * scatter_factor_ads / SCATTER_REF
	scatter_ads_grow = grow_ads / SCATTER_REF
	scatter_hip_recover = scatter_hip_recover * grow_hip * shoot_speed / SCATTER_REF
	scatter_ads_recover = scatter_ads_recover * grow_ads * shoot_speed / SCATTER_REF
	scatter_factor = 1.0
	scatter_factor_ads = 1.0
	recoil_v /= RECOIL_REF
	recoil_h /= RECOIL_REF
	recoil_recover /= RECOVER_REF


## 全部加成应用完之后夹一遍，保证不会出现负数 / 除零。
func clamp_sane() -> void:
	var ids := _all_ids()
	for id in CLAMPS:
		if id in ids:
			var range_v := CLAMPS[id] as Vector2
			set(id, clampf(float(get(id)), range_v.x, range_v.y))


## 数值化的取值，方便对比 / 测试。
func value_of(id: StringName) -> float:
	return 0.0 if not has_stat(id) else float(get(id))


## 与另一份属性做差，返回 "属性名 -> (新值 - 旧值)"，给改枪面板显示绿/红用。
func delta_against(other: WeaponStats) -> Dictionary:
	var out := {}
	for id in _all_ids():
		var a := value_of(id)
		var b := 0.0 if other == null else other.value_of(id)
		if not is_equal_approx(a, b):
			out[id] = a - b
	return out


## 把属性格式化成人能读的一行。
static func format(id: StringName, value: float) -> String:
	for f in FIELDS:
		if (f["id"] as StringName) == id:
			var scale := float(f.get("scale", 1.0))
			var text := (f["fmt"] as String) % (value * scale)
			var unit := f.get("unit", "") as String
			return text if unit == "" else "%s %s" % [text, unit]
	return "%.2f" % value
