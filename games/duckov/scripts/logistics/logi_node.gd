class_name LogiNodeSite
extends Node3D
## 采集点（第 1 环）：Foxhole 的资源田，有总存量、会采空、空了要等很久才回一点。
##
## 它**不是**可摧毁目标：后勤的东西打坏了只会让局面更乱，S8 不引入"拆后勤"。
## 玩家和它之间只有一种交互——站住读条，读完东西进背包。
##
## 存量不在本节点上，在 `LogiService` 的账本里（唯一账本那条规则）。
## 这里只管读条、贴地几何、以及"采空了看起来不一样"。

## 站着能碰到它的距离。走开就自动断读条（和拆设备一个道理：干活要站在原地）
const REACH := 4.5
const LogiVisual := preload("res://games/duckov/scripts/logistics/logi_visual_catalog.gd")

@export var site_id := ""
## "scrap" 锈料 / "cell" 精核
@export var kind := "scrap"

var _actor: Node = null
var _timer := 0.0
var _spent := false
var _body: Node3D = null
var _svc: LogiService = null


func _ready() -> void:
	_svc = LogiService.of(get_tree())
	if _svc != null:
		_svc.register_site(site_id, LogiService.ROLE_NODE, {"kind": kind})
	add_to_group("logi_site")
	add_to_group("map_marker")
	_build_mesh()


func reach() -> float:
	return REACH


## 这个人是正在挖（面板 / 提示条用）
func harvesting(who: Node) -> bool:
	return _actor != null and _actor == who


func _process(delta: float) -> void:
	_refresh_spent()
	if _actor == null:
		return
	if not is_instance_valid(_actor) or _far():
		stop()
		return
	_timer += delta
	if _timer < LogiDefs.node_time(kind):
		return
	_timer = 0.0
	_finish()


# ---------------------------------------------------------------- 交互

## 开始读条。采空了 / 背包塞不下 / 已经在读 都会失败。
func start(player: Node) -> bool:
	if _svc == null or player == null:
		return false
	if _actor != null and is_instance_valid(_actor):
		return false
	if remaining() <= 0.0:
		return false
	if LogiItems.room_for(LogiItems.pack_of(player), kind) <= 0:
		return false
	_actor = player
	_timer = 0.0
	return true


func stop() -> void:
	_actor = null
	_timer = 0.0


func progress() -> float:
	if _actor == null:
		return 0.0
	return clampf(_timer / maxf(LogiDefs.node_time(kind), 0.001), 0.0, 1.0)


## 自检 / 无帧循环时用：直接挖一次，返回进背包的个数。
## 采多少还受**徒步上限**夹（`LogiTransport.foot_room`）：背不动就是背不动。
func harvest_once(player: Node) -> int:
	if _svc == null:
		return 0
	var pack := LogiItems.pack_of(player)
	var room := mini(LogiItems.room_for(pack, kind), LogiTransport.foot_room(pack))
	var got := _svc.harvest_units(site_id, room, name)
	if got <= 0:
		return 0
	var left := LogiItems.add_to(pack, kind, got)
	return got - left


# ---------------------------------------------------------------- 读数

func remaining() -> float:
	return 0.0 if _svc == null else _svc.stock_of(site_id, kind)


func total() -> float:
	return LogiDefs.node_capacity(kind)


func depleted() -> bool:
	return remaining() <= 0.0


## 采空之后还要等多少秒才回一点（0 = 现在就有）
func cooldown_left() -> float:
	return 0.0 if _svc == null else _svc.node_cooldown_left(site_id)


func label() -> String:
	return "%s %s %.0f/%.0f" % [
		site_id, LogiDefs.kind_name(kind), remaining(), total()]


## 站着看它时屏幕下方那行提示。采空要告诉玩家还有多久回来——
## 否则他只会站在原地等，而这条规则的本意是"逼你换点"。
func logi_prompt() -> String:
	var kn := LogiDefs.kind_name(kind)
	if depleted():
		var cd := cooldown_left()
		if cd > 0.0:
			return "%s 已采空 · 回料还要 %.0f 秒" % [kn, cd]
		return "%s 已采空 · 正在回料" % kn
	return "按 E 采集 %s（%.0f/%.0f）" % [kn, remaining(), total()]


# ---------------------------------------------------------------- 内部

func _far() -> bool:
	return global_position.distance_to(_actor.global_position) > REACH


func _finish() -> void:
	var n := harvest_once(_actor)
	_refresh_spent()
	if n <= 0:
		# 中途被别人挖空了：停手，让玩家自己看见"没了"
		stop()
		return
	# 背包满了也停手：继续读条只会把东西挖出来掉地上
	if LogiItems.room_for(LogiItems.pack_of(_actor), kind) <= 0:
		stop()


## 采空就把矿堆压扁 + 变灰，远远能看出来这个点没货了。
func _refresh_spent() -> void:
	var now := depleted()
	if now == _spent or _body == null:
		return
	_spent = now
	_body.scale = Vector3(1.0, 0.25, 1.0) if now else Vector3.ONE


## 一堆料 + 一块"这里能采"的牌子。全是代码拼的，等美术资源进来直接换模型。
func _build_mesh() -> void:
	_body = Node3D.new()
	_body.name = "Body"
	add_child(_body)
	if LogiVisual.attach(_body, "field", "cache", kind):
		return
	var is_cell := kind == "cell"
	var ore := Color(0.52, 0.34, 0.18) if not is_cell else Color(0.30, 0.55, 0.62)
	var frame := Color(0.25, 0.26, 0.28)
	# 底座：一块被踩平的地面
	_body.add_child(_box(Vector3(3.4, 0.22, 3.4), _mat(frame), Vector3.ZERO))
	# 三堆料，高低错开
	_body.add_child(_box(Vector3(1.5, 0.9, 1.4), _mat(ore), Vector3(-0.6, 0.66, 0.3)))
	_body.add_child(_box(Vector3(1.2, 1.25, 1.2), _mat(ore), Vector3(0.7, 0.84, -0.4)))
	_body.add_child(_box(Vector3(0.9, 0.65, 0.9), _mat(ore), Vector3(0.2, 0.55, 0.9)))
	# 牌子：顶上一根杆 + 一块板，远看就知道是采集点
	_body.add_child(_box(Vector3(0.16, 2.0, 0.16), _mat(frame), Vector3(1.3, 1.2, 1.0)))
	_body.add_child(_box(Vector3(1.1, 0.7, 0.08), _mat(ore), Vector3(1.3, 2.4, 1.0)))


func _mat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.9
	m.metallic = 0.15
	return m


func _box(size: Vector3, mat: StandardMaterial3D, pos: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	mi.material_override = mat
	mi.position = pos
	return mi
