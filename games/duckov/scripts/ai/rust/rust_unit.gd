class_name RustUnit
extends CharacterBody3D
## 锈潮单位基类：分区绑定 + POI 感知 + 地面移动 + 通用血条。
##
## 三类单位共用这里的两件事：
##   1) 感知：不读视野，只读 NoiseBus 派发回来的 POI（约束 C：锈潮是瞎的）；
##   2) 移动：CharacterBody3D + 重力，靠 move_and_slide 贴地。AID.1 起 `_move_to` 走导航网
##      （NavService 挂了且脚下的块已挂载时），否则退回老的直线移动 —— 测试场景不挂
##      NavService，行为与之前逐帧一致。
##
## AID.2：`vision_preset` 非空时额外接通 AiPerception 的视觉（读 enemies.json 那一档），
## 看见的目标当成一个满置信度的 POI 交给子类原有的决策脑。默认空 = 保持"锈潮是瞎的"。
##
## 安全区（S-37）：所有锈潮单位都是敌方 AI，生成 / 传送 / 寻路 / 扑击后统一走
## `RaidZone.keep_out()`，圆心始终在安全区圆外；感知层同时丢弃区内的声音与目标。
##
## 各自的决策脑与状态机在子类里。文档 §11.3 的 LOD（远处只维护位置）暂未实现——
## 当前规模（≤ 12 簇蜂群 / 6 啃食者 / 4 屠夫）还不需要。

const NavDefs := preload("res://games/duckov/scripts/nav/nav_defs.gd")
const NavAgent := preload("res://games/duckov/scripts/nav/nav_agent.gd")
const NavServiceScript := preload("res://games/duckov/scripts/nav/nav_service.gd")
const AiWorld := preload("res://games/duckov/scripts/ai/ai_world.gd")
const AiPerception := preload("res://games/duckov/scripts/ai/ai_perception.gd")
const EnemyDefs := preload("res://games/duckov/scripts/ai/enemy_defs.gd")
const BattleTestRulesScript := preload("res://games/duckov/scripts/battle_test_rules.gd")

const GRAVITY := 24.0
const TURN_RATE := deg_to_rad(360.0)
## 卡住多久就放弃当前目标点
const STUCK_TIME := 1.6
## LOD（§11.3）：离玩家多远开始"只留位置"，以及多久复检一次距离（每帧重算不值）
const LOD_DIST := 160.0
const LOD_INTERVAL := 0.25
## 美术模型目录。`-bone` 是带骨骼的那一份（不带后缀的是同模型的静态版，别用混了）
const MODEL_DIR := "res://assets/fbx/"
const MODEL_SUFFIX := "-bone"

signal died(unit: RustUnit)

## 分区半径：单位绑定自己的 home 分区，越界即放弃（§5.4-1）
@export var home_zone_radius := 70.0
## 分区 id（`ZoneMap` 的键：resource / energy / city；三层之外是野外 WILD，不派给单位）。
## **空 = 退回旧行为**（自己带 `home` + `home_zone_radius` 那个圆）——
## `tools/rust_test.gd` 里那 36 项走的就是这条路，S1 不许把它们改红。
@export var zone_id := ""
## 感知上限：再响的声音超过这个距离也听不见
@export var perception_range := 400.0
## 是否把 POI 限制在自己分区内（屠夫 = true）
@export var zone_bound := false
@export var max_hp := 100.0
@export var weak_point_mult := 1.0
## AID.2：接视觉用的 enemies.json 预设名（空 = 瞎，约束 C）
@export var vision_preset := ""

var home := Vector3.ZERO
var weights := Vector3.ZERO
var hp := 100.0
var alive := true
## 客户端上由服务器下发位姿的"影子"。影子不跑决策、不跑移动、不挨本地伤害判定 ——
## 锈潮的权威只在一处（服务器），客户端照着 15 Hz 的包摆一遍就够看。
var net_puppet := false
## 影子单位的表现层插值状态（客户端）：目标位姿 + 由相邻两包测出的速度。
var _net_target_pos := Vector3.ZERO
var _net_last_pos := Vector3.ZERO
var _net_target_yaw := 0.0
var _net_vel := Vector3.ZERO
var _net_stamp_ms := 0
var _net_has_target := false
## 远处休眠了吗（§11.3 LOD）。补簇管线能把场上堆到几十簇，一簇蜂群是 8~12 个
## 各自跑物理的实体，全量模拟撑不住。休眠时子类不跑移动也不跑决策，只留在原地，
## 等玩家靠近再醒 —— 个体醒来按 SNAP_DIST 直接落位，不会出现"横穿地图爬过来"。
var dormant := false
var _lod_left := 0.0

