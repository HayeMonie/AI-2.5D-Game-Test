class_name GmLoadout
extends Resource
## GM 一键配装的一套：配装名 + 条目 + 每把枪补多少发。
##
## 一套存一个 .tres 放在 `data/gm_loadouts/`，GM 面板扫目录自动列出来，
## 加/删配装不用改代码。只服务调试，不进正式流程。

## 下拉框里显示的名字；留空就退回文件名
@export var loadout_name := "未命名配装"
## 配装里每把穿到槽上的枪补多少发（取首选弹种，见 WeaponRegistry.ammo_for_weapon）
@export var ammo_rounds := 300
## 携带物清单
@export var entries: Array[GmLoadoutEntry] = []


## 条目里带枪的物品：补弹只认这些（且只认真正穿到槽上的那把）
func weapon_items() -> Array[ItemData]:
	var out: Array[ItemData] = []
	for e in entries:
		var entry := e as GmLoadoutEntry
		if entry != null and entry.item != null and entry.item.weapon != null:
			out.append(entry.item)
	return out
