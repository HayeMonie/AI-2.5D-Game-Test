class_name HealthComponent
extends Node
const BodyHealth := preload("res://games/duckov/scripts/medical/body_health.gd")
## 血量 / 护甲 / 元素抗性。对应 `TeamSoda.Duckov.Core\Health.cs`。
##
## 整个 `Hurt()` 的结算顺序照抄本体，唯一刻意保留的差异是"难度系数"和
## "AI 互殴系数"这两条跟关卡规则绑定的分支没有搬（本工程还没有关卡规则）：
##
##   伤害 × 暴击倍率
##       -> 护甲倍率 2 / (clamp(护甲 - 穿甲, 0, 999) + 2)
##       -> 按元素占比拆段，各段 × 目标元素抗性
##       -> 每段保底 1 点（只要这一段的两个系数都 > 0）
##       -> 求和 = final_damage
##
## 护甲为 0 时倍率是 1；护甲 2 是 0.5（-50%）；护甲 8 是 0.2（-80%）；护甲 18 是 0.1。
## 暴击 / 打头用头部护甲，其余用身体护甲，`armor_break` 只扣对应那件的耐久。
##
## 属性从 `stats`（CharacterStats）读；没挂 stats 就用下面的导出字段当固定值，
## 这样靶子这类不需要完整属性表的对象也能直接用同一套结算。

signal health_changed(current: float, maximum: float)
signal max_health_changed(maximum: float)
## GDScript 不允许信号和方法同名，所以这里叫 hurt_taken，方法保持 `hurt()`。
signal hurt_taken(info: DamageInfo)
signal died(info: DamageInfo)
## 出血判定结果：由外面（buff 管理器）决定挂哪个 buff。
signal bleeding(kind: int)
## 命中时附带的 buff（如感电 / 中毒），同样交给外面挂。
signal buff_requested(buff_id: int)
## 护甲或头盔耐久改变；装备系统据此立即重算属性与刷新界面。
signal armor_durability_changed(stack: ItemStack)

## 出血分档，对应本体 AdvancedDebuffMode 下的三级。
enum BleedKind {
	NONE = 0,
	BLEED = 1,       ## 流血 Buff_BleedS
	WOUND = 2,       ## 伤口 Buff_Wound
	BONE_CRACK = 3,  ## 骨裂 Buff_BoneCrack
}

@export var stats: CharacterStats = null
@export var base_max_health := 100.0
@export var base_body_armor := 0.0
@export var base_head_armor := 0.0
## 僵尸 / 特殊单位，吃 `damageFactorToZombie`。
@export var is_zombie := false
## 主角用的是 0.2 / 0.12 这两档出血概率，其他人 0.1 / 0.1。
@export var is_main_character := false
## 打开后才会有骨裂 / 伤口分级；关掉就是普通流血。
@export var advanced_debuff_mode := false
## 关掉后血见底只会停在 1（本体非突袭地图同款行为）。
@export var can_die := true
@export var invincible := false

var current_health := 0.0
var is_dead := false
## 仅玩家启用；本地和服务器用相同的分摊规则，客户端可用权威快照覆盖。
var body_health: BodyHealth = null
## 倒地模式：生命归零但还没确认死亡。伤害仍走护甲 / 元素计算并发出
## `hurt_taken`，但不改生命、不再发 `died`；救助状态机用最终伤害扣救援时间。
var downed := false
## 护甲 / 头盔那一堆（碎甲扣耐久用），由装备系统挂上来。
var armor_item: ItemStack = null
var helmet_item: ItemStack = null

var _last_max := -1.0


func _ready() -> void:
	if current_health <= 0.0:
		current_health = max_health()


# ---------------------------------------------------------------- 派生值

func max_health() -> float:
	return stats.max_health() if stats != null else base_max_health


func body_armor() -> float:
	return stats.body_armor() if stats != null else base_body_armor


func head_armor() -> float:
	return stats.head_armor() if stats != null else base_head_armor


func element_factor(element: int) -> float:
	return stats.element_factor(element) if stats != null else 1.0


func health_ratio() -> float:
	return clampf(current_health / maxf(max_health(), 0.001), 0.0, 1.0)


func is_alive() -> bool:
	return not is_dead and current_health > 0.0


