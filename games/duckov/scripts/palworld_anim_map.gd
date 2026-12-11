extends RefCounted
## Palworld 旅人动画映射表：把 Warducks 的武器类型 / 玩家状态翻译成 560 段库里的 clip 名。
## 数据驱动，不依赖 player.gd / weapon.gd 的任何私有成员 —— 只有枚举整数和公开状态进来。
##
## 设计约束（来自 manifest 能力矩阵）：
##   · 步枪四向步态作为所有武器共用的下身；冲刺使用四向 Jog。
##   · 换弹、瞄准及待机上身继续按武器族选择。

## WeaponDefs.GunType 枚举顺序见 weapon_defs.gd
enum WType { SMG, SHOTGUN, AR, BOLT_SNIPER, PISTOL, DMR, MAGNUM, LMG, ROCKET,
	GRENADE_LAUNCHER, FLAMETHROWER, THROWABLE, BOW, MELEE }

## 每种武器类型选一个 Palworld 动画族后缀。
## 原则：优先选该族在 Idle/Walk/Jog/Sprint/Aim/Reload/Draw 上最全的那个；
## 缺项的族用共享兜底（见 _pick），而不是硬塞一个不存在的名字。
const FAMILY := {
	WType.SMG: "AssaultRifle",        # 无 SMG 族，冲锋枪借用步枪全套（含四向 Aim）
	WType.SHOTGUN: "PumpActionShotgun",
	WType.AR: "AssaultRifle",
	WType.BOLT_SNIPER: "SingleShotRifle",
	WType.PISTOL: "Handgun",
	WType.DMR: "SingleShotRifle",     # SemiAutoRifle 只有 Reload，用 SingleShotRifle 拿全套
	WType.MAGNUM: "Handgun",
	WType.LMG: "AssaultRifle",        # HeavyWeapon 缺 Walk，步枪更完整
	WType.ROCKET: "RocketLauncher",
	WType.GRENADE_LAUNCHER: "GrenadeLauncher",  # 缺 Walk/Jog/Sprint → 降级到 Idle/Aim + 步枪位移
	WType.FLAMETHROWER: "HeavyWeapon",
	WType.THROWABLE: "Throw",
	WType.BOW: "Bow",
	WType.MELEE: "Melee",             # 有 Jog 四向 Aim，无 Aim（近战不举枪）
}

const PREFIX := "AS_Player_Female_"
## Godot 模型的前方是 +Z。导入后的侧移片段左右命名与骨骼实测方向相反。
const TRAVEL_CLIPS := ["Fwd", "Bwd", "Right", "Left"]

var _names: Dictionary = {}   # clip 全名 -> true

func configure(clip_names: Array) -> void:
	_names.clear()
	for n in clip_names:
		_names[String(n)] = true

func has(name: String) -> bool:
	return _names.has(name)

func family_of(wtype: int) -> String:
	return FAMILY.get(wtype, "AssaultRifle") as String

## 从候选里挑第一个真实存在的 clip；保证不向动画树塞空名字。
func _pick(candidates: Array[String]) -> String:
	for c in candidates:
		if _names.has(c):
			return c
	return ""

## 静止保持原始动画：非 ADS 放松持枪；ADS 举枪。
## 手腕距离不能判断单手/双手姿势，更不能据此冻结一帧移动动画替代待机。
func idle(wtype: int, ads: bool, holstered: bool) -> String:
	if holstered:
		return _pick([PREFIX + "Idle_None", PREFIX + "Idle_AssaultRifle"])
	var fam: String = family_of(wtype)
	if ads and fam != "Melee":
		return _pick([PREFIX + "Aim_" + fam, PREFIX + "Aim_AssaultRifle", PREFIX + "Idle_" + fam])
	return _pick([PREFIX + "Idle_" + fam, PREFIX + "Idle_AssaultRifle", PREFIX + "Idle_None"])

## 四向位移。sprint 时切 Jog 族（Palworld 无 Sprint 方向动画）。
## 返回 [Idle中心, 前, 后, 左, 右] 五个 clip 名（对应 BlendSpace2D 的 5 个 blend point）。
func locomotion(wtype: int, sprint: bool, ads: bool, holstered: bool) -> Array[String]:
	var center := idle(wtype, ads, holstered)
	var stride := "Jog" if sprint else "Walk"
	var fam := "None" if holstered else family_of(wtype)
	var upper := ""
	if ads and not holstered and fam != "Melee":
		upper = center
	elif fam != "AssaultRifle":
		upper = _pick([PREFIX + stride + "_" + fam, PREFIX + "Walk_" + fam,
			PREFIX + "Jog_" + fam, center])
	var result: Array[String] = [center]
	for direction in TRAVEL_CLIPS:
		var legs := _pick([PREFIX + stride + direction + "_Aim_AssaultRifle",
			PREFIX + "Walk" + direction + "_Aim_AssaultRifle"])
		if legs.is_empty():
			result.append(upper if not upper.is_empty() else center)
		elif upper.is_empty():
			result.append(legs)
		else:
			result.append("HYBRID:" + upper + "|" + legs)
	return result

## 冲刺时的 center：Sprint 族无方向，覆盖掉 idle 站姿
func sprint_center(wtype: int) -> String:
	var fam: String = family_of(wtype)
	return _pick([
		PREFIX + "Sprint_" + fam,
		PREFIX + "Sprint_AssaultRifle",
		PREFIX + "Sprint",
		PREFIX + "Jog_" + fam,
	])

## 四向翻滚：DodgeForward / DodgeBwd / DodgeLeft / DodgeRight。
## dir 是相对模型朝向的本地方向（由驱动脚本用 -yaw 旋转后传入）。
func dodge(local_dir: Vector3) -> String:
	if absf(local_dir.x) > absf(local_dir.z):
		return _pick([PREFIX + ("DodgeLeft" if local_dir.x < 0.0 else "DodgeRight"), PREFIX + "DodgeForward"])
	return _pick([PREFIX + ("DodgeBwd" if local_dir.z < 0.0 else "DodgeForward"), PREFIX + "DodgeForward"])

func reload(wtype: int) -> String:
	var fam: String = family_of(wtype)
	return _pick([
		PREFIX + "Reload_" + fam,
		PREFIX + "Reload_AssaultRifle",
		PREFIX + "Reload_Handgun",
	])

## 掏枪：切枪 / 从收枪状态恢复时播放一次
func draw(wtype: int) -> String:
	var fam: String = family_of(wtype)
	return _pick([PREFIX + "Draw_" + fam, PREFIX + "Draw", PREFIX + "Draw_AssaultRifle"])

## 受击：全库只有一段通用 Damage
func damage() -> String:
	return _pick([PREFIX + "Damage"])

## 倒地：全身播放 SleepIn，并停在末帧。
func downed() -> String:
	return _pick([PREFIX + "SleepIn"])

## 一次性动画（播放完必须停在末帧，不能循环）
static func is_one_shot(clip: String) -> bool:
	if clip == "":
		return false
	for kw in ["Dodge", "Reload", "Damage", "Draw", "Attack", "Throw",
			"Pickup", "Use_", "SleepIn", "JumpStart", "JumpEnd", "Roll", "FireCharge"]:
		if clip.contains(kw):
			return true
	return false
