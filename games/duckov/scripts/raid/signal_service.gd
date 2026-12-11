class_name SignalService
extends Node
## 信号源服务（S9 · SYS.1c · S-44 / S-45）。
##
## 信号源是**判定类物品**，不是后勤货物（见 `S-02`）：踏入安全区边界只终止它的
## 广播，不自动入账也不自动发奖；奖励必须在商人 / 回收口按 E 交付才发。它走的是
## `LogiScore`（战地分）这条出口，不进 `LogiService` 的库存账本——后勤账本记的是
## "场上有多少货"，往里塞情报/贵重品只会把两条链的规则搅在一起。
##
## 两种源，差别只在"什么时候亮"：
##   · 珍贵物资（`sig_valuable`）：刷新即全图可见，定时刷，风险高回报高；
##   · 机密文件（`sig_secret`）：搜出才亮，低风险、可持续的翻盘通道。
## 两者都能被截胡：携带者死了掉脚边，谁捡到算谁的（S-40 同一套规则）。

const GROUP := "signal_service"
const KIND_VALUABLE := "sig_valuable"
const KIND_SECRET := "sig_secret"
const KINDS: Array[String] = [KIND_VALUABLE, KIND_SECRET]

## 新信号源广播时（地图要立刻画出来）
signal source_lit(src: Node)
## 广播终止（踏入安全区 / 交付）
signal source_terminated(src: Node)
## 交付完成
signal delivered(count: int, coins: float)

@export var coin_valuable := 140.0
@export var coin_secret := 90.0
@export var drive_exp_each := 2.0
@export var eng_exp_each := 1.5
## 珍贵物资的定时刷新：场上亮着的珍贵源少于上限就隔一段时间补一个
@export var auto_spawn := true
@export var spawn_interval := 75.0
@export var max_active_valuable := 2
## 珍贵物资的刷新锚点。**留空 = 由分区生成**（v3 §3）：在资源 / 能源 / 主城
## 三层之间轮换，对应设定 §6.4"外围以外、越深越可能"。写了就用写的（固定图 /
## 自检要可复现），换图也不会因为死坐标落在区外。
@export var respawn_anchors: Array[Vector2] = []
## 珍贵物资轮换的三层；机密文件只落能源区与主城（`zone_anchor()`）
const VALUABLE_ZONES: Array[String] = ["resource", "energy", "city"]
const SECRET_ZONES: Array[String] = ["energy", "city"]

var _sources: Array[Node] = []
var _timer := 0.0
var _anchor_i := 0
## 交付统计（结算面板要用）
var delivered_count := 0
var delivered_coins := 0.0


func _ready() -> void:
	add_to_group(GROUP)
	set_process(auto_spawn)


func _process(delta: float) -> void:
	if not auto_spawn:
		return
	_timer += delta
	if _timer < spawn_interval:
		return
	_timer = 0.0
	if _active_valuable() >= max_active_valuable:
		return
	spawn(KIND_VALUABLE, _next_anchor())


static func of(tree: SceneTree) -> SignalService:
	if tree == null:
		return null
	for n in tree.get_nodes_in_group(GROUP):
		var s := n as SignalService
		if s != null:
			return s
	return null


# ---------------------------------------------------------------- 物品

## 信号源在背包里的形态（定义在 `SignalSource`，那边是单一定义点）
static func data_for(kind: String) -> ItemData:
	return SignalSource.data_for(kind)


static func is_signal_kind(kind: String) -> bool:
	return KINDS.has(kind)


static func kind_coin(kind: String) -> String:
	return "珍贵物资" if kind == KIND_VALUABLE else "机密文件"


# ---------------------------------------------------------------- 携带

## 身上带了几份（两种合计）
func carried_count(player: Node) -> int:
	var inv := LogiItems.pack_of(player)
	if inv == null:
		return 0
	var n := 0
	for k in KINDS:
		n += _count_of(inv, k)
	return n


func carried_kinds(player: Node) -> Array[String]:
	var out: Array[String] = []
	var inv := LogiItems.pack_of(player)
	if inv == null:
		return out
	for k in KINDS:
		if _count_of(inv, k) > 0:
			out.append(k)
	return out


## 踏入安全区边界：只终止广播，不发货也不发奖（S-02）。
func terminate_carried(player: Node) -> int:
	var n := 0
	for s in _sources:
		var src := s as Node
		if src == null or not is_instance_valid(src):
			continue
		if src.get("carrier") == player and bool(src.get("lit")):
			src.call("terminate")
			n += 1
	return n


# ---------------------------------------------------------------- 交付