var _poi: Dictionary = {}
var _poi_score := 0.0
var _stuck := 0.0
var _prev_pos := Vector3.ZERO
var _hit_box: StaticBody3D = null
var _bar: RustHealthBar = null
## 姿态驱动（程序化动画）。模型挂上来才有值；没有动画片段之前靠它摆四肢。
var _pose: RustPose = null
## AID.1 寻路跟随器（第一次 _move_to 时按命中半径挑尺寸建）
var _nav: NavAgent = null
var _vision: AiPerception = null


func _ready() -> void:
	hp = max_hp
	# 安全区是硬禁区：场景里预置 / 外部直接摆到区内的单位，在第一次进场时
	# 就先推回边界外。`place_at()` 会再按实际落点更新一次 home。
	var safe_pos := RaidZone.keep_out(global_position, hit_radius())
	if safe_pos.distance_squared_to(global_position) > 0.000001:
		global_position = safe_pos
	home = global_position
	_prev_pos = global_position
	collision_layer = 16
	collision_mask = 1 | 2
	motion_mode = CharacterBody3D.MOTION_MODE_GROUNDED
	floor_max_angle = deg_to_rad(50.0)
	floor_snap_length = 0.12
	# 阵营（S-35）：锈潮对**双方**敌对，同阵营不打。伤害豁免在
	# `health_component.hurt()` 里查，这里只负责报身份。
	FactionDefs.assign(self, FactionDefs.RUST)
	# 击杀统计靠这个组扫（S-05）：RaidService 给新进组的单位挂 `died` 信号，
	# 少加这一行，一局的击杀数就永远是 0。
	add_to_group("rust_unit")
	add_to_group("nav_debug_agent")
	_build_hit_box()
	_build_body_shape()
	_build_bar()
	var w := AiWorld.of()
	if w != null:
		w.call("register", self)
		tree_exiting.connect(func() -> void:
			if is_instance_valid(w):
				w.call("unregister", self))
	if vision_preset != "":
		_vision = AiPerception.new(EnemyDefs.preset(vision_preset), self)


## 头顶血条（挨打才亮）。宽度跟着命中体的胖瘦走，别让 0.4 m 宽的虫挂一条 2 m 的血条。
## 蜂群的簇脑没有实体，在 swarm.gd 里把这里盖掉。
func _build_bar() -> void:
	if has_node("HealthBar"):
		return
	_bar = RustHealthBar.new()
	_bar.name = "HealthBar"
	_bar.position = Vector3(0.0, hit_height() + 0.34, 0.0)
	add_child(_bar)
	# 受伤才亮：满血的怪不该顶着一条血条晃，挨了打再给反馈
	_bar.setup(maxf(hit_radius() * 2.6, 0.7), false)
	_refresh_bar()


func _refresh_bar() -> void:
	if _bar != null:
		_bar.set_ratio(hp / maxf(max_hp, 1.0))


# ---------------------------------------------------------------- 联机

func health_ratio() -> float:
	return clampf(hp / maxf(max_hp, 1.0), 0.0, 1.0)


## 客户端落权威位姿 / 血量。影子不自己解算移动，直接写 ——
## 包间隔之间由 `_process` 按测得速度推进并平滑收敛：20 Hz 的包在 60 FPS
## 下如果直接写坐标，会看到一格一跳的"PPT 移动"，这也是联机延迟感的一部分。
## 只做表现层平滑，不改任何权威判定（命中体跟着节点走）。
func net_apply(pos: Vector3, yaw: float, ratio: float) -> void:
	var safe := RaidZone.keep_out(pos, hit_radius())
	var now := Time.get_ticks_msec()
	if _net_stamp_ms > 0 and now > _net_stamp_ms:
		var dt := float(now - _net_stamp_ms) / 1000.0
		_net_vel = (safe - _net_last_pos) / maxf(dt, 0.001)
		_net_vel.y = 0.0
		if _net_vel.length() > 30.0:
			_net_vel = Vector3.ZERO  # 瞬移 / 刚进视野：别按这个速度外推
	if not _net_has_target or global_position.distance_to(safe) > 4.0:
		global_position = safe
	_net_last_pos = safe
	_net_stamp_ms = now
	_net_target_pos = safe
	_net_target_yaw = yaw
	_net_has_target = true
	set_process(true)
	hp = clampf(ratio, 0.0, 1.0) * max_hp
	_refresh_bar()
	# 影子不跑任何会改世界 / 改统计的事：不掉战利品、不发 `died`
	set_physics_process(false)
	if hp <= 0.0 and alive:
		alive = false
		velocity = Vector3.ZERO
		if _pose != null:
			_pose.play_death()
		CombatFX.feathers(global_position + Vector3(0.0, hit_height() * 0.5, 0.0),
			Vector3.UP, Color(0.62, 0.34, 0.18), 10)


