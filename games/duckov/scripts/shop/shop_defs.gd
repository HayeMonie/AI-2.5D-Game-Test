class_name ShopDefs
extends RefCounted
## 商店数值口径（SYS.4 · S-18 / S-19）。
##
## 每一条都照搬本体 `TeamSoda.Duckov.Core.cs` 里 `StockShop` 那一大段
## （`ConvertPrice` / `DoRefreshStock` / `Buy` / `Sell`），本项目**不加任何
## 平衡系数**：S-20（通胀调节）明确不做，价格多少就是多少，改数值只能改
## `docs/ref/data/shops.json` 那张本体导表再重跑生成器。
##
## 这里只放"怎么算"，不放"现在有几件"——后者是运行时的活，在 `ShopService`。

## 本体现金物品的 Tag。不要硬编码本体 TypeID 451：我们这边的物品表是
## 自己的 id 空间，靠 Tag 找才有解耦。
const TAG_MONEY := "Money"

## 好感度（本体 `Favor` / 声望折扣）总开关。默认关：本体那一套好感度曲线
## 没有导出，凭空造一条等于自己发明数值。留着接口，等有数据了填进
## `favor_factor()` 就行，调用点一个都不用改。
static var favor_enabled := false


## 买 / 卖的成交价。
##   raw      = 物品单价 × 数量（本体 `Item.GetValue()` 的结果再乘 count）
##   买价     = 本店有这一行 ? floor(raw × 本行 price_factor) : raw
##   卖价     = floor(raw × 本店 sell_factor × 供给系数)
## 供给系数（WorldX 经济 §6.2）由 `EconomyService` 出：同一品类近期卖得越多、
## 商人收得越便宜，停手后按表回落。没有经济服务在跑时它是 1.0（和从前一致）。
## 本体对"本店没上架的东西"按原价收（`ConvertPrice` 里 entry 为 null 的分支），
## 玩家从别处带来的东西卖给商人时走的就是这条。
static func convert_price(raw_value: int, count: int, entry: ShopEntryData,
		shop: ShopData, selling: bool, category: Variant = null) -> int:
	var raw := float(raw_value * maxi(count, 1))
	if selling:
		var f := 0.5 if shop == null else shop.sell_factor
		return int(floor(raw * f * EconomyService.supply_of(category)))
	if entry == null:
		return int(raw)
	return int(floor(raw * entry.price_factor * favor_factor()))


## 好感度系数。开关关着时恒为 1.0，所以开着面板和关着面板算出来一样。
static func favor_factor() -> float:
	return 1.0


## 一次能买几个：不可堆叠的东西一次只能一个（本体 `Buy` 里
## `if (!item.Stackable) amount = 1`）。
static func buy_amount(data: ItemData, want: int) -> int:
	var n := maxi(want, 1)
	if data == null or not data.is_stackable():
		return 1
	return n


## 本体现金物品（Tag "Money" 的那一条）。找不到返回 null —— 那时
## `return_cash` 的商店直接折成钱袋里的钱，不让卖出凭空蒸发。
static func cash_item() -> ItemData:
	for d in ItemRegistry.items():
		if d != null and d.has_tag(TAG_MONEY):
			return d
	return null


## 商人显示名：生成器已经算好存进 `display_name`，这里只在表没生成
## （或被人手改成空）时兜一次本地化候选链，免得 UI 上出现空白。
static func merchant_name(shop: ShopData) -> String:
	if shop == null:
		return ""
	if shop.display_name != "":
		return shop.display_name
	return Loc.merchant_name(shop.merchant_id, shop.display_name_key)


## 这一行现在能不能在架上（本体 `Entry.Show` + 任务解锁）。
## 任务解锁的判定：`force_unlock` 无视；本店 path_id 不在"任务才解锁的货架"
## 名单里就永远在架上；在名单里就要等 `ShopService.unlock_by_quest()`。
static func entry_unlocked(shop: ShopData, entry: ShopEntryData,
		unlocked: Dictionary) -> bool:
	if entry == null:
		return false
	if entry.force_unlock:
		return true
	if shop == null or not ShopRegistry.is_quest_unlock(shop.path_id):
		return true
	return bool(unlocked.get(shop.path_id, false))


## 刷新时摇一次：0 < possibility < 1 的行摇不中就不上架（本体
## `DoRefreshStock`）。possibility <= 0 或 >= 1 都当成"必出"，
## 和本体一样（本体只在 `possibility < 1` 时才摇）。
static func roll_show(entry: ShopEntryData) -> bool:
	if entry == null:
		return false
	if entry.possibility <= 0.0 or entry.possibility >= 1.0:
		return true
	return randf() <= entry.possibility
