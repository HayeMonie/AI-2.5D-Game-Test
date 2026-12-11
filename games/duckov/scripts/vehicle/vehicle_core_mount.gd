class_name VehicleCoreMount
extends RefCounted
## 载具核心挂载层（V-55 · row 38）：核心的上下车搬运。
##
## S-42 已经把"核心装车"的状态机做在了 `RustCore` 里（`stow_to_vehicle` /
## `vehicle_destroyed` → 掉车边 / 车载不吃徒步惩罚），这里补的是玩家侧那一半：
## **停车 + 1.5 s 读条 + 受击打断** 的搬运交互，外加 HUD 指示的数据源。
##
## 和 V-32 装卸读条一个路子：状态挂在车身上（`v._core_mount`），这里只放"怎么判"。
## 挂载成功走 `RustCore.stow_to_vehicle()`；卸载走 `_drop_at(玩家脚下)`，
## 玩家站在 2.8 m 拾取半径里，下一帧自动背上 —— 卸下来就等于换人背。

const VehicleDefs := preload("res://games/duckov/scripts/vehicle/vehicle_defs.gd")
const VehicleFlight := preload("res://games/duckov/scripts/vehicle/vehicle_flight.gd")
const VehiclePartsX := preload("res://games/duckov/scripts/vehicle/vehicle_parts.gd")
## BUG.55 ｜ 挂载读数必须和后备箱面板读同一份权威栈（那一格 ItemStack）。
## 旧实现读 RustCore.carrier 派生缓存：只要有人改了表现字段，HUD 就会显示
## 「已挂载」而面板显示「未入箱」，正好是单据 E/F 两张截图的矛盾。
const CoreLocatorX := preload("res://games/duckov/scripts/core_locator.gd")

## row 38 的读条时长。停车的速度门与 V-32 装卸同一条（cargo_stop_speed）。
const CHANNEL_TIME := 1.5
## 读条中离开车超过这个距离就算打断（与 V-32 的搬运打断半径一致）
const BREAK_RANGE_MARGIN := 1.5


# ---------------------------------------------------------------- 发起

## 背着核心的人想挂载。返回空串 = 已开始；否则是拒绝/打断原因。
static func start_load(v, who: Node) -> String:
	var why := _common_block(v, who)
	if why != "":
		return why
	var core := _core_of(who)
	if core == null:
		return "你没有背着核心"
	var dict: Dictionary = v._core_mount
	dict["mode"] = "load"
	dict["who"] = who
	dict["core"] = core
	dict["t"] = CHANNEL_TIME
	dict["total"] = CHANNEL_TIME
	dict["vhp"] = v.hp
	dict["php"] = _health_of(who)
	return ""


## 把车顶上的核心卸下来。卸在发起人脚下，他站在拾取半径里下一帧自动背上。
static func start_unload(v, who: Node) -> String:
	var why := _common_block(v, who)
	if why != "":
		return why
	# BUG.55：不再读派生 carrier，卸载资格与后备箱面板同源（CoreLocator）。
	if not is_mounted(v):
		return "这台车的后备箱里没有核心"
	var core := RustCore.first()
	if core == null:
		return "场上没有能量核心"
	var dict: Dictionary = v._core_mount
	dict["mode"] = "unload"
	dict["who"] = who
	dict["core"] = core
	dict["t"] = CHANNEL_TIME
	dict["total"] = CHANNEL_TIME
	dict["vhp"] = v.hp
	dict["php"] = _health_of(who)
	return ""


## 两条发起路径共用的门：车况 / 停车 / 无人占用 / 空中。
static func _common_block(v, who: Node) -> String:
	if v == null or v.destroyed:
		return "车已损毁"
	if who == null or not is_instance_valid(who):
		return "没有搬运的人"
	if absf(float(v._speed)) >= VehiclePartsX.num("cargo_stop_speed", v.def_id):
		return "行驶中不能搬运核心（先停车）"
	if v.flight_grounded() == false:
		return "起降中不能搬运核心（等接地）"
	if not (v._core_mount as Dictionary).is_empty():
		return "正在搬运中"
	return ""


