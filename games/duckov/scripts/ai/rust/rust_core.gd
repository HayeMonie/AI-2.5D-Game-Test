class_name RustCore
extends Node3D
## 主城能源核心（S7 / 设定 §6.2 · §6.4 · §6.5，策划案 §7.1 · §7.4）。
##
## 它是推进链的终点，也是唯一一个"所有人都要抢"的物体。设定 §6.5 给了三条硬要求，
## 本文件逐条落地：
##
##   1. **核心可见** —— 掉落 / 携带全程留在 `map_marker` 组，被电磁干扰也照样广播
##      （策划案 §6 的"待定（重要）"：干扰压掉广播 = 废掉信号源）。
##   2. **核心会拖慢你** —— 携带者徒步速度 ×`foot_mult`（接在 `player._move_speed()`），
##      于是"开车还是徒步运核心"变成真抉择。
##   3. **核心可被截胡** —— 携带者死了，核心掉在他脚边，谁先到谁拿。
##
## 状态机只有两态：`installed`（主城那台装置，能挨枪）→ `dropped` → `carried`。
## 装置被拆（`hurt` 打穿）时掉 `loot_count` 个核心级战利品 —— 设定 §7.4 要求
## 攻坚有独立收益：主城掉**多个**，能源核心只是唯一定胜负的那一个。
##
## **运回安全区判胜负 / 阵营 / 联网 = 阶段 2（S9）**，本步只做"掉落 → 携带 → 可被截胡"。

## 2026-11-17 背包物品统一：权威归属已迁到 `energy_core` 这一格 ItemStack，
## 本节点保留为「装置 + 外部模型 / 地图标记代理」，状态一律从定位器派生。
## C1：新增跨脚本引用一律 preload，不引入 class_name 全局名。
const CoreLocatorX := preload("res://games/duckov/scripts/core_locator.gd")

## 分组名。数值都从 `RustDefs.num(GROUP, ...)` 读（基线 + rust.tres 覆盖层）
const GROUP := "core"
## 命中体碰撞层。子弹的射线只认 1|8（bullet.gd 的 HIT_MASK）
const HIT_LAYER := 8
const BODY_HEIGHT := 4.2
const BODY_RADIUS := 2.2
## 掉落态 / 携带态的尺寸：比装置小一圈，但抬在背上得看得见
const CORE_SIZE := 1.1
## BUG.17：核心侧的取证上限。只留最近 32 笔，避免长时间对局无限增长。
const DAMAGE_AUDIT_LIMIT := 32
## BUG.49：主动丢弃后落在携带者脚下，而 `_try_pickup()` 每物理帧都扫一次。
## 不拦一下，下一帧就会原样背回去 —— 表现上正是「丢不掉」。只拦丢弃者本人，
## 别人随时可以截胡；本人走开超过拾取半径的这个倍数后即解除，可再拾取。
const DROP_REPICK_CLEAR_MULT := 1.35
## 动态注册 T 键：源码树与桌面客户端包各有一份 project.godot，写死会漏同步。
const DROP_ACTION := &"drop_core"
const DROP_KEY := KEY_T

## 装置被拆（核心掉出来了）
signal core_destroyed(zone_id: String)
## 被人捡起来了。参数是携带者，UI / 广播 / 战地分（S9）接这个
signal core_carried(carrier: Node)
## 掉回地上了（携带者死了）
signal core_dropped(at: Vector3)

@export var zone_id := "city"

var hp := 0.0
var max_hp := 0.0
## true = 装置已被拆（此后它是掉落物 / 被携带，不再有血条、不再能被拆第二次）
var destroyed := false
## 当前携带者（null = 在地上）
var carrier: Node = null
## BUG.44 ｜ true = 核心放在载具**后备箱**（逻辑核心槽），false = 背上 / 落地 / 车顶挂载（V-55）。
## 核心始终是本节点，不是 ItemStack；这个标记只决定「放进后备箱」的表现与 UI 口径。
var in_trunk := false

var _body: Node3D = null
var _cage: Node3D = null
var _loose: Node3D = null
var _bar: RustHealthBar = null
var _stats: CharacterStats = null
var _health: HealthComponent = null
var _bob := 0.0
## 携带者**还活着时**最后待过的地方。为什么不能等掉落那一帧再去读位置：
## 人一死 `player._on_died` 会把尸体送回出生点（满血复活），而它的 `died`
## 连得比核心早 —— 等核心收到通知再去读 `carrier.global_position`，读到的
## 已经是出生点了。于是"自杀把核心拖回安全区"这种白送分就不成立：核心留在
## 他倒下的地方，谁先到谁拿。
var _carrier_last_seen := Vector3.ZERO
var _carrier_seen := false
## BUG.17：测试 / GM 可把自动拾取关成 0，让近核心静置的对拍臂保持"丢弃态"；
## 默认 -1 表示照常读配表，生产行为不变。
var test_pickup_range := -1.0
## BUG.7 取证：最近一次拾取扫描的玩家 / 距离 / 失败分支。
var last_pickup_debug: Array[Dictionary] = []
## BUG.17：装置挨打的来源 / 类型 / 坐标 / 物理帧；核心掉落态不再接受这些伤害。
var damage_audit: Array[Dictionary] = []
## BUG.17：常驻半径伤害事件。当前实现没有这种伤害，数组保持为空供联机对拍取证。
var proximity_hazard_events: Array[Dictionary] = []
## BUG.17：爆炸表现的一次性结算计数。它只记表现，不下发玩家伤害。
var explosion_settlements := 0
## BUG.49：防「丢弃后同帧回捡」状态 + 最近一次权威丢弃的链路读数（断言取证用）。
var _drop_repick_block: Node = null
var _drop_pos := Vector3.ZERO
var last_drop_debug: Dictionary = {}


