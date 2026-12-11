class_name WeaponDefs
extends RefCounted
## 射击系统共用的枚举与显示名表。
##
## 命名尽量贴着逃离鸭科夫本体：解包出来的
## `Duckov_Data/StreamingAssets/Localization/*.csv` 里能读到真实分类
## （`Tag_GunType_*`）、槽位（`Tag_Muzzle / Grip / Scope / Stock / Magazine`、
## `Tag_TecEquip`、`Tag_SpecialAcc`）、口径（`Item_Bullet_<CALIBER>_*`）和
## 弹种等级（`Normal / Piercing2..6 / Break / Burn / Dumdums / Electric /
## Poison / Space`）；`ItemStatsSystem.dll` 里有 `Stat_*` 属性名。
## 榴弹发射器 / 喷火器这类鸭科夫本体没有的类别，按同一套规则扩出来。

# ---------------------------------------------------------------- 武器种类

enum GunType {
	SMG,              ## 冲锋枪        Tag_GunType_SMG
	SHOTGUN,          ## 霰弹枪        Tag_GunType_SHT
	AR,               ## 突击步枪      Tag_GunType_AR
	BOLT_SNIPER,      ## 栓动狙击枪    Tag_GunType_SNP
	PISTOL,           ## 手枪          Tag_GunType_PST
	DMR,              ## 射手步枪      Tag_GunType_BR（战斗步枪）
	MAGNUM,           ## 马格南        Tag_GunType_MAG
	LMG,              ## 轻机枪        （AR 系的扩容分支）
	ROCKET,           ## 火箭筒        Tag_GunType_Rocket
	GRENADE_LAUNCHER, ## 榴弹发射器    （本体没有，按同一规则扩）
	FLAMETHROWER,     ## 喷火器        （本体没有，按同一规则扩）
	THROWABLE,        ## 投掷物（手雷 / 烟雾弹 / 毒雾弹 / 管状炸弹）
	BOW,              ## 弓弩          Tag_GunType_ARR
	MELEE,            ## 近战武器      Tag_MeleeWeapon
}

const GUN_TYPE_NAMES := {
	GunType.SMG: "冲锋枪",
	GunType.SHOTGUN: "霰弹枪",
	GunType.AR: "突击步枪",
	GunType.BOLT_SNIPER: "栓动狙击枪",
	GunType.PISTOL: "手枪",
	GunType.DMR: "射手步枪",
	GunType.MAGNUM: "马格南",
	GunType.LMG: "轻机枪",
	GunType.ROCKET: "火箭筒",
	GunType.GRENADE_LAUNCHER: "榴弹发射器",
	GunType.FLAMETHROWER: "喷火器",
	GunType.THROWABLE: "投掷物",
	GunType.BOW: "弓弩",
	GunType.MELEE: "近战武器",
}

# ---------------------------------------------------------------- 配件槽位

enum SlotType {
	MUZZLE,    ## 枪口  Tag_Muzzle
	GRIP,      ## 握把  Tag_Grip
	SCOPE,     ## 瞄具  Tag_Scope
	STOCK,     ## 枪托  Tag_Stock
	MAGAZINE,  ## 弹匣  Tag_Magazine
	TACTICAL,  ## 战术  Tag_TecEquip（激光等）
	SPECIAL,   ## 特殊  Tag_SpecialAcc（武器专属模组）
	MUZZLE_LINK, ## Reference-preset game node, independent of optic support.
}

const SLOT_NAMES := {
	SlotType.MUZZLE: "枪口",
	SlotType.GRIP: "握把",
	SlotType.SCOPE: "瞄具",
	SlotType.STOCK: "枪托",
	SlotType.MAGAZINE: "弹匣",
	SlotType.TACTICAL: "战术",
	SlotType.SPECIAL: "特殊",
	SlotType.MUZZLE_LINK: "枪口接口",
}

## 槽位的英文键，用来拼枪身上可隐藏部件的约定名（`PartMuzzle` 之类）。
const SLOT_KEYS := {
	SlotType.MUZZLE: "Muzzle",
	SlotType.GRIP: "Grip",
	SlotType.SCOPE: "Scope",
	SlotType.STOCK: "Stock",
	SlotType.MAGAZINE: "Magazine",
	SlotType.TACTICAL: "Tactical",
	SlotType.SPECIAL: "Special",
	SlotType.MUZZLE_LINK: "MuzzleLink",
}

