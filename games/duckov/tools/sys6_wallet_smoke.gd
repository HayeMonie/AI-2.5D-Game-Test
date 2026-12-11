extends Node3D
## SYS.6 通用现金钱包（WorldX 经济 §4）真机烟雾测试。
##
## 不搭替身：跑**真实主场景**（真玩家 + 真 ShopService + 真商人 + 真死亡结算），
## 只验四件事：
##   ① 每个玩家开局 800000，且各人有各人的一本账
##   ② 捡现金物品 / 商店花钱走的是同一本账（不是新增一个钱袋）
##   ③ **死亡不清零** —— 掉的是身上的货，钱留在钱包里
##   ④ 现金不会变负数
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         res://games/duckov/tools/sys6_wallet_smoke.tscn

const MAIN_SCENE := "res://games/duckov/scenes/main.tscn"
## 开局发放额。这里跟着 `Wallet.START_GOLD` 写死一份：数字变了测试就该红，
## 而不是悄悄跟着变。
const WANT_START := 800000

var _asserts := 0
var _fails := 0
var _player: Player = null
var _inv: InventoryComponent = null
var _svc: ShopService = null
var _merchant: ShopMerchant = null


func _ready() -> void:
	add_child((load(MAIN_SCENE) as PackedScene).instantiate())
	# 主场景要几帧才把玩家、商人、服务都挂好
	await _sec(3.0)
	if not _gather():
		print("[sys6-wallet-smoke] 冒烟失败：场景没起来")
		get_tree().quit(1)
		return
	_phase_start()
	_phase_same_book()
	# 死亡那段要等尸体落地再验，必须 await，不然会在它之前就把场景退掉
	await _phase_death()
	_phase_floor()
	print("[sys6-wallet-smoke] 断言=%d 失败=%d" % [_asserts, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _gather() -> bool:
	_player = get_tree().get_first_node_in_group("player") as Player
	_svc = ShopService.of(get_tree())
	if _player != null:
		_inv = _player.get_inventory()
	for n in get_tree().get_nodes_in_group("shop_site"):
		var m := n as ShopMerchant
		if m == null or m.shop() == null:
			continue
		if _svc != null and _svc.visible_entries(m.shop()).is_empty():
			continue
		_merchant = m
		break
	print("[sys6-wallet-smoke] 捞到：玩家=%s 背包=%s ShopService=%s 商人=%s"
		% [str(_player != null), str(_inv != null), str(_svc != null),
			str(_merchant != null)])
	if _player == null or _inv == null or _svc == null or _merchant == null:
		print("[sys6-wallet-smoke] 主场景没跑起来，测不了")
		_fails += 1
		return false
	return true


# ---------------------------------------------------------------- ① 开局

func _phase_start() -> void:
	print("[sys6-wallet-smoke] --- ① 开局发放 ---")
	_check("开局现金 %d" % WANT_START, _inv.money == WANT_START,
		"实际 %d" % _inv.money)
	_check("背包读的就是钱包那本账",
		_inv.money == Wallet.balance_of(_player.net_id),
		"inv=%d wallet=%d" % [_inv.money, Wallet.balance_of(_player.net_id)])
	# "每个玩家"：换一个 net_id 就该是另一个人的另一份开局额
	_check("换一个 net_id 也是 %d" % WANT_START,
		Wallet.balance_of(4096) == WANT_START,
		"实际 %d" % Wallet.balance_of(4096))
	Wallet.add(4096, -1)
	_check("两个人各是一本账，互不影响",
		Wallet.balance_of(4096) == WANT_START - 1 and _inv.money == WANT_START,
		"他=%d 我=%d" % [Wallet.balance_of(4096), _inv.money])
	# 没挂钱包的组件（敌人 / 尸体 / 容器）不能平白拿到开局额
	var loose := InventoryComponent.new()
	_check("没挂钱包的组件仍是 0", loose.money == 0, "实际 %d" % loose.money)
	loose.free()


# ---------------------------------------------------------------- ② 同一本账

func _phase_same_book() -> void:
	print("[sys6-wallet-smoke] --- ② 进账 / 出账都进同一本账 ---")
	var cash := ItemRegistry.item_by_id("cash")
	if cash == null:
		_check("现金物品在表里", false, "item_by_id(\"cash\") = null")
		return
	var before := _inv.money
	_inv.pickup(cash, 100)
	var idx := _inv.backpack.first_index_of(cash)
	var ok := idx >= 0 and _inv.use_cell(idx)
	_check("捡到的现金进账", ok and _inv.money > before,
		"%d -> %d" % [before, _inv.money])
	_check("进账记在钱包里",
		Wallet.balance_of(_player.net_id) == _inv.money,
		"wallet=%d" % Wallet.balance_of(_player.net_id))

	# 商店买东西：扣的必须是同一个数字，不能在背包之外另起一本
	var entries := _svc.visible_entries(_merchant.shop())
	var item_id := ""
	for e in entries:
		# `visible_entries` 已经把没货 / 被任务锁的行滤掉了，这里直接取第一行
		if e != null and not e.item_id.is_empty():
			item_id = e.item_id
			break
	if item_id.is_empty():
		_check("商人有货可买", false, "visible_entries=%d" % entries.size())
		return
	var money_before := _inv.money
	var r := _svc.buy(_merchant.shop(), _inv, item_id, 1)
	_check("买入成交", bool(r.get("ok", false)), str(r.get("reason", "")))
	var price := int(r.get("price", 0))
	_check("买东西扣的是同一本账",
		_inv.money < money_before and Wallet.balance_of(_player.net_id) == _inv.money,
		"%d -> %d（价 %d）" % [money_before, _inv.money, price])


# ---------------------------------------------------------------- ③ 死亡

func _phase_death() -> void:
	print("[sys6-wallet-smoke] --- ③ 死亡只掉货、不掉钱 ---")
	var money_before := _inv.money
	var movable := _movable_count()
	# 出生点在自己的安全区里（S-37 区内免疫），`hurt` 会直接把伤害挡掉，
	# 自杀必须先把人挪到区外 —— 这是规则生效的证据，不是测试的漏洞。
	_player.global_position += Vector3(600.0, 0.0, 600.0)
	await get_tree().process_frame
	_player.debug_suicide()
	await _sec(1.5)
	_check("死亡结算过了（地上有尸体）",
		get_tree().get_nodes_in_group("wreck").size() > 0,
		"wreck=%d" % get_tree().get_nodes_in_group("wreck").size())
	# 尸体上确实带走了东西（绑定 / sticky 那几件按 §4.4 留在身上，不算）
	var on_corpse := 0
	for w in get_tree().get_nodes_in_group("wreck"):
		var c := w as Corpse
		if c != null and int(c.source) == int(Corpse.Source.PLAYER):
			on_corpse += c.items.size()
	_check("掉的东西落在尸体上", on_corpse > 0, "尸体上 %d 件" % on_corpse)
	_check("身上的货掉了", _movable_count() < movable or movable == 0,
		"%d -> %d" % [movable, _movable_count()])
	_check("钱一分没少", _inv.money == money_before,
		"%d -> %d" % [money_before, _inv.money])
	_check("钱包里也还在", Wallet.balance_of(_player.net_id) == money_before,
		"wallet=%d" % Wallet.balance_of(_player.net_id))


## 只数**能转手**的那部分（`_strip_carried` 会跳过 bound / sticky），
## 开局那套东西多半是 sticky，全数的话死前后都是同一个数，看不出掉没掉。
func _movable_count() -> int:
	var n := 0
	if _inv.backpack != null:
		for i in _inv.backpack.cells.size():
			var s := _inv.backpack.get_stack(i)
			if s != null and not s.is_empty():
				if s.data != null and (s.data.bound or s.data.sticky):
					continue
				n += 1
	if _inv.equipment != null:
		for key in _inv.equipment.slots:
			var st := _inv.equipment.get_stack(int(key))
			if st != null and not st.is_empty():
				if st.data != null and (st.data.bound or st.data.sticky):
					continue
				n += 1
	return n


# ---------------------------------------------------------------- ④ 不为负

func _phase_floor() -> void:
	print("[sys6-wallet-smoke] --- ④ 现金不为负 ---")
	_inv.money = -9999
	_check("负数夹成 0", _inv.money == 0, "实际 %d" % _inv.money)
	Wallet.add(_player.net_id, WANT_START)
	_check("钱包能给回来", _inv.money == WANT_START,
		"实际 %d" % _inv.money)


func _check(title: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	print("  %-56s %s  %s" % [title, "OK" if ok else "BAD", detail])


func _sec(t: float) -> void:
	var end := Time.get_ticks_msec() + int(t * 1000.0)
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame
