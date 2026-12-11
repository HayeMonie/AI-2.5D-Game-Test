class_name ItemDefs
extends RefCounted
## 背包系统共用的枚举与常量表。
##
## 命名与数值尽量贴着逃离鸭科夫本体，证据来自解包出来的
## `Duckov_Data/StreamingAssets/Localization/*.csv` 和 AssetStudio 导出的
## MonoBehaviour dump（`D:\RE\asdump`）：
##   * `ItemFilter_*`        -> 物品分类（武器 / 配件 / 护甲 / 头盔 / 背包 /
##                              弹药 / 装备 / 食物 / 药品 / 图腾 / 其他）
##   * `Tag_*`               -> 标签（材料 / 钥匙 / 任务 / 容器 …）
##   * `SlotCollection`      -> 装备槽 key：PrimaryWeapon / SecondaryWeapon /
##                              MeleeWeapon / Helmat / Armor / FaceMask / Headset
##   * `Inventory`           -> `defaultCapacity`，玩家背包基准 10
##   * `StatCollection`（角色）-> `InventoryCapacity = 10`、`MaxWeight = 45`、
##                              `MaxHealth = 40`、`MaxEnergy = 100`、`MaxWater = 100`
##   * `InventoryDisplay`    -> 网格布局（5 列）+ `shortcutsRange (0,3)` 快捷栏
##   * `Buff_Weight_*`       -> 负重分档：轻盈 / 负重 / 超重 / 无法承受

# ---------------------------------------------------------------- 分类

enum Category {
	WEAPON,     ## 武器    ItemFilter_Weapon
	ACCESSORY,  ## 配件    ItemFilter_Accessory
	ARMOR,      ## 护甲    ItemFilter_Armor
	HELMET,     ## 头盔    ItemFilter_Helmet
	BACKPACK,   ## 背包    ItemFilter_Backpack
	BULLET,     ## 弹药    ItemFilter_Bullet
	EQUIPMENT,  ## 装备    ItemFilter_Equipment（面罩 / 耳机 / 图腾 …）
	FOOD,       ## 食物    ItemFilter_Food
	MEDIC,      ## 药品    ItemFilter_Medic
	TOTEM,      ## 图腾    ItemFilter_Totem
	CONTAINER,  ## 容器    Tag_Continer
	MATERIAL,   ## 材料    Tag_Material
	KEY,        ## 钥匙    Tag_Key
	QUEST,      ## 任务物品 Tag_Quest
	OTHER,      ## 其他    ItemFilter_Other
}

const CATEGORY_NAMES := {
	Category.WEAPON: "武器",
	Category.ACCESSORY: "配件",
	Category.ARMOR: "护甲",
	Category.HELMET: "头盔",
	Category.BACKPACK: "背包",
	Category.BULLET: "弹药",
	Category.EQUIPMENT: "装备",
	Category.FOOD: "食物",
	Category.MEDIC: "药品",
	Category.TOTEM: "图腾",
	Category.CONTAINER: "容器",
	Category.MATERIAL: "材料",
	Category.KEY: "钥匙",
	Category.QUEST: "任务物品",
	Category.OTHER: "其他",
}

## 格子底色：一眼能看出这是什么类别（解包里没有图标贴图，这里用配色代替）。
const CATEGORY_COLORS := {
	Category.WEAPON: Color(0.36, 0.40, 0.48),
	Category.ACCESSORY: Color(0.32, 0.44, 0.40),
	Category.ARMOR: Color(0.30, 0.38, 0.50),
	Category.HELMET: Color(0.34, 0.36, 0.46),
	Category.BACKPACK: Color(0.44, 0.36, 0.28),
	Category.BULLET: Color(0.46, 0.38, 0.22),
	Category.EQUIPMENT: Color(0.34, 0.34, 0.38),
	Category.FOOD: Color(0.40, 0.44, 0.26),
	Category.MEDIC: Color(0.44, 0.28, 0.30),
	Category.TOTEM: Color(0.42, 0.32, 0.46),
	Category.CONTAINER: Color(0.38, 0.34, 0.30),
	Category.MATERIAL: Color(0.34, 0.36, 0.34),
	Category.KEY: Color(0.46, 0.42, 0.26),
	Category.QUEST: Color(0.40, 0.36, 0.52),
	Category.OTHER: Color(0.30, 0.31, 0.33),
}

