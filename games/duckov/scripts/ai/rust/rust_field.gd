class_name RustField
extends Node3D
## 锈潮布场（S1 分区 / S4 产线 / S7 能源区与主城）：往宿主节点下摆蜂群、
## 啃食者、屠夫、锈行者、残骸、资源区产出设备、能源区设施、主城防御设备，
## 并挂上补簇管线（RustSpawner）维持种群。只管"摆"，不管面板与热键 ——
## 那些属于 enemy_test 那层调试外壳。
##
## 为什么从 enemy_test.gd 里抽出来：main.tscn 是唯一能玩的场景，敌人不该只
## 活在测试场景里。现在 main.tscn 挂一个本脚本的节点（`RustField`）就自带敌人，
## enemy_test.tscn 退化成"主场景 + 状态面板 + 热键"的外壳：它把自己的 @export
## 参数写到这个节点上再 `rebuild()`，检查器调参的入口照旧。
##
## 挂在哪：宿主 = `get_parent()`（主场景根节点）。单位与设备一律挂到宿主下，
## 不挂在本节点下 —— 它们是独立实体，不该被本节点的变换带着走。
##
## 核心不归这里摆：main.gd 的 `_spawn_core()` 已经摆了一台 RustCore，这里只
## 通过 `core()` 去读它（enemy_test 时期两边各摆一台，是重复的）。

const SWARM_SCENE := preload("res://games/duckov/scenes/rust_swarm.tscn")
const GNAWER_SCENE := preload("res://games/duckov/scenes/rust_gnawer.tscn")
const BUTCHER_SCENE := preload("res://games/duckov/scenes/rust_butcher.tscn")
const HUSK_SCENE := preload("res://games/duckov/scenes/rust_husk.tscn")
const WRECK_SCENE := preload("res://games/duckov/scenes/rust_wreck.tscn")
## 资源区的产出设备（S4）。几台、摆哪儿由分区布局决定，所以在代码里摆。
const PRODUCER_SCENE := preload("res://games/duckov/scenes/rust_producer.tscn")
## 主城的防御设备（S7：炮塔 / 护盾发生器 / 电磁干扰器）。
## 三类防御设备共用「能源区供能」一个开关（策划案 §6）：能源区拆光 = 一整类敌人同时消失。
## BUG-114/115：正式对局下线时仍保留 preload 与下面 `_place_defense()` 整段生成链；
## 把 `RustDefs.DEFENSE_SPAWN_ENABLED` 改回 true 即可一键恢复。
const DEFENSE_SCENE := preload("res://games/duckov/scenes/rust_defense.tscn")
## 分区布局表（S1）。四层的圆心 / 半径 / 环带都在 .tres 里，挪布局不用改代码。
## 当前图是同心环那张（world）；换回老图就指回 rust_zones_level34.tres。
const ZONE_LAYOUT := "res://games/duckov/data/rust_zones_world.tres"

## BUG-248 模型资源门禁（降级为诊断）：模型是客户端美术资源，缺资源时
## `RustUnit.attach_resource()` 退回的是可见占位方块（不隐形），单位逻辑照常跑
## AI 与攻击，不会变成隐形攻击者。它只用来在渲染侧 push_warning 提示换皮失败，
## 绝不再作为服务器权威侧是否生成逻辑实体的前置 —— headless 服务器不渲染模型，
## 旧版在这里 fail-closed 曾导致整局零敌人。
## 路径清单与探测放在 rust_model_gate.gd（不 preload 场景），运行时与导出门禁共用。
const ModelGate := preload("res://games/duckov/scripts/ai/rust_model_gate.gd")

## 落点判定里"最多比地形高多少还算地面"。超过一层楼就当屋顶，退回地形高度。
const ROOF_GAP := 3.0
## 主城守军：隔几秒查一次，缺了就补（§7.1「主城守军只在主城」，不跟着资源区一起断）
const GARRISON_EVERY := 20.0
## 主场景的相机 / 碰撞烘焙要几帧才就绪，等它落定再摆单位，免得算错地面高度
const WAIT_FRAMES := 8
## 专用服务器等第一个客户端连进来最多等多少物理帧（60 Hz 下约 20 秒）。
## 等人的原因见 `_wait_avatar()`：摆场只要一个"人大概在哪儿"的基准。
const AVATAR_WAIT_FRAMES := 1200