func _ready() -> void:
	max_hp = RustDefs.num(GROUP, "hp", 1200.0)
	_stats = CharacterStats.new()
	_stats.set_base(CharacterStats.K_MAX_HEALTH, max_hp)
	_health = HealthComponent.new()
	_health.name = "Health"
	_health.stats = _stats
	add_child(_health)
	_health.died.connect(_on_died)
	hp = _health.current_health if _health.current_health > 0.0 else max_hp
	add_to_group("core")
	# NET-25：核心是"世界目标"，血量 / 拆毁状态不在玩家状态包里，
	# 由 NetService 走可靠的世界目标通道单独同步。
	add_to_group("world_hp")
	# 全程可见（§6.5-1）：一次加组就够，掉落 / 携带都不会退组
	add_to_group("map_marker")
	# S-39：锈雾 / 干扰都不许屏蔽核心的地图标记。`map_ui._markers()` 认这个组，
	# 于是"干扰压掉全图广播 = 废掉信号源"那条坑被堵死了。
	add_to_group("global_marker")
	_build_mesh()
	_build_hit_box()
	_build_bar()
	_ensure_drop_action()


## 权威状态在 ItemStack 上，本节点只做派生表现（C4）。
## 每帧把 `carrier` / `in_trunk` / 位置对齐到 CoreLocator 的全场扫描，于是
## 既有 20+ 处读 carrier 的下游、地图标记与背负外观都不必改，但也没有任何
## 一处能再把节点状态当成权威 —— 判定唯一入口是那一格背包物品。
func _sync_from_locator() -> void:
	var tree := get_tree()
	if tree == null:
		return
	var s := CoreLocatorX.scan(tree)
	var st := str(s["state"])
	# BUG-245｜装置代理表现只在「落地态」隐藏：场上只保留 WorldItem 一份形态，
	# 不再与压扁的 _loose 双份重叠。其余态（携带 / 装箱 / 装置）保留背负 / 装置外观。
	# 节点本身仍在 map_marker 组、位置照常派生，地图标记 / 拾取半径不受影响。
	if _body != null:
		_body.visible = not (st == CoreLocatorX.STATE_WORLD or st == CoreLocatorX.STATE_LOOT)
	if st == CoreLocatorX.STATE_BACKPACK or st == CoreLocatorX.STATE_TRUNK:
		carrier = s["holder"] as Node
		in_trunk = st == CoreLocatorX.STATE_TRUNK
		return
	carrier = null
	in_trunk = false
	# 落地态：节点跟着那坨 WorldItem 走，拾取半径 / 地图标记 / 全图广播照旧。
	if st == CoreLocatorX.STATE_WORLD or st == CoreLocatorX.STATE_LOOT:
		global_position = s["pos"] as Vector3


func _physics_process(delta: float) -> void:
	_bob += delta
	_sync_from_locator()
	# 标准丢弃入口（右键 / 拖拽）已走背包物品链；T 键保留为快捷键，
	# 纯客户端只上报意图，权威侧由 CoreLocator 原子迁移（C4）。
	_try_request_drop()
	if carrier != null:
		if not is_instance_valid(carrier) or _carrier_dead():
			_drop_at(_last_carrier_pos())
			return
		_carrier_last_seen = _carrier_pos_now()
		_carrier_seen = true
		_follow_carrier()
		return
	if destroyed:
		_tick_dropped()
		_try_pickup()
		return
	_tick_installed()


# ---------------------------------------------------------------- 查询（静态）

## 场上那个核心（目前按设定只有一个）。自检 / UI 用。
static func first() -> RustCore:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return null
	for n in tree.get_nodes_in_group("core"):
		var c := n as RustCore
		if c != null and is_instance_valid(c):
			return c
	return null


## 这个节点正背着核心吗（速度惩罚 / UI 判定）
static func carried_by(node: Node) -> bool:
	if node == null:
		return false
	var tree := Engine.get_main_loop() as SceneTree
	return tree != null and CoreLocatorX.carried_by(tree, node)


## 携带者徒步速度倍率。没背核心 = 1.0，所以 `player._move_speed()` 可以直接乘。
## 设定 §6.5-2："核心会拖慢你 —— 越重越难走/上载具，于是开车 vs 徒步是真抉择"。
## **车载不吃苦头**（S-42）：车运得快，代价是目标更大、车毁核心掉车边 ——
## 快 vs 险是真抉择，不是"两条路都慢"。
static func carrier_speed_mult(node: Node) -> float:
	if node == null:
		return 1.0
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return 1.0
	var s := CoreLocatorX.scan(tree)
	if s["holder"] != node:
		return 1.0
	if str(s["state"]) == CoreLocatorX.STATE_TRUNK \
			or node.is_in_group("vehicle"):
		return RustDefs.num(GROUP, "vehicle_mult", 1.0)
	if str(s["state"]) == CoreLocatorX.STATE_BACKPACK:
		return RustDefs.num(GROUP, "foot_mult", 0.6)
	return 1.0


## BUG.17：明确声明核心没有常驻半径 DOT。测试 / 服务端状态页直接读这个事实，
## 不用靠"没搜到计时器"来猜。
static func has_proximity_hazard() -> bool:
	return false


# ---------------------------------------------------------------- 挨打 / 被拆

