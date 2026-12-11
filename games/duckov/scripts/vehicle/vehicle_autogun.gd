extends Node
class_name VehicleAutoGun
## V-26 ｜ F2 自动副驾
##
## 车上有硬点、gunner 席空着、车上至少一个人 —— 满足这三条，硬点就自己找最近
## 的可见敌人打：射速 ×0.6（间隔 ÷0.6）、只在射界内开火。有人坐上 gunner 席，
## 条件自然不成立，自动关闭（方案 §4.3：让"带不带人"变成真实取舍）。
##
## 为什么是独立 Node 而不是 Vehicle 的方法：Vehicle 正在被拆文件，这里一行都不
## 改它，只读它的公共 API（`has_hardpoint()` / `try_fire_hardpoint()` / 席位查询）。
## 挂到 `main.tscn` 的 `VehicleManager` 下即可。
##
## 目标获取走既有 AID.2 设施：`AiWorld.neighbors()`（16 m 空间哈希）+ `FactionDefs`
## 判敌我，遮挡用 `AiPerception` 同款静态层射线（LOS_MASK = 1）。没有 AiWorld 的
## 场景（测试 / 小场景）退回按 `faction_*` 组扫。

const AiWorldScript := preload("res://games/duckov/scripts/ai/ai_world.gd")
## V-44 的炮塔 / 枪架视觉：挂在车的挂点锚点下，开火时后坐。
## 也用 preload：新文件在编辑器重新扫盘之前不会进全局类缓存。
const VehicleTurretVisualScript := preload(
		"res://games/duckov/scripts/vehicle/vehicle_turret_visual.gd")

# ---------------------------------------------------------------- 参数

## 射速 ×0.6：间隔 = 基础间隔 ÷ 0.6（变慢）
const RPM_MUL := 0.6
## 散布 ×2.0：走 `Vehicle.try_fire_hardpoint(dir, spread_override)`，
## 在挂点自身系数上再乘一层。默认参数 0 = 手动开火，手感不变。
const SPREAD_MUL := 2.0
## E1 固定枪架（`arc_deg` = 0）不是"永远打不中"，而是"只能用车身对准"：
## 判据留一个窄锥（"车头对敌"的压迫感就来自这个窄），子弹仍沿枪架实际指向飞。
## V-27：档位差异走 `VehicleDefs.hardpoint_arc_deg`（皮卡 70 / 越野 0 / 装甲 180）。
const FIXED_CONE_DEG := 15.0
## 外层搜索半径（米）；真正的开火距离还要被硬点武器的 bullet_distance 夹住
## （RPD 27.6m / RPK16 28.3m）。否则子弹会在目标前按射程销毁。
const RANGE := 60.0
## 枪口 / 眼高与瞄准点高度（和 AiPerception 的 eye_height 同一套）
const EYE_H := 1.15
const AIM_H := 1.0
## 遮挡射线只打关卡静态层（bit0），和 AiPerception.LOS_MASK 一致
const LOS_MASK := 1
## 拿不到武器数据时的兜底射速
const FALLBACK_RPM := 600.0
## V-44：多久扫一次"场上有没有新车要补炮塔视觉"（秒）
const VISUAL_SYNC_INTERVAL := 0.5

# ---------------------------------------------------------------- 状态

## F2 的总开关。关着的时候一辆车都不自动开火。
var enabled := false

## instance_id -> 还需等几秒才能再打
var _cd: Dictionary = {}
## def_id -> 该档硬点的基础射击间隔（秒）
var _interval: Dictionary = {}
## def_id -> 该档硬点武器的有效射程（米）
var _range_of: Dictionary = {}
var _prune_left := 0.0
## V-44：instance_id -> 那台车的炮塔视觉（只做缓存，免得每帧去车上找节点）
var _vis: Dictionary = {}
var _vis_left := 0.0


func _process(delta: float) -> void:
	if Input.is_action_just_pressed("vehicle_autogun"):
		set_enabled(not enabled)
	# V-44：挂点视觉跟 F2 开关无关 —— 关掉自动副驾，炮管也得看得见
	_sync_visuals(delta)
	if not enabled:
		return
	var tree := get_tree()
	if tree == null:
		return
	_prune(delta)
	for v in tree.get_nodes_in_group("vehicle"):
		_tick(v, delta)


# ---------------------------------------------------------------- 对外

func set_enabled(on: bool) -> void:
	enabled = on
	_cd.clear()


func is_enabled() -> bool:
	return enabled