# ---------------------------------------------------------------- 结算

## 挨一下。返回 true 表示真的吃到了伤害。
func hurt(info: DamageInfo) -> bool:
	var _trace_before := current_health
	if info == null or is_dead or invincible:
		return false
	# 联机总闸：伤害只在权威侧结算。客户端照样播枪火 / 弹道 / 飘字，但这一行
	# 拦在阵营与护甲结算之前，所以"客户端自己打出来的伤害"不算数 —— 血量一律
	# 以服务器广播为准（`NetService._cli_states` / `_cli_ai`）。
	# 没有联机服务时（单机 / 工具场景 / 单测）这个判定恒为 true，行为零变化。
	var _tree := get_tree()
	if _tree != null and not NetService.simulates(_tree):
		return false
	# 阵营豁免（S-35）与安全区免疫（S-37）都在这一个闸口拦掉：后面的护甲 /
	# 元素结算一行都不跑，所以"区内受击 0 伤害"是真的 0，不是被打穿了一层皮。
	if _raid_blocked(info):
		return false

	# 命中附带 buff（感电弹 / 毒弹之类）
	# 倒地期间不再追加新 buff：这一下只负责扣救援倒计时，避免刚倒地就被
	# 流血 / 中毒反复刷新状态。
	if not downed:
		if info.buff_id >= 0 and randf() < info.buff_chance:
			buff_requested.emit(info.buff_id)

		_roll_bleed(info)

	var is_crit := randf() < info.crit_rate
	info.crit = 1 if is_crit else 0
	var dmg := info.damage_value
	if is_zombie:
		dmg *= info.damage_factor_to_zombie

	# F-23 部位倍率：命中盒上写 meta "part"（head / chest / abdomen / wing），
	# 没有就按躯干 1.0。暴击倍率和部位倍率只取较大的一项，
	# 避免 2.0（暴击）× 2.4（头）叠成 4.8 倍。
	var part := int(info.hit_part)
	if part == DamageInfo.HitPart.HEAD:
		info.hit_head = true
	dmg *= maxf(DamageInfo.part_multiplier(part), info.crit_damage_factor if is_crit else 0.0)

	info.blunt_damage = 0.0
	# 物理占比决定护甲传递的钝伤；纯火焰/毒素没有动能钝伤。
	info.ensure_element()
	var physical_share := 0.0
	for entry in info.element_factors:
		var segment := entry as Dictionary
		if int(segment.get("element", 0)) == WeaponDefs.Element.PHYSICS:
			physical_share += float(segment.get("factor", 0.0))
	# 护甲只在普通伤害下生效；真实伤害 / ignoreArmor 直接跳过
	if info.damage_type != DamageInfo.DamageType.REAL and not info.ignore_armor:
		var head := is_crit or info.hit_head
		info.hit_head = head
		var slot_item := helmet_item if head else armor_item
		var armor := head_armor() if head else body_armor()
		var pre_armor := dmg
		if slot_item != null and info.armor_break > 0.0:
			_break_durability(slot_item, info.armor_break)
		var armor_factor := 1.0
		if armor > 0.0:
			armor_factor = 2.0 / (clampf(armor - info.armor_piercing, 0.0, 999.0) + 2.0)
		dmg *= armor_factor
		if slot_item != null and armor > info.armor_piercing and physical_share > 0.0:
			info.blunt_damage = maxf(pre_armor - dmg, 0.0) * physical_share \
				* maxf(FeelTuning.BLUNT_TRANSFER_RATIO, 0.0)

	# 拆元素段：每段各自乘目标抗性，单独保底 1 点
	info.element_damage.clear()
	var total := 0.0
	for entry in info.element_factors:
		var d := entry as Dictionary
		var element := int(d.get("element", 0))
		var factor := float(d.get("factor", 0.0))
		var resist := element_factor(element)
		var v := dmg * factor * resist
		if v > 0.0 and v < 1.0 and resist > 0.0 and factor > 0.0:
			v = 1.0
		if v > 0.0:
			info.element_damage.append({"element": element, "damage": v})
		total += v
	if info.blunt_damage > 0.0:
		var transmitted := info.blunt_damage * element_factor(WeaponDefs.Element.PHYSICS)
		if transmitted > 0.0:
			info.element_damage.append({"element": WeaponDefs.Element.PHYSICS,
				"damage": transmitted, "blunt": true})
			total += transmitted
	info.final_damage = total

	if downed:
		# 倒地窗口里的命中只上报最终伤害，由 PlayerMedicalState 按 0.2 秒/点
		# 扣倒计时。生命值保持 0，不在这里再次触发 died。
		DamageTrace.record_hurt(info, self, _trace_before, current_health)
		hurt_taken.emit(info)
		return true

	# 本体这一句的意义是"最后一下一定致死"，不会出现差 0.3 点没打死
	if current_health < info.final_damage:
		info.final_damage = current_health + 1.0

	var body_part := -1
	if body_health != null and not info.is_explosion:
		var host := _host_node3d()
		var contact := Vector3.INF
		if info.damage_point != Vector3.ZERO and host != null and host.is_inside_tree():
			contact = host.to_local(info.damage_point)
		body_part = BodyHealth.hit_region(info.hit_part, contact)
	_set_current(current_health - info.final_damage, body_part)
	if current_health <= 0.0 and not can_die:
		set_health(1.0)
	if current_health <= 0.0 and not is_dead:
		current_health = 0.0
		is_dead = true
		died.emit(info)
		TutorialBus.fire("unit_died", {"node": self})
	# ENG.7 溯源：放在结算末尾，DamageInfo 字段最全、真实前后血量已定、调用栈还在。
	DamageTrace.record_hurt(info, self, _trace_before, current_health)
	hurt_taken.emit(info)
	return true


