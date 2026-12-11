class_name DamageInfo
extends RefCounted
## 一次伤害请求的全部输入 / 输出。
##
## 字段逐个对应 `TeamSoda.Duckov.Core\DamageInfo.cs`（解包 decompile 出来的
## struct），结算流程对应同目录 `Health.cs` 的 `Hurt()`：
##
##   1. 先按 critRate 摇暴击，暴击 -> 爆伤倍率 + 打头部护甲
##   2. 护甲减伤：`倍率 = 2 / (clamp(护甲 - 穿甲, 0, 999) + 2)`（护甲为 0 时倍率 1）
##   3. 按 elementFactors 拆成多段，各自乘目标的元素抗性
##   4. 每段单独"保底 1 点"，加起来就是 finalDamage
##   5. 出血 / 上 buff 的概率在这一层一起摇

## 与本体 `DamageTypes` 一致（normal = 0 / realDamage = 2）。
enum DamageType {
	NORMAL = 0,      ## 吃护甲
	REAL = 2,        ## 真实伤害，无视护甲
}

## 命中部位（F-23）。本体 `DamageInfo` 里只有 `hitHead` 一个 bool，
## 这里按"头 / 胸 / 腹 / 翅"拆成一张表：鸭科夫的鸟靶有翅膀，
## 打翅膀掉血明显比打身子少，靠 bool 表达不出来。
enum HitPart {
	BODY = 0,    ## 默认：不明确部位的伤害（爆炸、环境、老调用）
	HEAD = 1,
	CHEST = 2,
	ABDOMEN = 3,
	WING = 4,
}

## 部位伤害倍率。出处：`docs/ref/il/TeamSoda.Duckov.Core.cs` 里
## `DamageInfo` 的 `hitHead` 分支（爆头走 `critDamageFactor` 那条），
## 胸 / 腹 / 翅的具体倍率原表没落库，按"头最疼、胸略疼、腹等于身子、
## 翅最不疼"补一档，数值集中在 `FeelTuning` 方便改。
const PART_MULT := {
	HitPart.BODY: 1.0,
	HitPart.HEAD: 2.4,
	HitPart.CHEST: 1.25,
	HitPart.ABDOMEN: 1.0,
	HitPart.WING: 0.6,
}

const PART_NAMES := {
	HitPart.BODY: "躯干",
	HitPart.HEAD: "头部",
	HitPart.CHEST: "胸腔",
	HitPart.ABDOMEN: "腹部",
	HitPart.WING: "翅膀",
}

## 一次伤害的来源标记，UI 飘字和死亡原因用。
var damage_type := DamageType.NORMAL
var damage_value := 0.0
## 目标为僵尸 / 特殊单位时的额外倍率（本体 `damageFactorToZombie`）。
var damage_factor_to_zombie := 1.0
var ignore_armor := false
## 无视难度系数（本体只给玩家队伍打折时用）。
var ignore_difficulty := false
var crit_rate := 0.0
var crit_damage_factor := 1.0
var armor_piercing := 0.0
## 打在护甲上扣多少耐久（碎甲弹主要靠这个）。
var armor_break := 0.0
var is_explosion := false
## 上负面 buff 的概率 + 具体 buff（由 buff 管理器解释）。
var buff_chance := 0.0
var buff_id := -1
## 出血概率：本体 AdvancedDebuffMode 下会分档成骨裂 / 伤口 / 流血。
var bleed_chance := 0.0

## [{element: int, factor: float}] —— factor 是这一段的伤害占比。
var element_factors: Array[Dictionary] = []

var damage_point := Vector3.ZERO
var damage_normal := Vector3.UP
var from_character: Node = null
var from_weapon_id := 0
## BUG.43 复修 ② ｜ 跳过 `HealthComponent._raid_blocked()` 的阵营 / 安全区裁决。
## 仅供**权威侧自身的环境结算**使用：载具销毁创伤、离机落地、高速撞击这类
## 伤害不是「别的阵营打过来的一枪」，站在己方安全区里也该照常结算，否则
## 「车炸了乘员一点血不掉」。纯客户端伪造此字段无效：`hurt()` 的
## `NetService.simulates()` 总闸在它之前，客户端根本走不到 `_raid_blocked()`。
## 无敌 / 已死 / 倒地 / 医疗状态等其余闸门一律保留。
var ignore_raid_rules := false

# ---------------------------------------------------------------- 输出

## -1 未结算 / 0 未暴击 / 1 暴击
var crit := -1
var final_damage := 0.0
## 护甲吸收动能后额外传给身体的物理钝伤；由 HealthComponent 结算。
var blunt_damage := 0.0
## 结算过程中被打中的是哪块护甲（暴击或打头 -> 头部）。
var hit_head := false
## 打中的部位（F-23）。默认 BODY = 不额外吃倍率。
var hit_part: int = HitPart.BODY
## 每一段的实际伤害，飘字按元素分色用：[{element, damage}]
var element_damage: Array[Dictionary] = []


## 部位倍率。表里没有的部位按 1.0（不放大也不缩小）。
static func part_multiplier(part: int) -> float:
	return float(PART_MULT.get(part, 1.0))


static func part_name(part: int) -> String:
	return String(PART_NAMES.get(part, "躯干"))


## 从碰撞体读出部位（F-23）：先看 `meta "part"`，没有再看老规矩
## （`weak_point` 组 = 头）。读不到就是 BODY。
static func part_of(collider: Node) -> int:
	if collider == null:
		return HitPart.BODY
	if collider.has_meta(&"part"):
		match String(collider.get_meta(&"part")):
			"head": return HitPart.HEAD
			"chest": return HitPart.CHEST
			"abdomen": return HitPart.ABDOMEN
			"wing": return HitPart.WING
			"body": return HitPart.BODY
	if collider.is_in_group("weak_point"):
		return HitPart.HEAD
	return HitPart.BODY


func add_element(element: int, factor: float) -> void:
	if factor <= 0.0:
		return
	element_factors.append({"element": element, "factor": factor})


## 没有元素占比时，默认整段都是物理伤害（本体 `Hurt()` 里同款兜底）。
func ensure_element() -> void:
	if element_factors.is_empty():
		element_factors.append({"element": WeaponDefs.Element.PHYSICS, "factor": 1.0})


func total_factor() -> float:
	var s := 0.0
	for e in element_factors:
		s += float((e as Dictionary).get("factor", 0.0))
	return s
