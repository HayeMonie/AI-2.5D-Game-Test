class_name VehicleShopEntryData
extends Resource
## 载具商人货架上的一款车。
##
## 载具不是 `ItemData`，不能走 `ShopEntryData.item_id` 那一套入包结算；
## 这里只保存“卖哪一档、多少钱”，车型数值仍以 `VehicleDefs` 为唯一真相源。

## `VehicleDefs.DEFS` 里的档位 id，例如 `vehicle_sedan`
@export var vehicle_id := ""
## 购买价（金币，直接从 Wallet 扣）
@export var price := 0
