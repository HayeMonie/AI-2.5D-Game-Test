class_name RustSpawner
extends Node
## 补簇管线（S4 / 策划案 §7.3 · §14-9）：按分区威胁预算往场上补单位，断供即停。
##
## 职责边界很清楚（§9）：`swarm.on_unit_died()` 只负责"这一簇没了"，
## **补不补由这里决定** —— 生成逻辑不塞进单位里。
##
## 断供的表现只有一条（§3.2）：`tick()` 直接 return，一只都不补。
## 场上剩下的是**有限存量**，玩家自己选"立刻攻坚"还是"先清场十分钟" ——
## 不设"自动消失"的计时器，那会替玩家做这个决定。
##
## 补簇间隔（§3.3，对文档字面写法的一处纠正）：
##     文档写 `respawn_base / maxf(budget_ratio, 0.05)`，
##     但散文说的是"越空补得越快"，而除法会让"越空 → ratio 越小 → 间隔越大"；
##     同时 `respawn_min` 作为"再空也不会比这更快"的下界，只有乘法形式说得通
##     （除法里它是上界）。所以这里取
##         interval = maxf(respawn_base * maxf(budget_ratio, 0.05), respawn_min)
##     预算满 → 45 s；清空 → 收到 8 s 的下界。这个纠正写在落地记录里。

## 分组名（数值都在这条 by_key 里）
const GROUP := "producer"
## 局外密度**曾经**写死在
## 这里。SYS.6b（S-73 / S-74）把它搬进了 `ZoneMap`：拆够产出设备 → 密度永久下降；
## 赛季反攻 → 密度回升。这里保留这个常量只是给"没加载分区表"时的兜底读数。
const DENSITY := 100.0
## 预算满了之后隔多久再看一眼（别空转，也别卡死一整轮）
const RETRY := 1.0
## kind -> 场景名。主城守军将来复用同一条管线（§10）
const SCENES := {
	"swarm": "rust_swarm", "gnawer": "rust_gnawer",
	"butcher": "rust_butcher", "husk": "rust_husk",
}

## 贴地高度。`enemy_test` 注入它那套"地形高度场 + 关卡顶往下的一条射线"；
## 没注入就走内置的向下射线（够自检那块平地用）。
var ground_height: Callable = Callable()
## zone_id -> 距离下一次补簇还剩几秒
var _timers: Dictionary = {}
var _tracked: Array[RustUnit] = []
## 单位实例 id -> 它在分区账上占了多少威胁。`clear_field()` 要靠它退账：
## `queue_free()` 不发 `died`，走不到 `_on_unit_died` 那条退账路径。
var _costs: Dictionary = {}


## 每帧一次（enemy_test / 自检调）。断供的分区直接跳过 —— 这是"断供"的全部表现。
func tick(delta: float) -> void:
	# §7.1：资源区产的是**全图**野战单位，所以资源区断供 = 全图都不补
	if ZoneMap.supply_cut("resource"):
		return
	for zid in ZoneMap.ids():
		if ZoneMap.supply_cut(str(zid)):
			continue
		var left := float(_timers.get(zid, 0.0)) - delta
		if left > 0.0:
			_timers[zid] = left
			continue
		# 补上了就重新计时；预算满了只等一小会儿（可能马上就有单位死掉腾出预算）
		_timers[zid] = respawn_interval(str(zid)) if _try_spawn(str(zid), "swarm") else RETRY


## 补簇间隔（秒）。分区被清得越空补得越快，但永不低于 `respawn_min`。
func respawn_interval(zone_id: String) -> float:
	var budget := ZoneMap.budget_of(zone_id, ZoneMap.density_of(zone_id))
	var used := ZoneMap.threat_used(zone_id)
	var ratio := used / maxf(budget, 1.0)
	return maxf(RustDefs.num(GROUP, "respawn_base", 45.0) * maxf(ratio, 0.05),
		RustDefs.num(GROUP, "respawn_min", 8.0))


## 本分区里由本管线生成、且还活着的单位数
func alive_count(zone_id: String) -> int:
	var n := 0
	for u in _tracked:
		if u != null and is_instance_valid(u) and u.zone_id == zone_id and u.alive:
			n += 1
	return n


## 开局摆几簇（§6 的 `initial_clusters`）：摊到各分区，撞到预算上限就跳过。
## enemy_test 在摆完设备之后调一次；自检不调它（自检只验补簇）。
func seed_initial() -> int:
	var ids := ZoneMap.ids()
	if ids.is_empty():
		return 0
	var want := RustDefs.int_num(GROUP, "initial_clusters", 3)
	var got := 0
	for i in want:
		if _try_spawn(str(ids[i % ids.size()]), "swarm"):
			got += 1
	return got