## 这辆车现在会不会自动开火（条件只看车本身，不看 F2）
func eligible(v: Node) -> bool:
	if v == null or not is_instance_valid(v):
		return false
	if not ("destroyed" in v) or bool(v.get("destroyed")):
		return false
	# C4：档位可以显式关掉自动副驾（多功能战车的八联装导弹舱只交真人炮手）
	if not bool(VehicleDefs.get_def(str(v.get("def_id"))).get("allow_auto_gunner", true)):
		return false
	if not v.has_method("has_hardpoint") or not bool(v.call("has_hardpoint")):
		return false
	# gunner 席存在且空着 —— 人一坐下，这里就是 false，自动副驾自行关闭
	if not bool(v.call("has_role", VehicleDefs.ROLE_GUNNER)):
		return false
	if int(v.call("first_free_seat_with_role", VehicleDefs.ROLE_GUNNER)) < 0:
		return false
	return int(v.call("rider_count")) > 0


## 当前在自动开火的车（测试 / HUD 用）
func active_vehicles() -> Array:
	var out: Array = []
	if not enabled:
		return out
	for v in get_tree().get_nodes_in_group("vehicle"):
		if eligible(v):
			out.append(v)
	return out


# ---------------------------------------------------------------- 每帧

func _tick(v: Node, delta: float) -> void:
	if not eligible(v):
		return
	var key := v.get_instance_id()
	var left := float(_cd.get(key, 0.0)) - delta
	if left > 0.0:
		_cd[key] = left
		return
	_cd.erase(key)
	if int(v.call("hardpoint_ammo")) <= 0:
		return
	var t := _pick_target(v)
	if t == null:
		return
	# 瞄胸口而不是根节点：挂点枪口在车顶（约 2m），只平射会从矮敌人头顶飞过。
	var aim_point := t.global_position + Vector3(0.0, AIM_H, 0.0)
	var flat := aim_point - (v as Node3D).global_position
	flat.y = 0.0
	if flat.length_squared() < 0.0001:
		return
	var dir := flat.normalized()
	if not _in_arc(v, dir):
		return
	# 枪架转不到目标那么远：沿钳到边界后的方向打（V-27 钳制）
	var aim := dir
	if VehicleTurretVisualScript.turret_of(v) != null:
		# V-28 全回转炮塔：先把炮塔往目标转（有回转上限），没对准就这帧不打；
		# 打的时候沿炮管此刻的实际朝向，弹道和炮塔视觉一致
		VehicleTurretVisualScript.aim_turret(v, dir)
		if not VehicleTurretVisualScript.turret_ready(v):
			return
		aim = VehicleTurretVisualScript.fire_dir(v, dir)
	elif v.has_method("hardpoint_clamp_dir"):
		aim = v.call("hardpoint_clamp_dir", dir)
	# 内部还有射速闸门，返回 false 就说明没打出去，不进冷却
	if not bool(v.call("try_fire_hardpoint", aim, SPREAD_MUL, aim_point)):
		return
	_cd[key] = _interval_for(v)


## 射速 ×0.6：把基础间隔拉长到 1 / 0.6 倍
func _interval_for(v: Node) -> float:
	var did := str(v.get("def_id"))
	if not _interval.has(did):
		_interval[did] = _base_interval(did)
	return float(_interval[did]) / RPM_MUL


func _base_interval(def_id: String) -> float:
	var hpd := VehicleDefs.hardpoint_of(def_id)
	var w := WeaponRegistry.weapon_by_id(str(hpd.get("weapon", "")))
	if w == null:
		return 60.0 / FALLBACK_RPM
	return 60.0 / maxf(float(w.get_base_stats().rpm), 1.0)


## 自动副驾只打硬点武器够得着的目标。搜索半径 60m 只是外层上限；
## 真正开火的子弹到 `bullet_distance` 就会销毁，目标再远只会看到火光了。
func _range_for(v: Node) -> float:
	var did := str(v.get("def_id"))
	if not _range_of.has(did):
		_range_of[did] = _weapon_range(did)
	return float(_range_of[did])


func _weapon_range(def_id: String) -> float:
	var hpd := VehicleDefs.hardpoint_of(def_id)
	var w := WeaponRegistry.weapon_by_id(str(hpd.get("weapon", "")))
	if w == null:
		return RANGE
	var stats := WeaponRegistry.build_weapon(w).resolve()
	return minf(RANGE, maxf(stats.bullet_distance, 1.0))


## V-27 ｜ 目标够不够得着：枪架能转 `arc_deg` 度，固定枪架（0 度）给一个窄锥。
func _reach_deg(v: Node) -> float:
	var arc := 0.0
	if v.has_method("hardpoint_arc_deg"):
		arc = float(v.call("hardpoint_arc_deg"))
	return maxf(arc, FIXED_CONE_DEG)


## 射界判定：车身朝向 ±`_reach_deg(v)`
func _in_arc(v: Node, dir: Vector3) -> bool:
	var h := float(v.call("heading"))
	var fwd := Vector3(sin(h), 0.0, cos(h))
	var a := rad_to_deg(acos(clampf(fwd.dot(dir.normalized()), -1.0, 1.0)))
	return a <= _reach_deg(v)


