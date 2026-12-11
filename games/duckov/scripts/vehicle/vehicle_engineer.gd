extends Node
class_name VehicleEngineer
## V-22 ｜ 工程师席：车内修部件（消耗维修包）。
##
## 坐在带 `VehicleDefs.CAP_REPAIR_INSIDE` 权限位的席位上（现表只有装甲运兵车 2 号
## engineer 席），按 `vehicle_repair`（V）开一次读条，读完吃掉背包里 1 个维修包，
## 给"最该修的那个部件"补 `VehicleDefs.REPAIR_KIT_HP` 点。
##
## 和车外 G 补给（`VehicleManager._start_supply`）的区别就是工程师席存在的意义：
##   * **车在动也能修**：车外维修会被移动打断，车内不会 —— 边跑边修；
##   * **修的是部件**而不是总耐久：引擎 / 轮子 / 油箱 / 挂点，挑最要命的修；
##   * 打断条件只有三条：人离开了工程师席（下车 / 换座）、车毁了、维修包没了。
##
## 物品和扣物品全部复用现成的：`VehicleItems.ID_REPAIR_KIT`（维修包）、
## `VehicleItems.pack_of()`（谁的背包）、`VehicleItems.consume_id()`（按 id 扣，
## 代码现造的补给品没有资源路径，Inventory 自带的 consume 会认错）。
##
## 和 `vehicle_autogun.gd` 同一个模式：独立 Node，挂到 `main.tscn` 的
## `VehicleManager` 下，一行都不改 `vehicle.gd`，只读它的公共 API。
## ⚠ 别在代码里按全局类名 `VehicleEngineer` 引用自己 / 被引用：新文件在编辑器
## 重新扫盘之前不进全局类缓存，外部一律 `preload` 这个路径。

const ACTION := "vehicle_repair"
## 读条时长：与车外维修同一个数（`VehicleDefs.REPAIR_TIME`），不另起一套数值源
const REPAIR_TIME := VehicleDefs.REPAIR_TIME
## 每个维修包修多少：与车外维修同源（`VehicleDefs.REPAIR_KIT_HP`）
const KIT_HP := VehicleDefs.REPAIR_KIT_HP
## `pick_part()` 的特殊返回值：部件全满、只剩总耐久没满 → 修总耐久（`Vehicle.repair()`）
const TARGET_HP := "@hp"

## 修理优先级（`pick_part()` 的规则，改顺序就改这里）：
##   1. **瘫车先救腿**：车 `is_immobile()` 时，先修让它瘫掉的那个部件 ——
##      引擎废了修引擎；四轮全爆修第一只轮（按本表顺序）；摩托修 tire。
##      交火里工程师的第一职责是"让车重新能跑"，其余都排在后面；
##   2. 否则挑 **ratio 最低** 的部件（最接近报废 / 症状最重的那个）；
##   3. ratio 相同按下表先后打平：机动（引擎 / 轮）> 油箱（漏油会点燃）
##      > 挂点（打不响）> 装甲 > 车体；
##   4. 部件全满、总耐久没满 → 修总耐久（`TARGET_HP`）；全满 → 不修（不白吃维修包）。
## 四轮车的 "tire" 是四轮的只读聚合镜像，不参与挑选（修真轮即可）。
const PRIORITY: Array[String] = [
	"engine", "wheel_fl", "wheel_fr", "wheel_rl", "wheel_rr", "tire",
	"fuel_tank", "weapon_mount", "armor", "hull",
]

## instance_id(人) -> {"who": Node, "v": Vehicle, "left": float}
var _jobs: Dictionary = {}


func _process(delta: float) -> void:
	for who in _pollers():
		if _just(who):
			toggle(who)
	tick(delta)


# ---------------------------------------------------------------- 判定（静态，测试直接调）

