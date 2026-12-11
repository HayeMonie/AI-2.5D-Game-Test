class_name RustProducer
extends Node3D
## 产出设备（S4 / 设定 §6.2 · 策划案 §7）：推进链上第一个"拆掉有后果"的东西。
##
##   资源区  →  能源区  →  主城
##   产出    产出设备    防御能源    核心 + 产兵
##
## 它**不继承** `Shootable` —— 那个脚本依赖 `$Duck` / `$Body` / `$Head` 三个具名子节点
## （shootable.gd:38-40），设备没有"头"。走组合：自己搭一份 `CharacterStats` +
## `HealthComponent`，于是子弹打设备和打玩家走的是同一条结算链（暴击 / 护甲 / 元素）。
##
## 被拆光之后唯一的表现是 `ZoneMap.supply_cut(zone_id) == true` → 补簇停止（§3.2）。
## 这是"断供"唯一可感知的形式：打死的怪不再回来。本步**不显示"已断供"的横幅**。
##
## 几何体在代码里拼（照 `rust_wreck._build_mesh()` 的路子），不预置 .tscn 资源 ——
## 数量与位置由分区布局决定，摆出来比配出来快（§3.1）。

## 分组名。数值都从 `RustDefs.num(GROUP, ...)` 读（基线 + rust.tres 覆盖层）
const GROUP := "producer"
## 命中体碰撞层。子弹的射线只认 1|8（bullet.gd 的 HIT_MASK）
const HIT_LAYER := 8
## 模型高度与半径（米）。命中盒跟着模型走，别让"打中间穿过去"
const BODY_HEIGHT := 3.2
const BODY_RADIUS := 1.7

## 设备被拆。参数是它所属分区与类型（资源 / 能源），战地分（S7）将来接这个信号
signal producer_destroyed(zone_id: String, kind: String)

@export var zone_id := ""
## "resource" | "energy"。决定血量读 `hp_resource` 还是 `hp_energy`
@export var kind := "resource"
## 0 = 按 `kind` 去 producer 组读（`hp_resource` / `hp_energy`）。
## 想让某一台特别耐打就在检查器里直接填，填了就不读配表。
@export var max_hp := 0.0

var hp := 0.0
var destroyed := false
## 啃食者卸到这台设备上的次数（§3.4 闭环：它把拆下来的东西送回产线）
var delivered := 0
var _dismantle_progress := 0.0
var _body: Node3D = null
var _bar: RustHealthBar = null
var _stats: CharacterStats = null
var _health: HealthComponent = null


func _ready() -> void:
	if max_hp <= 0.0:
		max_hp = RustDefs.num(GROUP, "hp_" + kind, 300.0)
	_stats = CharacterStats.new()
	_stats.set_base(CharacterStats.K_MAX_HEALTH, max_hp)
	_health = HealthComponent.new()
	_health.name = "Health"
	_health.stats = _stats
	add_child(_health)
	_health.died.connect(_on_died)
	hp = _health.current_health if _health.current_health > 0.0 else max_hp
	add_to_group("producer")
	# NET-25：能源 / 资源设施属于"世界目标"，血量与拆毁状态由服务器单独同步。
	add_to_group("world_hp")
	add_to_group("map_marker")
	_build_mesh()
	_build_hit_box()
	_build_bar()
	# 摆进来 / 修回来都要重算一次：断供判定是"这一层曾有设备且现在一台不剩"
	_recompute_cut()


# ---------------------------------------------------------------- 挨打 / 被拆

## 受伤。护甲 / 暴击 / 元素抗性全在 `HealthComponent.hurt()` 里算完，这里只负责表现。
## 返回 true 表示真的吃到了伤害（bullet.gd 认 `hurt` 这个方法名）。
func hurt(info: DamageInfo) -> bool:
	if destroyed or _health == null or info == null:
		return false
	if not _health.hurt(info):
		return false
	hp = _health.current_health
	_refresh_bar()
	CombatFX.damage_number(global_position + Vector3(0.0, BODY_HEIGHT * 0.7, 0.0),
		info.final_damage, info.crit > 0, false)
	Sfx.play_impact()
	_noise()
	return true