## 分类在列表里的排序权重（鸭科夫的排序是"按类型分组"）。
const CATEGORY_ORDER := {
	Category.WEAPON: 0,
	Category.ARMOR: 1,
	Category.HELMET: 2,
	Category.BACKPACK: 3,
	Category.EQUIPMENT: 4,
	Category.ACCESSORY: 5,
	Category.BULLET: 6,
	Category.MEDIC: 7,
	Category.FOOD: 8,
	Category.TOTEM: 9,
	Category.CONTAINER: 10,
	Category.MATERIAL: 11,
	Category.KEY: 12,
	Category.QUEST: 13,
	Category.OTHER: 14,
}

# ---------------------------------------------------------------- 装备槽

enum EquipSlot {
	PRIMARY,    ## 主武器        SlotCollection key = PrimaryWeapon
	SECONDARY,  ## 副武器        SecondaryWeapon
	MELEE,      ## 近战          MeleeWeapon
	HELMET,     ## 头盔          Helmat
	ARMOR,      ## 护甲          Armor
	FACEMASK,   ## 面罩          FaceMask
	HEADSET,    ## 耳机          Headset
	BACKPACK,   ## 背包          Tag_Backpack
	## ↓ 以下为背包改版新增。**必须追加在末尾**：已有 .tres 里存的是 0~7 的数字，
	## 插在中间会让所有存量的 equip_slot 错位。
	PISTOL,     ## 手枪          Holster
	EYES,       ## 眼部          眼镜 / 护目镜 / 夜视仪 / 热成像
	WARBELT,    ## 腰带          随身格
	HIP_L,      ## 左护髋
	HIP_R,      ## 右护髋
	WRIST_L,    ## 左腕
	WRIST_R,    ## 右腕
	RIG,        ## 弹挂 / 弹挂甲（同一槽位二选一）
}

const SLOT_NAMES := {
	EquipSlot.PRIMARY: "主武器",
	EquipSlot.SECONDARY: "副武器",
	EquipSlot.MELEE: "近战",
	EquipSlot.HELMET: "头盔",
	EquipSlot.ARMOR: "护甲",
	EquipSlot.FACEMASK: "面罩",
	EquipSlot.HEADSET: "耳机",
	EquipSlot.BACKPACK: "背包",
	EquipSlot.PISTOL: "手枪",
	EquipSlot.EYES: "眼部",
	EquipSlot.WARBELT: "腰带",
	EquipSlot.HIP_L: "左护髋",
	EquipSlot.HIP_R: "右护髋",
	EquipSlot.WRIST_L: "左腕",
	EquipSlot.WRIST_R: "右腕",
	EquipSlot.RIG: "弹挂",
}

## 每个槽位收哪些类别（鸭科夫的 Slot.requireTags 同理）。
const SLOT_CATEGORIES := {
	EquipSlot.PRIMARY: [Category.WEAPON] as Array[int],
	EquipSlot.SECONDARY: [Category.WEAPON] as Array[int],
	EquipSlot.MELEE: [Category.WEAPON] as Array[int],
	EquipSlot.HELMET: [Category.HELMET] as Array[int],
	EquipSlot.ARMOR: [Category.ARMOR] as Array[int],
	EquipSlot.FACEMASK: [Category.EQUIPMENT] as Array[int],
	EquipSlot.HEADSET: [Category.EQUIPMENT] as Array[int],
	EquipSlot.BACKPACK: [Category.BACKPACK] as Array[int],
	EquipSlot.PISTOL: [Category.WEAPON] as Array[int],
	EquipSlot.EYES: [Category.EQUIPMENT] as Array[int],
	EquipSlot.WARBELT: [Category.EQUIPMENT] as Array[int],
	EquipSlot.HIP_L: [Category.EQUIPMENT] as Array[int],
	EquipSlot.HIP_R: [Category.EQUIPMENT] as Array[int],
	EquipSlot.WRIST_L: [Category.EQUIPMENT] as Array[int],
	EquipSlot.WRIST_R: [Category.EQUIPMENT] as Array[int],
	EquipSlot.RIG: [Category.CONTAINER, Category.EQUIPMENT] as Array[int],
}

# ---------------------------------------------------------------- 品质

## 鸭科夫的 quality / displayQuality 是 0~5 的整数，UI 上用边框颜色区分。
enum Quality {
	NONE = 0,
	COMMON = 1,    ## 普通
	FINE = 2,      ## 优良
	RARE = 3,      ## 精良
	EPIC = 4,      ## 史诗
	LEGEND = 5,    ## 传说
}