## 这个人现在坐的是不是能车内维修的席位
static func is_engineer(v: Node, who: Node) -> bool:
	if v == null or who == null or not is_instance_valid(v) or not is_instance_valid(who):
		return false
	var i := int(v.call("seat_of", who))
	return i >= 0 and bool(v.call("seat_can", i, VehicleDefs.CAP_REPAIR_INSIDE))


## 背包里还有几个维修包
static func kits_of(who: Node) -> int:
	var inv := VehicleItems.pack_of(who)
	return inv.count_of_id(VehicleItems.ID_REPAIR_KIT) if inv != null else 0


## 该修哪个部件（规则见 `PRIORITY` 的注释）。什么都不缺返回 ""。
static func pick_part(v: Node) -> String:
	if v == null or not is_instance_valid(v) or bool(v.get("destroyed")):
		return ""
	var parts := v.get("parts") as Dictionary
	var four_wheel := parts.has("wheel_fl")
	# 1) 瘫车先救腿
	if bool(v.call("is_immobile")):
		if float(v.call("part_ratio", "engine")) <= 0.0 and parts.has("engine"):
			return "engine"
		for p in PRIORITY:
			if p == "tire" and four_wheel:
				continue
			if (p.begins_with("wheel_") or p == "tire") and parts.has(p) \
					and float(v.call("part_ratio", p)) <= 0.0:
				return p
	# 2) / 3) ratio 最低，平局按 PRIORITY 先后
	var best := ""
	var best_r := 1.0
	var best_rank := 1 << 20
	for k in parts:
		var p := str(k)
		if p == "tire" and four_wheel:
			continue
		var r := float(v.call("part_ratio", p))
		if r >= 1.0:
			continue
		var rank := PRIORITY.find(p)
		if rank < 0:
			rank = PRIORITY.size()
		if best == "" or r < best_r - 0.0001 or (absf(r - best_r) <= 0.0001 and rank < best_rank):
			best = p
			best_r = r
			best_rank = rank
	if best != "":
		return best
	# 4) 部件全满，总耐久没满
	var hp_max := float((v.get("def") as Dictionary).get("hp_max", 0.0))
	if float(v.get("hp")) < hp_max - 0.001:
		return TARGET_HP
	return ""


## 能不能开修。能修返回 ""，否则返回拒绝理由（HUD 直接显示）。
static func refusal(v: Node, who: Node) -> String:
	if v == null or not is_instance_valid(v) or bool(v.get("destroyed")):
		return "车已损毁"
	if not is_engineer(v, who):
		return "只有工程师席能在车内维修"
	if kits_of(who) <= 0:
		return "没有维修包"
	if pick_part(v) == "":
		return "车况完好，无需维修"
	return ""


## 一次修理落账：吃 1 个维修包 → 修 `pick_part()` 挑出来的那个。
## 返回 {"part": 部件名或 TARGET_HP, "amount": 实修量}；条件不满足返回 {}（不扣包）。
static func repair_once(v: Node, who: Node) -> Dictionary:
	if refusal(v, who) != "":
		return {}
	var part := pick_part(v)
	if VehicleItems.consume_id(VehicleItems.pack_of(who), VehicleItems.ID_REPAIR_KIT, 1) <= 0:
		return {}
	var got := 0.0
	if part == TARGET_HP:
		got = float(v.call("repair", KIT_HP))
	else:
		got = float(v.call("repair_part", part, KIT_HP))
	return {"part": part, "amount": got}


## HUD 上的部件名
static func part_label(part: String) -> String:
	match part:
		TARGET_HP: return "车体耐久"
		"engine": return "引擎"
		"fuel_tank": return "油箱"
		"weapon_mount": return "挂点"
		"armor": return "装甲"
		"hull": return "车体"
		"tire": return "轮胎"
		"wheel_fl": return "左前轮"
		"wheel_fr": return "右前轮"
		"wheel_rl": return "左后轮"
		"wheel_rr": return "右后轮"
	return part


# ---------------------------------------------------------------- 读条

## 按一下开修，再按一下取消
func toggle(who: Node) -> void:
	if is_busy(who):
		cancel(who, "维修取消")
	else:
		start(who)