## 这一下该不该被阵营 / 区域规则挡掉。三句话说完：
##   · **安全区免疫**：目标站在某个安全区里，且他不是这个区的敌人 —— 区内不可攻击；
##     S-37 起锈潮 / AID 敌人已被移动与生成硬边界挡在区外；若脚本或测试
##     强制把敌对单位放进来，仍不享受这份保护，避免"躲进对方安全区就无敌"；
##   · **阵营豁免**：伤害来源认得出来，且两边不敌对（己方内部、锈潮内部）就不结算；
##   · **来源不明**（环境伤害、世界伤害、没接 `from_character` 的老调用）一律照原样放行。
## 没挂在任何 Node3D 下（headless 单测里直接 new 一个）时两条规则都不生效。
##
## 还有一条容易被漏的：**无阵营目标不吃阵营豁免**。装置 / 箱子 / 车 / 树不属于
## 任何一方，"两边不敌对"对它们没有意义 —— 否则玩家（己方）永远打不坏主城核心
## 装置，「主城攻坚 → 核心掉落」这一段就断了（S-01）。它们仍然吃安全区免疫：
## 母基地里的设施谁都动不了（S-37）。
func _raid_blocked(info: DamageInfo) -> bool:
	# BUG.43 复修 ② ｜ 载具销毁创伤 / 落地 / 撞击是「权威侧自己的环境结算」，
	# 不带 from_character，却被安全区免疫无条件吞掉（母基地里车炸了人满血）。
	# 这类伤害靠 DamageInfo.ignore_raid_rules 显式放行，别的伤害一律照旧。
	if info.ignore_raid_rules:
		return false
	var host := _host_node3d()
	if host == null:
		return false
	var mine := FactionDefs.faction_of(host)
	var owner := RaidZone.safe_owner_at(host.global_position)
	if owner != "":
		if mine == "" or mine == owner or not FactionDefs.is_hostile(mine, owner):
			return true
	var from := info.from_character
	if from == null or not is_instance_valid(from) or from == host:
		return false
	if mine == "":
		return false
	# BUG.68（野外敌对伤害缺陷）｜来源节点有效、但读不出阵营（联机替身阵营组
	# 尚未落地 / 武器 $ModelPivot 骨骼挂点 / 无阵营攻击者）同样算「来源不明」，
	# 按本函数注释「来源不明一律照原样放行」处理。否则 is_hostile 对空阵营返回
	# false（faction_data.gd:47），`not nodes_hostile` 会把整笔敌对伤害误判成
	# 「两边不敌对」而拦掉 —— 野外区外没有安全区免疫分支兜底，就是稳定 0 伤害。
	# 区内免疫分支（S-37）在上方且不受影响；友伤免疫仍由最后一行按阵营裁决。
	if FactionDefs.faction_of(from) == "":
		return false
	return not FactionDefs.nodes_hostile(from, host)


