class_name AttributesComponent
extends Node
## 角色 RPG 属性的总入口：属性表 + 血量 + 耐力 + buff + 负重 + 饥渴。
##
## 对标本体的 `CharacterMainControl`：一个组件持有 StatCollection，下面挂着
## Health、BuffManager，然后每帧 `UpdateStats()` 跑耐力、`UpdateWeightState()`
## 跑负重档、`UpdateThirstyAndStarve()` 跑饥渴。外围（HUD、玩家控制器、背包）
## 只问它一个，不用各自去翻属性表。
##
## 子节点是自己建的，所以往任何角色节点上挂一个 AttributesComponent 就够了。

signal health_changed(current: float, maximum: float)
signal stamina_changed(current: float, maximum: float)
signal vitals_changed
signal buffs_changed
signal hurt(info: DamageInfo)
signal died(info: DamageInfo)
## 锈蚀值变了（文档 §3.4 锈蚀咬合）：被蜂群咬中掉的是这个，不是血
signal rust_changed(current: float)
## 耐力耗尽（转发自 StaminaComponent.exhausted，供上层订阅）。无参。
signal stamina_exhausted

## 装备来源的修饰器统一用这个 tag，换装备时整批撤。
const EQUIP_SOURCE := &"equipment"

@export var advanced_debuff_mode := false
## 关掉后能量 / 水分不掉（打靶调试时开着很烦）。
@export var survival_enabled := true
## 关掉后负重不影响速度（本体的非突袭地图就是这个行为）。
@export var weight_effects_enabled := true
@export var start_full := true

var stats: CharacterStats = null
var health: HealthComponent = null
var stamina: StaminaComponent = null
var buffs: BuffManager = null
## 能量（饱食度）/ 水分，跟本体 MaxEnergy / MaxWater 对应。
var vitals: Vitals = null

var equipment: Equipment = null
var total_weight := 0.0
## 这一帧是否在奔跑（由角色控制器写，耐力组件读）。
var running := false
## 这一帧是否在翻滚（由角色控制器每帧写，HUD 读；不进协议，仅本地 UI 镜像）。
var dodging := false
## 锈蚀值 0~100（文档 §3.4）
var rust := 0.0
const RUST_MAX := 100.0

var _starving := false
var _thirsty := false
var _weight_id := -1


func _ready() -> void:
	stats = CharacterStats.new()
	health = HealthComponent.new()
	health.name = "Health"
	health.stats = stats
	health.is_main_character = true
	health.advanced_debuff_mode = advanced_debuff_mode
	add_child(health)
	stamina = StaminaComponent.new()
	stamina.name = "Stamina"
	stamina.stats = stats
	add_child(stamina)
	buffs = BuffManager.new()
	buffs.name = "Buffs"
	buffs.stats = stats
	add_child(buffs)
	vitals = Vitals.new(stats.get_value(CharacterStats.K_MAX_ENERGY),
		stats.get_value(CharacterStats.K_MAX_WATER))

	if start_full:
		health.set_health(stats.max_health())
		stamina.refill()
	health.health_changed.connect(func(c: float, m: float) -> void: health_changed.emit(c, m))
	health.hurt_taken.connect(func(info: DamageInfo) -> void: hurt.emit(info))
	health.died.connect(func(info: DamageInfo) -> void: died.emit(info))
	health.bleeding.connect(_on_bleeding)
	health.buff_requested.connect(_on_buff_requested)
	stamina.changed.connect(func(c: float, m: float) -> void: stamina_changed.emit(c, m))
	stamina.exhausted.connect(func() -> void: stamina_exhausted.emit())
	buffs.changed.connect(func() -> void: buffs_changed.emit())
	buffs.dot_tick.connect(_on_dot_tick)


func _process(delta: float) -> void:
	# F-07：恢复速率先按饥渴 / 体温折一遍，再交给耐力组件
	stamina.recover_multiplier = stamina_recover_multiplier()
	stamina.update(delta, running)
	_update_weight()
	_tick_survival(delta)
	_tick_temperature(delta)


# ---------------------------------------------------------------- 挨打 / 治疗

func take_damage(info: DamageInfo) -> bool:
	return health.hurt(info)


## 快捷造一发伤害：`value` 是护甲前的原始伤害。
func hit(value: float, crit_rate := 0.0, crit_damage_factor := 1.0,
		armor_piercing := 0.0, armor_break := 0.0, element := WeaponDefs.Element.PHYSICS,
		bleed_chance := 0.0) -> bool:
	var info := DamageInfo.new()
	info.damage_value = value
	info.crit_rate = crit_rate
	info.crit_damage_factor = crit_damage_factor
	info.armor_piercing = armor_piercing
	info.armor_break = armor_break
	info.bleed_chance = bleed_chance
	info.add_element(element, 1.0)
	return health.hurt(info)


func heal(amount: float) -> float:
	return health.add_health(amount)


