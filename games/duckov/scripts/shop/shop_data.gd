class_name ShopData
extends Resource
## 一家商店（本体 `StockShop`）。字段一一对应本体导出的 `shops.json`：
## `merchant_id` 决定用哪张货架表（profiles），`path_id` 是本体的唯一编号，
## `sell_factor` 是卖价乘数，`return_cash` 决定卖出时给现金物品还是直接进钱袋。

@export var merchant_id := ""
@export var path_id := 0
## UI 上显示的名字：本体给的 display_name_key 查不到就退回 merchant_id
@export var display_name_key := ""
@export var display_name := ""
## 卖价 = floor(物品原价 × 这个系数)。本体 0.4~0.52
@export var sell_factor := 0.5
## 本体多久刷新一次货架（小时）。本轮只做手动刷新，先留着给以后接定时器
@export var refresh_after_hours := 0.0
@export var refresh_stock_on_start := false
@export var return_cash := false
@export var account_available := false
@export var entries: Array[ShopEntryData] = []
## 载具商人专用货架。普通物品店为空；载具商人的商品不走 `entries`，
## 因为载具不是 ItemData，购买后要落成世界里的 Vehicle。
@export var vehicle_entries: Array[VehicleShopEntryData] = []


func label() -> String:
	if display_name != "":
		return display_name
	return merchant_id


## 这一行在不在架上（本体 `Entry.Show` 由刷新决定，这里先看有没有物品）
func entry_for(item_id: String) -> ShopEntryData:
	for e in entries:
		if e != null and e.item_id == item_id:
			return e
	return null


## BUG.2：客户端 / 服务器物品表版本不完全一致时，item_id 可能只在一端解析得到；
## 本体 TypeID 是两端都有的稳定键，用它回退到本端真正上架的那一行。
func entry_for_type(type_id: int) -> ShopEntryData:
	if type_id <= 0:
		return null
	for e in entries:
		if e != null and e.type_id == type_id and e.item_id != "":
			return e
	return null


## 这家店是不是载具商人。UI 与结算都按这个判分支。
func is_vehicle_shop() -> bool:
	return not vehicle_entries.is_empty()


## 载具货架上的一行；不在架上返回 null。
func vehicle_entry_for(vehicle_id: String) -> VehicleShopEntryData:
	for e in vehicle_entries:
		if e != null and e.vehicle_id == vehicle_id:
			return e
	return null
