class_name SignalSource
extends Node3D
## 场上的一份信号源（S9 · SYS.1c · S-44 / S-45）。
##
## 三个状态，一条线：
##   未亮 --(搜出)--> 亮着（全图广播，谁都能来抢）--(拾取)--> 携带中（继续广播）
##   --(踏入安全区)--> 广播终止 ——(商人按 E)--> 结算成战地分。
## 携带者死了就掉脚边（`drop()`），重新变回"亮着的场上源"，这是截胡的落点（S-40）。
##
## 进 `global_marker` 组：核心和信号源的广播不该被锈雾 / 干扰吃掉（S-39、S-44），
## 小地图对这两类永远可见。

## 站着能搜 / 能捡的距离（和核心拾取 2.8 m 同宽）
const REACH := 2.8
## 两种源的 kind。和 `SignalService.KIND_*` 是同一个字符串，这里再写一遍而不是
## 引用过去：`SignalService` 要靠本类的名字去 `new()`，两边互相拿对方的常量会
## 变成全局类循环依赖，编译期直接过不去。常量本身由 `SignalService` 那边的
## 断言守住一致（`s9_signal_smoke`）。
const KIND_VALUABLE := "sig_valuable"
const KIND_SECRET := "sig_secret"
## BUG-224 口径收口：固定补给点（resource_depot 建筑）专用的 kind。
## 刻意不进 `SignalService.KINDS`：这一支不由 `spawn()` 生成、不 register 到
## 服务，因此不参与携带 / 截胡 / 安全区终止 / 商人交付，也不计入
## `max_active_valuable` 的定时刷新 —— 既有 SignalSource 玩法与撒点协议零改动。
## 它只是「靠近按 E → 打开补给领取界面 → 领完蓝叉熄灭」的补给点实体。
const KIND_SUPPLY := "sig_supply"
## BUG-224 / C4：本地直改背包只准在权威侧生效。只 preload 零依赖的
## net_defs.gd，不反向拖进 net_service.gd（避免编译期 preload 环）。
const NetDefsX := preload("res://games/duckov/scripts/net/net_defs.gd")

@export var sig_kind := KIND_VALUABLE
## true = 刷新即亮（珍贵物资）；false = 搜出才亮（机密文件）
@export var auto_lit := true
@export var amount := 1
@export var label_text := ""


static func kind_name(kind: String) -> String:
	if kind == KIND_SUPPLY:
		return "补给物资"
	return "珍贵物资" if kind == KIND_VALUABLE else "机密文件"


## 信号源在背包里的形态。现造（和 `LogiItems` 的加工链材料一个路子），不进战利品池。
## 定义点放这里而不是 `SignalService`：那边要 `new()` 本类，反过来读这边的静态
## 数据是顺的，本类再去读那边的常量就成环了。
static func data_for(kind: String) -> ItemData:
	match kind:
		KIND_VALUABLE:
			return LogiItems.material_item("sig_valuable", "珍贵物资",
				"高价值物资，带回安全区交给商人换战地分。携带中全图广播，会被截胡。",
				Color(0.86, 0.72, 0.24), "珍", 7.0, 520, 1)
		KIND_SECRET:
			return LogiItems.material_item("sig_secret", "机密文件",
				"翻出来的机密，搜出后才暴露位置。带回安全区有稳定回报。",
				Color(0.58, 0.80, 0.90), "密", 2.0, 380, 2)
		KIND_SUPPLY:
			return LogiItems.material_item("sig_supply", "补给物资",
				"补给点建筑里的物资，靠近按 E 打开补给领取界面领取。",
				Color(0.62, 0.78, 0.95), "补", 2.0, 260, 1)
	return null

var lit := false
var done := false
var carrier: Node = null
## BUG-224：整份补给是否被权威侧领空。世界真值；客户端由
## NetService 的 SUPPLY_CLAIM_EVENT 广播经 apply_claim_state() 对齐。
var claimed := false

var _svc: Node = null


func _ready() -> void:
	add_to_group("map_marker")
	add_to_group("global_marker")
	add_to_group("signal_source")
	if auto_lit:
		lit = true
	_build_mesh()


func _process(_delta: float) -> void:
	if carrier != null and is_instance_valid(carrier):
		global_position = carrier.global_position