## 关掉就整个不摆、也不补簇。主场景默认开；跑冒烟 / 探针想看干净的世界时关它。
@export var enabled := true
## 种群规模。默认就是"资源区"的量级（约束 D 的判定点）：
## 单人、无车、不交火应当能穿过去而不死。
@export var swarm_clusters := 2
@export var gnawers := 2
@export var butchers := 1
## 锈行者：全场唯一会朝活人走过来的那类（约束 B 的例外）。默认摆 2 只，
## 多了就不是"缠"是"围"，盖过它自己的设计意图。
@export var husks := 2
@export var wrecks := 3
## 分区半径（§5.4-1）：把车开出这个圈，屠夫就放弃
@export var zone_radius := 90.0
## 外圈撒点的半径区间。都放在 38 m 之外：步行噪音只有 20 m 半径，
## 站着不动几乎不产生震动，所以你不动它就不知道你在；一开枪全圈都听得到。
@export var ring_min := 40.0
@export var ring_max := 64.0
## 残骸摆在出生点附近：看得见啃食者过来吃，才试得出"抢回装备"那条线。
## 出生点在安全区时，落点会被推到圆环外 3 m —— 安全区里的货不许引来啃食者。
@export var wreck_min := 18.0
@export var wreck_max := 32.0
## 按分区摆单位：依次给 [蜂群簇…, 啃食者…, 屠夫…, 锈行者…] 派一个分区 id，
## 比单位数量少就循环用。留空 / 写错 = 这只单位不绑分区（退回旧行为：脚下外圈 + 自带圆）
@export var layout: Array[String] = ["resource", "energy", "city"]
@export var zone_layout := ZONE_LAYOUT

## 第一次布场做完了没有（外壳等它，再把自己的参数推上来重摆）
var built := false
## GM：清场后暂停补员，避免 `_spawner.tick` 又把单位补回来。
var gm_paused := false
var _host: Node3D = null
var _player: Node3D = null
var _level: Node = null
var _terrain: Node = null
var _units: Array = []
## 蜂群个体：它们是独立实体（各自碰撞 / 命中盒 / 血条 / 生死），所以面板逐只列
var _individuals: Array = []
## 资源区的产出设备（S4）：拆光了才会断供
var _producers: Array = []
## 能源区的能源设施（S7）：拆光 = 全场防御设备断电
var _energy: Array = []
## 主城的防御设备（S7）：炮塔 / 护盾 / 干扰器
var _defenses: Array = []
## 补簇管线（S4）。断供时 tick 直接 return，一只都不补。
var _spawner: RustSpawner = null
## 主城守军补簇节拍（§7.1：守军只守主城，不跟资源区一起断）
var _garrison_clock := 0.0
## 等第一个玩家替身的重试节拍（服务器先起好、玩家后连时用）
var _retry_clock := 0.0


func _ready() -> void:
	if not enabled:
		set_process(false)
		built = true
		return
	await _wait_world()
	# 锈潮的权威只有一份，在服务器 / 单机这一侧。纯客户端一只都不摆：
	# 摆了就是本进程自己生成一批怪，和服务器下发的那批各打各的。
	# 判定必须排在 `_wait_world()` 之后：联机服务是 `main.gd` 在 `_ready` 里
	# 挂上场的，而子节点比父节点先 ready，早问一句只能拿到"没有服务"。
	if not NetService.simulates(get_tree()):
		set_process(false)
		built = true
		return
	_resolve()
	if _player == null:
		# 专用服务器开局一个人都没有（替身要等客户端连上来才生），摆场基准得等。
		# 服务端改快之后，"等固定帧数"折成墙钟只有零点几秒，玩家根本来不及连；
		# 所以这里只做一次短等，等不到就交给 `_process` 继续等，别把整局敌人判死。
		await _wait_avatar()
		_resolve()
	if _player == null:
		print("[rust_field] 暂没有玩家替身，等人进场后再铺场")
		return
	rebuild()


## 等第一个替身上场（联机专用服务器）。单人工具场景里 `NetService` 是 null，
## 一次都不等，行为和改动前一致。
func _wait_avatar() -> void:
	var svc := NetService.of(get_tree())
	if svc == null or svc.avatar_count() > 0:
		return
	for _i in AVATAR_WAIT_FRAMES:
		await get_tree().physics_frame
		if svc.avatar_count() > 0:
			return