## 槽位在枪身上的默认挂点（局部偏移，枪口朝 +Z）。WeaponData 可以逐把覆盖。
const SLOT_DEFAULT_OFFSET := {
	SlotType.MUZZLE: Vector3(0.0, 0.0, 0.42),
	SlotType.GRIP: Vector3(0.0, -0.09, 0.02),
	SlotType.SCOPE: Vector3(0.0, 0.085, 0.12),
	SlotType.STOCK: Vector3(0.0, 0.0, -0.22),
	SlotType.MAGAZINE: Vector3(0.0, -0.13, 0.10),
	SlotType.TACTICAL: Vector3(0.05, -0.04, 0.22),
	SlotType.SPECIAL: Vector3(-0.06, 0.02, 0.06),
}


static func default_socket(slot: int) -> Vector3:
	return SLOT_DEFAULT_OFFSET.get(slot, Vector3.ZERO) as Vector3

# ---------------------------------------------------------------- 开火模式

enum FireMode {
	AUTO,   ## 全自动
	SEMI,   ## 半自动
	BURST,  ## 点射（burst_count 发）
	BOLT,   ## 栓动（打一发拉一次栓）
	PUMP,   ## 泵动（霰弹枪）
	BEAM,   ## 持续喷射（喷火器）
	THROW,  ## 投掷（手雷 / 烟雾弹）
	SWING,  ## 挥砍（近战）
}

const FIRE_MODE_NAMES := {
	FireMode.AUTO: "全自动",
	FireMode.SEMI: "半自动",
	FireMode.BURST: "点射",
	FireMode.BOLT: "栓动",
	FireMode.PUMP: "泵动",
	FireMode.BEAM: "持续",
	FireMode.THROW: "投掷",
	FireMode.SWING: "挥砍",
}

# ---------------------------------------------------------------- 弹种等级

enum AmmoTier {
	RUSTED,     ## 劣质 / 生锈弹
	NORMAL,     ## 普通弹
	PIERCING2,  ## 低级穿甲
	PIERCING3,  ## 穿甲
	PIERCING4,  ## 中级穿甲
	PIERCING5,  ## 高级穿甲
	PIERCING6,  ## 特种穿甲
	BREAK,      ## 碎甲弹     Stat_ArmorBreak
	BURN,       ## 燃烧弹
	DUMDUM,     ## 肉伤弹 / 达姆弹
	ELECTRIC,   ## 感电弹
	POISON,     ## 毒性弹
	SPACE,      ## 空间弹
	HE,         ## 高爆（榴弹 / 火箭弹）
	SMOKE,      ## 烟雾
	GAS,        ## 毒雾
	FLASH,      ## 闪光手雷
}

const AMMO_TIER_NAMES := {
	AmmoTier.RUSTED: "劣质弹",
	AmmoTier.NORMAL: "普通弹",
	AmmoTier.PIERCING2: "低级穿甲弹",
	AmmoTier.PIERCING3: "穿甲弹",
	AmmoTier.PIERCING4: "中级穿甲弹",
	AmmoTier.PIERCING5: "高级穿甲弹",
	AmmoTier.PIERCING6: "特种穿甲弹",
	AmmoTier.BREAK: "碎甲弹",
	AmmoTier.BURN: "燃烧弹",
	AmmoTier.DUMDUM: "肉伤弹",
	AmmoTier.ELECTRIC: "感电弹",
	AmmoTier.POISON: "毒性弹",
	AmmoTier.SPACE: "空间弹",
	AmmoTier.HE: "高爆弹",
	AmmoTier.SMOKE: "烟雾弹",
	AmmoTier.GAS: "毒雾弹",
	AmmoTier.FLASH: "闪光弹",
}

## 弹种等级在 UI 里的配色，方便一眼看出装了什么弹。
const AMMO_TIER_COLORS := {
	AmmoTier.RUSTED: Color(0.62, 0.52, 0.40),
	AmmoTier.NORMAL: Color(0.88, 0.88, 0.90),
	AmmoTier.PIERCING2: Color(0.62, 0.86, 0.95),
	AmmoTier.PIERCING3: Color(0.52, 0.80, 0.96),
	AmmoTier.PIERCING4: Color(0.48, 0.72, 1.00),
	AmmoTier.PIERCING5: Color(0.62, 0.66, 1.00),
	AmmoTier.PIERCING6: Color(0.80, 0.58, 1.00),
	AmmoTier.BREAK: Color(1.00, 0.72, 0.35),
	AmmoTier.BURN: Color(1.00, 0.45, 0.20),
	AmmoTier.DUMDUM: Color(0.98, 0.36, 0.42),
	AmmoTier.ELECTRIC: Color(0.55, 0.95, 1.00),
	AmmoTier.POISON: Color(0.55, 0.92, 0.35),
	AmmoTier.SPACE: Color(0.72, 0.55, 1.00),
	AmmoTier.HE: Color(1.00, 0.62, 0.18),
	AmmoTier.SMOKE: Color(0.72, 0.76, 0.80),
	AmmoTier.GAS: Color(0.60, 0.88, 0.52),
	AmmoTier.FLASH: Color(0.96, 0.98, 1.00),
}