func feed(amount: float) -> float:
	var v := vitals.feed(amount)
	vitals_changed.emit()
	return v


func drink(amount: float) -> float:
	var v := vitals.drink(amount)
	vitals_changed.emit()
	return v


func revive() -> void:
	health.revive(1.0)
	stamina.refill()
	vitals.energy = stats.get_value(CharacterStats.K_MAX_ENERGY)
	vitals.water = stats.get_value(CharacterStats.K_MAX_WATER)
	vitals_changed.emit()


# ---------------------------------------------------------------- 负重

func set_load(weight: float, max_weight := -1.0) -> void:
	total_weight = weight
	if max_weight > 0.0:
		stats.set_base(CharacterStats.K_MAX_WEIGHT, max_weight)


func max_weight() -> float:
	return stats.max_weight()


func weight_ratio() -> float:
	return total_weight / maxf(max_weight(), 0.001)


func weight_tier() -> int:
	return ItemDefs.weight_tier_of(weight_ratio())


func weight_tier_name() -> String:
	return ItemDefs.weight_tier_name(weight_tier())


## 负重换档 -> 换 buff（本体 `UpdateWeightState()`：先按 tag 清，再挂新的）。
func _update_weight() -> void:
	if not weight_effects_enabled:
		return
	var data := BuffData.weight_buff_of(weight_ratio())
	var want := -1 if data == null else data.id
	if want == _weight_id:
		return
	_weight_id = want
	buffs.remove_by_tag(BuffData.ExclusiveTag.WEIGHT, false)
	if data != null:
		buffs.add(data)


# ---------------------------------------------------------------- 装备

## 把装备槽上的护甲 / 头盔 / 背包折算成属性修饰。换装备时重算一遍即可。
func sync_equipment(eq: Equipment) -> void:
	equipment = eq
	stats.remove_modifiers_from(EQUIP_SOURCE)
	if eq == null:
		return
	health.armor_item = eq.get_stack(ItemDefs.EquipSlot.ARMOR)
	health.helmet_item = eq.get_stack(ItemDefs.EquipSlot.HELMET)
	for slot_key in eq.slots:
		var slot := int(slot_key)
		var stack := eq.get_stack(slot)
		if stack == null or stack.data == null:
			continue
		# 耐久见底的装备不再提供加成（本体里物品会彻底损坏，这里退化成"失效"）
		var usable := 1.0 if stack.durability_ratio() > 0.0 else 0.0
		if usable <= 0.0:
			continue
		# 本体里"这件装备改角色的哪些属性"整份写在 Item.modifiers 里，
		# ItemData.stat_modifiers() 直接把它翻成 CharStatMod。
		for m in stack.data.stat_modifiers():
			var mod := m as CharStatMod
			mod.source = EQUIP_SOURCE
			stats.add_modifier(mod)


# ---------------------------------------------------------------- 饥渴

## 本体：`EnergyCost` / `WaterCost` 是每分钟的消耗量，掉到 0 挂 Starve / Thirsty。
func _tick_survival(delta: float) -> void:
	if not survival_enabled:
		return
	var e_cost := stats.get_value(CharacterStats.K_ENERGY_COST) / 60.0 * delta
	var w_cost := stats.get_value(CharacterStats.K_WATER_COST) / 60.0 * delta
	vitals.energy = maxf(0.0, vitals.energy - e_cost)
	vitals.water = maxf(0.0, vitals.water - w_cost)
	if (vitals.energy <= 0.0) != _starving:
		_starving = vitals.energy <= 0.0
		if _starving:
			buffs.add(BuffData.starve())
		else:
			buffs.remove_by_tag(BuffData.ExclusiveTag.STARVE, false)
	if (vitals.water <= 0.0) != _thirsty:
		_thirsty = vitals.water <= 0.0
		if _thirsty:
			buffs.add(BuffData.thirsty())
		else:
			buffs.remove_by_tag(BuffData.ExclusiveTag.THIRSTY, false)
	vitals_changed.emit()


# ---------------------------------------------------------------- 体温 / 骨折（F-08）

## 体温向能维持的那一档漂。过热时水分掉得更快，失温时耐力恢复变慢（F-07）。
func _tick_temperature(delta: float) -> void:
	if vitals == null or not survival_enabled:
		return
	vitals.tick_temperature(delta)
	if vitals.is_overheated():
		# 出汗：只多耗水，不动能量
		vitals.water = maxf(0.0, vitals.water - FeelTuning.TEMP_HEAT_WATER_COST * delta)


## 耐力恢复速率的外部系数（F-07）：饿了 / 渴了 / 冻着了都回得慢。
## 三档写在 `FeelTuning` 里，回归测试直接读这个函数。
func stamina_recover_multiplier() -> float:
	if vitals == null:
		return 1.0
	var m := 1.0
	var e := vitals.energy_ratio()
	var w := vitals.water_ratio()
	if e <= 0.0 or w <= 0.0:
		m *= FeelTuning.STAMINA_STARVE_RECOVER_MULT
	elif e < FeelTuning.STAMINA_ENERGY_LOW or w < FeelTuning.STAMINA_WATER_LOW:
		m *= FeelTuning.STAMINA_LOW_RECOVER_MULT
	if is_cold():
		m *= FeelTuning.TEMP_COLD_STAMINA_MULT
	return m


