class_name VehicleMedevac
extends RefCounted
## 直升机伤员后送层（V-58 · row 42）。
##
## row 42 逐条对应的机制（详见 开发计划_v3 第七节）：
##   2 m 内装载倒地队友 → 占 1 个空乘客席 → `set_stabilized(true)` 冻结倒计时；
##   不恢复满血（body_state 仍是 DOWNED）、不能行动开火（既有 is_downed 拦截 +
##   `no_rider_fire` 档位）；稳定期间拒绝救助（`begin_rescue` 拦截）；
##   载机受击与损毁不额外免伤（`note_damage` 照常）；坠机弹射即解除稳定，
##   倒计时按剩余时间继续走（`VehicleDamage.destroy` 里统一收口）。
##
## 伤员自己按不了键 —— 装载 / 卸载都由**队友**发起（J 键），所以这里全是
## "who 对 patient 做事"，不依赖 patient 的任何输入。

const VehicleCrew := preload("res://games/duckov/scripts/vehicle/vehicle_crew.gd")

## row 42 的装载距离
const LOAD_RANGE := 2.0


# ---------------------------------------------------------------- 装载

## 把倒地的 patient 装上接地直升机的空乘客席。返回空串 = 成功；否则是原因。
static func load_patient(v, who: Node, patient: Node) -> String:
	if v == null or v.destroyed:
		return "载机已损毁"
	if not v.flight_grounded():
		return "起降中 / 空中不能装载（等接地）"
	if patient == null or not is_instance_valid(patient):
		return "没有目标"
	if not patient.has_method("is_downed") or not bool(patient.call("is_downed")):
		return "目标没有倒地"
	var ms: Variant = _medical_of(patient)
	if ms == null:
		return "目标没有医疗状态"
	if ms.is_stabilized():
		return "目标已在机上稳定"
	if who == null or not (who is Node3D) or not (patient is Node3D):
		return "没有装载的人"
	var dist := (who as Node3D).global_position.distance_to((patient as Node3D).global_position)
	if dist > LOAD_RANGE:
		return "离伤员太远（%.1f m，需 2 m 内）" % dist
	var seat := _free_patient_seat(v)
	if seat < 0:
		return "没有空乘客位"
	# 0 号是驾驶员席，不能让伤员躺驾驶座上
	if VehicleCrew.enter(v, patient, seat) < 0:
		return "装载失败"
	ms.set_stabilized(true)
	print("[veh-medevac] 伤员装载：seat=%d，倒计时冻结" % seat)
	return ""


## 卸载。解除稳定，倒计时按剩余时间继续；医疗站 / 安全区里接着走 S-77/S-83。
static func unload_patient(v, patient: Node) -> String:
	if v == null or v.destroyed:
		return "载机已损毁"
	if not v.flight_grounded():
		return "起降中 / 空中不能卸载（等接地）"
	if patient == null or VehicleCrew.seat_of(v, patient) < 0:
		return "目标不在机上"
	# row 42：卸载点门禁。原文是"可在医疗站或安全区落地卸载"——本地化口径取
	# 严格解读（只能在），判定源就是安全区与机坪（= 医疗后送点）。
	var spot := unload_spot_reason(v)
	if spot != "":
		return spot
	var ms: Variant = _medical_of(patient)
	if ms == null:
		return "目标没有医疗状态"
	if not VehicleCrew.exit(v, patient):
		return "卸载失败"
	ms.set_stabilized(false)
	print("[veh-medevac] 伤员已卸载，倒计时恢复")
	return ""


## row 42 ｜ 卸载点判定：安全区里，或停在机坪（= 医疗后送点）上。返回空串 = 能卸。
## 单独拆出来是为了让 HUD 能在**按键之前**就把"这里卸不了"说清楚，
## 也方便自检直接断言这条门禁（不用先塞一个伤员进机舱）。
static func unload_spot_reason(v) -> String:
	if v == null or not is_instance_valid(v):
		return "没有载机"
	var pos: Vector3 = v.global_position
	if RaidZone.in_safe(pos):
		return ""
	# BUG.21：橙方落点错误时 nearest() 可能选中蓝方机坪；优先认载具
	# / 伤员的阵营，拿不到阵营才退回最近一块。
	var pad := _pad_for_vehicle(v, pos)
	if pad == null:
		pad = HeliPad.nearest(pos)
	if pad != null and pad.contains(pos):
		return ""
	if pad == null:
		return "这里不能卸载伤员（要开回安全区机坪）"
	var d := pad.distance_to(pos)
	return "这里不能卸载伤员（最近机坪 %.0f m：%s）" % [d, "安全区" if pad.faction != "" else "机坪"]


## 载具购买归属 → 任一乘员阵营；都没标阵营时由安全区归属推断。
static func _pad_for_vehicle(v, pos: Vector3) -> HeliPad:
	var f := str(v.get_meta("veh_owner_faction", "")) if v.has_meta("veh_owner_faction") else ""
	if f == "":
		f = FactionDefs.faction_of(v)
	if f == "" and v.has_method("seat_count"):
		for i in v.seat_count():
			var rider := VehicleCrew.rider_at(v, i) as Node
			if rider == null or not is_instance_valid(rider):
				continue
			f = FactionDefs.faction_of(rider)
			if f != "":
				break
	if f == "":
		f = RaidZone.safe_owner_at(pos)
	if f == "":
		return null
	return HeliPad.pad_for(f)


## 机上有几个稳定 / 倒地的伤员（HUD n/5 与卸载判定用）
static func patient_count(v) -> int:
	var n := 0
	for i in range(1, v.seat_count()):
		var p := VehicleCrew.rider_at(v, i) as Node
		if p == null or not is_instance_valid(p):
			continue
		if bool(p.call("is_downed")) if p.has_method("is_downed") else false:
			n += 1
	return n


## 找第一个空乘客席（跳过 0 号驾驶员席）
static func _free_patient_seat(v) -> int:
	for i in range(1, v.seat_count()):
		if VehicleCrew.is_seat_free(v, i):
			return i
	return -1


## 鸭子类型读医疗状态。TestDriver / 真玩家都走 `get_medical_state()` 这一条。
static func _medical_of(patient: Node) -> Variant:
	if patient == null or not is_instance_valid(patient):
		return null
	if not patient.has_method("get_medical_state"):
		return null
	return patient.call("get_medical_state")
