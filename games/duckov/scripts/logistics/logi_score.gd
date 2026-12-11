class_name LogiScore
extends Node
## 战地分（后勤的出口）：金币 + 驾驶经验 + 工程经验。
##
## 为什么单独一个节点而不是塞进 `LogiService`：后勤账本记的是"场上有多少
## 货"，这里记的是"你挣了多少"。前者是全场唯一的，后者按人记（多人时每人
## 一份）。这一版是单机，所以场上就一份，但接口按"每人一份"留的。
##
## **不开商店、不做货币系统**：金币目前只有一个花法——付 NPC 托运费
## （`spend`）。经验也只是记个数，没有等级曲线（S9 才谈持久化 / 成长）。
## 这是设计边界，不是没做完：后勤不该把一个新的经济系统拽进项目里。
##
## **S-65 之后 `coins` 不再是第二套货币**：读写都落在通用钱包 `Wallet` 上
##（和 `InventoryComponent.money` 同一本账），后勤这一份只是它的一个视图。
## 于是全仓只有一种钱：商店买卖、任务收支、GM 加钱、后勤交货统统进同一本账，
## 死亡只掉货不掉钱。

signal changed

const GROUP := "logi_score"

## 金币：挂上钱包之后读写都走钱包；没挂才落本地（自检 / 单独跑后勤时用）。
var coins: float:
	get:
		if _wallet_id >= 0:
			return float(Wallet.balance_of(_wallet_id))
		return _coins_local
	set(v):
		if _wallet_id >= 0:
			Wallet.set_balance(_wallet_id, maxi(int(v), 0))
		else:
			_coins_local = maxf(v, 0.0)

var _coins_local := 0.0
## -1 = 这份战地分不挂钱包。`bind_wallet()` = true 时自动挂本机玩家。
var _wallet_id := -1

var drive_exp := 0.0
var eng_exp := 0.0
## 记三个计数，GM 面板看一眼就知道这一局后勤跑得动跑不动
var delivered := 0.0
var hauled := 0.0
var batches := 0
## 信号源交付份数（S9 · S-44 / S-45）
var signals_delivered := 0


func _ready() -> void:
	add_to_group(GROUP)
	# 服务可能比本节点晚进树，所以晚一帧再挂
	_bind.call_deferred()


func _bind() -> void:
	var s := LogiService.of(get_tree())
	if s == null:
		return
	if not s.batch_done.is_connected(_on_batch):
		s.batch_done.connect(_on_batch)
	_bind_wallet()


## 把这份金币挂到本机玩家的通用钱包上。挂上之后后勤的收入与开销
##（交货入账、NPC 托运费）动的就是那一本账 —— 这是 S-65 的收口点。
func _bind_wallet() -> void:
	if _wallet_id >= 0:
		return
	var tree := get_tree()
	if tree == null:
		return
	var p := tree.get_first_node_in_group("player") as Player
	if p == null:
		return
	_wallet_id = p.net_id


## 自检 / GM 面板用：现在挂的是谁的账（-1 = 没挂，走本地兜底）。
func wallet_id() -> int:
	return _wallet_id


static func of(tree: SceneTree) -> LogiScore:
	if tree == null:
		return null
	for n in tree.get_nodes_in_group(GROUP):
		var s := n as LogiScore
		if s != null:
			return s
	return null


# ---------------------------------------------------------------- 挣

## 往据点投了 n 单位补给。返回这一笔的金币（面板拿它打提示）。
func add_deliver(units: float) -> float:
	var c := LogiTransport.coins_for_deliver(units)
	coins += c
	delivered += units
	changed.emit()
	return c


## 跑了运输：units 个单位走了 meters 米。金币 + 驾驶经验都在这里发。
func add_haul(units: float, meters: float) -> float:
	var c := LogiTransport.coins_for_haul(units, meters)
	coins += c
	drive_exp += LogiTransport.drive_exp(units)
	hauled += units
	# 【B 战地分轨】运送是七类动作之一（§9.1）。金币走 A 轨即时到账，
	# 分数累积到局末才分流 —— 两条轨记的是同一次运输的两笔账。
	# 记在**挂着钱包的那个人**头上（单机就是本机玩家），别记成 0 号那份。
	EconomyService.score("haul", maxf(units, 0.0), maxi(_wallet_id, 0))
	changed.emit()
	return c


## 精炼完成一批（`LogiService.batch_done` 自动挂上来）
func add_batch() -> void:
	coins += LogiTransport.coins_for_batch()
	eng_exp += LogiTransport.eng_exp_per_batch()
	batches += 1
	changed.emit()


func _on_batch(_site_id: String, _kind: String, _amount: float) -> void:
	add_batch()


## 交付了 n 份信号源。金币和经验都由 `SignalService` 算好传进来——
## 这里只记账，不定价（定价属于信号源那条规则，不该塞进后勤账本）。
func add_signal(count: int, coin: float, drive: float, eng: float) -> void:
	coins += coin
	drive_exp += drive
	eng_exp += eng
	signals_delivered += count
	changed.emit()


# ---------------------------------------------------------------- 花

## 付钱（目前只有托运用）。钱不够返回 false，一分不扣。
func spend(amount: float) -> bool:
	if amount <= 0.0:
		return true
	if coins + 0.0001 < amount:
		return false
	coins -= amount
	changed.emit()
	return true


func can_afford(amount: float) -> bool:
	return coins + 0.0001 >= amount


# ---------------------------------------------------------------- 读数

func dump() -> String:
	return "金币 %.0f · 驾驶经验 %.1f · 工程经验 %.1f ｜ 投递 %.0f 单位 · 运输 %.0f 单位 · 精炼 %d 批" % [
		coins, drive_exp, eng_exp, delivered, hauled, batches]


func label() -> String:
	return "战地分 金币%.0f 驾驶%.1f 工程%.1f" % [coins, drive_exp, eng_exp]
