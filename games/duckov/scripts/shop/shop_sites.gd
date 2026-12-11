class_name ShopSites
extends Resource
## 世界商人摆点表（`data/shops/shop_sites.tres`，由 gen_shop_data.gd 生成）。
##
## 和 `LogiSites` 一个路子：摆点写进资源、不写进代码，想挪位置改表就行。
## 每条 = {id, path_id, merchant_id, name, pos: Vector2, safe: bool}。
## 表里 32 家商店在两个安全区各摆一套（64 条 site），两个区的货与价完全一致。
## BUG-235：这 64 条只是摆点记录，main.gd 按阵营合并成 1 个统一商人实体
## （每阵营 1 个），全品类货架由 UNIFIED_MERCHANT_ID 聚合、按 ItemDefs.Category
## 页签切换；不再按 site 逐条生成实体。C5：本资源仍由 shop_registry.gd:28 的
## load() 读取，导出 .pck 变 .tres.remap 不受影响。

@export var display_name := ""
@export var sites: Array[Dictionary] = []
@export var note := ""