## 影子单位的表现层插值：先按测得速度推进目标，再快速收敛过去。
## 收敛率取 18/s（时间常数约 55 ms），比包间隔短，既平滑又不积累延迟。
func _process(delta: float) -> void:
	if not net_puppet or not _net_has_target:
		return
	# 只短时外推且不改原始快照；丢包/编译卡帧不能把敌人推到地图外。
	var age := clampf(float(Time.get_ticks_msec() - _net_stamp_ms) / 1000.0, 0.0, 0.12)
	var want := _net_target_pos + _net_vel * age
	var prev := global_position
	global_position = global_position.lerp(want, clampf(delta * 18.0, 0.0, 1.0))
	velocity = (global_position - prev) / maxf(delta, 0.001)
	rotation.y = lerp_angle(rotation.y, _net_target_yaw, clampf(delta * 14.0, 0.0, 1.0))


## 子弹的射线只认 1|8 两层（bullet.gd 的 HIT_MASK），所以要单独给它一个命中体；
## 自身的胶囊走 16 层，只用来跟地形和玩家碰撞，不挡子弹。
func _build_hit_box() -> void:
	if has_node("HitBox"):
		return
	_hit_box = StaticBody3D.new()
	_hit_box.name = "HitBox"
	_hit_box.collision_layer = 8
	_hit_box.collision_mask = 0
	var shape := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = hit_radius()
	cap.height = hit_height()
	shape.shape = cap
	shape.position = Vector3(0.0, hit_height() * 0.5, 0.0)
	_hit_box.add_child(shape)
	add_child(_hit_box)


## 自身也要有一个形状，否则 move_and_slide 没有碰撞体、角色会直接穿过地面。
## 只走 16 层：子弹的掩码是 1|8，打不到它，命中判定全交给上面的 HitBox。
func _build_body_shape() -> void:
	if has_node("BodyShape"):
		return
	var shape := CollisionShape3D.new()
	shape.name = "BodyShape"
	var cap := CapsuleShape3D.new()
	cap.radius = hit_radius()
	cap.height = hit_height()
	shape.shape = cap
	shape.position = Vector3(0.0, hit_height() * 0.5, 0.0)
	add_child(shape)


func hit_radius() -> float:
	return 0.4


## 摆放：加到场景树之后再调这个，同时把 home 分区中心钉在这里。
## （直接改 global_position 不会更新 _ready 里记的 home，越界判定就会算错。）
func place_at(pos: Vector3) -> void:
	global_position = RaidZone.keep_out(pos, hit_radius())
	home = global_position


func hit_height() -> float:
	return 1.4


# ---------------------------------------------------------------- 分区（S1）

## 本分区那条记录。没有 zone_id / 表里查不到就是空字典 —— 调用方据此退回旧行为。
func zone() -> Dictionary:
	return ZoneMap.zone_of(zone_id) if zone_id != "" else {}


## 圆心：有分区就查表（**不是落点**），没有才用 `home`
func zone_center() -> Vector3:
	var z := zone()
	return ZoneMap.center_of(zone_id) if not z.is_empty() else home


## 半径：有分区就查表，没有才用自己带的那个圆
func zone_radius() -> float:
	var z := zone()
	return float(z.get("radius", home_zone_radius)) if not z.is_empty() else home_zone_radius


## 层号（`ZoneMap.Layer`）。不在任何分区是 -1
func zone_layer() -> int:
	var z := zone()
	return int(z.get("layer", -1)) if not z.is_empty() else -1


