extends SceneTree
## RPG 属性系统的数值自检。
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         --script res://games/duckov/tools/rpg_stats_test.gd
##
## 逐条对着解包出来的本体数值断言：基础属性表、护甲减伤曲线、元素分段、
## 耐力消耗 / 恢复、负重分档 buff、出血三档、持续伤害、饥饿口渴消耗。
## 任何一条对不上就退出码 1，方便回归。
##
## 数值来源（都能在 D:\RE 下复现）：
##   * 角色基准 71 条属性 -> ASExport\StatCollection @114350.json
##   * 护甲 / 背包加成    -> ASExport\Item @*.json -> modifiers（target = Character）
##   * buff               -> ASExport\Buff @*.json -> Effect -> Trigger / ModifierAction
##   * 扣血公式           -> decompile\TeamSoda.Duckov.Core\Health.cs

var _pass := 0
var _fail := 0


func _initialize() -> void:
	_test_base_stats()
	_test_modifier_order()
	_test_armor_curve()
	_test_hurt_pipeline()
	_test_element_split()
	_test_stamina()
	_test_weight_and_buff()
	_test_bleed_buffs()
	_test_dot()
	_test_equipment_sync()
	_test_vitals()
	print("[rpg] pass=%d fail=%d" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


# ---------------------------------------------------------------- 基础属性表

func _test_base_stats() -> void:
	var s := CharacterStats.new()
	_near("MaxHealth", s.get_value(CharacterStats.K_MAX_HEALTH), 200.0)
	_near("Stamina", s.get_value(CharacterStats.K_STAMINA), 100.0)
	_near("StaminaDrainRate", s.get_value(CharacterStats.K_STAMINA_DRAIN_RATE), 7.0)
	_near("StaminaRecoverRate", s.get_value(CharacterStats.K_STAMINA_RECOVER_RATE), 20.0)
	_near("StaminaRecoverTime", s.get_value(CharacterStats.K_STAMINA_RECOVER_TIME), 1.5)
	_near("WalkSpeed", s.get_value(CharacterStats.K_WALK_SPEED), 4.0)
	_near("RunSpeed", s.get_value(CharacterStats.K_RUN_SPEED), 6.0)
	_near("MaxWeight", s.get_value(CharacterStats.K_MAX_WEIGHT), 45.0)
	_near("MaxEnergy", s.get_value(CharacterStats.K_MAX_ENERGY), 100.0)
	_near("EnergyCost", s.get_value(CharacterStats.K_ENERGY_COST), 8.0)
	_near("MaxWater", s.get_value(CharacterStats.K_MAX_WATER), 100.0)
	_near("WaterCost", s.get_value(CharacterStats.K_WATER_COST), 9.0)
	_near("InventoryCapacity", s.get_value(CharacterStats.K_INVENTORY_CAPACITY), 10.0)
	_near("DashSpeed", s.get_value(CharacterStats.K_DASH_SPEED), 10.0)
	_near("BodyArmor", s.get_value(CharacterStats.K_BODY_ARMOR), 0.0)
	_near("HeadArmor", s.get_value(CharacterStats.K_HEAD_ARMOR), 0.0)
	_near("Moveability", s.get_value(CharacterStats.K_MOVEABILITY), 1.0)
	# 派生：本体 CharacterWalkSpeed = WalkSpeed × Moveability
	_near("walk_speed", s.walk_speed(), 4.0)
	_near("run_speed", s.run_speed(), 6.0)


## Add -> PercentageAdd -> PercentageMultiply，本体的 `Stat.Recalculate` 顺序。
func _test_modifier_order() -> void:
	var s := CharacterStats.new()
	s.set_base(CharacterStats.K_MAX_HEALTH, 100.0)
	s.add_modifier(CharStatMod.add(CharacterStats.K_MAX_HEALTH, 10.0))
	s.add_modifier(CharStatMod.pct_add(CharacterStats.K_MAX_HEALTH, 0.5))
	s.add_modifier(CharStatMod.pct_mul(CharacterStats.K_MAX_HEALTH, 0.2))
	# (100 + 10) × 1.5 × 1.2 = 198
	_near("修饰器结算顺序", s.get_value(CharacterStats.K_MAX_HEALTH), 198.0)


# ---------------------------------------------------------------- 护甲

## 护甲系数 2 / (clamp(护甲 - 穿甲, 0, 999) + 2)，本体 Health.Hurt() 原式。
func _test_armor_curve() -> void:
	var cases := [[0.0, 1.0], [1.0, 2.0 / 3.0], [2.0, 0.5], [6.0, 0.25], [8.0, 0.2], [18.0, 0.1]]
	for c in cases:
		var got := _armor_factor(c[0], 0.0)
		_near("护甲 %.0f 的系数" % c[0], got, c[1])
	# 穿甲把护甲打回去：护甲 8 挨 6 点穿甲，等于护甲 2
	_near("护甲 8 挨穿甲 6", _armor_factor(8.0, 6.0), 0.5)
	# 穿甲超过护甲就只剩系数 1（clamp 到 0）
	_near("护甲 4 挨穿甲 9", _armor_factor(4.0, 9.0), 1.0)


func _armor_factor(armor: float, piercing: float) -> float:
	return 2.0 / (clampf(armor - piercing, 0.0, 999.0) + 2.0)


func _test_hurt_pipeline() -> void:
	var s := CharacterStats.new()
	s.set_base(CharacterStats.K_MAX_HEALTH, 40.0)
	s.set_base(CharacterStats.K_BODY_ARMOR, 2.0)   # 二级甲，本体真值
	var h := HealthComponent.new()
	root.add_child(h)
	h.stats = s
	h.set_health(40.0)

	var info := DamageInfo.new()
	info.damage_value = 100.0
	info.add_element(WeaponDefs.Element.PHYSICS, 1.0)
	h.hurt(info)
	# 100 × 0.5 = 50；血量 40 -> -10，被"最后一下致死"抬到 41
	_near("护甲 2 后最终伤害", info.final_damage, 41.0)
	_ok("挨完就死了", h.is_dead)

	var h2 := HealthComponent.new()
	root.add_child(h2)
	h2.stats = s
	h2.set_health(40.0)
	var small := DamageInfo.new()
	small.damage_value = 20.0
	small.add_element(WeaponDefs.Element.PHYSICS, 1.0)
	h2.hurt(small)
	# 20 × 0.5 = 10，血量 40 -> 30
	_near("护甲 2 挡掉一半", small.final_damage, 10.0)
	_near("扣完的血量", h2.current_health, 30.0)

	# 最后一下一定致死：剩 30，打 100（护甲后 50 > 30），final 被抬到 31
	var kill := DamageInfo.new()
	kill.damage_value = 100.0
	kill.add_element(WeaponDefs.Element.PHYSICS, 1.0)
	h2.hurt(kill)
	_near("致死那一下的 final", kill.final_damage, 31.0)
	_ok("血量归零后 is_dead", h2.is_dead)

	# 真实伤害无视护甲
	var h3 := HealthComponent.new()
	root.add_child(h3)
	h3.stats = s
	h3.set_health(40.0)
	var real := DamageInfo.new()
	real.damage_value = 30.0
	real.damage_type = DamageInfo.DamageType.REAL
	real.add_element(WeaponDefs.Element.PHYSICS, 1.0)
	h3.hurt(real)
	_near("真实伤害不吃护甲", real.final_damage, 30.0)
	_near("真实伤害后的血量", h3.current_health, 10.0)
	h3.queue_free()
	h2.queue_free()
	h.queue_free()


## 元素分段：每段各自乘抗性，不足 1 点保底 1 点。
func _test_element_split() -> void:
	var s := CharacterStats.new()
	s.set_base(CharacterStats.K_MAX_HEALTH, 1000.0)
	s.set_base(CharacterStats.K_ELEMENT_FIRE, 0.5)    # 抗火一半
	s.set_base(CharacterStats.K_ELEMENT_POISON, 2.0)  # 怕毒双倍
	var h := HealthComponent.new()
	root.add_child(h)
	h.stats = s
	h.set_health(1000.0)

	var info := DamageInfo.new()
	info.damage_value = 100.0
	info.add_element(WeaponDefs.Element.PHYSICS, 0.5)
	info.add_element(WeaponDefs.Element.FIRE, 0.5)
	h.hurt(info)
	# 物理 50 + 火焰 50 × 0.5 = 75
	_near("物理 / 火焰分段", info.final_damage, 75.0)
	_ok("分段明细写进 element_damage", info.element_damage.size() == 2)

	var info2 := DamageInfo.new()
	info2.damage_value = 100.0
	info2.add_element(WeaponDefs.Element.POISON, 1.0)
	h.hurt(info2)
	_near("中毒双倍", info2.final_damage, 200.0)

	# 保底 1 点：伤害 0.4 全打在抗性 0.5 的火上 -> 0.2，抬到 1
	var info3 := DamageInfo.new()
	info3.damage_value = 0.4
	info3.add_element(WeaponDefs.Element.FIRE, 1.0)
	h.hurt(info3)
	_near("单段保底 1 点", info3.final_damage, 1.0)
	h.queue_free()


# ---------------------------------------------------------------- 耐力

func _test_stamina() -> void:
	var s := CharacterStats.new()
	var st := StaminaComponent.new()
	root.add_child(st)
	st.stats = s
	st.refill()
	_near("耐力上限", st.max_stamina(), 100.0)

	# 跑 1 秒：DrainRate 7 × 1 = 7
	st.update(1.0, true)
	_near("跑 1 秒后的耐力", st.current, 93.0)
	# 头在水里翻倍
	st.update(1.0, true, true)
	_near("头入水双倍消耗", st.current, 79.0)

	# 停下来先攒 StaminaRecoverTime（1.5 s），攒满之前一点都不回
	st.update(1.4, false)
	_near("恢复延迟内不回耐力", st.current, 79.0)
	# 攒满之后按 RecoverRate 20/秒回：0.5 s -> +10
	st.update(0.5, false)
	_near("延迟过后按 20/秒回", st.current, 89.0)

	# 起跑门槛：低于 20% 起不来，归零直接跑不动
	st.current = 15.0
	st.is_running = false
	_ok("耐力 15%% 且没在跑 -> 起不来", not st.can_run())
	st.is_running = true
	_ok("已经在跑 -> 不打断", st.can_run())
	st.current = 0.0
	_ok("耐力归零 -> 跑不动", not st.can_run())

	# 翻滚固定扣 10（CA_Dash.staminaCost）
	st.refill()
	_ok("翻滚扣 10 点", st.use(ItemDefs.DASH_STAMINA_COST))
	_near("翻滚后的耐力", st.current, 90.0)
	st.queue_free()


# ---------------------------------------------------------------- 负重 / buff

func _test_weight_and_buff() -> void:
	_eq("负重 20%% -> 轻盈", ItemDefs.weight_tier_of(0.2), ItemDefs.WeightTier.LIGHT)
	_eq("负重 25%% -> 轻盈", ItemDefs.weight_tier_of(0.25), ItemDefs.WeightTier.LIGHT)
	_eq("负重 60%% -> 正常负重", ItemDefs.weight_tier_of(0.6), ItemDefs.WeightTier.NORMAL)
	_eq("负重 75%% -> 正常负重", ItemDefs.weight_tier_of(0.75), ItemDefs.WeightTier.NORMAL)
	_eq("负重 90%% -> 超重", ItemDefs.weight_tier_of(0.9), ItemDefs.WeightTier.HEAVY)
	_eq("负重 100%% -> 超重", ItemDefs.weight_tier_of(1.0), ItemDefs.WeightTier.HEAVY)
	_eq("负重 120%% -> 无法承受", ItemDefs.weight_tier_of(1.2), ItemDefs.WeightTier.OVERWEIGHT)

	var a := _make_attrs()
	# 轻盈：Walk / Run +15%（Buff @1021 的两个 ModifierAction）
	a.set_load(0.2 * 45.0)
	a._update_weight()
	_near("轻盈的步行速度", a.walk_speed(), 4.0 * 1.15)
	_near("轻盈的奔跑速度", a.run_speed(), 6.0 * 1.15)
	_ok("轻盈 buff 挂上了", a.buffs.has(BuffData.ID_WEIGHT_LIGHT))
	# 超重：Walk / Run -40%，能量 / 水分消耗 +25%（Buff @1023）
	a.set_load(0.9 * 45.0)
	a._update_weight()
	_near("超重的步行速度", a.walk_speed(), 4.0 * 0.6)
	_near("超重的奔跑速度", a.run_speed(), 6.0 * 0.6)
	_near("超重的能量消耗", a.stats.get_value(CharacterStats.K_ENERGY_COST), 8.0 * 1.25)
	_near("超重的水分消耗", a.stats.get_value(CharacterStats.K_WATER_COST), 9.0 * 1.25)
	_ok("负重 buff 挂上了", a.buffs.has(BuffData.ID_WEIGHT_SUPER_HEAVY))
	# 换档：旧的那个要被顶掉
	a.set_load(0.2 * 45.0)
	a._update_weight()
	_ok("换档后只剩一个负重 buff", a.buffs.all().size() == 1)
	_ok("换档后是轻盈", a.buffs.has(BuffData.ID_WEIGHT_LIGHT))
	a.queue_free()


## 出血三档。本体里伤口 / 骨裂的 exclusiveTag 是 0（不互斥），只有流血带
## Bleeding(1)，所以三档能同时挂在一个人身上，不是互相顶。
func _test_bleed_buffs() -> void:
	var b := _make_attrs()
	b.buffs.add(BuffData.wound())
	_ok("先挂伤口", b.buffs.has(BuffData.ID_WOUND))
	_near("伤口把生命上限打到 30", b.stats.max_health(), 30.0)

	b.buffs.add(BuffData.bone_crack())
	_ok("骨裂不会顶掉伤口（tag 都是 0）", b.buffs.has(BuffData.ID_WOUND)
		and b.buffs.has(BuffData.ID_BONE_CRACK))

	b.buffs.add(BuffData.bleeding())
	_ok("流血跟它们不同 tag，也不冲突", b.buffs.has(BuffData.ID_BLEED))
	_eq("身上三个 debuff", b.buffs.all().size(), 3)

	# 流血是同一 tag 互斥里唯一的成员，再挂一次 = 叠层，不新增实例
	var inst := b.buffs.add(BuffData.bleeding())
	_eq("同 id 再来一次叠到 2 层", inst.layers, 2)
	_eq("叠层不新增实例", b.buffs.all().size(), 3)

	# 伤口叠到 2 层：本体每层各挂一条修饰器，这里 -10 × 2
	b.buffs.add(BuffData.wound())
	_near("伤口两层把生命上限打到 20", b.stats.max_health(), 20.0)
	b.queue_free()


## 持续伤害：流血每 1.5 秒 1 点真实伤害，按层数放大。
func _test_dot() -> void:
	var a := _make_attrs()
	a.health.set_health(40.0)
	a.buffs.add(BuffData.bleeding())
	# 不够一个周期时不掉血
	a.buffs._process(1.0)
	_near("不到 1.5 秒不掉血", a.health.current_health, 40.0)
	a.buffs._process(0.5)
	_near("1.5 秒掉 1 点", a.health.current_health, 39.0)
	# 再叠一层：每跳 2 点
	a.buffs.add(BuffData.bleeding())
	a.buffs._process(1.5)
	_near("两层每跳 2 点", a.health.current_health, 37.0)
	a.queue_free()


# ---------------------------------------------------------------- 装备

func _test_equipment_sync() -> void:
	var a := _make_attrs()
	var armor := ItemRegistry.item_by_id("armor_lv2")
	var helmet := ItemRegistry.item_by_id("helmet_lv2")
	var pack := ItemRegistry.item_by_id("backpack_lv3")
	if armor == null or helmet == null or pack == null:
		_fail += 1
		print("  FAIL 装备同步：data/items 里找不到 armor_lv2 / helmet_lv2 / backpack_lv3")
		a.queue_free()
		return
	var eq := Equipment.new()
	eq.equip(ItemDefs.EquipSlot.ARMOR, ItemStack.new(armor, 1))
	eq.equip(ItemDefs.EquipSlot.HELMET, ItemStack.new(helmet, 1))
	eq.equip(ItemDefs.EquipSlot.BACKPACK, ItemStack.new(pack, 1))
	a.sync_equipment(eq)
	# 本体 Item_ArmorLV2 的 BodyArmor = 2，Item_HelmatLV2 的 HeadArmor = 2
	_near("二级甲 = 2 点身体护甲", a.body_armor(), 2.0)
	_near("二级盔 = 2 点头部护甲", a.head_armor(), 2.0)
	# 本体 Item_BackpackLV3：InventoryCapacity +17、MaxWeight +15
	_eq("三级背包 +17 格", a.stats.inventory_capacity(), 27)
	_near("三级背包 +15 kg 负重", a.max_weight(), 60.0)
	# 本体护甲不拖慢移速，减速只来自负重 buff，所以机动性还是 1
	_near("护甲不影响机动性", a.stats.moveability(), 1.0)
	# 二级盔顺带 +1 抗寒（本体 Item_HelmatLV2 的 ColdProtection）
	_near("二级盔 +1 抗寒", a.stats.get_value(&"ColdProtection"), 1.0)
	# 换掉护甲：旧修饰要整批撤掉
	eq.unequip(ItemDefs.EquipSlot.ARMOR)
	a.sync_equipment(eq)
	_near("卸下护甲后护甲归零", a.body_armor(), 0.0)
	_near("卸下护甲后头部护甲还在", a.head_armor(), 2.0)
	a.queue_free()


# ---------------------------------------------------------------- 饥饿 / 口渴

func _test_vitals() -> void:
	var a := _make_attrs()
	a.survival_enabled = true
	_near("能量上限", a.vitals.max_energy, 100.0)
	_near("水分上限", a.vitals.max_water, 100.0)
	# EnergyCost 8 / 分钟 -> 60 秒掉 8
	a._tick_survival(60.0)
	_near("60 秒后能量", a.vitals.energy, 92.0)
	# WaterCost 9 / 分钟
	_near("60 秒后水分", a.vitals.water, 91.0)
	# 掉到 0 挂 Starve
	a._tick_survival(10000.0)
	_ok("能量见底挂饥饿", a.buffs.has(BuffData.ID_STARVE))
	_ok("水分见底挂口渴", a.buffs.has(BuffData.ID_THIRSTY))
	# Buff @1032：Walk / Run -10%
	_near("饥饿的奔跑速度", a.run_speed(), 6.0 * 0.9)
	# 又饿又渴：耐力恢复 -50% 再 -70%，本体的 PercentageAdd 会把 1+sum 夹到 0
	_near("又饿又渴耐力回不动", a.stats.stamina_recover_rate(), 0.0)
	a.queue_free()

	# 单独挂饥饿：耐力恢复 -50% -> 10/秒（同一条只挂一次，不叠层）
	var b := _make_attrs()
	b.buffs.add(BuffData.starve())
	_near("饥饿的耐力恢复", b.stats.stamina_recover_rate(), 20.0 * 0.5)
	_near("饥饿的步行速度", b.walk_speed(), 4.0 * 0.9)
	b.buffs.add(BuffData.thirsty())
	_near("口渴再砍 70%%", b.stats.stamina_recover_rate(), 0.0)
	b.queue_free()


# ---------------------------------------------------------------- 工具

func _make_attrs() -> AttributesComponent:
	var a := AttributesComponent.new()
	root.add_child(a)
	# `--script` 模式下没有帧循环，_ready 的派发靠不住，这里手动补一次
	if a.stats == null:
		a._ready()
	return a


func _near(label: String, got: float, want: float) -> void:
	if absf(got - want) < 0.001:
		_pass += 1
	else:
		_fail += 1
		print("  FAIL %s: got %.4f want %.4f" % [label, got, want])


func _eq(label: String, got: Variant, want: Variant) -> void:
	if got == want:
		_pass += 1
	else:
		_fail += 1
		print("  FAIL %s: got %s want %s" % [label, str(got), str(want)])


func _ok(label: String, cond: bool) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		print("  FAIL %s" % label)