## 工程域的快速拆解法（非摧毁）将来改写这里 —— 今天它只是个进度读数，
## 由啃食者的 `_st_dismantle` 每帧回写（gnawer.gd）。
func dismantle_progress() -> float:
	return _dismantle_progress


func set_dismantle_progress(v: float) -> void:
	_dismantle_progress = clampf(v, 0.0, 1.0)


## 啃食者把货卸在这儿（§3.4）：产线造出新的自己，这条闭环第一次在画面上成立。
func deliver(count := 1) -> void:
	if count <= 0:
		return
	delivered += count
	CombatFX.feathers(global_position + Vector3(0.0, BODY_HEIGHT * 0.6, 0.0),
		Vector3.UP, Color(0.55, 0.72, 0.35), 6)


## GM / 自检用：把这台设备修回来。修回一台，断供就解除（§8 手工验收的一来一回）。
func gm_repair() -> void:
	if not destroyed and hp >= max_hp:
		return
	if not destroyed and _health != null:
		_health.add_health(max_hp)
		hp = _health.current_health
		_refresh_bar()
		return
	destroyed = false
	_dismantle_progress = 0.0
	if _health != null:
		_health.revive(1.0)
		hp = _health.current_health
	_refresh_bar()
	if _body != null:
		_body.scale = Vector3.ONE
	if _bar != null:
		_bar.visible = true
	_recompute_cut()


func _on_died(_info: DamageInfo) -> void:
	_destroy()


func _destroy() -> void:
	if destroyed:
		return
	_apply_visual_destroyed()
	_noise()
	CombatFX.feathers(global_position + Vector3(0.0, BODY_HEIGHT * 0.5, 0.0),
		Vector3.UP, Color(0.72, 0.42, 0.16), 14)
	producer_destroyed.emit(zone_id, kind)
	# §9.2：拆掉一台资源区产出设备 = 这局"做事"的一分 + 世界推进的一步。
	# 够 `per_step` 台之后该图锈潮密度永久下降，权限层解锁 —— 一个动作三条回报。
	EconomyService.on_device_destroyed(kind)
	_recompute_cut()


# ---------------------------------------------------------------- 联机血量（NET-25）

func net_hp_state() -> Dictionary:
	return {"hp": hp, "max_hp": max_hp, "destroyed": destroyed}


## 客户端应用权威血量 / 拆毁状态。不跑断供判定与战地分记账 ——
## 那些是权威侧的活；这里只把外观和血条对齐。
func net_apply_hp(new_hp: float, new_max: float, is_destroyed: bool) -> void:
	if NetService.simulates(get_tree()):
		return
	if new_max > 0.0:
		max_hp = new_max
	hp = clampf(new_hp, 0.0, maxf(max_hp, 1.0))
	if is_destroyed and not destroyed:
		_apply_visual_destroyed()
	elif not is_destroyed and destroyed:
		destroyed = false
		if _body != null:
			_body.scale = Vector3.ONE
		if _bar != null:
			_bar.visible = true
	_refresh_bar()
	# 断供是"这一层曾经有设备且一台不剩"：客户端也要让护盾 / 炮塔跟着断电，
	# 否则拆光后客户端还看得到护盾罩。只读本地生产设施，不落任何账。
	_recompute_cut()


## 塌成一堆废铁，但不 `queue_free`：断供判定要数"这一层曾经有过几台"。
## **没有**信号 / 记账副作用，客户端也能安全调用。
func _apply_visual_destroyed() -> void:
	destroyed = true
	hp = 0.0
	set_dismantle_progress(1.0)
	if _body != null:
		_body.scale = Vector3(1.12, 0.28, 1.12)
	if _bar != null:
		_bar.visible = false


## 干活必然招怪（§6）：拆设备 / 挨打每次都发 `dismantle`。
## `dismantle_noise` 是**倍率**，叠在 `NOISE.dismantle`（shake 15 / heat 6 / 180 m）上。
func _noise() -> void:
	NoiseBus.emit("dismantle", global_position, name,
		RustDefs.num(GROUP, "dismantle_noise", 15.0))


# ---------------------------------------------------------------- 断供判定