## 中文层名，给面板用。没分区给 "-"
func zone_label() -> String:
	return ZoneMap.layer_name(zone_layer())


# ---------------------------------------------------------------- 美术模型

## 把模型挂到自己的 `ModelPivot` 下：按 `target_height` 缩放、脚底贴地、
## 左右前后居中，并把模型正面转到本单位的 +Z（`_face_dir()` 认定的前方）。
##
## `resource_path` 给的是完整资源路径（A 阶段用 SC2 导出的 glTF 剪影），
## 给了就直接用它；留空才退回老规则 `MODEL_DIR + model_name + MODEL_SUFFIX + ".fbx"`。
##
## 载不进来返回 null —— 调用方退回占位几何体，缺资源不该让单位直接消失在场里。
func attach_model(model_name: String, target_height := 0.0, resource_path := "") -> Node3D:
	var h := target_height if target_height > 0.0 else hit_height()
	var pivot := RustUnit.attach_model_to(self, model_name, h, resource_path)
	_pose = RustUnit.install_pose(self, pivot)
	return pivot


## 同上，但挂在任意宿主上（蜂群个体不是 RustUnit，也用这一份）。
##
## `resource_path` 留空时按顺序试两处：先是 `Sc2Silhouette` 的剪影表（A 阶段
## 用 SC2 导出的 glTF），表里有就用它；否则退回 fbx 规则。
## `yaw` 传 NAN 表示"按资源自己决定"：fbx 补 -90°，SC2 剪影按模型查表。
static func attach_model_to(host: Node3D, model_name: String, target_height: float,
		resource_path := "", yaw := NAN) -> Node3D:
	var res := resource_path
	if res == "":
		var e := Sc2Silhouette.entry_for(model_name)
		if not e.is_empty():
			res = Sc2Silhouette.UNIT_DIR + str(e[0]) + ".gltf"
	if res == "":
		res = "%s%s%s.fbx" % [MODEL_DIR, model_name, MODEL_SUFFIX]
	return attach_resource(host, res, target_height,
		yaw if not is_nan(yaw) else Sc2Silhouette.yaw_for(res, model_name))


## 按完整资源路径挂模型。`yaw` 是"模型自身正面"转到"宿主 +Z"要补的偏航角：
## 这批 fbx 导出时正面朝 +X，所以要 -90°；SC2 的 glTF 在导出脚本里已经烘好
## Z-up -> Y-up，正面朝哪个轴得看原始模型，逐个在 units/_manifest.json 里标。
static func attach_resource(host: Node3D, res_path: String, target_height: float,
		yaw := 0.0) -> Node3D:
	var ps := load(res_path) as PackedScene
	# BUG-248 / C5：导出 .pck 会把 .fbx 换成 .fbx.remap，裸 load() 可能不跟随
	# remap；照 item_registry.gd:_load_tres() 读 path= 指向的导入产物再 load。
	if ps == null:
		var f := FileAccess.open(res_path + ".remap", FileAccess.READ)
		if f != null:
			while not f.eof_reached():
				var line := f.get_line().strip_edges()
				if line.begins_with("path="):
					var target := line.substr(5).strip_edges().trim_prefix("\"").trim_suffix("\"")
					ps = load(target) as PackedScene
					break
			f.close()
	if ps == null:
		# 用 push_error 而不是 warning：模型没进来在画面上只是"退回方块"，
		# 不报红的话很容易被当成没换过美术。最常见的根因是 .godot/imported 里
		# 这批资源是另一个 Godot 版本导的（贴图类型不互通），整条链会一起加载失败。
		push_error("[rust] 模型没载进来：%s —— 退回占位方块。" % res_path
			+ " 常见根因：这批资源的导入缓存是另一个 Godot 版本生成的，"
			+ " 删掉 .godot/imported 里对应的缓存和 .import 后用当前引擎重新导入。")
		return null
	var inst := ps.instantiate() as Node3D
	if inst == null:
		return null
	var pivot := Node3D.new()
	pivot.name = "ModelPivot"
	host.add_child(pivot)
	pivot.add_child(inst)
	var box := model_box_of(inst)
	if box.size.y > 0.001:
		var s := target_height / box.size.y
		inst.scale = Vector3.ONE * s
		# 先按 yaw 把中心点转过去再算居中偏移：老代码是先居中后转，
		# 模型本身不居中时会被这个 -90° 又甩偏一次。
		var c := Vector3(box.position.x + box.size.x * 0.5, 0.0,
			box.position.z + box.size.z * 0.5)
		var cs := cos(yaw)
		var sn := sin(yaw)
		inst.rotation.y = yaw
		inst.position = Vector3(
			-(c.x * cs + c.z * sn) * s,
			-box.position.y * s,
			-(-c.x * sn + c.z * cs) * s)
	return pivot