## 这个人背着核心吗（鸭子类型：只认 `RustCore.carried_by` 这一条读法）
static func _core_of(who: Node) -> RustCore:
	if who == null or not RustCore.carried_by(who):
		return null
	return RustCore.first()


## 读条人的血量比例（受击打断的比较基准）。拿不到就当满血 —— 认不识的替身
## 不该被当成一直挨打。
static func _health_of(who: Node) -> float:
	if who == null or not who.has_method("get_attributes"):
		return 1.0
	var attrs := who.call("get_attributes") as Node
	if attrs == null or not attrs.has_method("health_ratio"):
		return 1.0
	return float(attrs.call("health_ratio"))


# ---------------------------------------------------------------- 每帧

static func tick(v, delta: float) -> void:
	var d := v._core_mount as Dictionary
	if d.is_empty():
		return
	var who: Node = d.get("who") as Node
	# 打断条件逐条查，查到就取消（文案给 HUD / 测试看）
	if who == null or not is_instance_valid(who):
		_cancel(v, "打断：搬运的人没了")
		return
	if v.destroyed:
		_cancel(v, "打断：车毁了")
		return
	if absf(float(v._speed)) >= VehiclePartsX.num("cargo_stop_speed", v.def_id):
		_cancel(v, "打断：车动了")
		return
	if v.flight_grounded() == false:
		_cancel(v, "打断：直升机离地了")
		return
	if (who as Node3D).global_position.distance_to(v.global_position) \
			> VehicleDefs.INTERACT_RANGE + BREAK_RANGE_MARGIN:
		_cancel(v, "打断：离车太远")
		return
	if _health_of(who) < float(d.get("php", 1.0)) - 0.0001:
		_cancel(v, "打断：受击")
		return
	if v.hp < float(d.get("vhp", 0.0)) - 0.001:
		_cancel(v, "打断：车被击中")
		return
	var t := float(d.get("t", 0.0)) - delta
	if t <= 0.0:
		_finish(v)
		return
	d["t"] = t


static func _finish(v) -> void:
	var d := v._core_mount as Dictionary
	var who: Node = d.get("who") as Node
	var core: RustCore = d.get("core") as RustCore
	v._core_mount = {}
	if core == null or who == null or not is_instance_valid(who):
		return
	if str(d.get("mode", "")) == "load":
		if not core.stow_to_vehicle(v):
			return
		print("[veh-core] 核心挂载完成：%s" % v.name)
	else:
		# 卸在他脚下：站在拾取半径里，下一帧自动背上
		core._drop_at((who as Node3D).global_position)
		print("[veh-core] 核心已卸下：%s" % v.name)


static func _cancel(v, why: String) -> void:
	v._core_mount = {}
	v._core_note = why


# ---------------------------------------------------------------- 读数（HUD / 测试）

## 读条进度 0..1（没有读条时返回 -1）
static func ratio(v) -> float:
	var d := v._core_mount as Dictionary
	if d.is_empty():
		return -1.0
	return clampf(1.0 - float(d.get("t", 0.0)) / maxf(float(d.get("total", 1.0)), 0.001),
		0.0, 1.0)


## 核心在这台车上吗（HUD 指示 / 卸载判定）。
## BUG.55：唯一判据 = 权威栈里 STATE_TRUNK 且 holder 是这台车、全场恰好 1 份。
## 派生 carrier / in_trunk 只由 RustCore._sync_from_locator() 每帧刷新给外观用，
## 任何「只改挂载表现」的写入都不可能让这里返回 true。
static func is_mounted(v) -> bool:
	if v == null or not is_instance_valid(v):
		return false
	var tree := v.get_tree() as SceneTree
	if tree == null:
		return false
	var s := CoreLocatorX.scan(tree)
	return int(s["count"]) == 1 \
		and str(s["state"]) == CoreLocatorX.STATE_TRUNK \
		and s["holder"] == v


## 最近一次的提示 / 打断原因（HUD 一次性显示）
static func note(v) -> String:
	return str(v._core_note)


## 写一条一次性提示（manager 的拒绝原因也走这里）
static func say(v, why: String) -> void:
	v._core_note = why
