class_name ShopDatabase
extends Resource
## 全部商店 + 一批"任务才解锁的货架"（`quest_unlocks`）。
## 由 `tools/gen_shop_data.gd` 从 `docs/ref/data/shops.json` 生成，
## 之后在编辑器里改也行，改坏了重跑生成器覆盖回来。

@export var shops: Array[ShopData] = []
## 本体 `quest_unlocks` 里那些 path_id：命中这些货架的任务奖励走
## `UnlockStockItem`，由 QuestService 调 `ShopService.unlock_by_path()` 打开。
@export var quest_unlock_paths: Array[int] = []
@export var note := ""