## 开一次读条。条件不满足就提示理由并返回 false。
func start(who: Node) -> bool:
	if who == null or not is_instance_valid(who) or is_busy(who):
		return false
	var v: Node = who.call("get_vehicle") if who.has_method("get_vehicle") else null
	var why := refusal(v, who)
	if why != "":
		_say(why)
		return false
	_jobs[who.get_instance_id()] = {"who": who, "v": v, "left": REPAIR_TIME}
	_emit("车内维修 %s 0%%" % part_label(pick_part(v)), 0.0)
	return true


func cancel(who: Node, msg := "") -> void:
	if who == null or not _jobs.has(who.get_instance_id()):
		return
	_jobs.erase(who.get_instance_id())
	if msg != "":
		_say(msg)


func is_busy(who: Node) -> bool:
	return who != null and _jobs.has(who.get_instance_id())


## 读条进度 0..1（没在修 = 0）
func progress(who: Node) -> float:
	if not is_busy(who):
		return 0.0
	var j := _jobs[who.get_instance_id()] as Dictionary
	return clampf(1.0 - float(j["left"]) / maxf(REPAIR_TIME, 0.001), 0.0, 1.0)


## 每帧推进全部读条（测试可以直接调，不必进场景树）
func tick(delta: float) -> void:
	if _jobs.is_empty():
		return
	for key in _jobs.keys():
		var j := _jobs[key] as Dictionary
		var who := j["who"] as Node
		var v := j["v"] as Node
		if who == null or not is_instance_valid(who):
			_jobs.erase(key)
			continue
		# 打断：离席 / 换座离开工程师席 / 车毁 / 维修包没了 / 修无可修。车在动不算。
		var why := refusal(v, who)
		if why != "":
			_jobs.erase(key)
			_say("维修中断：" + why)
			continue
		j["left"] = float(j["left"]) - delta
		if float(j["left"]) > 0.0:
			_emit("车内维修 %s %d%%" % [part_label(pick_part(v)),
				int(roundf(100.0 * progress(who)))], progress(who))
			continue
		_jobs.erase(key)
		var res := repair_once(v, who)
		if res.is_empty():
			_say("维修中断")
		else:
			_say("%s +%.0f（剩 %d 个维修包）" % [part_label(str(res["part"])),
				float(res["amount"]), kits_of(who)])


# ---------------------------------------------------------------- 输入 / 提示

## 谁的按键要听：单机 = 管理器的 player；联机权威侧 = 每个非 PUPPET 替身（同 VehicleManager）
func _pollers() -> Array:
	var out: Array = []
	var tree := get_tree()
	if tree == null:
		return out
	var svc := NetService.of(tree)
	if svc == null:
		var mgr := get_parent()
		var p: Node = mgr.get("player") as Node if mgr != null and "player" in mgr else null
		if p != null and is_instance_valid(p):
			out.append(p)
		return out
	for p in svc.avatar_list():
		if p != null and is_instance_valid(p) and p.net_role != NetDefs.Avatar.PUPPET:
			out.append(p)
	return out


func _just(who: Node) -> bool:
	if not InputMap.has_action(ACTION):
		return false
	if who.has_method("just_pressed"):
		return bool(who.call("just_pressed", StringName(ACTION)))
	return Input.is_action_just_pressed(ACTION)


## 读条进度走管理器现成的 `supply_changed`（VehicleUI 已经接了这条信号画进度条）
func _emit(text: String, ratio: float) -> void:
	var mgr := get_parent()
	if mgr != null and mgr.has_signal("supply_changed"):
		mgr.emit_signal("supply_changed", text, ratio)


## 一次性提示：走管理器的 `_say_supply`（带 1.2 s 驻留，不会下一帧就被清掉）
func _say(text: String) -> void:
	var mgr := get_parent()
	if mgr != null and mgr.has_method("_say_supply"):
		mgr.call("_say_supply", text)