## 只有装置态能挨枪。掉落 / 携带态打它没意义 —— 要抢就打死携带者（§6.5-3）。
## 护盾层在这里叠（`RustDefense.shield_mult`）：主城那台护盾发生器罩得住核心，
## 于是"攻坚前先拆护盾"是真的，不是"反正早晚要打 1200 血"。
## 先临时改 `damage_value`，算完还原（DamageInfo 是调用方的对象）。
func hurt(info: DamageInfo) -> bool:
	if destroyed or _health == null or info == null:
		return false
	_record_damage_audit(info)
	var keep := info.damage_value
	var mult := RustDefense.shield_mult(global_position)
	if mult != 1.0:
		info.damage_value = keep * mult
	var ok := _health.hurt(info)
	info.damage_value = keep
	if not ok:
		return false
	hp = _health.current_health
	_refresh_bar()
	CombatFX.damage_number(global_position + Vector3(0.0, BODY_HEIGHT * 0.8, 0.0),
		info.final_damage, info.crit > 0, false)
	Sfx.play_impact()
	# 干活必然招怪（§6）：打核心是全场最响的一件事
	NoiseBus.emit("dismantle", global_position, name,
		RustDefs.num(GROUP, "dismantle_noise", 15.0) * 1.5)
	return true


## 记录装置吃到的每一笔伤害：名字 / 阵营 / 类型 / 坐标 / 物理帧都在这一行里。
func _record_damage_audit(info: DamageInfo) -> void:
	var src := info.from_character
	var row := {
		"source": "" if src == null or not is_instance_valid(src) else str(src.name),
		"type": int(info.damage_type),
		"point": info.damage_point,
		"frame": Engine.get_physics_frames(),
	}
	damage_audit.append(row)
	if damage_audit.size() > DAMAGE_AUDIT_LIMIT:
		damage_audit = damage_audit.slice(damage_audit.size() - DAMAGE_AUDIT_LIMIT)


func _on_died(_info: DamageInfo) -> void:
	_destroy()


## 装置被拆 → 核心出鞘。**这一步不做"核心消失"，它变成地上的一坨**。
## 战利品（§7.4 攻坚独立收益）也在这里掉：核心是唯一定胜负的，但攻坚不能只掉一个。
func _destroy() -> void:
	if destroyed:
		return
	# 核心第一次进入物品系统：必须在 `_apply_visual_destroyed()` 把 destroyed
	# 置 true 之前做，否则定位器会认为装置已拆、拒绝放行。此后全场唯一的
	# 权威数据就是这一格 `energy_core` ItemStack（落地的 WorldItem）。
	# BUG.67 ｜ C4：只有权威侧负责「出鞘 → 落地 WorldItem」；纯客户端不生成
	#（表现由 net_apply_hp / net_apply_state 同步），不因客户端的 false 误报。
	# BUG-245 A｜release 已保证「即便唯一性校验未达期望也保留唯一一份」，
	# 因此这里不再因 false 整体 return：装置照常塌、CORE_DESTROYED 照常发，
	# 杜绝「装置塌了 + 客户端永远收不到落地通知」。诊断仅用于记录，不阻断流程。
	if CoreLocatorX.is_authority(get_tree()):
		# BUG-245｜落点抬 0.25（与 main.gd:1484 普通掉落一致），核心不陷地。
		var drop_at := global_position + Vector3.UP * 0.25
		# BUG-245 A｜release 现在即便唯一性校验未达期望也会保留已生成的唯一一份
		# 并返回 true（不再回滚成「地上 0 份」）。这里**不再整体 return**：
		# 装置必须塌、CORE_DESTROYED 必须发，否则客户端永远收不到落地通知。
		# 失败只记诊断，不阻断拆毁流程。
		if not CoreLocatorX.release_from_installed(get_tree(), drop_at):
			push_error("[RustCore] 核心落地诊断非 ok（已保留唯一一份，拆毁继续）：diagnostic=%s" % str(CoreLocatorX.last_release_diagnostic))
	explosion_settlements += 1
	_apply_visual_destroyed()
	NoiseBus.emit("explosion", global_position, name, 1.0)
	CombatFX.explosion(global_position + Vector3(0.0, 1.5, 0.0), 6.0, Color(1.0, 0.78, 0.35))
	CombatFX.feathers(global_position + Vector3(0.0, BODY_HEIGHT * 0.6, 0.0),
		Vector3.UP, Color(0.85, 0.72, 0.30), 24)
	_drop_bonus_loot()
	core_destroyed.emit(zone_id)
	print("[core-hazard] core=%s zone=%s point=(%.1f, %.1f, %.1f) frame=%d hazard_damage=0 visual_only=true settled_once=true settlements=%d proximity_events=%d" % [
		name, zone_id, global_position.x, global_position.y, global_position.z,
		Engine.get_physics_frames(), explosion_settlements, proximity_hazard_events.size()])
	print("[RustCore] 主城装置被拆，核心掉在 (%.0f, %.0f)" % [global_position.x, global_position.z])
	var ns := NetService.of(get_tree())
	if ns != null:
		# 尾部三项是背包物品统一后新增的镜像同步字段（state / holder / pos）；
		# 旧客户端只读 args[0] 的位置，协议无需升级。
		ns.note_event(NetDefs.WorldEvent.CORE_DESTROYED, [
			global_position, CoreLocatorX.STATE_WORLD, "", global_position])


## §7.4：攻坚必须有独立收益。主城掉的**多个**核心级战利品散在核心周围，
## 于是"来都来了"的人不至于空手，但胜负仍然只由那个核心决定。
func _drop_bonus_loot() -> void:
	var n := RustDefs.int_num(GROUP, "loot_count", 3)
	var min_q := RustDefs.int_num(GROUP, "loot_min_quality", 3)
	var pool: Array = []
	for d in ItemRegistry.items():
		var data := d as ItemData
		if data == null:
			continue
		if int(data.quality) < min_q:
			continue
		# BUG.67：能量核心是整局唯一胜利物品，绝不能被攻坚战利品池摇出第二份。
		# 补回 energy_core.tres（quality=3）后它本会进入本池，摇中即 count=2 / STATE_LOST。
		if data.id == CoreLocatorX.CORE_ID:
			continue
		# 容器 / 钥匙不带出来：它们会盖住核心本身的存在感
		if data.category == ItemDefs.Category.CONTAINER or data.category == ItemDefs.Category.KEY:
			continue
		pool.append(data)
	if pool.is_empty():
		return
	for i in n:
		var data := pool[randi() % pool.size()] as ItemData
		var at := global_position + Vector3(
			cos(float(i) / float(maxi(n, 1)) * TAU) * 2.2, 0.3,
			sin(float(i) / float(maxi(n, 1)) * TAU) * 2.2)
		WorldItem.spawn(ItemStack.new(data, 1), at)
	print("[RustCore] 主城掉出 %d 件核心级战利品" % n)