const QUALITY_NAMES := {
	Quality.NONE: "无",
	Quality.COMMON: "普通",
	Quality.FINE: "优良",
	Quality.RARE: "精良",
	Quality.EPIC: "史诗",
	Quality.LEGEND: "传说",
}

const QUALITY_COLORS := {
	Quality.NONE: Color(0.55, 0.56, 0.58),
	Quality.COMMON: Color(0.72, 0.73, 0.75),
	Quality.FINE: Color(0.45, 0.80, 0.42),
	Quality.RARE: Color(0.38, 0.66, 0.95),
	Quality.EPIC: Color(0.72, 0.45, 0.95),
	Quality.LEGEND: Color(1.00, 0.76, 0.26),
}

# ---------------------------------------------------------------- 排序

enum SortMode {
	CATEGORY,  ## 按类别（鸭科夫默认就是分组排）
	QUALITY,   ## 按品质
	VALUE,     ## 按单价
	WEIGHT,    ## 按重量（轻的在前）
	NAME,      ## 按名字
}

const SORT_NAMES := {
	SortMode.CATEGORY: "类别",
	SortMode.QUALITY: "品质",
	SortMode.VALUE: "价值",
	SortMode.WEIGHT: "重量",
	SortMode.NAME: "名称",
}

# ---------------------------------------------------------------- 负重分档

## 对应 Buff_Weight_Light / Heavy / SuperHeavy / Overweight。
enum WeightTier {
	LIGHT,       ## 轻盈
	NORMAL,      ## 负重
	HEAVY,       ## 超重
	OVERWEIGHT,  ## 无法承受
}

## 对应 Buff_Weight_Light / Heavy / SuperHeavy / Overweight 四档。
## 阈值来自 `CharacterMainControl.UpdateWeightState()`：
##   >1.00 无法承受 / >0.75 超重 / >0.25 正常负重 / 其余 轻盈
## 本体还给"正常"这一档单独留了 Weight_Heavy，但 UpdateWeightState 没用到，
## 这里 HEAVY 直接对应解包里实际生效的 SuperHeavy。
const WEIGHT_TIER_NAMES := {
	WeightTier.LIGHT: "轻盈",
	WeightTier.NORMAL: "正常负重",
	WeightTier.HEAVY: "超重",
	WeightTier.OVERWEIGHT: "无法承受",
}

const WEIGHT_TIER_COLORS := {
	WeightTier.LIGHT: Color(0.55, 0.92, 0.55),
	WeightTier.NORMAL: Color(0.92, 0.88, 0.45),
	WeightTier.HEAVY: Color(0.98, 0.62, 0.30),
	WeightTier.OVERWEIGHT: Color(0.98, 0.38, 0.36),
}

## 越重走得越慢，和鸭科夫的负重手感一致。
## 各档 buff 对 WalkSpeed / RunSpeed 的百分比加成
## （`ModifierAction_#81286..#81292` + `#79672..#79687`，Walk/Run 同值）。
## 现在由 BuffData.weight_* 直接挂到属性表上，这一份只给 UI 显示用。
const WEIGHT_TIER_SPEED := {
	WeightTier.LIGHT: 1.15,
	WeightTier.NORMAL: 1.0,
	WeightTier.HEAVY: 0.60,
	WeightTier.OVERWEIGHT: 0.0,
}

## 各档对能量 / 水分消耗的加成（EnergyCost / WaterCost，同上来源）。
const WEIGHT_TIER_COST := {
	WeightTier.LIGHT: 1.0,
	WeightTier.NORMAL: 1.0,
	WeightTier.HEAVY: 1.25,
	WeightTier.OVERWEIGHT: 1.40,
}

# ---------------------------------------------------------------- 基准数值
## 这一段不再是编译期常量：数值写在 `data/tuning/core.tres`（核心常量表），
## 由 `ItemDefs.boot()` 读表赋值 —— 改表即改数值，不用重新导出，也不用重跑解包。
## 常量名保持原样（`ItemDefs.BASE_CAPACITY` …），调用点一个字都不用改。
##
## 唯一的例外是 GDScript 的语法限制：`@export` 的默认值和函数默认参数必须是
## 常量表达式，所以 `inventory.gd` 的 capacity / columns、`vitals.gd` 的
## max_energy / max_water 用同名的 `*_DEFAULT` 做编译期兜底；运行时路径
## （`InventoryComponent` 建背包、`Vitals.new()`）走的依然是表。
##
## 出处写成 `类名.字段（IL 行号）`，IL = `docs/ref/il/TeamSoda.Duckov.Core.cs`。
## 角色的基准值是 StatCollection 资源里的数据，IL 只能证明"哪个属性读哪个 stat"，
## 数字本身来自角色 StatCollection 资源（`characterItem.GetStatValue(hash)`）。

