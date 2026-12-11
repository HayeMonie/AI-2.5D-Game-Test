class_name ShopEntryData
extends Resource
## 一家商店货架上的一行（本体 `StockShop.Entry`）。
##
## 全部字段照搬本体，不做任何"平衡性修正"：`price_factor` 是买价乘数，
## `possibility` 是每次刷新时这一行出现的概率，`max_stock` 是刷满时的数量。
## `item_id` 是我们 `data/items` 里的 id；本体那 1580 条物品里有 312 条
## 我们没有对应资源（多半是我们没做的口径子弹 / Boss 专属配件），生成器
## 会把 `item_id` 留空并写进审计，运行时这一行自然不显示。

## 我们这边的物品 id；空 = 本体有但我们没生成，运行时跳过
@export var item_id := ""
## 本体的 Item TypeID，对拍 / 查表用
@export var type_id := 0
## 本体导表时给的中文名（物品表里有就用物品表的，审计时对照）
@export var zh := ""
## 刷新一次摆几个
@export var max_stock := 1
## 买价 = floor(物品原价 × 这个系数)
@export var price_factor := 1.0
## 0~1 之间才有意义：刷新时摇不中这一行就不上架
@export var possibility := 1.0
## 无视任务解锁，永远在架上
@export var force_unlock := false
@export var lock_in_demo := false
