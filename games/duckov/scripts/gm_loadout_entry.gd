class_name GmLoadoutEntry
extends Resource
## GM 一键配装里的一行：一件物品 + 数量 + 想塞进哪个槽位。
##
## 只服务 GM 面板（`gm_panel.gd`），正式流程不读它。条目本身不改物品表，
## 物品增删后这里要手工跟着动。

## 要发的东西；编辑器里直接拖 `data/items/**` 下的物品 .tres
@export var item: ItemData = null
## 数量。可穿戴的（枪 / 甲 / 盔 / 包）只有第 1 件会穿到槽上，多出来的进背包
@export var count := 1
## 目标槽位（ItemDefs.EquipSlot 的值）：-1 = 交给 InventoryComponent._pick_equip_slot 挑
@export var slot: int = -1