const CORE_TABLE := "res://games/duckov/data/tuning/core.tres"

## core.tres 里的字段名 -> 中文说明（给数值面板和审计脚本看）。
const CORE_LABELS := {
	"base_capacity": "背包格数",
	"base_max_weight": "负重上限 kg",
	"base_max_health": "生命上限",
	"base_max_energy": "能量上限",
	"base_max_water": "水分上限",
	"base_walk_speed": "步行速度 m/s",
	"base_run_speed": "奔跑速度 m/s",
	"base_max_stamina": "耐力上限",
	"dash_stamina_cost": "翻滚一次扣的耐力",
	"grid_columns": "背包网格列数",
	"quick_slots": "快捷栏格数",
	"repair_loss_ratio": "维修一次掉的最大耐久比例",
	"weapon_repair_loss_factor": "武器维修损耗系数",
	"equipment_repair_loss_factor": "装备维修损耗系数",
	"repair_price_rate": "维修价格占物品价值的比例",
}

static var _core: TuningTable = null

## 角色 StatCollection 里的 `InventoryCapacity` 基准值。
## 出处：`CharacterMainControl.InventoryCapacity`（IL 7037）/
## `InventoryCapacityHash`（IL 6310）/ `UpdateInventoryCapacity()`（IL 7745），
## 值经 `_item.Inventory.SetCapacity(Mathf.RoundToInt(InventoryCapacity))`（IL 7740）落到背包。
const BASE_CAPACITY_DEFAULT := 10
static var BASE_CAPACITY: int = BASE_CAPACITY_DEFAULT
## 角色 StatCollection 里的 `MaxWeight` 基准值（公斤）。
## 出处：`CharacterMainControl.MaxWeight`（IL 6763）/ `maxWeightHash`（IL 6242）。
const BASE_MAX_WEIGHT_DEFAULT := 45.0
static var BASE_MAX_WEIGHT: float = BASE_MAX_WEIGHT_DEFAULT
## 角色基准生命 / 能量 / 水分。
## 出处：`Health.defaultMaxHealth`（IL 9552）/`Health.MaxHealth`（IL 9632~9637）/
## `maxHealthHash`（IL 9545）。
const BASE_MAX_HEALTH_DEFAULT := 40.0
static var BASE_MAX_HEALTH: float = BASE_MAX_HEALTH_DEFAULT
## 出处：`CharacterMainControl.MaxEnergy`（IL 6799）/ `maxEnergyHash`（IL 6252）。
const BASE_MAX_ENERGY_DEFAULT := 100.0
static var BASE_MAX_ENERGY: float = BASE_MAX_ENERGY_DEFAULT
## 出处：`CharacterMainControl.MaxWater`（IL 6842）/ `maxWaterHash`（IL 6258）。
const BASE_MAX_WATER_DEFAULT := 100.0
static var BASE_MAX_WATER: float = BASE_MAX_WATER_DEFAULT
## 角色 StatCollection 里的 `WalkSpeed` / `RunSpeed` 基准值（米/秒）。
## 出处：`CharacterMainControl.CharacterWalkSpeed`（IL 6566）/ `walkSpeedHash`（IL 6198）。
const BASE_WALK_SPEED_DEFAULT := 4.0
static var BASE_WALK_SPEED: float = BASE_WALK_SPEED_DEFAULT
## 出处：`CharacterMainControl.CharacterRunSpeed`（IL 6634）/ `runSpeedHash`（IL 6202）。
const BASE_RUN_SPEED_DEFAULT := 6.0
static var BASE_RUN_SPEED: float = BASE_RUN_SPEED_DEFAULT
## 角色 StatCollection 里的 `Stamina` 基准值（哈希字符串就叫 "Stamina"）。
## 出处：`CharacterMainControl.MaxStamina`（IL 6705）/ `maxStaminaHash`（IL 6230）。
const BASE_MAX_STAMINA_DEFAULT := 100.0
static var BASE_MAX_STAMINA: float = BASE_MAX_STAMINA_DEFAULT
## 翻滚一次的固定消耗。出处：`CA_Dash.staminaCost = 10f`（IL 4322，同值另见 IL 32634）。
const DASH_STAMINA_COST_DEFAULT := 10.0
static var DASH_STAMINA_COST: float = DASH_STAMINA_COST_DEFAULT
## 背包网格列数。出处：`InventoryDisplay.contentLayout : GridLayoutGroup`（IL 102553），
## 列数取 `contentLayout.constraintCount`（IL 102797 用它算行数，同类换算见 IL 77103）；
## 5 是 Unity 预置体上的序列化字段（`m_ConstraintCount`），IL 里没有字面量。
const GRID_COLUMNS_DEFAULT := 5
static var GRID_COLUMNS: int = GRID_COLUMNS_DEFAULT
## 快捷栏格数。出处：`InventoryDisplay.shortcutsRange = new Vector2Int(0, 3)`（IL 102568）。
const QUICK_SLOTS_DEFAULT := 4
static var QUICK_SLOTS: int = QUICK_SLOTS_DEFAULT
## 维修：一次修满要额外损失的最大耐久比例。
## 出处：`Item.GetRepairLossRatio()`（IL 27603）默认走 `Constants.RepairLossRatio`，
## 解包常量表里是 0.14（IL 里只有字段访问，数字来自 Constants 资源）。
const REPAIR_LOSS_RATIO_DEFAULT := 0.14
static var REPAIR_LOSS_RATIO: float = REPAIR_LOSS_RATIO_DEFAULT
## 武器 / 装备各自的损耗系数，原作两个都是 1（`WeaponRepairLossFactor` IL 8708、
## `EquipmentRepairLossFactor` IL 8718），留成表里的字段方便单独调。
const WEAPON_REPAIR_LOSS_FACTOR_DEFAULT := 1.0
static var WEAPON_REPAIR_LOSS_FACTOR: float = WEAPON_REPAIR_LOSS_FACTOR_DEFAULT
const EQUIPMENT_REPAIR_LOSS_FACTOR_DEFAULT := 1.0
static var EQUIPMENT_REPAIR_LOSS_FACTOR: float = EQUIPMENT_REPAIR_LOSS_FACTOR_DEFAULT
## 维修价格 = ceil(Value * 修回的耐久 / 上限 * 这个系数)。出处：`ItemRepairView`
## 的 `CalculateRepairPrice`（IL 109220-109560 段里的 0.5）。
const REPAIR_PRICE_RATE_DEFAULT := 0.5
static var REPAIR_PRICE_RATE: float = REPAIR_PRICE_RATE_DEFAULT
## 维修靠这个标签判定（原作 `Item.CanRepair` 里的 `Tag "Repairable"`）。
const TAG_REPAIRABLE := "Repairable"
## 一格一堆（Inventory.content 是扁平 List<Item>，容量就是格数）。
const CELL_SIZE := Vector2i(1, 1)