static func model_box_of(root_node: Node) -> AABB:
	var out := AABB()
	var first := true
	for n in descendants_of(root_node):
		if not (n is MeshInstance3D):
			continue
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		var box: AABB = local_transform_of(mi, root_node) * mi.mesh.get_aabb()
		if first:
			out = box
			first = false
		else:
			out = out.merge(box)
	return out


## 在刚挂好的模型上装程序化姿态驱动（走路摆四肢 / 待机呼吸 / 前冲 / 倒地）。
## 模型里没有 Skeleton3D 时 RustPose 只做躯干起伏，所以方块占位体和 A 阶段
## 那种静态 glTF 剪影也能挂——只是摆不了四肢。没挂上模型就返回 null。
## 必须等 `attach_resource` 摆完位置和缩放再调，RustPose 会记下当前姿态当基准。
static func install_pose(host: Node3D, pivot: Node3D) -> RustPose:
	if pivot == null or pivot.get_child_count() == 0:
		return null
	var model := pivot.get_child(0) as Node3D
	if model == null:
		return null
	return RustPose.install(host, model, pivot)


## node 相对 root_node 的累计变换（一路乘到 root_node 为止）
static func local_transform_of(node: Node3D, root_node: Node) -> Transform3D:
	var t := node.transform
	var cur: Node = node.get_parent()
	while cur != null and cur != root_node and cur is Node3D:
		t = (cur as Node3D).transform * t
		cur = cur.get_parent()
	return t


static func descendants_of(n: Node) -> Array[Node]:
	var out: Array[Node] = []
	for c in n.get_children():
		out.append(c)
		out.append_array(descendants_of(c))
	return out


## 啃食者拆设备时的手臂高频动作。没装姿态驱动就忽略，不报错。
func set_pose_busy(on: bool) -> void:
	if _pose != null:
		_pose.set_busy(on)


## 一次近战前冲（近战命中时自动调，也可以主动调）。
func pose_lunge(strength := 1.0) -> void:
	if _pose != null:
		_pose.lunge(strength)


# ---------------------------------------------------------------- 感知

## 读一次 POI。权重全 0 的单位（啃食者）拿到的永远是空字典——它不看玩家。
## 分区过滤（屠夫的 `zone_bound`）走 ZoneMap：圆心半径不再是落点 + 自带的圆。
## 同心环下取 `noise_circle()`：听的是**落点那一圈**（anchor + sample 上界），
## 不是 `center_of + radius_of` —— 资源区那个椭圆罩住大半张图，用它过滤等于不过滤。
func _sense() -> void:
	var c := zone_center()
	var r := zone_radius()
	if zone_id != "":
		var nc := ZoneMap.noise_circle(zone_id)
		if not nc.is_empty():
			c = nc.get("center", c) as Vector3
			r = float(nc.get("radius", r))
	# 安全区里的声音不进入锈潮的 POI。不能直接用 `NoiseBus.best()` 再丢掉第一项：
	# 排第二的合法 POI 会被一起吞掉，这里取第一条区外的。
	_poi = {}
	for p in NoiseBus.collect(global_position, weights, perception_range,
			c, r if zone_bound else INF):
		var poi := p as Dictionary
		if RaidZone.in_safe(poi.get("pos", Vector3.ZERO) as Vector3):
			continue
		_poi = poi
		break
	_poi_score = float(_poi.get("score", 0.0))
	_sense_vision()
	if not _poi.is_empty() and RaidZone.in_safe(poi_position()):
		_poi = {}
		_poi_score = 0.0


