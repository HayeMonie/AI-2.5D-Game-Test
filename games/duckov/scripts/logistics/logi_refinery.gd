class_name LogiRefinery
extends Node3D
## 精炼厂（第 2 环）：一种原料 → 一种成品，每批固定投料 / 固定产出 / 固定耗时。
##
## 两种：安全区（产能 `safe_rate`）和前线（产能 `front_rate`，默认打对折）。
## 把精炼推到前线能省一趟路，代价是产能减半——这是"要不要把原料拉回安全区"
## 这道选择题的正面代价。
##
## 订单队列记在 `LogiService` 里（唯一账本），这里只管下单 / 取消 / 读条显示。
## 一批烧完的成品落在**精炼厂自己的库**里，要自己来取走（Foxhole 的取货）。

## 站着能操作它的距离
const REACH := 5.0
const LogiVisual := preload("res://games/duckov/scripts/logistics/logi_visual_catalog.gd")

@export var site_id := ""
## true = 前线厂（产能打折）
@export var front := false
## 收哪几种原料（空 = 不限）。S9 加工链：锯木厂只收原木、冶炼厂只收矿石。
@export var accepts: Array[String] = []
## 产哪几种成品（空 = 不限）。S9 加工链：锯木厂只出木板、装配厂只出零件。
@export var produces: Array[String] = []

var _body: Node3D = null
var _svc: LogiService = null


func _ready() -> void:
	_svc = LogiService.of(get_tree())
	if _svc != null:
		_svc.register_site(site_id, LogiService.ROLE_REFINE,
			{"front": front, "accepts": accepts, "produces": produces})
	add_to_group("logi_site")
	add_to_group("map_marker")
	_build_mesh()


func reach() -> float:
	return REACH


# ---------------------------------------------------------------- 下单

## 排一批。队列满 / 不是成品会失败。
func order(out: String) -> bool:
	return _svc != null and _svc.enqueue(site_id, out, name)


func cancel(index: int) -> bool:
	return _svc != null and _svc.cancel(site_id, index)


func queue() -> Array[String]:
	return [] if _svc == null else _svc.queue_of(site_id)


## 正在烧的那批的进度 0~1
func progress() -> float:
	return 0.0 if _svc == null else _svc.batch_progress(site_id)


## 这个厂能接哪几种单。`produces` 白名单写了就只认那几种（专用加工场所），
## 没写就按配方表全开（level34 那两座通用厂）。
## 为什么叫 `order_kinds` 而不是 `accepts`：`accepts` 是同名的 @export 白名单
## 变量（"这厂收哪几种料"），GDScript 不允许成员和方法撞名，也不该让读者
## 在两个 `accepts` 之间猜哪个是哪个。
func order_kinds() -> Array[String]:
	# 别写成 `produces if ... else []`：三元里混进无类型 `[]`，引擎会把整个
	# 表达式推成 Array，再赋给 Array[String] 就每帧刷一条类型报错。
	var white: Array[String] = []
	if not produces.is_empty():
		white = produces
	var out: Array[String] = []
	# 没写白名单 = 通用厂：按配方表全开，但**只开原料段**（SUPPLY）。
	# 以前这里会把 MID / FINISHED 也一起开，于是通用厂能直接烧木板 / 造零件，
	# 专用加工场所（锯木厂 / 冶炼厂 / 装配厂）就形同虚设了（S-49）。
	if white.is_empty():
		for k in LogiDefs.SUPPLY:
			if not LogiDefs.recipe(k).is_empty():
				out.append(k)
		return out
	# 写了白名单 = 专用厂：三段一起过，但只认白名单里那几种
	for k in LogiDefs.SUPPLY + LogiDefs.MID + LogiDefs.FINISHED:
		if not white.has(k):
			continue
		if not LogiDefs.recipe(k).is_empty():
			out.append(k)
	return out


## 库里的原料够做几种单（给 UI 置灰用）
func can_start(out: String) -> bool:
	if _svc == null:
		return false
	var r := LogiDefs.recipe(out)
	if r.is_empty():
		return false
	# 多输入（装配厂要木板 + 锭）：**每一样**都要够
	for k in (r.get("ins", [r.get("in", "")]) as Array):
		if _svc.stock_of(site_id, str(k)) + 0.0001 < float(r.get("in_cost", 0.0)):
			return false
	return true


