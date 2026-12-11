@tool
class_name TuningTable
extends Resource
## 一张"数值配置表"。八个类别（枪械 / 子弹 / 护甲 / 头盔 / 背包 / 容器 /
## 食物 / 药品）各存一份 .tres 在 `data/tuning/`，改数值只动这些文件，
## 不用碰生成脚本，也不用重跑解包。
##
## 取值优先级（后面的盖住前面的）：
##   `defaults`（兜底 / 全局旋钮） -> `by_level`（等级梯度） ->
##   `by_key`（分组：枪种 / 弹种档位 / 容器种类） -> `by_id`（单件覆盖）
##
## 字段名的约定见 `item_tuning.gd`：以 `_mul` 结尾的是乘区（×），
## 其余是绝对值（直接写）。所有键都是字符串，值是 float / int / 字符串 / 数组。

@export var title := ""
@export_multiline var note := ""
## 兜底值 / 全局旋钮。
@export var defaults: Dictionary = {}
## 等级梯度：等级(int) -> {字段: 值}
@export var by_level: Dictionary = {}
## 分组：枪种名 / 弹种档位名 / 容器名 -> {字段: 值}
@export var by_key: Dictionary = {}
## 单件覆盖：物品 id -> {字段: 值}
@export var by_id: Dictionary = {}


## 按上面的优先级拼出一份最终参数表。
func merged(id := "", level := -1, key := "") -> Dictionary:
	var out: Dictionary = {}
	_put(out, defaults)
	if level >= 0:
		_put(out, by_level.get(level, {}) as Dictionary)
	if key != "":
		_put(out, by_key.get(key, {}) as Dictionary)
	if id != "":
		_put(out, by_id.get(id, {}) as Dictionary)
	return out


func _put(out: Dictionary, src: Dictionary) -> void:
	for k in src:
		out[k] = src[k]


## 取一个字段；表里没有就返回 `fallback`。
func value(field: String, fallback: Variant = null, id := "", level := -1, key := "") -> Variant:
	return merged(id, level, key).get(field, fallback)


func has_entry(id := "", level := -1, key := "") -> bool:
	if id != "" and by_id.has(id):
		return true
	if key != "" and by_key.has(key):
		return true
	if level >= 0 and by_level.has(level):
		return true
	return not defaults.is_empty()


func entry_count() -> int:
	return by_id.size() + by_key.size() + by_level.size()