# ---------------------------------------------------------------- 掉落态 / 携带

## 地上的核心：慢慢转、上下浮，远处也一眼能认出来
func _tick_dropped() -> void:
	if _loose == null:
		return
	_loose.rotation.y += 0.02
	_loose.position.y = 0.9 + 0.12 * sin(_bob * 2.0)


func _tick_installed() -> void:
	if _loose != null:
		_loose.rotation.y += 0.006


## 谁走到跟前就归谁（自动拾取）。范围比地上的普通战利品（2.4 m）略大：
## 设计意图是"抢到了立刻背上暴露"，不该因为捡不起来而在原地多站一秒。
func _try_pickup() -> void:
	# NET-19：核心归属只在权威侧裁决（主机 / 单机），纯客户端等下发。
	if not NetService.simulates(get_tree()):
		return
	var r := test_pickup_range if test_pickup_range >= 0.0 \
		else RustDefs.num(GROUP, "pickup_range", 2.8)
	if r <= 0.0:
		return
	# BUG.49：抑制解除必须独立于候选链。放在循环里会被 far / blocked 分支
	# 短路 —— 人走开时永远走不到解除判断，回来后仍被拦，等于再也捡不回来。
	_refresh_repick_block(r)
	var best: Node3D = null
	var best_d := INF
	var rows: Array[Dictionary] = []
	# 联机时不能只扫 `player` 组：监听服只有主机自己的替身在组里，
	# 专用服务器组是空的。`NetService.players()` 返回全部替身（含 PROXY），
	# 没有网络服务时才退回本机组。
	for n in NetService.players(get_tree()):
		var p := n as Node3D
		if p == null or not is_instance_valid(p):
			continue
		var d := p.global_position.distance_to(global_position)
		var why := ""
		if _attrs_dead(p):
			why = "dead"
		elif d > r:
			why = "far"
		elif absf(p.global_position.y - global_position.y) > 2.0:
			why = "height"
		elif p.has_method("is_riding") and bool(p.call("is_riding")):
			# 坐在车里让车顶挂载去处理，徒步拾取不和 `stow_to_vehicle` 抢。
			why = "riding"
		elif not _has_pickup_los(p):
			why = "blocked"
		elif _is_pickup_suppressed(p):
			# BUG.49：刚主动丢下的人不能下一帧就原样捡回，别人不受限（可截胡）。
			why = "just_dropped"
		rows.append({"player": str(p.name), "distance": d, "why": why})
		if why == "" and d < best_d:
			best_d = d
			best = p
	# 多人同帧只允许最近的一个成功；主机和客户端都记这份候选，
	# 出问题能直接看出是“没人在圈里”还是“被墙 / 座位 / 高度拦了”。
	if not rows.is_empty():
		last_pickup_debug = rows
	if best != null:
		_pick_up(best)


## 穿墙 / 隔层不可拿：从核心胸口到玩家胸口打一条视线，玩家自己与核心命中盒排除。
func _has_pickup_los(p: Node3D) -> bool:
	var world := get_world_3d()
	if world == null:
		return true
	var q := PhysicsRayQueryParameters3D.create(
		global_position + Vector3.UP * 1.0,
		p.global_position + Vector3.UP * 1.0)
	q.collision_mask = 1
	q.collide_with_areas = false
	q.collide_with_bodies = true
	var excl: Array[RID] = []
	var hb := get_node_or_null("HitBox") as CollisionObject3D
	if hb != null:
		excl.append(hb.get_rid())
	if p is CollisionObject3D:
		excl.append((p as CollisionObject3D).get_rid())
	q.exclude = excl
	var hit := world.direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return true
	var col := hit.get("collider") as Node
	return col == p


func _pick_up(by: Node3D) -> void:
	# 权威迁移：把那一格 ItemStack 从落地物 / 后备箱搬进玩家背包。背包满或
	# 2×2 放不下时 give_to 返回 false，核心留在原地，既不广播也不改表现。
	if not CoreLocatorX.give_to(get_tree(), by):
		return
	_drop_repick_block = null
	carrier = by
	in_trunk = false
	_carrier_last_seen = _carrier_pos_now()
	_carrier_seen = true
	_bind_carrier_death()
	print("[RustCore] %s 把核心收进了背包 —— 全图广播中" % by.name)
	core_carried.emit(by)
	var ns := NetService.of(get_tree())
	if ns != null:
		# args[0]/[1] 保持旧语义（携带者名 / 是否在后备箱），尾部追加
		# state / pos 供客户端 `CoreLocator.apply_remote()` 对齐本地背包镜像。
		ns.note_event(NetDefs.WorldEvent.CORE_CARRIED, [
			str(by.name), false, CoreLocatorX.STATE_BACKPACK, by.global_position])


## 绑定携带者的死亡信号：他死了核心就掉（§6.5-3 可被截胡）。
## 拿不到 signal 也不怕，`_carrier_dead()` 每帧兜底查一次血量。
func _bind_carrier_death() -> void:
	if carrier == null or not carrier.has_method("get_attributes"):
		return
	var attrs := carrier.call("get_attributes") as Node
	if attrs == null or not attrs.has_signal("died"):
		return
	if attrs.is_connected("died", _on_carrier_died):
		return
	attrs.died.connect(_on_carrier_died)