# ---------------------------------------------------------------- 元素类型

enum Element {
	NONE,
	PHYSICS,    ## 物理   Var_Element_Physics
	FIRE,       ## 火     Var_Element_Fire
	POISON,     ## 毒     Var_Element_Poison
	ELECTRICITY,## 电     Var_Element_Electricity
	SPACE,      ## 空间   Var_Element_Space
	GHOST,      ## 灵能   Var_Element_Ghost
	ICE,        ## 冰     ElementFactor_Ice
}

const ELEMENT_NAMES := {
	Element.NONE: "无",
	Element.PHYSICS: "物理",
	Element.FIRE: "火焰",
	Element.POISON: "毒性",
	Element.ELECTRICITY: "电流",
	Element.SPACE: "空间",
	Element.GHOST: "灵能",
	Element.ICE: "冰霜",
}

const ELEMENT_COLORS := {
	Element.NONE: Color(1.0, 0.86, 0.42),
	Element.PHYSICS: Color(1.0, 0.86, 0.42),
	Element.FIRE: Color(1.0, 0.42, 0.16),
	Element.POISON: Color(0.45, 0.92, 0.28),
	Element.ELECTRICITY: Color(0.45, 0.9, 1.0),
	Element.SPACE: Color(0.72, 0.5, 1.0),
	Element.GHOST: Color(0.85, 0.7, 1.0),
	Element.ICE: Color(0.6, 0.88, 1.0),
}

# ---------------------------------------------------------------- 弹丸种类

enum ProjectileKind {
	BULLET,   ## 普通子弹：直线飞行，可穿透
	ROCKET,   ## 火箭弹 / 榴弹：飞行 + 碰撞后爆炸
	THROWN,   ## 投掷物：抛物线 + 引信，落地后爆炸 / 放烟
	FLAME,    ## 火焰：短命、高频、点燃
	ARROW,    ## 箭矢：慢、下坠、伤害高
}

# ---------------------------------------------------------------- 数值修饰

enum ModMode {
	ADD,  ## 直接加
	MUL,  ## 乘系数
}

const MOD_MODE_NAMES := {
	ModMode.ADD: "加",
	ModMode.MUL: "乘",
}

# ---------------------------------------------------------------- 工具

static func gun_type_name(t: int) -> String:
	return GUN_TYPE_NAMES.get(t, "未知") as String

## 开火噪音半径（单位：米）。
##
## 数据源：origin/Warducks `Shared/src/data/tables/WeaponTable.ts` 里每把枪的
## `weaponMeta.noiseRadius`（单位 px），按 family 取中位数：
##   melee 30；pistol 1623~2656（M1911/PM ≈ 1633，Deagle 2656 归 MAGNUM）；smg 1820~2025；
##   rifle 639~2886（VSS/AS Val 是内置消音器的低噪例外，这里按 AR 主流量级）；
##   shotgun 2000~2033；sniper 3222~4200；lmg 2681~2738。
##
## 换算：origin 地图宽 3000 px，本项目 LEVEL34 宽 680 m（data/level_map.tres），
## 按“占地图宽度的比例”平移，与 VehicleDefs 的噪音口径一致。
## 原版设计意图就是“开火 = 暴露”：手枪也能传 370 m，狙击枪 800 m 以上，
## 所以敌人的 `hearing_range` 才是真正的上限闸值。
const NOISE_ORIGIN_MAP_PX := 3000.0
const NOISE_MAP_WIDTH_M := 680.0