func _process(delta: float) -> void:
	# 服务器比第一个玩家先起好时 `_ready` 里等不到替身：这里每秒重试一次，
	# 有人进场就按他的位置铺场（铺完自动进入常规 tick）。
	if not built:
		_retry_clock += delta
		if _retry_clock >= 1.0:
			_retry_clock = 0.0
			_resolve()
			if _player != null:
				rebuild()
			else:
				var svc := NetService.of(get_tree())
				if svc != null and svc.avatar_count() > 0:
					_resolve()
					rebuild()
		return
	if gm_paused:
		return
	if _spawner == null:
		return
	_spawner.tick(delta)
	# 主城守军走自己的节拍（§7.1）：资源区断供只断野战，主城照旧有人守
	_garrison_clock += delta
	if _garrison_clock >= GARRISON_EVERY:
		_garrison_clock = 0.0
		_spawn_garrison()


## 清掉旧的，按当前参数重摆一次。外壳（enemy_test）改完 @export 后调它。
func rebuild() -> void:
	if not enabled:
		return
	# BUG-248：模型是客户端美术资源，绝不能当作服务器权威侧生成逻辑实体的前置。
	# 旧版在这里 fail-closed —— 导出 .pck 把 .fbx 换成 .fbx.remap，headless 服务器
	# 本就不渲染模型，却因 load() 拿不到源文件而 return + gm_paused=true，导致
	# _units 恒空、_broadcast_ai 空包、全场零敌人且整局不可恢复。
	# 现在资源检查只作诊断：有渲染的一侧缺资源仅 push_warning（占位方块可见、
	# 不隐形）；服务器 / headless 侧完全跳过检查。任何情况下都不再 return、
	# 不再设 gm_paused，始终按逻辑数据（ZoneMap / RustDefs / RaidZone）铺场。
	var svc := NetService.of(get_tree())
	var is_server := svc != null and svc.role == NetDefs.Role.SERVER
	var renders := DisplayServer.get_name() != "headless"
	if renders and not is_server:
		var missing := ModelGate.missing_models()
		if not missing.is_empty():
			push_warning("[rust_field] 模型资源缺失，退回可见占位方块：%s" % str(missing))
	if _player == null:
		_resolve()
	if _player == null:
		return
	ZoneMap.load_from(zone_layout)
	if ZoneMap.ids().is_empty():
		push_warning("[rust_field] 分区表 %s 没读进来，单位退回各带一个圆" % zone_layout)
	# 先摆设备再摆单位：啃食者的 depot 要指得到设备（§3.4）
	_setup_spawner()
	_place_all()
	built = true


## GM：清空场上锈潮并暂停补员（设施保留）。返回清掉的单位数。
func clear_all() -> int:
	gm_paused = true
	var n := 0
	for u in _units:
		if is_instance_valid(u):
			(u as Node).queue_free()
			n += 1
	_units.clear()
	_individuals.clear()
	if _spawner != null and is_instance_valid(_spawner):
		_spawner.clear_field()
	print("[rust-field] GM 清场 %d 只，已暂停补员" % n)
	return n


## GM：恢复补员并重新铺满一局。
func resume_all() -> void:
	gm_paused = false
	_resolve()
	if _player == null:
		built = false
		print("[rust-field] GM 恢复：等玩家进场后再铺场")
		return
	rebuild()
	print("[rust-field] GM 恢复并重铺")


## GM：修好所有产出 / 能源 / 防御设备。
func repair_all() -> int:
	var n := 0
	for group in [_producers, _energy, _defenses]:
		for d in group:
			if is_instance_valid(d) and (d as Node).has_method("gm_repair"):
				(d as Node).call("gm_repair")
				n += 1
	return n


# ---------------------------------------------------------------- 种群