## 这个厂收不收这种物资（投料按钮的置灰依据）。
## 白名单写了按白名单；没写就按"有没有配方用得上它"——通用厂收原料，
## 锯木厂只收原木，装配厂收木板 + 锭。
func takes(kind: String) -> bool:
	if not accepts.is_empty():
		return accepts.has(kind)
	for out2 in order_kinds():
		if LogiDefs.inputs_of(out2).has(kind):
			return true
	return false


func label() -> String:
	return "%s %s 队列%d 进度%.0f%%" % [
		site_id, place_label(), queue().size(), progress() * 100.0]


## 专用加工场所的名字（锯木厂 / 冶炼厂 / 装配厂），通用厂退回"安全厂 / 前线厂"。
## 按 `produces` 认，不新增一个 @export——布局表里改了产物，名字跟着变才不会说谎。
func place_label() -> String:
	if produces.has("plank"):
		return "前线锯木厂" if front else "锯木厂"
	if produces.has("ingot"):
		return "前线冶炼厂" if front else "冶炼厂"
	if produces.has("part"):
		return "前线装配厂" if front else "装配厂"
	return "前线厂" if front else "安全区厂"


## 一批的账：投什么、投多少、出多少、多久（面板直接照这个画）
func recipe_of(out: String) -> Dictionary:
	return LogiDefs.recipe(out)


# ---------------------------------------------------------------- 存取

## 往厂里投原料。返回实际投进去的个数（三道夹见 `LogiHaul.store`）。
func submit_from(player: Node, kind: String, amount: int) -> int:
	return LogiHaul.store(_svc, site_id, LogiItems.pack_of(player), kind, amount,
		"" if player == null else str(player.name))


## 从厂里取成品（或退回没烧完的原料）。过徒步上限那一道。
func withdraw_to(player: Node, kind: String, amount: int) -> int:
	return LogiHaul.fetch(_svc, site_id, LogiItems.pack_of(player), kind, amount,
		"" if player == null else str(player.name))


func stock_of(kind: String) -> float:
	return 0.0 if _svc == null else _svc.stock_of(site_id, kind)


func room_of(kind: String) -> float:
	return 0.0 if _svc == null else _svc.room_of(site_id, kind)


func logi_prompt() -> String:
	return "按 E 打开%s" % place_label()


# ---------------------------------------------------------------- 内部

## 一台炉子：炉体 + 两根烟囱 + 一个出货架。前线厂涂成锈红，安全区是灰的。
func _build_mesh() -> void:
	_body = Node3D.new()
	_body.name = "Body"
	add_child(_body)
	if LogiVisual.attach(_body, "refinery", "front" if front else "safe"):
		return
	var shell := _mat(Color(0.30, 0.31, 0.33) if not front else Color(0.48, 0.28, 0.17))
	var hot := _mat(Color(0.90, 0.46, 0.12))
	var dark := _mat(Color(0.22, 0.22, 0.23))
	_body.add_child(_box(Vector3(4.0, 0.30, 3.4), dark, Vector3(0.0, 0.15, 0.0)))
	_body.add_child(_box(Vector3(3.2, 2.0, 2.6), shell, Vector3(0.0, 1.30, 0.0)))
	_body.add_child(_box(Vector3(2.4, 0.35, 2.0), dark, Vector3(0.0, 2.45, 0.0)))
	for sx in [-1.0, 1.0]:
		_body.add_child(_box(Vector3(0.42, 1.6, 0.42), shell, Vector3(sx * 1.0, 3.4, -0.7)))
	_body.add_child(_box(Vector3(0.5, 0.5, 0.5), hot, Vector3(0.0, 4.3, -0.7)))
	# 出货架：成品堆在这儿等你来搬
	_body.add_child(_box(Vector3(2.0, 0.18, 1.2), dark, Vector3(0.0, 0.9, 2.0)))
	_body.add_child(_box(Vector3(0.7, 0.7, 0.7), hot, Vector3(0.0, 1.35, 2.0)))


func _mat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.85
	m.metallic = 0.35
	return m


func _box(size: Vector3, mat: StandardMaterial3D, pos: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	mi.material_override = mat
	mi.position = pos
	return mi
