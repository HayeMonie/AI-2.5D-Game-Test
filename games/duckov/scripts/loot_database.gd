class_name LootDatabase
extends Resource
## 掉落表（`docs/ref/data/loot.json` 的落地副本，S-11）。
##
## 本体 loot.json 里的 `path_id` 是 Unity 资产的内部 pid，解包里没有 pid -> 物品
## id 的反查表，所以**摇出哪些东西**这一层没法一比一还原；能还原、也值得还原的
## 是"摇几件"这一层的分布：
##   - `containers`：按 `inventory_size` 分桶，桶里每条是
##     `{size, min, max, expected, active, weight}`，`weight` = 本体里出现几次；
##   - `spawners`：地上战利品刷新点，桶里 `{min, max, expected, spawn, weight}`；
##   - `level_configs`：关卡倍率 `lootbox_item_count_multiplier` /
##     `loot_box_high_quality_chance_multiplier`。
## 生成脚本：`tools/gen_loot.gd`（读 loot.json -> `data/loot/loot.tres`）。

## 容器条目：{size:int, min:int, max:int, expected:float, active:float, weight:float}
@export var containers: Array[Dictionary] = []
## 刷新点条目：{min:int, max:int, expected:float, spawn:float, weight:float}
@export var spawners: Array[Dictionary] = []
## 关卡条目：{path_id:int, item_mult:float, quality_mult:float, is_raid:bool}
@export var level_configs: Array[Dictionary] = []

var _by_size: Dictionary = {}


## 精确分桶；没有这个格数就取最接近的一档（25 格的箱子用 20 格那档的分布）。
func bucket_for(size: int) -> Array[Dictionary]:
	_ensure()
	if _by_size.has(size):
		return _by_size[size] as Array[Dictionary]
	var best := -1
	var best_dist := 1 << 30
	for key in _by_size:
		var k := int(key)
		var dist := absi(k - size)
		if dist < best_dist or (dist == best_dist and k > best):
			best_dist = dist
			best = k
	return [] if best < 0 else _by_size[best] as Array[Dictionary]


func sizes() -> Array[int]:
	_ensure()
	var out: Array[int] = []
	for key in _by_size:
		out.append(int(key))
	out.sort()
	return out


func level_config(path_id: int) -> Dictionary:
	for e in level_configs:
		var d := e as Dictionary
		if int(d.get("path_id", -1)) == path_id:
			return d
	return {}


func _ensure() -> void:
	if not _by_size.is_empty() or containers.is_empty():
		return
	for e in containers:
		var d := e as Dictionary
		var k := int(d.get("size", 0))
		if not _by_size.has(k):
			_by_size[k] = [] as Array[Dictionary]
		(_by_size[k] as Array).append(d)
