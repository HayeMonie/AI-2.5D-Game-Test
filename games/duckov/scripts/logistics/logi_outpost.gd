class_name LogiOutpost
extends Node3D
## 据点（第 5 环）：整条供链的**终点**，也是玩家唯一能"交差"的地方。
##
## 它持续烧四类补给（`LogiService._tick_outposts`），烧不够就按最短那块板
## 降级 T0 → T3。T3 = 断供失效：不再产出战地分、不再补守军、不再给视野。
##
## 本版本**不做建造 / 升级**（设计边界）：据点是地图固定点，玩家能做的只有
## 一件事——把补给送来。旗子的颜色就是档位，远远能看出这个点还活着没有。
##
## 库存同样记在 `LogiService` 账本里，这里只做投递口、档位外观和托运入口。

## 站着能投递的距离。比采集点大一圈：据点是往里塞东西，不用贴脸
const REACH := 6.0
const LogiVisual := preload("res://games/duckov/scripts/logistics/logi_visual_catalog.gd")

## 档位旗子的颜色：T0 满供绿 → T3 断供暗红
const TIER_COLORS := [
	Color(0.36, 0.82, 0.42),
	Color(0.92, 0.80, 0.24),
	Color(0.94, 0.52, 0.18),
	Color(0.62, 0.20, 0.18),
]

@export var site_id := ""

var _svc: LogiService = null
var _score: LogiScore = null
var _body: Node3D = null
var _flag: MeshInstance3D = null
var _tier := 0


func _ready() -> void:
	_svc = LogiService.of(get_tree())
	_score = LogiScore.of(get_tree())
	if _svc != null:
		_svc.register_site(site_id, LogiService.ROLE_OUTPOST)
		if not _svc.outpost_tier_changed.is_connected(_on_tier):
			_svc.outpost_tier_changed.connect(_on_tier)
	add_to_group("logi_site")
	add_to_group("map_marker")
	_build_mesh()
	_refresh_tier(outpost_tier())


func reach() -> float:
	return REACH


# ---------------------------------------------------------------- 投递

## 背包 → 据点库。返回实际收下的个数（受单笔上限 + 库容两道夹）。
## 只有四类补给给战地分：原料投进来也不会烧，先精炼才是正路。
func submit_from(player: Node, kind: String, amount: int) -> int:
	var ok := LogiHaul.store(_svc, site_id, LogiItems.pack_of(player), kind, amount,
		_who(player))
	if ok <= 0:
		return 0
	if _score != null and LogiDefs.is_supply(kind):
		_score.add_deliver(float(ok))
	return ok


# ---------------------------------------------------------------- 托运

## 离本据点最近的仓库（托运的发货方）。没有返回 null。
func nearest_pile() -> LogiStockpile:
	var tree := get_tree()
	if tree == null:
		return null
	var best: LogiStockpile = null
	var bd := INF
	for n in tree.get_nodes_in_group("logi_site"):
		var p := n as LogiStockpile
		if p == null or not is_instance_valid(p):
			continue
		var d := global_position.distance_to(p.global_position)
		if d < bd:
			bd = d
			best = p
	return best


## NPC 托运：花钱把仓库里的货直接送到据点。
## 价格 = 起步价 + 单位 × 距离 × 雾系数（穿雾更贵，见 `LogiTransport`）。
## 返回 {ok, units, price, why}——UI 要能说清"为什么没办成"。
func haul_from(pile: LogiStockpile, kind: String, amount: int) -> Dictionary:
	var fail := {"ok": false, "units": 0, "price": 0.0, "why": ""}
	if _svc == null or pile == null or amount <= 0:
		fail["why"] = "没有后勤服务或没有发货仓库"
		return fail
	var per := int(floorf(LogiDefs.num("stockpile", "per_tx_max", 40.0)))
	var want := mini(amount, per)
	want = mini(want, int(floorf(_svc.stock_of(pile.site_id, kind))))
	want = mini(want, int(floorf(_svc.room_of(site_id, kind))))
	if want <= 0:
		fail["why"] = "仓库没货或据点装不下了"
		return fail
	var price := LogiTransport.haul_price(pile.global_position, global_position, want)
	if _score == null or not _score.can_afford(price):
		fail["why"] = "金币不够（要 %.0f）" % price
		fail["price"] = price
		return fail
	var moved := int(floorf(_svc.withdraw(pile.site_id, kind, float(want), "托运")))
	if moved <= 0:
		fail["why"] = "仓库扣不出货"
		return fail
	var got := int(floorf(_svc.submit(site_id, kind, float(moved), "托运")))
	if got < moved:
		# 据点装不下多出来的：退回去，别让它消失在路上
		_svc.submit(pile.site_id, kind, float(moved - got), "托运退回")
	if got <= 0:
		fail["why"] = "据点收不下"
		return fail
	_score.spend(LogiTransport.haul_price(pile.global_position, global_position, got))
	if LogiDefs.is_supply(kind):
		_score.add_deliver(float(got))
	return {"ok": true, "units": got, "price": price, "why": ""}