## 在商人 / 回收口结算身上所有信号源。返回 {"count", "coins", "kinds"}。
## 没带东西就是 count=0，调用方自己决定要不要提示。
func deliver_carried(player: Node, site_id: String, pay_mult: float) -> Dictionary:
	var empty := {"count": 0, "coins": 0.0, "kinds": [] as Array[String]}
	var inv := LogiItems.pack_of(player)
	if inv == null or player == null:
		return empty
	var mult := pay_mult if pay_mult > 0.0 else 1.0
	var out := empty.duplicate(true)
	var kinds: Array[String] = []
	for k in KINDS:
		var n := _count_of(inv, k)
		if n <= 0:
			continue
		var got := _consume(inv, k, n)
		if got <= 0:
			continue
		var each := coin_valuable if k == KIND_VALUABLE else coin_secret
		var coin := each * float(got) * mult
		out.count = int(out.get("count", 0)) + got
		out.coins = float(out.get("coins", 0.0)) + coin
		kinds.append(k)
		_retire_carried(player, k, got)
		var sc := LogiScore.of(get_tree())
		if sc != null:
			sc.add_signal(got, coin, drive_exp_each * float(got), eng_exp_each * float(got))
	delivered_count += int(out.get("count", 0))
	delivered_coins += float(out.get("coins", 0.0))
	out.kinds = kinds
	if int(out.get("count", 0)) > 0:
		delivered.emit(int(out.get("count", 0)), float(out.get("coins", 0.0)))
		print("[signal] %s 交付 %d 份，战地分 +%.0f（%s）" % [
			site_id, out.count, out.coins, " ".join(kinds)])
	return out


# ---------------------------------------------------------------- 源的登记

func register_source(src: Node) -> void:
	if src == null or _sources.has(src):
		return
	_sources.append(src)
	if bool(src.get("lit")):
		source_lit.emit(src)


## 源的回调（走 `has_method` 调，源不硬依赖本服务也能单测）
func on_source_lit(src: Node) -> void:
	source_lit.emit(src)


func on_source_terminated(src: Node) -> void:
	source_terminated.emit(src)


func unregister(src: Node) -> void:
	_sources.erase(src)


func sources() -> Array[Node]:
	return _sources


## 正在广播的（地图该画的）
func lit_sources() -> Array[Node]:
	var out: Array[Node] = []
	for s in _sources:
		if is_instance_valid(s) and bool(s.get("lit")) and not bool(s.get("done")):
			out.append(s)
	return out


## 场上新放一个源。kind 见 KIND_*，y 由调用方给（不给就贴地查一次）。
func spawn(kind: String, pos2: Vector2, auto_lit := true) -> Node:
	var src := SignalSource.new()
	src.name = "Sig_%s_%d" % [kind, _sources.size() + 1]
	src.sig_kind = kind
	src.auto_lit = auto_lit
	var tree := get_tree()
	if tree != null and tree.current_scene != null:
		tree.current_scene.add_child(src)
	else:
		add_child(src)
	var g := 0.0
	var pl := _any_player() as Player
	if pl != null:
		g = GmPanel.ground_y(pl, pos2)
	src.global_position = Vector3(pos2.x, g, pos2.y)
	src.register(self)
	print("[signal] 刷新 %s @ (%.0f, %.0f)" % [kind_coin(kind), pos2.x, pos2.y])
	return src


func gm_spawn(kind: String, pos2: Vector2) -> Node:
	return spawn(kind, pos2, kind == KIND_VALUABLE)


# ---------------------------------------------------------------- 内部

func _active_valuable() -> int:
	var n := 0
	for s in lit_sources():
		if str(s.get("sig_kind")) == KIND_VALUABLE:
			n += 1
	return n


func _next_anchor() -> Vector2:
	var p := Vector2.ZERO
	if not respawn_anchors.is_empty():
		p = respawn_anchors[_anchor_i % respawn_anchors.size()]
	else:
		p = zone_anchor(KIND_VALUABLE, _anchor_i)
	_anchor_i += 1
	return p


## 分区锚点：本层环带里随机取一点（`ZoneMap.sample_point()` 已经按椭圆环带取，
## 不是"圆心 ± 半径"）。珍贵物资三层轮换，机密文件只落两层 —— 越深越可能。
## 分区表没装就退回出生点。
static func zone_anchor(kind: String, i: int) -> Vector2:
	var ids := SECRET_ZONES if kind == KIND_SECRET else VALUABLE_ZONES
	var live: Array[String] = []
	for zid in ids:
		if not ZoneMap.zone_of(zid).is_empty():
			live.append(zid)
	if live.is_empty():
		var s := ZoneMap.spawn()
		return Vector2(s.x, s.z)
	var p := ZoneMap.sample_point(live[i % live.size()])
	return Vector2(p.x, p.z)


## 交付后把对应的源节点收掉（它们已经变成战地分了，不该继续广播）
func _retire_carried(player: Node, kind: String, n: int) -> void:
	var left := n
	for s in _sources:
		if left <= 0:
			break
		var src := s as Node
		if src == null or not is_instance_valid(src):
			continue
		if src.get("carrier") != player or str(src.get("sig_kind")) != kind:
			continue
		src.call("retire")
		left -= 1


func _any_player() -> Node:
	var tree := get_tree()
	if tree == null:
		return null
	for n in tree.get_nodes_in_group("player"):
		return n
	return null


static func _count_of(inv: Inventory, kind: String) -> int:
	var d := data_for(kind)
	if inv == null or d == null:
		return 0
	var n := 0
	for c in inv.cells:
		var s := c as ItemStack
		if s == null or s.is_empty() or s.data == null or s.data.id != d.id:
			continue
		n += s.count
	return n


static func _consume(inv: Inventory, kind: String, n: int) -> int:
	var d := data_for(kind)
	if d == null:
		return 0
	return VehicleItems.consume_id(inv, d.id, n)