## AID.2 可选视觉：看见了就把目标位置当成满置信度 POI（分数取当前 POI 与 1 的较大者）
func _sense_vision() -> void:
	if _vision == null:
		return
	var w := AiWorld.of()
	var light := float(w.get("light_level")) if w != null else 1.0
	var cands: Array = []
	for g in ["player", "net_player"]:
		for n in get_tree().get_nodes_in_group(g):
			var n3 := n as Node3D
			if n3 != null and not cands.has(n3) and FactionDefs.nodes_hostile(self, n3) \
					and not RaidZone.in_safe(n3.global_position):
				cands.append(n3)
	_vision.update(0.2, light, cands)
	if _vision.seeing and _vision.awareness >= 1.0:
		_poi = {"pos": _vision.last_seen_pos, "score": maxf(_poi_score, 1.0), "confidence": 1.0,
			"distance": flat_dist(_vision.last_seen_pos), "source": "vision", "hits": 1}
		_poi_score = float(_poi["score"])


func poi_position() -> Vector3:
	return _poi.get("pos", Vector3.ZERO) as Vector3


func poi_score() -> float:
	return _poi_score


func poi_confidence() -> float:
	return float(_poi.get("confidence", 0.0))


func has_poi() -> bool:
	return not _poi.is_empty()


## 已经跑出本分区了吗（§5.4-1）
func out_of_zone() -> bool:
	if zone().is_empty():
		return Vector2(global_position.x - zone_center().x,
			global_position.z - zone_center().z).length() > zone_radius()
	# 同心环里"离圆心多远"说明不了任何事：资源区的椭圆罩住大半张图，走进主城也算在资源区内。
	# 判"脚下这一层还是不是我的分区" —— 资源区单位追进主城一样算出界（v4 §3）。
	# 注意：v4 起"出界"不再等于"放弃"：被仇恨拉出去是允许的，仇恨断了靠
	# `home_return_point()` 走回来（butcher 的 RETURN 态）。
	return str(ZoneMap.zone_at(global_position).get("id", "")) != zone_id


# ---------------------------------------------------------------- LOD（§11.3）

## 每隔 LOD_INTERVAL 复检一次离玩家多远，返回"这一帧该不该休眠"。
## 场上没有 player（自检 / 无头）时一律不休眠 —— 那些场景的单位由脚本自己驱动，
## 让它们睡了自检就全红了。
func _tick_lod(delta: float) -> bool:
	_lod_left -= delta
	if _lod_left > 0.0:
		return dormant
	_lod_left = LOD_INTERVAL
	var p := _player()
	dormant = p != null and flat_dist(p.global_position) \
		> RustDefs.num("zone", "lod_dist", LOD_DIST)
	if dormant:
		_keep_out_of_safe()
	return dormant


# ---------------------------------------------------------------- 移动

func _move_to(point: Vector3, speed: float, delta: float) -> void:
	var safe_point := RaidZone.keep_out(point, hit_radius())
	var dir := _nav_dir(safe_point, delta)
	if dir.length_squared() < 0.0004:
		_idle(delta)
		return
	_face_dir(dir, delta)
	var vel := velocity
	vel.x = dir.x * speed
	vel.z = dir.z * speed
	vel.y -= GRAVITY * delta
	velocity = vel
	move_and_slide()
	_keep_out_of_safe()
	_tick_stuck(delta)


## AID.1：有导航网就沿路径走，没有（或目标在网外、网上终点已到）退回直线。
## 网上终点到了但离目标还远时也给直线方向 —— 让单位顶着墙触发原有的 is_stuck()，
## 子类据此换点；否则它会停在网边上永远"没到也不卡"。
func _nav_dir(point: Vector3, delta: float) -> Vector3:
	var svc := NavServiceScript.of()
	if svc == null:
		return _flat_dir(point)
	if _nav == null:
		_nav = NavAgent.new(NavDefs.size_for_radius(hit_radius()), 0.5)
	_nav.set_target(point)
	var d := _nav.next_direction(svc, global_position, delta)
	if d.length_squared() < 0.0004 and _nav.status in ["partial", "no_path", "stuck"]:
		return _flat_dir(point)
	return d


func debug_path() -> PackedVector3Array:
	if _nav == null or _nav.path.is_empty() or _nav.status in ["fallback", "arrived", "idle"]:
		return PackedVector3Array()
	return _nav.remaining(global_position)


func debug_color() -> Color:
	return Color(0.85, 0.55, 0.25)