## 清场 + 铺满一局。设备和单位都重来，等于新的一局。
func _place_all() -> void:
	for u in _units:
		if is_instance_valid(u):
			(u as Node).queue_free()
	_units.clear()
	_individuals.clear()
	# 补簇管线摆的簇不在 `_units` 里，不清就会越重摆越堆
	if _spawner != null and is_instance_valid(_spawner):
		_spawner.clear_field()
	_place_producers()
	_place_energy()
	_place_defense()
	# 清完场重铺开局那几簇
	if _spawner != null and is_instance_valid(_spawner):
		_spawner.seed_initial()
	_spawn_garrison()
	var base := _player.global_position
	var total := maxi(swarm_clusters + gnawers + butchers + husks, 1)
	var i := 0
	for _c in swarm_clusters:
		var zid := _zone_for(i)
		var cluster := _add(SWARM_SCENE.instantiate() as Swarm, _ring(base, i, total, zid),
			"Swarm", zid)
		if cluster is Swarm:
			_individuals.append_array((cluster as Swarm).units())
		i += 1
	for _g in gnawers:
		_add(GNAWER_SCENE.instantiate() as Gnawer, _ring(base, i, total, _zone_for(i)),
			"Gnawer", _zone_for(i))
		i += 1
	for _b in butchers:
		_add(BUTCHER_SCENE.instantiate() as Butcher, _ring(base, i, total, _zone_for(i)),
			"Butcher", _zone_for(i))
		i += 1
	for _h in husks:
		_add(HUSK_SCENE.instantiate() as Husk, _ring(base, i, total, _zone_for(i)),
			"Husk", _zone_for(i))
		i += 1
	for w in wrecks:
		var a := randf() * TAU
		var r := randf_range(wreck_min, wreck_max)
		var p := base + Vector3(cos(a) * r, 0.0, sin(a) * r)
		# 出生点就在蓝队安全区里：原来的 18~32 m 残骸全部落在区内，啃食者
		# 会为了拆它们走进基地。保留原有撒点，落点落区就推到边界外 3 m。
		p = RaidZone.keep_out(p, 0.0, 3.0)
		p.y = ground_height(p) + 0.05
		var wreck := WRECK_SCENE.instantiate() as RustWreck
		wreck.name = "RustWreck%d" % w
		_host.add_child(wreck)
		wreck.global_position = p
	print("[rust_field] 重摆：蜂群簇=%d 啃食者=%d 屠夫=%d 锈行者=%d 残骸=%d 分区=%.0f m" % [
		swarm_clusters, gnawers, butchers, husks, wrecks, zone_radius])
	print("[rust_field] 分区布局 %s：%s" % [zone_layout, zone_dump()])


func _add(unit: RustUnit, pos: Vector3, prefix: String, zid := "") -> RustUnit:
	if unit == null:
		return null
	_host.add_child(unit)
	unit.place_at(pos)
	# 绑了分区，圆心半径就去 ZoneMap 查表；没绑才用下面这个圆（zone_radius）
	unit.zone_id = zid
	unit.home_zone_radius = zone_radius
	unit.add_to_group("rust")
	unit.name = "%s%d" % [prefix, _units.size()]
	_units.append(unit)
	return unit


## layout 里第 i 只单位派到哪个分区。查不到就退回空（不绑分区）
func _zone_for(i: int) -> String:
	if layout.is_empty():
		return ""
	var id := layout[i % layout.size()].strip_edges()
	if id == "":
		return ""
	if ZoneMap.zone_of(id).is_empty():
		push_warning("[rust_field] layout 里的 %s 不在分区表里，这只单位不绑分区" % id)
		return ""
	return id


## 外圈撒点：均分角度 + 三档半径交错，避免几个单位挤在一起。
## 绑了分区就把"外圈"的原点挪到分区中心 —— 否则它一出生就在自己分区外，只会往回走。
## 同心环下"分区中心"就是主城，所以原点挪到**环带采样点**（`sample_point`），
## 抖动半径也压到 18 m —— 环带宽的地方也就 160 m，抖 64 m 会抖出自己那层。
func _ring(base: Vector3, i: int, total: int, zid := "") -> Vector3:
	var origin := base
	var rmin := ring_min
	var rmax := ring_max
	if zid != "":
		origin = ZoneMap.sample_point(zid)
		rmax = minf(rmax, 18.0)
		rmin = 0.0
	var a := float(i) / float(total) * TAU + 0.6
	var r := lerpf(rmin, rmax, float(i % 3) / 2.0)
	var p := origin + Vector3(cos(a) * r, 0.0, sin(a) * r)
	p = RaidZone.keep_out(p, 1.0)
	p.y = ground_height(p) + 0.15
	if zid != "":
		p = ZoneMap.clamp_into(zid, p)
		p = RaidZone.keep_out(p, 1.0)
		p.y = ground_height(p) + 0.15
	return p