## GunType -> origin noiseRadius(px)
const GUN_NOISE_PX := {
	GunType.SMG: 1930,
	GunType.SHOTGUN: 2011,
	GunType.AR: 2160,
	GunType.BOLT_SNIPER: 3614,
	GunType.PISTOL: 1633,
	GunType.DMR: 2773,
	GunType.MAGNUM: 2656,
	GunType.LMG: 2703,
	GunType.ROCKET: 3222,          # origin 无火箭筒条目，按狙击量级取
	GunType.GRENADE_LAUNCHER: 2703,
	GunType.FLAMETHROWER: 1900,
	GunType.THROWABLE: 1900,
	GunType.BOW: 1200,             # 弓弩在 origin 里属低噪侍
	GunType.MELEE: 30,             # 近战：原版 30 px，约 7 m，基本只有贴脸才听得到
}

## 这类枪开一枪能传多远（米）。
static func noise_radius_for(gun_type: int) -> float:
	return float(GUN_NOISE_PX.get(gun_type, 2000)) * NOISE_MAP_WIDTH_M / NOISE_ORIGIN_MAP_PX


static func slot_name(s: int) -> String:
	return SLOT_NAMES.get(s, "未知") as String


## 槽位英文名；枪身上对应部件节点就叫 `Part` + 这个值。
static func slot_key(s: int) -> String:
	return SLOT_KEYS.get(s, "") as String


static func fire_mode_name(m: int) -> String:
	return FIRE_MODE_NAMES.get(m, "未知") as String


static func ammo_tier_name(t: int) -> String:
	return AMMO_TIER_NAMES.get(t, "未知") as String


static func element_name(e: int) -> String:
	return ELEMENT_NAMES.get(e, "无") as String


## 每把枪默认带哪些槽位：鸭科夫里手枪没有枪托、霰弹枪没有瞄具槽之类，
## 这里按类别给一份默认值，WeaponData 上还能再逐把加/减。
static func default_slots(gun_type: int) -> Array[int]:
	match gun_type:
		GunType.PISTOL, GunType.MAGNUM:
			return [SlotType.MUZZLE, SlotType.MAGAZINE, SlotType.TACTICAL] as Array[int]
		GunType.SHOTGUN:
			return [SlotType.MUZZLE, SlotType.STOCK, SlotType.MAGAZINE, SlotType.SCOPE] as Array[int]
		GunType.BOLT_SNIPER:
			return [SlotType.MUZZLE, SlotType.SCOPE, SlotType.STOCK, SlotType.MAGAZINE] as Array[int]
		GunType.ROCKET, GunType.GRENADE_LAUNCHER, GunType.FLAMETHROWER:
			return [SlotType.SCOPE] as Array[int]
		GunType.THROWABLE, GunType.MELEE:
			return [] as Array[int]
		GunType.BOW:
			return [SlotType.SCOPE, SlotType.SPECIAL] as Array[int]
		_:
			return [SlotType.MUZZLE, SlotType.GRIP, SlotType.SCOPE, SlotType.STOCK,
				SlotType.MAGAZINE, SlotType.TACTICAL, SlotType.SPECIAL] as Array[int]


## 每把枪默认可用的开火模式。
static func default_fire_modes(gun_type: int) -> Array[int]:
	match gun_type:
		GunType.BOLT_SNIPER:
			return [FireMode.BOLT] as Array[int]
		GunType.SHOTGUN:
			return [FireMode.PUMP] as Array[int]
		GunType.PISTOL, GunType.MAGNUM:
			return [FireMode.SEMI] as Array[int]
		GunType.DMR:
			return [FireMode.SEMI, FireMode.AUTO] as Array[int]
		GunType.LMG:
			return [FireMode.AUTO] as Array[int]
		GunType.ROCKET, GunType.GRENADE_LAUNCHER:
			return [FireMode.SEMI] as Array[int]
		GunType.FLAMETHROWER:
			return [FireMode.BEAM] as Array[int]
		GunType.THROWABLE:
			return [FireMode.THROW] as Array[int]
		GunType.MELEE:
			return [FireMode.SWING] as Array[int]
		GunType.BOW:
			return [FireMode.SEMI] as Array[int]
		_:
			return [FireMode.AUTO, FireMode.SEMI, FireMode.BURST] as Array[int]


## 该类别默认打什么弹丸。
static func default_projectile(gun_type: int) -> int:
	match gun_type:
		GunType.ROCKET, GunType.GRENADE_LAUNCHER:
			return ProjectileKind.ROCKET
		GunType.THROWABLE:
			return ProjectileKind.THROWN
		GunType.FLAMETHROWER:
			return ProjectileKind.FLAME
		GunType.BOW:
			return ProjectileKind.ARROW
		_:
			return ProjectileKind.BULLET
