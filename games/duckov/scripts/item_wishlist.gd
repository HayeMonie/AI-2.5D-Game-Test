class_name ItemWishlist
extends RefCounted
## N 键的"想要的清单"（SYS.2 / S-07）。
##
## 鸭科夫里有一份 `ItemWishlist`（IL 42657），玩家在背包里按 N 把某一类物品
## 加进"想要的"清单，之后在商店 / 战利品界面上这类物品会带一个 ★ 角标，
## 方便一眼认出要不要捡。存档键是 `ItemWishlist_Manual`（手动加的那一份）。
##
## 本项目还没有存档系统，所以这份清单是**进程内的静态表**：按 `data.id`
## 记，退出即丢。等存档落地，只要把 `_manual` 序列化到 `ItemWishlist_Manual`
## 这一个键里即可，调用点（`InventoryComponent.mark_cell` / `is_marked`
## 与背包 UI 的 ★ 角标）一个字都不用改。
##
## 清单记的是**物品 id 而不是格子下标**：同一种物品不管放在哪一格、身上
## 有几堆，标记状态都是同一份（原作也是按 Item TypeID 记的）。

## 原作存档键，序列化时直接用它做 key。
const SAVE_KEY := "ItemWishlist_Manual"

static var _manual: Dictionary = {}


## 加 / 移出，返回加入后的状态（true = 现在在清单里）。
static func toggle(item_id: String) -> bool:
	if item_id == "":
		return false
	if _manual.has(item_id):
		_manual.erase(item_id)
		return false
	_manual[item_id] = true
	return true


static func mark(item_id: String, on: bool) -> void:
	if item_id == "":
		return
	if on:
		_manual[item_id] = true
	elif _manual.has(item_id):
		_manual.erase(item_id)


static func is_marked(item_id: String) -> bool:
	return item_id != "" and _manual.has(item_id)


## 按物品资源判（背包里用的是这一个，省得调用方先取 id）。
static func is_marked_data(data: ItemData) -> bool:
	return data != null and is_marked(data.id)


## 清单里的全部 id（UI 过滤 / 存档导出用）。
static func ids() -> Array[String]:
	var out: Array[String] = []
	for k in _manual:
		out.append(String(k))
	out.sort()
	return out


static func size() -> int:
	return _manual.size()


## 清干净（换档 / 测试用）。
static func clear() -> void:
	_manual.clear()


## 存档落地时用：把整份清单换成给定的 id 列表。
static func restore(item_ids: Array) -> void:
	_manual.clear()
	for k in item_ids:
		var sid := String(k)
		if sid != "":
			_manual[sid] = true