## 按分区布局在资源区摆产出设备（§8：手工验收要连拆三台）。
## 台数读 producer.initial_producers；摆在资源区**环带**里，彼此拉开 12 m 以上
## —— NoiseBus 会合并 12 m 内的同类声源，挤一堆就试不出“拆设备很吵”了。
func _place_producers() -> void:
	_clear(_producers)
	if ZoneMap.zone_of("resource").is_empty():
		return
	var n := RustDefs.int_num("producer", "initial_producers", 3)
	var s := ZoneMap.sample_of("resource")
	var ax := ZoneMap.axes_of("resource")
	for i in n:
		var prod := PRODUCER_SCENE.instantiate() as RustProducer
		if prod == null:
			continue
		# zone_id 要在 add_child 之前写：_ready 里就会按它重算断供（否则算到空分区头上）
		prod.zone_id = "resource"
		prod.kind = "resource"
		prod.name = "Producer%d" % i
		_host.add_child(prod)
		var a := float(i) / float(maxi(n, 1)) * TAU + 0.4
		# 半径在环带里错开，三台不挤在一圈上
		var r := lerpf(s.x, s.y, 0.15 + 0.7 * float(i) / float(maxi(n - 1, 1)))
		# 椭圆：按归一化半径取点（t = r / 半长轴），"圆心 ± 半径"会把设备甩出资源区
		var at := ZoneMap.sample_at("resource", a, clampf(r / ax.x, 0.0, 1.0))
		at.y = ground_height(at)
		prod.global_position = at
		_producers.append(prod)
	print("[rust_field] 资源区摆了 %d 台产出设备，椭圆半轴 %.0f×%.0f m" % [
		_producers.size(), ax.x, ax.y])


## 能源区：摆 `initial_energy` 台能源设施（还是那台设备脚本，kind="energy"）。
## 拆光它们 = `ZoneMap.set_energy_cut("energy", true)` = 全场防御设备断电 ——
## 设定 §6.2-3「花两分钟拆能源区，主城攻坚难度断崖下降」的开关本体就在这几台上。
func _place_energy() -> void:
	_clear(_energy)
	if ZoneMap.zone_of("energy").is_empty():
		return
	var n := RustDefs.int_num("producer", "initial_energy", 2)
	var s := ZoneMap.sample_of("energy")
	var ax := ZoneMap.axes_of("energy")
	for i in n:
		var p := PRODUCER_SCENE.instantiate() as RustProducer
		if p == null:
			continue
		p.zone_id = "energy"
		p.kind = "energy"
		p.name = "EnergyFacility%d" % i
		_host.add_child(p)
		var a := float(i) / float(maxi(n, 1)) * TAU + 1.1
		var r := lerpf(s.x, s.y, 0.15 + 0.7 * float(i) / float(maxi(n - 1, 1)))
		var at := ZoneMap.sample_at("energy", a, clampf(r / ax.x, 0.0, 1.0))
		at.y = ground_height(at)
		p.global_position = at
		_energy.append(p)
	print("[rust_field] 能源区摆了 %d 台能源设施，椭圆半轴 %.0f×%.0f m" % [
		_energy.size(), ax.x, ax.y])