func _on_carrier_died(_info: DamageInfo) -> void:
	_drop_at(_last_carrier_pos())


## S-42：把核心装上车。装置没拆（核心还在架子里）装不了 —— 得先攻坚。
## 装车之后 `carrier` 是车，`_follow_carrier()` 把核心摆在车斗上（看得见 = 目标更大），
## 车的 `vehicle_destroyed` 接过来：车炸了核心掉在车边，谁先到谁拿。
## `trunk_stow` = BUG.44 后备箱虚拟槽；H 键车顶挂载（V-55）走默认 false。
## 两条链共用这一个装车状态机，保证 carrier / 唯一性 / 车毁掉落不出现第二份实现。
func stow_to_vehicle(veh: Node, trunk_stow := false) -> bool:
	if veh == null or not is_instance_valid(veh) or not destroyed:
		return false
	var tree := get_tree()
	var s := CoreLocatorX.scan(tree)
	var who := s["holder"] as Node
	# V-55 车顶挂载与 BUG.44 后备箱统一为同一格 ItemStack：都进 v.trunk()。
	# 不再维护第二份归属实现，唯一性由定位器一次扫描兜住。
	if str(s["state"]) == CoreLocatorX.STATE_TRUNK and s["holder"] == veh:
		return false
	if not CoreLocatorX.stow(tree, veh, who):
		return false
	CoreLocatorX.invalidate()
	if veh.has_signal("vehicle_destroyed") \
			and not veh.vehicle_destroyed.is_connected(_on_vehicle_destroyed):
		veh.vehicle_destroyed.connect(_on_vehicle_destroyed)
	# BUG.55 ｜ 挂载表现不再在这里手写 carrier / in_trunk（那是造成
	# 「外部模型已挂载 / 后备箱未入箱」的第二份状态）。统一由
	# _sync_from_locator() 从权威 ItemStack 派生，外观永远跟着权威栈走。
	_sync_from_locator()
	_carrier_last_seen = _carrier_pos_now()
	_carrier_seen = true
	print("[RustCore] 核心装车：%s —— 后备箱 ItemStack（车顶挂载口径已合并）" % veh.name)
	core_carried.emit(carrier)
	var ns := NetService.of(get_tree())
	if ns != null:
		ns.note_event(NetDefs.WorldEvent.CORE_CARRIED, [
			str(veh.name), true, CoreLocatorX.STATE_TRUNK,
			(veh as Node3D).global_position])
	return true


func _on_vehicle_destroyed(veh: Node) -> void:
	if veh == null or not is_instance_valid(veh):
		return
	_drop_at(veh.global_position)


## 掉在地上：位置是携带者倒下的地方，谁先到谁拿（§6.5-3）
func _drop_at(at: Vector3) -> void:
	var tree := get_tree()
	var s := CoreLocatorX.scan(tree)
	var holder := s["holder"] as Node
	var st := str(s["state"])
	# 权威迁移：把背包 / 后备箱里那一格搬到落地点。装置未拆时核心还没进
	# 物品系统，只做表现复位；已经在地上时绝不重复生成（唯一性守恒）。
	if int(s["count"]) == 1 and (st == CoreLocatorX.STATE_BACKPACK \
			or st == CoreLocatorX.STATE_TRUNK):
		if not CoreLocatorX.drop_from(tree, holder, at):
			return
	elif int(s["count"]) != 1 and not destroyed:
		return
	var was := carrier
	carrier = null
	in_trunk = false
	_unbind_carrier(was)
	if is_instance_valid(self):
		global_position = at
		print("[RustCore] 核心掉在 (%.0f, %.0f)" % [at.x, at.z])
		core_dropped.emit(at)
		var ns := NetService.of(get_tree())
		if ns != null:
			ns.note_event(NetDefs.WorldEvent.CORE_DROPPED, [
				at, CoreLocatorX.STATE_WORLD, "", at])


# ---------------------------------------------------------------- BUG.49 主动丢弃

## 输入入口：只有「本地玩家正背着核心」才受理。纯客户端不落地，只上报意图（C4）；
## 单机 / 权威侧由 `request_drop()` 直接本地执行。
func _try_request_drop() -> void:
	if carrier == null or not InputMap.has_action(DROP_ACTION):
		return
	if not Input.is_action_just_pressed(DROP_ACTION):
		return
	var p := _local_player()
	if p == null or carrier != p:
		return
	request_drop(p)


## 运行时注册 T 键。源码树与桌面客户端包各有一份 project.godot，运行时注册
## 可避免只改一份导致另一端按键失灵，也不影响任何既有输入动作。
static func _ensure_drop_action() -> void:
	if InputMap.has_action(DROP_ACTION):
		return
	InputMap.add_action(DROP_ACTION, 0.2)
	var ev := InputEventKey.new()
	ev.physical_keycode = DROP_KEY
	InputMap.action_add_event(DROP_ACTION, ev)


func _local_player() -> Node:
	var ns := NetService.of(get_tree())
	if ns != null and ns.has_method("local_player"):
		var p := ns.call("local_player") as Node
		if p != null and is_instance_valid(p):
			return p
	return get_tree().get_first_node_in_group("player")


## 玩家主动丢弃的唯一入口。`by` 必须就是当前携带者。核心不是 ItemData / 背包格，
## 而是本节点的 `carrier` 引用，所以「放开 sticky 过滤 / 改右键菜单」都不适用。
func request_drop(by: Node) -> bool:
	if by == null or not is_instance_valid(by) or carrier != by:
		return false
	var ns := NetService.of(get_tree())
	if ns != null and not NetService.simulates(get_tree()):
		if ns.has_method("request_core_drop"):
			ns.call("request_core_drop")
			return true
		return false
	return apply_drop(by)