## 读核心常量表。文件丢了就给一张空表（此时 `boot()` 全部退回代码基线）。
static func core_table() -> TuningTable:
	if _core != null:
		return _core
	var t := load(CORE_TABLE) as TuningTable
	if t == null:
		push_warning("[item-defs] 读不到 %s，按代码基线跑" % CORE_TABLE)
		t = TuningTable.new()
		t.title = "核心常量"
	_core = t
	return _core


## 把表里的值灌进上面的 static var。启动时自动跑一次；改完表再调一次即刻生效。
static func boot() -> void:
	core_table()
	BASE_CAPACITY = _corei("base_capacity", BASE_CAPACITY_DEFAULT)
	BASE_MAX_WEIGHT = _coref("base_max_weight", BASE_MAX_WEIGHT_DEFAULT)
	BASE_MAX_HEALTH = _coref("base_max_health", BASE_MAX_HEALTH_DEFAULT)
	BASE_MAX_ENERGY = _coref("base_max_energy", BASE_MAX_ENERGY_DEFAULT)
	BASE_MAX_WATER = _coref("base_max_water", BASE_MAX_WATER_DEFAULT)
	BASE_WALK_SPEED = _coref("base_walk_speed", BASE_WALK_SPEED_DEFAULT)
	BASE_RUN_SPEED = _coref("base_run_speed", BASE_RUN_SPEED_DEFAULT)
	BASE_MAX_STAMINA = _coref("base_max_stamina", BASE_MAX_STAMINA_DEFAULT)
	DASH_STAMINA_COST = _coref("dash_stamina_cost", DASH_STAMINA_COST_DEFAULT)
	GRID_COLUMNS = _corei("grid_columns", GRID_COLUMNS_DEFAULT)
	QUICK_SLOTS = _corei("quick_slots", QUICK_SLOTS_DEFAULT)
	REPAIR_LOSS_RATIO = _coref("repair_loss_ratio", REPAIR_LOSS_RATIO_DEFAULT)
	WEAPON_REPAIR_LOSS_FACTOR = _coref("weapon_repair_loss_factor",
		WEAPON_REPAIR_LOSS_FACTOR_DEFAULT)
	EQUIPMENT_REPAIR_LOSS_FACTOR = _coref("equipment_repair_loss_factor",
		EQUIPMENT_REPAIR_LOSS_FACTOR_DEFAULT)
	REPAIR_PRICE_RATE = _coref("repair_price_rate", REPAIR_PRICE_RATE_DEFAULT)