func debug_info() -> Dictionary:
	var st := str(call("state_name")) if has_method("state_name") else ""
	return {
		"kind": "rust", "name": "%s#%d" % [get_script().get_global_name(), get_instance_id() % 1000],
		"state": st, "cause": "poi" if has_poi() else "", "since": 0.0,
		"awareness": poi_confidence(), "nav": _nav.status if _nav != null else "",
		"aim": "", "color": Color(0.85, 0.55, 0.25),
		"seeing": _vision.seeing if _vision != null else false,
		"eff_dist": _vision.eff_dist if _vision != null else 0.0,
		"half_angle": _vision.half_angle if _vision != null else PI,
	}


func _idle(delta: float) -> void:
	var vel := velocity
	vel.x = 0.0
	vel.z = 0.0
	vel.y -= GRAVITY * delta
	velocity = vel
	move_and_slide()
	_keep_out_of_safe()
	_prev_pos = global_position
	_stuck = 0.0


## 移动后的最后一道硬闸：物理推动、导航拐点、扑击落点都不能把圆心带进安全区。
## 返回 true 表示这一帧被推回过，调用方可以据此取消扑击 / 清速度。
func _keep_out_of_safe() -> bool:
	var safe_pos := RaidZone.keep_out(global_position, hit_radius())
	if safe_pos.distance_squared_to(global_position) <= 0.000001:
		return false
	global_position = safe_pos
	velocity.x = 0.0
	velocity.z = 0.0
	_prev_pos = global_position
	return true


func _tick_stuck(delta: float) -> void:
	var moved := Vector2(global_position.x - _prev_pos.x, global_position.z - _prev_pos.z).length()
	_prev_pos = global_position
	_stuck = _stuck + delta if moved < 0.02 else 0.0


func is_stuck() -> bool:
	return _stuck > STUCK_TIME


func clear_stuck() -> void:
	_stuck = 0.0


func _face_dir(dir: Vector3, delta: float) -> void:
	if dir.length_squared() < 0.0004:
		return
	var want := atan2(dir.x, dir.z)
	var step := TURN_RATE * delta
	var d := wrapf(want - rotation.y, -PI, PI)
	rotation.y = want if absf(d) <= step else rotation.y + signf(d) * step


func _flat_dir(point: Vector3) -> Vector3:
	var f := Vector3(point.x - global_position.x, 0.0, point.z - global_position.z)
	return f.normalized() if f.length_squared() > 0.0004 else Vector3.ZERO


func flat_dist(point: Vector3) -> float:
	return Vector2(point.x - global_position.x, point.z - global_position.z).length()


## 在本分区里随机挑个游走点
## 同心环下改成"在当前位置附近晃，夹回本层环带"：资源区半长轴 702 m，
## 按"圆心 ± 半径 × 系数"取点会把单位甩到几百米外，那不叫游走叫传送。
func wander_point() -> Vector3:
	var a := randf() * TAU
	var reach := 40.0
	if zone().is_empty():
		var margin := RustDefs.num("zone", "wander_margin", 0.7)
		reach = maxf(zone_radius() * margin, 4.0)
		var r := sqrt(randf()) * reach
		var p := zone_center() + Vector3(cos(a) * r, 0.0, sin(a) * r)
		return RaidZone.keep_out(p, hit_radius())
	# 环带越窄晃得越小，但至少给 15 m，免得窄环里的单位原地抖
	var band := maxf(zone_radius() - ZoneMap.inner_of(zone_id), 30.0)
	reach = clampf(band * 0.35, 15.0, 80.0)
	var rr := sqrt(randf()) * reach
	var p := global_position + Vector3(cos(a) * rr, 0.0, sin(a) * rr)
	return RaidZone.keep_out(ZoneMap.clamp_into(zone_id, p), hit_radius())


## 回巢点：把"我现在站的地方"夹回本分区环带里（v4 §3）。
## 仇恨断了之后用它 —— 走到这儿 `out_of_zone()` 就变回 false，于是回 PATROL。
## 用 `clamp_into` 而不是"往圆心走"：往圆心走会一脚踩进里层（资源区单位会走进主城），
## 夹回环带才是"回到自己那一圈"。没绑分区的单位退回 `wander_point()`。
## 下一个该去的点：人在本分区里就正常游走，被拉出去了就往回走（v4 §3）。
## 巡逻 / 乱找 / 卡住重挑点都走它，别再直接 `wander_point()` —— 那样在分区外面
## 也会就地巡逻，等于默认许可敌人常驻野外。
func roam_point() -> Vector3:
	if out_of_zone():
		return home_return_point()
	return wander_point()