## 断供 = **这一层曾经有过设备，且现在一台都不剩**（§6.2）。
## 从来没有设备的分区（比如资源区）恒 false —— 否则开局就是断供。
## 设备销毁 / 修好时各调一次；节点出树时也要调（那时它会自然变成"没有设备"）。
func _recompute_cut() -> void:
	_recompute_cut_of(zone_id)


static func _recompute_cut_of(zone_id: String) -> void:
	if zone_id == "":
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	var had := false
	var live := 0
	for n in tree.get_nodes_in_group("producer"):
		var p := n as RustProducer
		if p == null or p.zone_id != zone_id:
			continue
		had = true
		if not p.destroyed:
			live += 1
	if zone_id == "resource":
		ZoneMap.set_supply_cut(zone_id, had and live == 0)
	else:
		ZoneMap.set_energy_cut(zone_id, had and live == 0)


## 本分区里离 `from` 最近的一台**还没被拆**的设备。没有就 null（调用方退回分区中心）。
## zone_id 为空 = 这只啃食者没绑分区，退回旧行为（§4.4 兼容线）。
static func nearest(zone_id: String, from: Vector3) -> RustProducer:
	if zone_id == "":
		return null
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return null
	var best: RustProducer = null
	var bd := INF
	for n in tree.get_nodes_in_group("producer"):
		var p := n as RustProducer
		if p == null or p.destroyed or p.zone_id != zone_id:
			continue
		var d := Vector2(p.global_position.x - from.x, p.global_position.z - from.z).length()
		if d < bd:
			bd = d
			best = p
	return best


## 面板 / 自检用：本分区还剩几台没被拆
static func alive_in(zone_id: String) -> int:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return 0
	var n := 0
	for x in tree.get_nodes_in_group("producer"):
		var p := x as RustProducer
		if p != null and p.zone_id == zone_id and not p.destroyed:
			n += 1
	return n


func _exit_tree() -> void:
	_recompute_cut_of(zone_id)


# ---------------------------------------------------------------- 外观（占位几何体）

## 一台自组装产线：底座 + 机体 + 两根排气管 + 一枚会呼吸的指示灯。
## 全是代码拼的，等美术资源进来直接换 `attach_model` 那套。
func _build_mesh() -> void:
	_body = Node3D.new()
	_body.name = "Body"
	add_child(_body)
	var dark := _mat(Color(0.26, 0.25, 0.24))
	var rust := _mat(Color(0.52, 0.30, 0.16))
	var hot := _mat(Color(0.85, 0.42, 0.12))
	# 底座：比机体宽一圈，视觉上"钉在地上"
	_body.add_child(_box(Vector3(3.6, 0.35, 2.8), dark, Vector3(0.0, 0.17, 0.0)))
	# 机体：装配工位
	_body.add_child(_box(Vector3(3.0, 1.5, 2.2), dark, Vector3(0.0, 1.10, 0.0)))
	# 上盖 + 传送带口
	_body.add_child(_box(Vector3(2.6, 0.45, 1.8), rust, Vector3(0.0, 2.05, 0.0)))
	_body.add_child(_box(Vector3(1.2, 0.20, 2.6), rust, Vector3(0.0, 1.55, 0.0)))
	# 两根排气管
	for sx in [-1.0, 1.0]:
		_body.add_child(_box(Vector3(0.34, 1.30, 0.34), rust,
			Vector3(sx * 1.05, 2.75, -0.75)))
	# 指示灯：锈潮靠震动和热源定位，这盏灯只是给玩家一个"它在干活"的读数
	_body.add_child(_box(Vector3(0.26, 0.26, 0.26), hot, Vector3(0.0, 2.42, 1.05)))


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


## 血条**常亮**：全场就那么几台设备，值得一直看得见还剩多少（§8 拆三台要能数着拆）
func _build_bar() -> void:
	if has_node("HealthBar"):
		return
	_bar = RustHealthBar.new()
	_bar.name = "HealthBar"
	_bar.position = Vector3(0.0, BODY_HEIGHT + 0.5, 0.0)
	add_child(_bar)
	_bar.setup(3.0, true)
	_refresh_bar()


func _refresh_bar() -> void:
	if _bar != null:
		_bar.set_ratio(hp / maxf(max_hp, 1.0))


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