## 本组件挂在谁身上。`HealthComponent` 是个 Node 子节点，父节点可能是角色本体
## （`rust_core` 直接 add_child），也可能是属性组件（玩家那一路），所以往上走，
## 取第一个 Node3D —— 伤害发生在世界里，位置只能从 Node3D 上读。
func _host_node3d() -> Node3D:
	var n := get_parent()
	while n != null:
		if n is Node3D:
			return n as Node3D
		n = n.get_parent()
	return null


## 出血判定：本体先按 AdvancedDebuffMode 分档，没开就只有普通流血。
func _roll_bleed(info: DamageInfo) -> void:
	if info.bleed_chance <= 0.0:
		return
	var bone_chance := 0.2
	var wound_chance := 0.12
	if not is_main_character:
		bone_chance = 0.1
		wound_chance = 0.1
	if advanced_debuff_mode and randf() < info.bleed_chance * bone_chance:
		bleeding.emit(BleedKind.BONE_CRACK)
	elif advanced_debuff_mode and randf() < info.bleed_chance * wound_chance:
		bleeding.emit(BleedKind.WOUND)
	elif randf() < info.bleed_chance:
		bleeding.emit(BleedKind.BLEED)


## 碎甲：扣对应那件护甲的耐久，耐久见底就不再提供护甲（由装备同步负责）。
func _break_durability(stack: ItemStack, amount: float) -> void:
	if stack == null or stack.data == null or stack.data.max_durability <= 0.0:
		return
	var before := stack.durability
	stack.durability = maxf(0.0, before - amount)
	if stack.durability != before:
		stack.emit_changed()
		armor_durability_changed.emit(stack)


func _check_max() -> void:
	var m := max_health()
	if not is_equal_approx(m, _last_max):
		_last_max = m
		max_health_changed.emit(m)


func enable_body_health() -> void:
	if body_health == null:
		body_health = BodyHealth.new()
		body_health.reset(current_health, max_health())


func _set_current(v: float, body_part := -1) -> void:
	var _trace_before := current_health
	current_health = v
	if body_health != null:
		body_health.update(v, max_health(), body_part)
	_check_max()
	health_changed.emit(current_health, max_health())
	# ENG.7 溯源：覆盖治疗 / 复活 / kill() / 联机 net_apply_health 镜像旁路。
	# 走 hurt() 进来的那一笔由 record_hurt 记过，这里按调用栈去重。
	DamageTrace.record_delta(self, _trace_before, current_health)


# ---------------------------------------------------------------- 治疗

## 回血，返回实际回复量。治疗加成走 `HealGain` 属性。
func add_health(amount: float) -> float:
	var gain := amount * (1.0 + (stats.heal_gain() if stats != null else 0.0))
	var before := current_health
	set_health(current_health + gain)
	return current_health - before


## 进入 / 退出倒地窗口。进入时把生命显示为 0，但保持 `is_dead=false`，
## 这样 AI 仍能锁定补枪，HealthComponent 也还能接收倒地后的伤害。
func set_downed(on: bool) -> void:
	var _trace_before := current_health
	downed = on
	if on:
		current_health = 0.0
		is_dead = false
		if body_health != null:
			body_health.reset(0.0, max_health())
	# ENG.7 溯源：这条直接写 current_health，不走 _set_current，单独记一笔。
	DamageTrace.record_delta(self, _trace_before, current_health, "downed")


func set_health(v: float) -> void:
	_set_current(minf(v, max_health()))
	if current_health > 0.0:
		is_dead = false


func revive(ratio := 1.0) -> void:
	downed = false
	is_dead = false
	var hp := max_health() * clampf(ratio, 0.0, 1.0)
	if body_health != null:
		body_health.reset(hp, max_health())
	_set_current(hp)


func kill() -> void:
	if is_dead:
		return
	var info := DamageInfo.new()
	info.damage_value = current_health + 1.0
	info.damage_type = DamageInfo.DamageType.REAL
	info.ensure_element()
	info.final_damage = info.damage_value
	_set_current(0.0)
	is_dead = true
	died.emit(info)
	TutorialBus.fire("unit_died", {"node": self})