func home_return_point() -> Vector3:
	if zone().is_empty():
		return wander_point()
	return RaidZone.keep_out(ZoneMap.clamp_into(zone_id, global_position, 12.0),
		hit_radius())


# ---------------------------------------------------------------- 挨打 / 死亡

func hurt(info: DamageInfo, weak := false) -> bool:
	if not alive or info == null:
		return false
	var mult := weak_point_mult if weak else 1.0
	info.final_damage = info.damage_value * mult
	info.crit = 0 if info.crit < 0 else info.crit
	hp -= info.damage_value * mult
	_refresh_bar()
	CombatFX.damage_number(global_position + Vector3(0.0, hit_height(), 0.0),
		info.damage_value * mult, info.crit > 0, weak)
	Sfx.play_impact()
	if hp <= 0.0:
		# 生死由服务器定：客户端这一下只是"我打中了"的反馈，不许把怪打死，
		# 否则本机会先清场，而服务器那边它还活着 —— 那这只怪就再也不会被下发了。
		if net_puppet:
			hp = maxf(hp, 1.0)
		else:
			_die()
	return true


func _die() -> void:
	if not alive:
		return
	alive = false
	velocity = Vector3.ZERO
	if _pose != null:
		_pose.play_death()
	CombatFX.feathers(global_position + Vector3(0.0, hit_height() * 0.5, 0.0),
		Vector3.UP, Color(0.62, 0.34, 0.18), 10)
	died.emit(self)
	_drop_wreck()
	set_physics_process(false)
	await get_tree().create_timer(1.6).timeout
	if is_instance_valid(self):
		queue_free()


## 死亡留残骸（S5 §3.4）：按 `rust_unit_drop_chance` 在原地落一堆 `Corpse`
## （进 wreck 组）—— 于是啃食者第一次有了"自己人"当食物（§3.2：它们开始吃自己）。
## 约束 A（§3.5 掉落亏本）：只掉 1~2 件低价值材料，耐久压到三成，
## 打锈潮不能变成一条刷钱路。
func _drop_wreck() -> void:
	if randf() > RustDefs.num("corpse", "rust_unit_drop_chance", 0.35):
		return
	var data := ItemRegistry.item_by_id("mat_scrap")
	if data == null:
		return
	var items: Array[Dictionary] = [{
		"item_id": data.id,
		"count": 1 + int(randf() * 2.0),
		"durability": data.max_durability * 0.3,
		"generation": 0,
		"serial": 0,
	}]
	Corpse.spawn(global_position + Vector3(0.0, 0.2, 0.0), Corpse.Source.RUST_UNIT, items)


# ---------------------------------------------------------------- 通用：打玩家

## 把一次近战伤害送到玩家身上（走 AttributesComponent 的完整结算）
func _hit_player(amount: float, crit_rate := 0.0, target: Node = null) -> bool:
	if not BattleTestRulesScript.player_damage_enabled:
		return false
	# 优先用调用方已经选中的受害者（蜂群 on_bite 传进来的就是真正被咬到的人）。
	# 旧行为无条件按单位自身坐标重选 nearest_player()，联机服务器上它遍历全部
	# 替身（含 PROXY），多玩家时会把伤害打到别人身上 —— 这正是「第二个玩家
	# 一加入就开始莫名掉血」的来源。没传 target 的调用点（butcher / husk）保持原样。
	var p := target
	if p == null or not is_instance_valid(p):
		p = NetService.nearest_player(get_tree(), global_position) as Node
	if p == null or not p.has_method("get_attributes"):
		return false
	var attrs := p.call("get_attributes") as Node
	if attrs == null or not attrs.has_method("take_damage"):
		return false
	var info := DamageInfo.new()
	info.damage_value = amount
	info.crit_rate = crit_rate
	info.crit_damage_factor = 2.0
	# 报上来源（S-35）：对面要按阵营判豁免，没这一行近战伤害会被当成环境伤害
	info.from_character = self
	var landed := bool(attrs.call("take_damage", info))
	# 打中了才前冲：空挥也冲一下的话，扑空的动作会比命中还夸张
	if landed:
		pose_lunge()
	return landed


func _player() -> Node3D:
	# 联机下"最近的那个人"不一定是本机那个：服务器上有 12 个替身，
	# 锈潮该追谁的脚下由 NetService 统一判，单机/工具场景退回 `player` 组。
	return NetService.nearest_player(get_tree(), global_position)