# ---------------------------------------------------------------- 视觉（V-44）

## 给每台有挂点的车补上炮塔 / 枪架视觉。挂在 `Muzzle` 下面跟着射向转，
## 开火后坐由 `VehicleTurretVisual` 自己接 `hardpoint_fired` 处理。
## 幂等：已经有视觉的车直接跳过；车没了就把缓存条目清掉。
func _sync_visuals(delta: float) -> void:
	_vis_left -= delta
	if _vis_left > 0.0:
		return
	_vis_left = VISUAL_SYNC_INTERVAL
	var tree := get_tree()
	if tree == null:
		return
	for v in tree.get_nodes_in_group("vehicle"):
		if v == null or not is_instance_valid(v):
			continue
		if not v.has_method("has_hardpoint") or not bool(v.call("has_hardpoint")):
			continue
		var key := v.get_instance_id()
		var cur = _vis.get(key)
		if cur != null and is_instance_valid(cur):
			# V-18：挂点症状是行驶途中变的，每 0.5 s 让视觉现读一次
			if cur.has_method("refresh_mount"):
				cur.call("refresh_mount")
			continue
		var vis = VehicleTurretVisualScript.ensure(v)
		if vis == null:
			continue
		_vis[key] = vis
		vis.set_rpm(_rpm_for(v))
	for k in _vis.keys():
		var o := instance_from_id(k) as Object
		if o == null or not is_instance_valid(o):
			_vis.erase(k)


## 挂点武器的射速（RPM）：后坐回位的快慢按它调（射速越快，回位越快）
func _rpm_for(v: Node) -> float:
	return 60.0 / maxf(_base_interval(str(v.get("def_id"))), 0.001)


# ---------------------------------------------------------------- 目标

## 最近可见敌人：AiWorld 空间哈希 -> 敌我 -> 遮挡 -> 最近
func _pick_target(v: Node) -> Node3D:
	var mine := _our_faction(v)
	var me := (v as Node3D).global_position
	var best: Node3D = null
	var max_range := _range_for(v)
	var best_d := max_range * max_range
	for u in _candidates(v):
		var n := u as Node3D
		if n == null or not is_instance_valid(n) or _is_dead(n):
			continue
		if not FactionDefs.is_hostile(mine, FactionDefs.faction_of(n)):
			continue
		var d := me.distance_squared_to(n.global_position)
		if d >= best_d:
			continue
		if not _has_los(v as Node3D, n):
			continue
		best = n
		best_d = d
	return best


func _candidates(v: Node) -> Array:
	var w := AiWorldScript.of()
	if w != null and w.has_method("neighbors"):
		return w.call("neighbors", v.global_position, RANGE, "") as Array
	# 没有 AiWorld：按阵营组扫（test / 小场景）
	var out: Array = []
	for f in FactionDefs.factions():
		for n in get_tree().get_nodes_in_group("faction_%s" % f):
			if is_instance_valid(n) and not out.has(n):
				out.append(n)
	return out


## 我方阵营取车上的乘客（玩家恒为 ally）；车上没人 / 无阵营时按 ally 算
func _our_faction(v: Node) -> String:
	for i in int(v.call("seat_count")):
		var r := v.call("rider_at", i) as Node
		if r == null or not is_instance_valid(r):
			continue
		var f := FactionDefs.faction_of(r)
		if f != "":
			return f
	return FactionDefs.ALLY


func _has_los(v: Node3D, target: Node3D) -> bool:
	var world := v.get_world_3d()
	if world == null:
		return true
	var from := v.global_position + Vector3(0.0, EYE_H, 0.0)
	var to := target.global_position + Vector3(0.0, AIM_H, 0.0)
	var q := PhysicsRayQueryParameters3D.create(from, to, LOS_MASK)
	var ex: Array[RID] = []
	if v is CollisionObject3D:
		ex.append((v as CollisionObject3D).get_rid())
	q.exclude = ex
	return world.direct_space_state.intersect_ray(q).is_empty()


static func _is_dead(n: Node) -> bool:
	if n.has_method("is_dead"):
		return bool(n.call("is_dead"))
	if "alive" in n:
		return not bool(n.get("alive"))
	return false


# ---------------------------------------------------------------- 清理

## 车没了就把它的冷却条目清掉，字典不会跟着场景一起长
func _prune(delta: float) -> void:
	_prune_left -= delta
	if _prune_left > 0.0:
		return
	_prune_left = 4.0
	if _cd.is_empty():
		return
	for k in _cd.keys():
		var o := instance_from_id(k) as Object
		if o == null or not is_instance_valid(o):
			_cd.erase(k)