## 这一趟托运要多少钱（面板先问价再决定按不按）
func haul_quote(pile: LogiStockpile, units: int) -> float:
	if pile == null:
		return 0.0
	return LogiTransport.haul_price(pile.global_position, global_position, units)


# ---------------------------------------------------------------- 读数

func stock_of(kind: String) -> float:
	return 0.0 if _svc == null else _svc.stock_of(site_id, kind)


func room_of(kind: String) -> float:
	return 0.0 if _svc == null else _svc.room_of(site_id, kind)


func ratio() -> float:
	return 0.0 if _svc == null else _svc.outpost_ratio(site_id)


func outpost_tier() -> int:
	return 0 if _svc == null else _svc.outpost_tier(site_id)


## 每分钟烧多少（面板上"还能撑几分钟"要它）
func rate_per_min(kind: String) -> float:
	return LogiDefs.outpost_rate(kind) * 60.0


## 离满供还差多少（buffer 分钟 × 每分钟消耗 - 现有）
func shortfall(kind: String) -> float:
	return maxf(rate_per_min(kind) * LogiDefs.num("outpost", "buffer", 12.0)
		- stock_of(kind), 0.0)


func label() -> String:
	return "%s %s 满足率%.0f%%" % [site_id, LogiDefs.tier_name(outpost_tier()), ratio() * 100.0]


func logi_prompt() -> String:
	return "按 E 投递补给 · %s" % label()


func _who(player: Node) -> String:
	return "" if player == null else str(player.name)


# ---------------------------------------------------------------- 内部

func _on_tier(id: String, tier: int) -> void:
	if id != site_id:
		return
	_refresh_tier(tier)


## 旗子换色 + 断供时把旗子放倒（T3 一眼能看出来"这个点没救了"）
func _refresh_tier(tier: int) -> void:
	_tier = tier
	if _flag == null:
		return
	var m := _flag.get_active_material(0) as StandardMaterial3D
	if m == null:
		m = StandardMaterial3D.new()
		_flag.material_override = m
	m.albedo_color = TIER_COLORS[clampi(tier, 0, TIER_COLORS.size() - 1)]
	m.roughness = 0.7
	_flag.rotation.z = 0.0 if tier < 3 else 1.1


## 一座掩体 + 一根旗杆。旗子是档位显示器，等美术资源进来直接换模型。
func _build_mesh() -> void:
	_body = Node3D.new()
	_body.name = "Body"
	add_child(_body)
	if LogiVisual.attach(_body, "base", "front"):
		_add_flag(true)
		return
	var wall := _mat(Color(0.34, 0.35, 0.37))
	var dark := _mat(Color(0.20, 0.21, 0.23))
	var sand := _mat(Color(0.46, 0.43, 0.33))
	# 沙袋掩体：三面墙，缺口朝玩家来的方向
	_body.add_child(_box(Vector3(5.0, 0.24, 4.6), dark, Vector3(0.0, 0.12, 0.0)))
	_body.add_child(_box(Vector3(5.0, 1.1, 0.5), sand, Vector3(0.0, 0.55, -2.0)))
	_body.add_child(_box(Vector3(0.5, 1.1, 4.6), sand, Vector3(-2.2, 0.55, 0.0)))
	_body.add_child(_box(Vector3(0.5, 1.1, 4.6), sand, Vector3(2.2, 0.55, 0.0)))
	# 中间一台发电机（烧能源块的那台），顶部一块面板
	_body.add_child(_box(Vector3(1.6, 1.0, 1.2), wall, Vector3(0.0, 0.62, 0.4)))
	_body.add_child(_box(Vector3(1.2, 0.12, 0.9), dark, Vector3(0.0, 1.18, 0.4)))
	_add_flag(false)


## 模型模式把旗标放到厂房顶部；代码几何模式沿用原来的掩体边角位置。
func _add_flag(model_mode: bool) -> void:
	var pole := _mat(Color(0.30, 0.32, 0.34))
	var cloth := _mat(TIER_COLORS[0])
	if model_mode:
		_body.add_child(_box(Vector3(0.12, 2.2, 0.12), pole,
			Vector3(0.0, 4.6, 0.0)))
		_flag = _box(Vector3(1.2, 0.7, 0.05), cloth, Vector3(0.66, 5.25, 0.0))
	else:
		_body.add_child(_box(Vector3(0.14, 3.2, 0.14), pole,
			Vector3(-1.6, 1.7, -1.4)))
		_flag = _box(Vector3(1.4, 0.85, 0.06), cloth,
			Vector3(-0.9, 2.9, -1.4))
	_body.add_child(_flag)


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