## 权威侧执行：一次状态跃迁「清 carrier → 就地落地 → CORE_DROPPED 广播」。
## 不生成新的世界落地物，核心始终是同一个节点，全场唯一性天然成立。
func apply_drop(by: Node) -> bool:
	var tree := get_tree()
	# 判定走定位器（那一格 ItemStack），不读派生缓存 carrier。
	if by == null or not is_instance_valid(by) \
			or not CoreLocatorX.carried_by(tree, by):
		return false
	if not NetService.simulates(get_tree()):
		return false
	var p := by as Node3D
	var at := p.global_position if p != null else global_position
	var before := CoreLocatorX.count(tree)
	last_drop_debug = {
		"by": str(by.name), "at": [at.x, at.y, at.z],
		"frame": Engine.get_physics_frames(),
		"core_count_before": before,
		"item_id": CoreLocatorX.CORE_ID,
		"authority": true,
	}
	_drop_repick_block = by
	_drop_pos = at
	_drop_at(at)
	CoreLocatorX.invalidate()
	last_drop_debug["carrier_after"] = "null" if carrier == null else str(carrier.name)
	last_drop_debug["core_count_after"] = CoreLocatorX.count(tree)
	last_drop_debug["state_after"] = str(CoreLocatorX.scan(tree)["state"])
	last_drop_debug["repick_block"] = _drop_repick_block != null
	print("[bug49] core_drop by=%s at=(%.1f, %.1f, %.1f) frame=%d count=%d->%d carrier=%s" % [
		str(by.name), at.x, at.y, at.z, int(last_drop_debug["frame"]),
		int(last_drop_debug["core_count_before"]), int(last_drop_debug["core_count_after"]),
		str(last_drop_debug["carrier_after"])])
	return carrier == null


## 每帧先判一次「丢弃者是否已经走开」，走开就解除抑制。这一步必须在候选
## 循环之外，否则人走远时 `d > r` 先命中，解除判断永远轮不到。
func _refresh_repick_block(r: float) -> void:
	if _drop_repick_block == null:
		return
	if not is_instance_valid(_drop_repick_block):
		_drop_repick_block = null
		return
	var p3 := _drop_repick_block as Node3D
	if p3 == null:
		_drop_repick_block = null
		return
	if p3.global_position.distance_to(_drop_pos) > r * DROP_REPICK_CLEAR_MULT:
		_drop_repick_block = null


## 只抑制丢弃者本人：他站在落点附近时不会被自动拾取重新背上；别人一律
## 不受限（可截胡）。解除由 `_refresh_repick_block()` / `_pick_up()` 负责。
func _is_pickup_suppressed(p: Node) -> bool:
	if _drop_repick_block == null or not is_instance_valid(_drop_repick_block):
		return false
	return p == _drop_repick_block


## 客户端应用权威归属（NetSync 摘要 / 事件两条路都走这里）：
## 摘要按名字找回携带者；事件（被拆 / 掉落）即时校正位置。
## `in_trunk_flag` 是 BUG.44 的尾部可选字段：传 null（旧包 / 旧的调用点）时
## 保持本地读数不变，传 bool 时按权威包对齐在箱状态。客户端只做表现（C4）。
func net_apply_state(is_destroyed: bool, carrier_node: Node, pos: Vector3,
		zone_id := "", in_trunk_flag: Variant = null,
		state := "", holder_name := "") -> void:
	if NetService.simulates(get_tree()):
		return
	if zone_id != "":
		self.zone_id = zone_id
	# 权威状态在那一格 ItemStack：客户端只对齐本地背包镜像，绝不裁决（C4）。
	# 先定四态 —— 显式 state 优先；缺省时按旧的 destroyed / carrier /
	# in_trunk 三字段反推。BUG.44 的 V-07 可靠快照回执只传 carrier + in_trunk
	# （5 个旧参数），若无条件按 is_destroyed=false 判成 INSTALLED，就会把
	# 客户端刚同步好的背包镜像清掉，核心凭空消失。旧协议零改动。
	var st := state
	if st == "":
		# BUG.55 ｜ 旧 5 参回执（V-07 / CORE_CARRIED）不传 state，且回执里的
		# is_destroyed 常被写成 false。客户端本地装置明明已拆，反推却会判成
		# INSTALLED，把刚同步好的背包镜像整份清掉 —— 这就是「取回后核心消失 /
		# 晚到快照把已入箱状态回退为未入箱」。用本地 destroyed 兜底：
		# 装置已拆就不可能再回装置，无 carrier 时应判 WORLD。
		st = CoreLocatorX.infer_state(destroyed or is_destroyed,
			carrier_node != null, in_trunk_flag == true)
	# 视觉切换跟着四态走，不再跟着 is_destroyed 走：CORE_CARRIED 事件传的
	# is_destroyed 取本地读数，旧写法会把已拆的装置「复活」。
	if st == CoreLocatorX.STATE_INSTALLED:
		if destroyed:
			_apply_visual_alive()
	elif not destroyed:
		# 客户端只做外观：掉战利品 / 发事件 / 记账是权威侧的活。
		_apply_visual_destroyed()
	var nm := holder_name
	if nm == "" and carrier_node != null and is_instance_valid(carrier_node):
		nm = str(carrier_node.name)
	CoreLocatorX.apply_remote(get_tree(), st, nm, pos)
	carrier = carrier_node
	in_trunk = st == CoreLocatorX.STATE_TRUNK
	global_position = pos