## 丢掉缓存重新读表（数值面板"应用到数据"按钮走这个）。
static func reload() -> void:
	_core = null
	boot()


## 把表里的值原样导出一份（审计脚本 / 测试用）。
static func core_values() -> Dictionary:
	return {
		"base_capacity": BASE_CAPACITY,
		"base_max_weight": BASE_MAX_WEIGHT,
		"base_max_health": BASE_MAX_HEALTH,
		"base_max_energy": BASE_MAX_ENERGY,
		"base_max_water": BASE_MAX_WATER,
		"base_walk_speed": BASE_WALK_SPEED,
		"base_run_speed": BASE_RUN_SPEED,
		"base_max_stamina": BASE_MAX_STAMINA,
		"dash_stamina_cost": DASH_STAMINA_COST,
		"grid_columns": GRID_COLUMNS,
		"quick_slots": QUICK_SLOTS,
		"repair_loss_ratio": REPAIR_LOSS_RATIO,
		"weapon_repair_loss_factor": WEAPON_REPAIR_LOSS_FACTOR,
		"equipment_repair_loss_factor": EQUIPMENT_REPAIR_LOSS_FACTOR,
		"repair_price_rate": REPAIR_PRICE_RATE,
	}


static func _coref(field: String, fallback: float) -> float:
	var v: Variant = core_table().value(field, fallback)
	return float(v)


static func _corei(field: String, fallback: int) -> int:
	var v: Variant = core_table().value(field, fallback)
	return int(v)


static func _static_init() -> void:
	boot()

# ---------------------------------------------------------------- 工具

static func category_name(c: int) -> String:
	return CATEGORY_NAMES.get(c, "其他") as String


static func category_color(c: int) -> Color:
	return CATEGORY_COLORS.get(c, Color(0.3, 0.31, 0.33)) as Color


static func slot_name(s: int) -> String:
	return SLOT_NAMES.get(s, "?") as String


static func quality_name(q: int) -> String:
	return QUALITY_NAMES.get(q, "普通") as String


static func quality_color(q: int) -> Color:
	return QUALITY_COLORS.get(q, Color(0.72, 0.73, 0.75)) as Color


static func sort_name(m: int) -> String:
	return SORT_NAMES.get(m, "类别") as String


static func weight_tier_name(t: int) -> String:
	return WEIGHT_TIER_NAMES.get(t, "负重") as String


static func weight_tier_color(t: int) -> Color:
	return WEIGHT_TIER_COLORS.get(t, Color(0.92, 0.88, 0.45)) as Color


## 负重比例 -> 档位。
static func weight_tier_of(ratio: float) -> int:
	if ratio <= 0.25:
		return WeightTier.LIGHT
	if ratio <= 0.75:
		return WeightTier.NORMAL
	if ratio <= 1.0:
		return WeightTier.HEAVY
	return WeightTier.OVERWEIGHT


static func weight_speed_multiplier(ratio: float) -> float:
	return WEIGHT_TIER_SPEED.get(weight_tier_of(ratio), 1.0) as float


## 这个槽位收不收这个类别。
static func slot_accepts(slot: int, category: int) -> bool:
	var list := SLOT_CATEGORIES.get(slot, []) as Array
	return list.has(category)