## 主城：炮塔 / 护盾 / 干扰器（策划案 §6）。台数读 defense 组。
## 炮塔**背对核心朝外**摆 —— 固定射界只有 `turret_arc` 度，朝外才挡得住
## 从资源区打进来的人；护盾贴着核心，于是「先拆护盾再拆核心」是自然顺序。
func _place_defense() -> void:
	_clear(_defenses)
	if not RustDefs.defense_spawn_enabled():
		print("[rust_field] 防御设备正式对局下线：炮塔/护盾/干扰器 0 台（代码资产保留）")
		return
	if ZoneMap.zone_of("city").is_empty():
		return
	var c := ZoneMap.center_of("city")
	# 落点锚在主城 anchor（= 圆心 C，核心也在那儿），半径按环带取：
	# 炮塔压在环带外沿朝外挡人，干扰器站中间，护盾贴核心
	var s := ZoneMap.sample_of("city")
	var ax := ZoneMap.axes_of("city")
	var plan := [
		["turret", RustDefs.int_num("defense", "initial_turrets", 0)],
		["shield", RustDefs.int_num("defense", "initial_shields", 0)],
		["jammer", RustDefs.int_num("defense", "initial_jammers", 0)],
	]
	var idx := 0
	for entry in plan:
		var e := entry as Array
		var kind := str(e[0])
		var n := int(e[1])
		for i in n:
			var d := DEFENSE_SCENE.instantiate() as RustDefense
			if d == null:
				continue
			d.zone_id = "city"
			d.kind = kind
			d.name = "%s%d" % [kind.capitalize(), i]
			var a := float(idx) / 3.0 * TAU + 0.7
			# 护盾得贴着核心摆：罩半径只有 shield_radius（34 m），摆在外圈就罩不到
			# 核心，「先拆护盾再拆核心」这条自然顺序不成立
			var rr := 18.0 if kind == "shield" else lerpf(s.x, s.y, 0.35 + 0.5 * float(i % 2))
			var at := ZoneMap.sample_at("city", a, clampf(rr / ax.x, 0.0, 1.0))
			at.y = ground_height(at)
			# 朝向：从核心指向炮塔 = 面朝城外
			d.base_yaw = rad_to_deg(atan2(at.x - c.x, at.z - c.z))
			_host.add_child(d)
			d.global_position = at
			_defenses.append(d)
			idx += 1
	print("[rust_field] 主城摆了 %d 台防御设备（椭圆半轴 %.0f×%.0f m）" % [
		_defenses.size(), ax.x, ax.y])


## 主城守军（§7.1）：复用补簇管线，但只在主城补，且**不受资源区断供影响** ——
## 拆资源区断的是野战供给，主城攻坚该面对的守卫一个不少。
func _spawn_garrison() -> void:
	if _spawner == null or not is_instance_valid(_spawner):
		return
	if ZoneMap.supply_cut("city"):
		return
	var want := RustDefs.int_num("core", "garrison", 2)
	var lack := maxi(want - _spawner.alive_count("city"), 0)
	for _i in lack:
		var u := _spawner.spawn_in("city", "swarm")
		if u != null:
			print("[rust_field] 主城补了一簇守军")


## 补簇管线（§7.3）。贴地高度注入本场景那套（地形高度 + 关卡顶往下的一条射线），
## 否则补出来的单位会掉在平地 0 高度上。
func _setup_spawner() -> void:
	if _spawner != null and is_instance_valid(_spawner):
		return
	_spawner = RustSpawner.new()
	_spawner.name = "RustSpawner"
	_spawner.ground_height = ground_height
	_host.add_child(_spawner)


## 清一批节点（重摆用）
func _clear(list: Array) -> void:
	for x in list:
		if is_instance_valid(x):
			(x as Node).queue_free()
	list.clear()


# ---------------------------------------------------------------- 宿主 / 落点

## 等主场景的相机与碰撞烘焙落定。本节点是主场景的子节点，`_ready()` 比宿主早，
## 所以只能靠等帧数，不能指望宿主已经就绪。
func _wait_world() -> void:
	for _i in WAIT_FRAMES:
		await get_tree().physics_frame


## 认宿主以及摆场要用到的那几个节点。宿主 = 父节点（main.tscn 的根节点）。
func _resolve() -> void:
	if _host == null:
		_host = (get_parent() as Node3D) if get_parent() is Node3D else self
	if _host == null:
		return
	# 联机下没有固定的 "Player" 节点了：人是一个个替身，找离场中心最近的那个。
	# 没有联机服务时（工具场景 / 自检）退回 `player` 组，行为和改动前一致。
	_player = NetService.nearest_player(get_tree(), _host.global_position)
	# 专用服务器没有"本机那个人"，但场还是得摆：随便挑一个替身当摆位基准，
	# 布场要的只是"人大概会在哪儿"，不是精确地追谁。
	if _player == null:
		var all := NetService.players(get_tree())
		if not all.is_empty():
			_player = all[0] as Node3D
	_level = _host.get_node_or_null("LevelCollision")
	_terrain = _host.get_node_or_null("Terrain")