## 权威侧摘要 / 晚加入快照的统一读数。zone_id 是父级 NetSync 在摘要尾部追加的字段。
func net_state() -> Dictionary:
	var s := CoreLocatorX.scan(get_tree())
	var holder := s["holder"] as Node
	var at := s["pos"] as Vector3
	return {
		"destroyed": not bool(s["installed"]),
		"carrier": "" if holder == null else str(holder.name),
		"zone_id": zone_id,
		"pos": [at.x, at.y, at.z],
		"in_trunk": str(s["state"]) == CoreLocatorX.STATE_TRUNK,
		"state": str(s["state"]),
		"core_count": int(s["count"]),
	}


# ---------------------------------------------------------------- 联机血量（NET-25）

## 权威侧打包给 `NetService.broadcast_world_hp()`。
func net_hp_state() -> Dictionary:
	return {"hp": hp, "max_hp": max_hp, "destroyed": destroyed}


## 客户端应用权威血量 / 拆毁状态。只改表现，不跑掉落、事件与记账。
func net_apply_hp(new_hp: float, new_max: float, is_destroyed: bool) -> void:
	if NetService.simulates(get_tree()):
		return
	if new_max > 0.0:
		max_hp = new_max
	hp = clampf(new_hp, 0.0, maxf(max_hp, 1.0))
	if is_destroyed and not destroyed:
		_apply_visual_destroyed()
	elif not is_destroyed and destroyed:
		_apply_visual_alive()
	_refresh_bar()


## 装置塌掉：核心架子收起、血条隐藏、整个装置代理几何体隐藏（BUG-245）。
## 落地态场上只保留 WorldItem 一份形态，节点仍供地图标记 / 拾取半径使用。
## **没有**任何世界副作用（战利品 / 事件 / 记账），客户端也能安全调用。
func _apply_visual_destroyed() -> void:
	destroyed = true
	hp = 0.0
	if _cage != null:
		_cage.visible = false
	if _bar != null:
		_bar.visible = false
	# BUG-245｜落地态场上只保留 WorldItem 一份形态：整个装置代理几何体隐藏，
	# 不再把 _loose 压扁到 0.28 与 WorldItem 双份重叠（残缺 / 半边）。
	# 节点仍在 map_marker 组，_sync_from_locator() 每帧照常按权威位置移动它，
	# 供地图标记 / 拾取半径使用，只是不叠加任何渲染。
	if _body != null:
		_body.visible = false


## 反向：GM 修回来 / 重开后的外观复位。
func _apply_visual_alive() -> void:
	destroyed = false
	if _body != null:
		# BUG-245｜装置复位时把落地态隐藏的代理表现恢复可见（scale 复位，不留扁球）。
		_body.visible = true
		_body.scale = Vector3.ONE
	if _cage != null:
		_cage.visible = true
	if _bar != null:
		_bar.visible = true
	if _loose != null:
		_loose.visible = true
		_loose.position.y = 0.9


## 换携带者 / 掉落之前把旧的信号摘干净：人的 `died` 和车的 `vehicle_destroyed`
## 走的是两个信号，漏摘一个就会出现"车炸了核心跟着消失"。
func _unbind_carrier(was: Node) -> void:
	if was == null or not is_instance_valid(was):
		return
	if was.has_method("get_attributes"):
		var attrs := was.call("get_attributes") as Node
		if attrs != null and attrs.is_connected("died", _on_carrier_died):
			attrs.died.disconnect(_on_carrier_died)
	if was.has_signal("vehicle_destroyed") and was.vehicle_destroyed.is_connected(_on_vehicle_destroyed):
		was.vehicle_destroyed.disconnect(_on_vehicle_destroyed)


## 背着的时候贴在后背上：抬高一截、往后挪一点，自己看得见也挡视线
func _follow_carrier() -> void:
	if not is_instance_valid(carrier):
		return
	var c := carrier as Node3D
	if c == null:
		return
	# V-55 ｜ 车顶固定座：核心摆在车顶正中 —— 看得见 = 目标更大（S-42 的"险"）。
	# 之前走的是徒步分支（背后 0.55 m、高 1.35 m），对车来说会埋进车尾里。
	if carrier.is_in_group("vehicle"):
		var h := 1.3
		# carrier 是 Node，get() 返回 Variant——显式标注，警告即错误的项目里推不出来
		var d: Variant = carrier.get("def")
		if d is Dictionary:
			h = float((d as Dictionary).get("height", 1.3))
		if in_trunk:
			# BUG.44 ｜ 放进了后备箱：压到车尾货舱高度，不再顶在车顶上，
			# 但节点仍在 map_marker 组、全图广播与判胜链不变。
			global_position = c.global_position - c.global_basis.z * 0.75 \
				+ Vector3(0.0, h * 0.35, 0.0)
			return
		global_position = c.global_position + Vector3(0.0, h + 0.55, 0.0)
		return
	var back := -c.global_basis.z * 0.55
	global_position = c.global_position + Vector3(0.0, 1.35, 0.0) + back


func _carrier_dead() -> bool:
	return _attrs_dead(carrier)


## 这个"人"死了吗。只认 `get_attributes()` → `health_ratio()` 这一条读法，
## 拿不到就当他活着（不认识的替身不该被当成尸体）。
func _attrs_dead(who: Node) -> bool:
	if who == null or not who.has_method("get_attributes"):
		return false
	var attrs := who.call("get_attributes") as Node
	if attrs == null or not attrs.has_method("health_ratio"):
		return false
	return float(attrs.call("health_ratio")) <= 0.0


func _last_carrier_pos() -> Vector3:
	# 先认"还活着时最后待过的地方"，别在掉落这一帧去读（那时人可能已经被
	# 送回出生点了）
	if _carrier_seen:
		return _carrier_last_seen
	if carrier != null and is_instance_valid(carrier):
		var c := carrier as Node3D
		if c != null:
			return c.global_position
	return global_position