func register(svc: Node) -> void:
	_svc = svc
	if svc != null and svc.has_method("register_source"):
		svc.call("register_source", self)
	if lit:
		_broadcast_lit()


# ---------------------------------------------------------------- 交互

## BUG-239：真实补给点(KIND_SUPPLY) auto_lit、永不设 done/carrier，靠近即成立；
## 故意不检查 claimed —— 领取后仍能靠近按 E 打开界面查看「已领取」状态，
## 与验收「领取后界面与物资状态同步更新」一致。E 分流由 player.gd 负责。
func can_interact(player: Node) -> bool:
	if player == null or done or carrier != null:
		return false
	return _dist(player) <= REACH


## 按 E。未亮 → 搜出（亮起来）；已亮 → 拾取（进背包 + 挂到携带者身上）。
## 返回 {"did":"search"/"take"/"none", "count":n}
func interact(player: Node) -> Dictionary:
	if not can_interact(player):
		return {"did": "none", "count": 0}
	if not lit:
		lit = true
		_broadcast_lit()
		print("[signal] 搜出 %s @ (%.0f, %.0f)" % [
			kind_name(sig_kind), global_position.x, global_position.z])
		return {"did": "search", "count": 0}
	var got := pick_up(player)
	if got <= 0:
		return {"did": "full", "count": 0}
	return {"did": "take", "count": got}


## C4：本进程是否跑权威模拟。没有联机服务（工具场景直接 new 一个 Player）
## 时按真处理，保持单机老逻辑零改动。
func _simulates_here() -> bool:
	var tree := get_tree()
	if tree == null:
		return true
	for n in tree.get_nodes_in_group(NetDefsX.GROUP_SERVICE):
		return NetDefsX.simulates(int(n.get("role")))
	return true


## 拾取：塞进背包，塞进去几个算几个（背包满就一个都拿不走，留在原地）。
func pick_up(player: Node) -> int:
	# BUG-224 / C4：纯客户端不再本地直改背包。领取只走
	# NetService 的「请求 → 权威结算 → 回执」链路（supply_ui.gd）；
	# 权威侧（含单机 / 内嵌服务器）保持老逻辑。
	if not _simulates_here():
		return 0
	if player == null or done or carrier != null:
		return 0
	var inv := LogiItems.pack_of(player)
	if inv == null:
		return 0
	var d := data_for(sig_kind)
	if d == null:
		return 0
	var left := VehicleItems.add_to(inv, d, amount)
	var got := amount - left
	if got <= 0:
		return 0
	amount = left
	lit = true
	if amount <= 0:
		carrier = player
	print("[signal] 拾取 %s x%d" % [kind_name(sig_kind), got])
	return got


# ---------------------------------------------------------------- BUG-224 补给领取

## 只读：可领物资清单。每行 {id, name, left}，供 supply_ui.gd 渲染列表。
## 与 authoritative_claim() / apply_claim_state() 共用同一份 amount 真值。
func supply_items() -> Array:
	var d := data_for(sig_kind)
	if d == null:
		return []
	return [{"id": d.id, "name": d.display_name, "left": maxi(amount, 0)}]


## 权威侧唯一落账口：扣库存 + 入背包 + 置领取状态。
## 只由 NetService._srv_supply_claim()（联机）或 supply_ui.gd（本机即权威）调用；
## 纯客户端绝不调用（C4）。返回带 "supply_claim": true 的回执字典。
func authoritative_claim(player: Node, item_id: String, count: int) -> Dictionary:
	if player == null or count <= 0 or item_id == "":
		return _claim_fail("bad_item")
	if claimed or done or carrier != null or amount <= 0:
		return _claim_fail("claimed")
	if not can_interact(player):
		return _claim_fail("out_of_reach")
	var d := data_for(sig_kind)
	if d == null or item_id != d.id:
		return _claim_fail("bad_item")
	var inv := LogiItems.pack_of(player)
	if inv == null:
		return _claim_fail("no_inventory")
	var want := mini(count, amount)
	var left := VehicleItems.add_to(inv, d, want)
	var got := want - left
	if got <= 0:
		return _claim_fail("no_space")
	amount -= got
	if amount <= 0:
		claimed = true
	_sync_claim_visual()
	print("[supply] 领取 %s x%d 剩余=%d claimed=%s" % [
		d.display_name, got, amount, str(claimed)])
	return {"ok": true, "reason": "", "got": got, "left": amount,
		"claimed": claimed, "item_id": item_id, "source": name, "supply_claim": true}


