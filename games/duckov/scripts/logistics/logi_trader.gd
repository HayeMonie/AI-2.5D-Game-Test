class_name LogiTrader
extends Node3D
## 商人 / 回收口（S9 · SYS.1c · S-44 / S-45 / S-46）。
##
## 为什么单独一类站点而不复用仓库：仓库是**公共池**（谁都能存可取、有单笔上限），
## 商人是**结算口**（把信号源换成战地分和经验，货直接进安全区总库）。两件事的规则
## 完全不同，塞进一个面板只会两边都说不清。
##
## 三条设计边界（都是刻意的）：
##   · 商人**不进 `LogiService` 账本**：一进账本就会被 `submit()` 当成"可存货站点"，
##     于是玩家能把锈料直接卖给商人——那等于给后勤链开了一条跳过精炼的捷径；
##   · **踏入安全区边界不发奖**（S-02）：边界只终止信号源广播，奖励必须在商人 /
##     回收口按 E 才发。否则"苟进圈"就等于"送到家"，护送段就没了；
##   · 交付后的物资进**安全区总库**（公共库存），不进个人背包——避免"谁抢到归谁"。

## 站着能交付的距离（和仓库同宽，玩家不用记两套距离）
const REACH := 5.0
const LogiVisual := preload("res://games/duckov/scripts/logistics/logi_visual_catalog.gd")

@export var site_id := ""
## true = 安全区母基地的商人；false = 前线回收口（只能交，价格打折）
@export var safe := true
## 前线回收口的结算折扣（安全区商人 = 1.0）
@export var pay_mult := 1.0

var _body: Node3D = null


func _ready() -> void:
	add_to_group("logi_site")
	# S9 的信号源交付链在 v1 / v2 档位共用这一个实体；v2 的 trader 棚子
	# 不进账本，也不接管 E，不能因为切档把唯一的结算口藏掉。
	add_to_group("logi_shared_site")
	add_to_group("map_marker")
	_build_mesh()


func reach() -> float:
	return REACH


# ---------------------------------------------------------------- 交付

## 把身上带的所有信号源在这里结算。返回 {"count", "coins", "kinds"}。
## 没有信号源服务 / 身上没东西都是 count=0（调用方自己决定要不要提示）。
func deliver(player: Node) -> Dictionary:
	var empty := {"count": 0, "coins": 0.0, "kinds": [] as Array[String]}
	if player == null:
		return empty
	var sig := SignalService.of(get_tree())
	if sig == null:
		push_warning("[logi] 没有 SignalService，%s 收不了信号源" % site_id)
		return empty
	var out := sig.deliver_carried(player, site_id, pay_mult if pay_mult > 0.0 else 1.0)
	# 【A 货运轨】金币在 SignalService 里即时进了钱包（`LogiScore.coins` 现在挂钱包）；
	# 【B 战地分轨】"护送"这一路的分在这里一起记 —— 送到了才算数。
	if int(out.get("count", 0)) > 0:
		EconomyService.score("escort", float(out.get("count", 0)), _net_of(player))
	return out


func _net_of(player: Node) -> int:
	return 0 if player == null else int(player.get("net_id"))


## 身上现在能交几个（面板 / 提示条用）
func carried_count(player: Node) -> int:
	if player == null:
		return 0
	var sig := SignalService.of(get_tree())
	return 0 if sig == null else sig.carried_count(player)


func label() -> String:
	return "%s %s" % [site_id, "商人" if safe else "回收口"]


func logi_prompt() -> String:
	# BUG.62：文案统一到横幅 raid_zone.gd HINT_SAFE / raid_defs.gd PHASE_UNLOAD
	# 的「卸货」口径，避免「按 E 交货 / 交付信号源」与「按 E 卸货」对不上。
	var who := "商人" if safe else "前线回收口"
	var pl := _nearest_player()
	if pl == null:
		return "按 E 卸货（%s · 设施交互点 5 m 内）" % who
	var n := carried_count(pl)
	if n <= 0:
		return "按 E 卸货（身上没有货物）· %s" % who
	return "按 E 卸货 %d 份货物 · %s" % [n, who]


func _nearest_player() -> Node:
	var tree := get_tree()
	if tree == null:
		return null
	for n in tree.get_nodes_in_group("player"):
		return n
	return null


# ---------------------------------------------------------------- 内部

## 一个摊子：雨棚 + 柜台 + 一块招牌。安全区刷成蓝灰，前线是土黄。
func _build_mesh() -> void:
	_body = Node3D.new()
	_body.name = "Body"
	add_child(_body)
	if LogiVisual.attach(_body, "trader", "safe" if safe else "front"):
		return
	var cloth := _mat(Color(0.32, 0.44, 0.52) if safe else Color(0.52, 0.44, 0.26))
	var frame := _mat(Color(0.24, 0.26, 0.29))
	var crate := _mat(Color(0.40, 0.36, 0.28))
	_body.add_child(_box(Vector3(3.0, 0.22, 2.2), frame, Vector3(0.0, 0.11, 0.0)))
	# 柜台
	_body.add_child(_box(Vector3(2.6, 0.9, 0.7), crate, Vector3(0.0, 0.55, 0.6)))
	# 四根棚柱 + 顶棚
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_body.add_child(_box(Vector3(0.14, 2.4, 0.14), frame,
				Vector3(sx * 1.3, 1.3, sz * 0.9)))
	_body.add_child(_box(Vector3(3.0, 0.16, 2.2), cloth, Vector3(0.0, 2.6, 0.0)))
	# 招牌
	_body.add_child(_box(Vector3(0.12, 0.7, 1.4), cloth, Vector3(0.0, 3.05, 0.0)))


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