## 携带者此刻的位置（拿不到就退回核心自己脚下）
func _carrier_pos_now() -> Vector3:
	if carrier == null or not is_instance_valid(carrier):
		return global_position
	var c := carrier as Node3D
	return c.global_position if c != null else global_position


# ---------------------------------------------------------------- GM / 自检

## GM 用：把装置修回去（核心收回装置里）。自检清场也用它复位。
func gm_repair() -> void:
	# 核心收回装置 = 物品系统里那一格必须消失，否则会留下第二份。
	# 先清再复位 destroyed，保证定位器看到的是干净的 INSTALLED 态。
	CoreLocatorX.clear_all(get_tree())
	_unbind_carrier(carrier)
	carrier = null
	_carrier_seen = false
	destroyed = false
	if _health != null:
		_health.revive(1.0)
		hp = _health.current_health
	if _body != null:
		_body.scale = Vector3.ONE
	if _cage != null:
		_cage.visible = true
	if _bar != null:
		_bar.visible = true
		_refresh_bar()
	if _loose != null:
		_loose.visible = true
		_loose.position.y = 0.9
	_broadcast_hp()


## GM / 自检用：直接把核心丢回地上（不经过装置）
func gm_drop(at: Vector3) -> void:
	# 先结束装置态，再清旧位置并落一份：顺序反了定位器会同时看到
	# INSTALLED 与 WORLD，摘要读数自相矛盾。
	_apply_visual_destroyed()
	CoreLocatorX.force_drop(get_tree(), at)
	destroyed = true
	carrier = null
	in_trunk = false
	if _body != null:
		_body.scale = Vector3.ONE
	if _cage != null:
		_cage.visible = false
	if _bar != null:
		_bar.visible = false
	if _loose != null:
		_loose.visible = true
	global_position = at
	_broadcast_hp()


## GM 修 / 丢核心后立刻把新状态发给客户端，不用等 5 s 摘要
## （摘要只带 destroyed / 归属，不带血量）。
func _broadcast_hp() -> void:
	if not NetService.simulates(get_tree()):
		return
	var ns := NetService.of(get_tree())
	if ns != null:
		ns.broadcast_world_hp(self)


# ---------------------------------------------------------------- 外观（占位几何体）

## 装置态：一圈铁架子（_cage）围着一枚发光的核心（_loose）。
## 核心本体两态共用 —— 被拆之前它关在架子里，被拆之后架子塌了、它露出来。
func _build_mesh() -> void:
	_body = Node3D.new()
	_body.name = "Body"
	add_child(_body)
	var dark := _mat(Color(0.22, 0.22, 0.25))
	var rust := _mat(Color(0.55, 0.34, 0.16))
	# 底座
	_body.add_child(_box(Vector3(4.4, 0.4, 4.4), dark, Vector3(0.0, 0.2, 0.0)))
	_cage = Node3D.new()
	_cage.name = "Cage"
	_body.add_child(_cage)
	for i in 4:
		var a := float(i) / 4.0 * TAU + 0.4
		_cage.add_child(_box(Vector3(0.34, 3.4, 0.34), dark,
			Vector3(cos(a) * 1.7, 1.9, sin(a) * 1.7)))
	_cage.add_child(_box(Vector3(3.8, 0.3, 3.8), rust, Vector3(0.0, 3.7, 0.0)))
	_cage.add_child(_box(Vector3(3.8, 0.3, 3.8), rust, Vector3(0.0, 0.5, 0.0)))
	# 核心本体：发光的多面体，掉落 / 携带时它就是那个被抢的东西
	_loose = Node3D.new()
	_loose.name = "Core"
	_loose.position.y = 0.9
	_body.add_child(_loose)
	var sphere := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = CORE_SIZE * 0.5
	sm.height = CORE_SIZE
	sphere.mesh = sm
	sphere.material_override = _glow(Color(1.0, 0.80, 0.30))
	_loose.add_child(sphere)
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = CORE_SIZE * 0.78
	tm.outer_radius = CORE_SIZE * 0.92
	ring.mesh = tm
	ring.material_override = _glow(Color(1.0, 0.55, 0.18))
	_loose.add_child(ring)


## 命中体：子弹的射线只认 layer 8（bullet.gd 的 HIT_MASK）
func _build_hit_box() -> void:
	if has_node("HitBox"):
		return
	var box := StaticBody3D.new()
	box.name = "HitBox"
	box.collision_layer = HIT_LAYER
	box.collision_mask = 0
	var shape := CollisionShape3D.new()
	var cyl := CylinderShape3D.new()
	cyl.radius = BODY_RADIUS
	cyl.height = BODY_HEIGHT
	shape.shape = cyl
	shape.position = Vector3(0.0, BODY_HEIGHT * 0.5, 0.0)
	box.add_child(shape)
	add_child(box)


## 装置态血条常亮：1200 血的攻坚目标，得让所有人看得见还剩多少
func _build_bar() -> void:
	if has_node("HealthBar"):
		return
	_bar = RustHealthBar.new()
	_bar.name = "HealthBar"
	_bar.position = Vector3(0.0, BODY_HEIGHT + 0.6, 0.0)
	add_child(_bar)
	_bar.setup(4.0, true)
	_refresh_bar()


func _refresh_bar() -> void:
	if _bar != null:
		_bar.set_ratio(hp / maxf(max_hp, 1.0))


func _player() -> Node3D:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return null
	return tree.get_first_node_in_group("player") as Node3D


func _glow(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.emission_enabled = true
	m.emission = color
	m.emission_energy = 2.0
	return m


func _mat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.85
	m.metallic = 0.30
	return m


func _box(size: Vector3, mat: StandardMaterial3D, pos: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	mi.material_override = mat
	mi.position = pos
	return mi
