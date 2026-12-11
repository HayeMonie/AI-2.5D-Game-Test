class_name Wallet
extends RefCounted
##
## 通用金币账户（WorldX 经济 §4：本作只有一种货币 —— 金币 Gold）。
## 每个玩家开局 800000，且**死亡不清零**：钱在钱包里，不在背包里，
## 死亡清的是身上的货（`player._drop_corpse`），掉不走钱。
##
## 为什么要单独开一层，而不是继续把钱挂在 `InventoryComponent.money` 上：
## 背包是"身上带着的东西"，它的语义天然会被掉落 / 尸体 / 容器复用；
## 钱是"这个人的存款"，应该有一个不会被掉落逻辑顺手清掉的归处。
## 分层之后，所有花钱的地方（商店买卖、维修、任务交钱、任务奖励）
## 仍旧只认 `InventoryComponent.money`，由它代读到钱包 —— 一处接入，全局生效。
##
## 联网时按 `net_id` 分账：每个人各有自己的一份开局金币，互不牵连。
## key 0 = 单机 / 本机玩家。

## 开局发放额。这是通用现金的默认量级，改这里就等于改全玩家的起手资金。
const START_GOLD := 800000

## net_id -> int。懒发放：第一次问起某个 id 时它才有账，所以"每个玩家
## 默认 800000"不需要额外的初始化流程，谁先来谁先拿到。
static var _accounts: Dictionary = {}


## 某个人的余额。没见过这个 id 就按开局额开户。
static func balance_of(net_id: int = 0) -> int:
	if not _accounts.has(net_id):
		_accounts[net_id] = START_GOLD
	return int(_accounts[net_id])


## 直接定账（负数一律夹到 0 —— 现金不允许欠账）。
static func set_balance(net_id: int, amount: int) -> void:
	_accounts[net_id] = maxi(amount, 0)


## 增减。返回成交后的余额，方便调用处直接拿去打提示。
static func add(net_id: int, amount: int) -> int:
	set_balance(net_id, balance_of(net_id) + amount)
	return balance_of(net_id)


## 回到开局额（自检 / 重开一局用）。不清户，只是把数字拨回去。
static func reset(net_id: int = 0) -> void:
	_accounts[net_id] = START_GOLD