func _claim_fail(reason: String) -> Dictionary:
	return {"ok": false, "reason": reason, "got": 0, "left": maxi(amount, 0),
		"claimed": claimed, "source": name, "supply_claim": true}


## 纯客户端：把权威广播的领取状态落到本地这份 source 副本上。
## 只改 claimed / amount，不动 lit / done / carrier —— 蓝叉与交付语义不受影响。
func apply_claim_state(claimed_value: bool, left: int) -> void:
	claimed = claimed_value
	amount = maxi(left, 0)
	_sync_claim_visual()


## BUG-224 / BUG-239 ｜ 地图蓝叉熄灭的场景侧落点。
## 现在 map_ui.gd 的 supply 唯一来源是 signal_source 组里 sig_kind==KIND_SUPPLY
## 的真实 Depot，且 _append_station() 对所有 supply 行统一用 _supply_claimed() /
## SupplyUIX.is_claimed() 过滤（覆盖任意来源支，不再只作用于 lit_sources 一支）。
## 本函数仍作为双保险：领取完成后由实体自身退出 map_marker / landmark 两组，
## 让所有旧的 marker 旁路都熄灭。只改组隶属（显示），不动 claimed / amount 等
## 世界真值（C4）。注意 Depot 仍在 signal_source 组，靠 _supply_claimed() 过滤。
func _sync_claim_visual() -> void:
	if not claimed:
		return
	for g in ["map_marker", "landmark"]:
		if is_in_group(g):
			remove_from_group(g)


## 携带者死了 / 主动扔：掉脚边，重新变成可被别人捡的场上源
func drop() -> void:
	carrier = null
	lit = true


## 踏入安全区边界：只终止广播，东西还在身上，也不发奖（S-02）
func terminate() -> void:
	if not lit:
		return
	lit = false
	if _svc != null and _svc.has_method("on_source_terminated"):
		_svc.call("on_source_terminated", self)
	print("[signal] %s 广播终止（已进入安全区）" % kind_name(sig_kind))


## 交付完成：这份源变成战地分了，从场上收掉
func retire() -> void:
	done = true
	lit = false
	if _svc != null and _svc.has_method("unregister"):
		_svc.call("unregister", self)
	queue_free()


func label() -> String:
	if label_text != "":
		return label_text
	# BUG-239：固定补给点用专门的点位名 + 已领取态文案，界面 / HUD 一眼可辨。
	if sig_kind == KIND_SUPPLY:
		return "补给点（已领取）" if claimed else "补给点"
	var base := kind_name(sig_kind)
	if done:
		return base + "（已交付）"
	if carrier != null:
		return base + "（携带中）" if lit else base + "（已终止）"
	return base if lit else "未搜查的容器"


func prompt() -> String:
	# BUG-239：真实补给点靠近时给明确交互提示；领取后提示已领取而非仍可领取。
	if sig_kind == KIND_SUPPLY:
		return "按 E 查看补给（已领取）" if claimed else "按 E 领取补给"
	if not lit:
		return "按 E 搜查"
	return "按 E 拾取 %s" % kind_name(sig_kind)


# ---------------------------------------------------------------- 内部

func _dist(player: Node) -> float:
	var p := player as Node3D
	if p == null:
		return INF
	return Vector2(p.global_position.x - global_position.x,
		p.global_position.z - global_position.z).length()


func _broadcast_lit() -> void:
	if _svc != null and _svc.has_method("on_source_lit"):
		_svc.call("on_source_lit", self)


## 一个小箱子：珍贵物资是金红的，机密文件是淡蓝的。
func _build_mesh() -> void:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(0.7, 0.5, 0.5)
	mi.mesh = box
	var m := StandardMaterial3D.new()
	m.albedo_color = (Color(0.86, 0.66, 0.20) if sig_kind == KIND_VALUABLE
		else Color(0.45, 0.70, 0.86))
	m.roughness = 0.7
	mi.material_override = m
	mi.position = Vector3(0.0, 0.25, 0.0)
	add_child(mi)