## 骨折（F-08）。移速惩罚在 `player.gd` 里按 `FRACTURE_SPEED_MULT` 压，
## 这里只负责状态本身 —— HUD、AI、"能不能冲刺"都问这一个入口。
func fractured() -> bool:
	return buffs != null and buffs.has(BuffData.ID_FRACTURE)


func set_fracture(on: bool) -> void:
	if buffs == null:
		return
	if on:
		if not fractured():
			buffs.add(BuffData.fracture())
	elif fractured():
		buffs.remove_by_id(BuffData.ID_FRACTURE)


func body_temperature() -> float:
	return vitals.body_temp if vitals != null else FeelTuning.TEMP_NORMAL


func is_cold() -> bool:
	return vitals != null and vitals.is_cold()


func is_overheated() -> bool:
	return vitals != null and vitals.is_overheated()


func temperature_name() -> String:
	return vitals.temp_status_name() if vitals != null else "正常"


# ---------------------------------------------------------------- 回调

func _on_bleeding(kind: int) -> void:
	match kind:
		HealthComponent.BleedKind.BONE_CRACK:
			buffs.add(BuffData.bone_crack())
		HealthComponent.BleedKind.WOUND:
			buffs.add(BuffData.wound())
		_:
			buffs.add(BuffData.bleeding())


func _on_buff_requested(buff_id: int) -> void:
	match buff_id:
		BuffData.ID_BLEED:
			buffs.add(BuffData.bleeding())
		BuffData.ID_BONE_CRACK:
			buffs.add(BuffData.bone_crack())
		BuffData.ID_WOUND:
			buffs.add(BuffData.wound())
		_:
			push_warning("[attributes] 未登记的 buff id=%d" % buff_id)


## buff 的持续伤害：走和挨子弹完全同一条结算管线（保底 1 点、致死那一下
## 自动抬血……），所以骨裂能把人磨死，跟本体一致。
func _on_dot_tick(info: DamageInfo) -> void:
	health.hurt(info)


# ---------------------------------------------------------------- 给 UI 的读数

func walk_speed() -> float:
	return stats.walk_speed()


func run_speed() -> float:
	return stats.run_speed()


# ---------------------------------------------------------------- 锈蚀（§3.4）

## 被蜂群咬中：加锈蚀（§3.4）。返回加完之后的值。
## 它的终点不是死亡，是"你得回去修枪"：锈蚀↑ → 卡壳率↑ / 噪音↑ → 更大的 POI → 更多蜂群。
## 这条线在 S3 接上了（换算见 `RustRepair`）：卡壳率与噪音放大读 `rust_ratio()`，
## 维修费读 `RustRepair.cost_of()`。
## GM 关掉锈蚀（`RustRepair.set_rust_enabled(false)`）时这里直接短路：不写值、不发信号，
## 于是蜂群咬 / 锈行者抓 / 锈雾每秒这三条来源一起停，不用各自再判断一次。
func add_rust(amount: float) -> float:
	if not RustRepair.rust_enabled:
		return rust
	# S-55：雨 / 风暴按 rust_mult 放大入量（下游读法 `rust_ratio()` 不变）。
	# 乘在这一层而不是每个调用点：锈雾只是入量的一个来源，天气是"所有来源"的倍率，
	# 漏一个调用点就会出现"下雨天躲进屋里照样按晴天生锈"这种不一致。
	var wsvc := WeatherService.of(get_tree())
	var mult := wsvc.coeff("rust_mult", 1.0) if wsvc != null else 1.0
	rust = clampf(rust + amount * mult, 0.0, RUST_MAX)
	rust_changed.emit(rust)
	return rust


## 除锈（§14-6：锈蚀**可清除**，但要花时间 / 材料 —— 否则医疗与工程在长局里无事可做）。
## 医疗 / 工程两个域共同的落点，本步只留接口 + GM 面板验证。返回清完之后的值。
## **不做**时间自然衰减：锈蚀该是一个需要花动作去处理的状态，自然衰减会让它退化成等待条。
func clear_rust(amount: float) -> float:
	rust = clampf(rust - maxf(amount, 0.0), 0.0, RUST_MAX)
	rust_changed.emit(rust)
	return rust


func rust_ratio() -> float:
	if not RustRepair.rust_enabled:
		return 0.0
	return clampf(rust / RUST_MAX, 0.0, 1.0)


func body_armor() -> float:
	return stats.body_armor()


func head_armor() -> float:
	return stats.head_armor()


func health_ratio() -> float:
	return health.health_ratio()


func stamina_ratio() -> float:
	return stamina.ratio()