## 手动摆一只（自检 / GM 用）。预算不够就返回 null。
func spawn_in(zone_id: String, kind: String) -> RustUnit:
	var cost := RustDefs.threat(kind)
	if cost <= 0.0 or ZoneMap.zone_of(zone_id).is_empty():
		return null
	var scene_name := str(SCENES.get(kind, ""))
	if scene_name == "":
		return null
	var ps := load("res://games/duckov/scenes/%s.tscn" % scene_name) as PackedScene
	if ps == null:
		return null
	var u := ps.instantiate() as RustUnit
	if u == null:
		return null
	# 个体挂到父节点下（照 swarm 的规矩：它们是独立单位，不该被生成器的变换带着走）
	var host := get_parent() if get_parent() != null else self
	host.add_child(u)
	var at := point_in(zone_id)
	if not RaidZone.is_clear(at, 1.0):
		u.queue_free()
		return null
	u.place_at(at)
	u.zone_id = zone_id
	u.home_zone_radius = ZoneMap.radius_of(zone_id)
	if str(ZoneMap.zone_at(u.global_position).get("id", "")) != zone_id:
		u.queue_free()
		return null
	u.name = "%s_%s%d" % [kind, zone_id, _tracked.size()]
	# §7.3 记账：生成时占预算，死了就退 —— 账不漏（自检第 10 项）
	ZoneMap.add_threat(zone_id, cost)
	u.died.connect(_on_unit_died.bind(u, zone_id, cost))
	_tracked.append(u)
	_costs[u.get_instance_id()] = cost
	return u


## 本分区里的一个随机落点：环带采样（anchor + sample 距离区间），贴地。
## 同心环下不能再写"中心 ± 半径 × 系数" —— 三层的圆心都是主城，
## 按半径撒点等于把补出来的簇全丢进主城。
func point_in(zone_id: String) -> Vector3:
	var p := Vector3.ZERO
	# 正常地图里安全区在三层之外，采样不会撞上；这里重试是为了以后改布局
	# 或把安全区压进分区时不悄悄生成在区内。
	for _i in 8:
		p = ZoneMap.sample_point(zone_id)
		if RaidZone.is_clear(p, 1.0):
			p.y = height_at(p) + 0.15
			return p
	if ZoneMap.zone_of(zone_id).is_empty():
		push_warning("[spawner] 分区表里没有 %s，落点退回原点" % zone_id)
	else:
		push_warning("[spawner] %s 连续 8 次采到安全区内，落点改为边界外" % zone_id)
	p = RaidZone.keep_out(p, 1.0)
	p.y = height_at(p) + 0.15
	return p


func height_at(p: Vector3) -> float:
	if ground_height.is_valid():
		return float(ground_height.call(p))
	var space := get_tree().root.world_3d.direct_space_state
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(p.x, 200.0, p.z), Vector3(p.x, -200.0, p.z), 1)
	q.collide_with_bodies = true
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return 0.0
	return float((hit["position"] as Vector3).y)


func _try_spawn(zone_id: String, kind: String) -> bool:
	var cost := RustDefs.threat(kind)
	if cost <= 0.0 or at_capacity():
		return false
	# 预算是上限（约束 A 的数量侧防线）：蹲点刷不出无穷的怪
	if ZoneMap.threat_used(zone_id) + cost > ZoneMap.budget_of(zone_id, ZoneMap.density_of(zone_id)):
		return false
	return spawn_in(zone_id, kind) != null


func _on_unit_died(_emitted: RustUnit, unit: RustUnit, zone_id: String, cost: float) -> void:
	ZoneMap.sub_threat(zone_id, cost)
	_costs.erase(unit.get_instance_id())
	var i := _tracked.find(unit)
	if i >= 0:
		_tracked.remove_at(i)


## 全场存量到顶了吗（簇）。分区预算只管"本分区挤不挤"，管不住四个分区一起补满：
## 一簇蜂群是 8~12 个各自跑物理的实体，四区预算加起来能把场上堆到 40 簇 / 400 只
## （实测帧时间从 8.7 ms 涨到 28 ms 还在涨），而 rust_unit.gd 开头写的规模假设是
## ≤12 簇。所以预算之外再挂一条全场上限，这才是"约束 A 数量侧"真正拦得住的那一道。
func at_capacity() -> bool:
	return _tracked.size() >= RustDefs.int_num(GROUP, "max_clusters", 12)


## 撤走本管线摆的全部单位（测试图按 \ 重摆时调）。威胁账要手动退：
## 不清账的话这些预算一直挂在分区上，后面就永远补不出新簇了。
func clear_field() -> void:
	for u in _tracked:
		if not is_instance_valid(u):
			continue
		ZoneMap.sub_threat(u.zone_id, float(_costs.get(u.get_instance_id(), 0.0)))
		u.queue_free()
	_tracked.clear()
	_costs.clear()
	# 计时器一起归零：清过场就是新的一局，别让旧节奏立刻又灌一批进来
	_timers.clear()