func ground_height(xz: Vector3) -> float:
	var top := float(_level.get("level_max_y")) if _level != null else 100.0
	var bottom := float(_level.get("level_min_y")) if _level != null else -100.0
	var ty := top
	if _terrain != null:
		ty = float(_terrain.call("height_at", xz.x, xz.z))
	# 离屏视口（出图工具 / 还没入树）拿不到 world，直接按地形高度收工，别刷 null 报错
	var world := _host.get_world_3d()
	if world == null:
		return ty
	var space := world.direct_space_state
	if space == null:
		return ty
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(xz.x, top + 12.0, xz.z), Vector3(xz.x, bottom - 12.0, xz.z), 1)
	q.collide_with_bodies = true
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return ty
	# 从关卡最高处往下打的第一条命中可能是屋顶：比地形低、或高出一层楼以上，都按地形算
	var hy := float((hit["position"] as Vector3).y)
	return ty if (hy < ty or hy > ty + ROOF_GAP) else hy


# ---------------------------------------------------------------- 读数 / 调试入口

## BUG-248R：开局布场与补员/主城守军必须使用同一份完整名册。
## swarm_city6 等补簇只登记在 RustSpawner._tracked；漏掉它们会只收伤害、看不到实体。
func units() -> Array:
	var out: Array = []
	var candidates := _units.duplicate()
	if _spawner != null and is_instance_valid(_spawner):
		candidates.append_array(_spawner.get("_tracked") as Array)
	for u in candidates:
		if is_instance_valid(u) and not (u as Node).is_queued_for_deletion() \
				and not out.has(u):
			out.append(u)
	return out


func individuals() -> Array:
	var out: Array = []
	for u in units():
		if (u as Node).has_method("units"):
			out.append_array((u as Node).call("units") as Array)
	return out


func producers() -> Array:
	return _producers.duplicate()


func energy() -> Array:
	return _energy.duplicate()


func defenses() -> Array:
	return _defenses.duplicate()


func spawner() -> RustSpawner:
	return _spawner


## 主城核心。它归 main.gd 的 `_spawn_core()` 摆，这里只读不摆。
func core() -> RustCore:
	if _host == null:
		return null
	return _host.get_node_or_null("RustCore") as RustCore


## 一行分区摘要：id[层名] 环带 离玩家
func zone_dump() -> String:
	if _player == null:
		return "（空）"
	var parts := PackedStringArray()
	for z in ZoneMap.all():
		var zid := str(z.get("id", ""))
		var c := ZoneMap.center_of(zid)
		var axd := ZoneMap.axes_of(zid)
		parts.append("%s[%s] 椭圆 %.0f×%.0f m 离你 %.0f m" % [
			zid, ZoneMap.layer_name(int(z.get("layer", -1))),
			axd.x, axd.y,
			Vector2(c.x - _player.global_position.x, c.z - _player.global_position.z).length()])
	return "；".join(parts) if not parts.is_empty() else "（空）"


## GM 修一台被拆的产出设备（§8）。只修一台：断供判定是“一台不剩”，
## 修回一台就解除，所以按一次就够看到蜂群回来。
func repair_producer_one() -> void:
	for p in _producers:
		if is_instance_valid(p) and (p as RustProducer).destroyed:
			(p as RustProducer).gm_repair()
			print("[rust_field] GM 修好 %s，断供=%s" % [
				(p as Node).name, ZoneMap.supply_cut("resource")])
			return
	print("[rust_field] 没有待修的设备")


## S7：修一台能源设施 —— 防御设备立刻重新上电（§8 的一来一回）
func repair_energy_one() -> void:
	for p in _energy:
		if is_instance_valid(p) and (p as RustProducer).destroyed:
			(p as RustProducer).gm_repair()
			print("[rust_field] 修好 %s，断电=%s" % [
				(p as Node).name, ZoneMap.energy_cut("energy")])
			return
	print("[rust_field] 没有待修的能源设施")


func repair_defense_one() -> void:
	for d in _defenses:
		if is_instance_valid(d) and (d as RustDefense).destroyed:
			(d as RustDefense).gm_repair()
			print("[rust_field] 修好 %s" % (d as Node).name)
			return
	print("[rust_field] 没有待修的防御设备")


func repair_core() -> void:
	var c := core()
	if c == null or not is_instance_valid(c):
		print("[rust_field] 场上没有核心")
		return
	c.gm_repair()
	print("[rust_field] 核心收回装置")
