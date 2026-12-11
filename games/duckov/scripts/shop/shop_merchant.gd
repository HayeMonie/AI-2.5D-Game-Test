class_name ShopMerchant
extends Node3D
## 世界里的一个商人实体（SYS.4 · S-18）。
##
## 和 `LogiTrader`（后勤交付口）是两回事，所以**不进 `logi_site` 组**：
## 后勤那条链是"信号源换战地分"，商店是"钱换货"。玩家按 E 时由
## `player.gd` 先认这里，认不到再去后勤。
##
## 这一家卖什么、什么价，全部由 `path_id` 指向 `ShopRegistry` 里那张表决定，
## 实体本身不存任何商品 —— 改货改价改表就行，不用动场景。

## 和后勤站点同宽，玩家不用记两套距离
const REACH := 5.0
## 柜台核心圈：站得这么近才算"人在摊前"。车库的车位贴着柜台，E 键仲裁用
## 这个小圈而不是整个 REACH —— 圈内永远是交易，圈外靠近车就归载具。
const COUNTER_RADIUS := 3.0

## 这家是卖货的还是卖车的。车商没有 `path_id`（车库不进那张生成出来的货架表），
## 按 E 由 `TraderPanel` 认这个字段落到"车库"页；两种摊位共用同一套靠近判定。
const KIND_GOODS := "goods"
const KIND_VEHICLE := "vehicle"

## 本体商店的唯一编号（决定用哪张货架表）
@export var path_id := 0
@export var merchant_id := ""
## `KIND_GOODS` / `KIND_VEHICLE`
@export var kind: String = KIND_GOODS
## 摆点表里给好的显示名（没有就退回表里算好的那个）
@export var merchant_name := ""
@export var safe := true
## 这个摊位属于哪边。载具商人只卖本阵营；普通物品商人保留旧行为。
@export var faction := ""

var _body: Node3D = null


func _ready() -> void:
	# 车库进自己的组：它按 E 的判定与商店同一条（见 `player._logi_near`），
	# 但"场上有几家商店"这类统计只该数卖货的那 32 家（sys4_shop_smoke 在盯）。
	add_to_group("vehicle_shop_site" if kind == KIND_VEHICLE else "shop_site")
	add_to_group("map_marker")
	if merchant_name == "":
		merchant_name = label()
	_build_mesh()


func reach() -> float:
	return REACH


## 这个位置站在谁的交互圈里（商人摊优先仲裁用）。
## 车库的车就摆在摊子旁边，"按 E 驾驶"和"按 E 交易"抢同一个键时，
## 摊子圈里永远算交易 —— 载具接管前先问这里（见 Player._try_interact）。
static func within_reach(pos: Vector3, radius := REACH) -> bool:
	var loop := Engine.get_main_loop()
	if not (loop is SceneTree):
		return false
	var tree := loop as SceneTree
	for n in tree.get_nodes_in_group("shop_site") \
			+ tree.get_nodes_in_group("vehicle_shop_site"):
		var m := n as ShopMerchant
		if m == null or not is_instance_valid(m) or not m.visible:
			continue
		if pos.distance_to(m.global_position) <= radius + 0.001:
			return true
	return false


## 这一家的货架表；表里没有这个 path_id 就是 null（摆点和表对不上时
## 面板会显示"无货"，不会崩）。
func shop() -> ShopData:
	return ShopRegistry.by_path_id(path_id)


func label() -> String:
	var s := shop()
	if s != null:
		return ShopDefs.merchant_name(s)
	return merchant_name if merchant_name != "" else merchant_id


func logi_prompt() -> String:
	var who := label()
	if kind == KIND_VEHICLE:
		return "按 E 打开车库（%s）" % who
	var s := shop()
	if s == null:
		return "按 E 与%s交谈（这家没有货架表）" % who
	if s.is_vehicle_shop():
		return "按 E 打开车库（%s · %d 款在售）" % [who, s.vehicle_entries.size()]
	if s.entries.is_empty():
		return "按 E 使用%s" % who
	var svc := ShopService.of(get_tree())
	var n := 0 if svc == null else svc.visible_entries(s).size()
	if n <= 0:
		return "按 E 与%s交谈（暂无货）" % who
	return "按 E 与%s交易（%d 件在架）" % [who, n]


# ---------------------------------------------------------------- 内部

## 一摊铺子：柜台 + 雨棚 + 招牌。配色和后勤商人错开（后勤是蓝灰，
## 这里是墨绿棚 + 原木柜台），玩家一眼能分清"能交货"和"能买东西"。
func _build_mesh() -> void:
	_body = Node3D.new()
	_body.name = "Body"
	add_child(_body)
	var s := shop()
	var cloth_color := Color(0.24, 0.38, 0.30) if safe else Color(0.40, 0.34, 0.22)
	if s != null and s.is_vehicle_shop():
		# 蓝 / 橙两边的载具摊位用阵营色，远远也能分清是谁家的车行。
		cloth_color = Color(0.20, 0.36, 0.62) if faction == FactionDefs.ALLY \
			else Color(0.66, 0.38, 0.16)
	var cloth := _mat(cloth_color)
	var frame := _mat(Color(0.26, 0.24, 0.22))
	var crate := _mat(Color(0.46, 0.36, 0.24))
	var sign := _mat(Color(0.78, 0.66, 0.26))
	# 地台
	_body.add_child(_box(Vector3(3.2, 0.18, 2.4), frame, Vector3(0.0, 0.09, 0.0)))
	# 柜台（比后勤那个矮一点，不至于挡住后面）
	_body.add_child(_box(Vector3(2.8, 0.8, 0.6), crate, Vector3(0.0, 0.5, 0.7)))
	# 四根棚柱 + 顶棚
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_body.add_child(_box(Vector3(0.14, 2.3, 0.14), frame,
				Vector3(sx * 1.4, 1.25, sz * 1.0)))
	_body.add_child(_box(Vector3(3.2, 0.16, 2.4), cloth, Vector3(0.0, 2.5, 0.0)))
	# 招牌
	_body.add_child(_box(Vector3(0.12, 0.66, 1.5), sign, Vector3(0.0, 2.95, 0.0)))
	# 柜台上的两摞货（纯装饰，让摊位看着像在做买卖）
	_body.add_child(_box(Vector3(0.5, 0.28, 0.5), crate, Vector3(-0.8, 0.94, 0.7)))
	_body.add_child(_box(Vector3(0.42, 0.22, 0.42), cloth, Vector3(0.85, 0.91, 0.7)))
	if s != null and s.is_vehicle_shop():
		# 车行离出生点二十多米，光靠棚色不够好认；头顶挂一块朝向相机的标牌。
		var tag := Label3D.new()
		tag.name = "VehicleSign"
		tag.text = label()
		tag.font_size = 48
		tag.pixel_size = 0.01
		tag.outline_size = 8
		tag.outline_modulate = Color(0.0, 0.0, 0.0, 0.85)
		tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		tag.no_depth_test = true
		tag.render_priority = 2
		tag.position = Vector3(0.0, 3.65, 0.0)
		tag.modulate = Color(0.72, 0.86, 1.0) if faction == FactionDefs.ALLY \
			else Color(1.0, 0.78, 0.42)
		if DuckovSkin.THEME != null:
			tag.font = DuckovSkin.THEME.default_font
		_body.add_child(tag)


func _mat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.9
	m.metallic = 0.1
	return m


func _box(size: Vector3, mat: StandardMaterial3D, pos: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	mi.material_override = mat
	mi.position = pos
	return mi
