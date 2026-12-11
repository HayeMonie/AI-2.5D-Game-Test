class_name AudioEventTable
extends Resource
## audio_config.csv 的机读副本：三个字典分别对应 CSV 的三种 row_type。
## 由 gen_audio_config.gd 生成，运行时只读，不回写 CSV。
##
## 值一律是字符串（和 CSV 保持一致）—— 需要数字的地方自己调 float()，
## 好处是「留空待填」和「填了空字符串」能区分开。

@export var events: Dictionary = {}
@export var buses: Dictionary = {}
@export var globals: Dictionary = {}
@export var source_csv := "res://docs/ref/audio/audio_config.csv"
@export var generated_at := ""

const BUS_NAMES := ["Master", "SFX", "SFX_Muffled", "Ambience", "Voice", "UI", "Music"]
const NOT_IMPL := "不实现"
const ARCHIVED := "归档未使用"
const PLAY_POOLS := ["SFX", "Ambience", "Voice", "UI"]


func get_event(id: StringName) -> Dictionary:
	return events.get(id, {}) as Dictionary


func get_bus(bus_name: StringName) -> Dictionary:
	return buses.get(bus_name, {}) as Dictionary


func get_global(key: StringName, fallback := "") -> String:
	return String(globals.get(key, fallback))


## 在 bus: SFX_Muffled 之外所有「要做播放」的事件 id。
func playable_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for k in events.keys():
		var row := events[k] as Dictionary
		if String(row.get("status", "")) != NOT_IMPL:
			out.append(StringName(str(k)))
	return out


func ids_by_usage(usage: StringName) -> Array[StringName]:
	var out: Array[StringName] = []
	for k in events.keys():
		var row := events[k] as Dictionary
		if String(row.get("usage", "")) == str(usage):
			out.append(StringName(str(k)))
	return out


## 3D 但还没定半径的事件 —— AUD-18 之前这里应该非空，属于已知缺口而非错误。
func missing_max_distance() -> Array[StringName]:
	var out: Array[StringName] = []
	for k in events.keys():
		var row := events[k] as Dictionary
		if String(row.get("status", "")) == NOT_IMPL:
			continue
		if String(row.get("is3d", "0")) == "1" and str(row.get("max_distance", "")) == "":
			out.append(StringName(str(k)))
	return out
