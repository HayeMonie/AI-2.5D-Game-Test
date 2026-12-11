extends Node
## 本地成就 v1：定义、幂等解锁、持久化。

signal unlocked(id: String, data: Dictionary)

const SAVE_PATH := "user://eng/achievements.json"
const DEFS := {
	"first_blood": {
		"name": "第一次开火",
		"description": "击毁一个可击目标。",
		"event": "kill", "target": 1,
	},
	"first_quest": {
		"name": "第一份委托",
		"description": "完成一个任务。",
		"event": "quest_completed", "target": 1,
	},
	"first_drive": {
		"name": "方向盘在手",
		"description": "第一次驾驶载具。",
		"event": "vehicle_drive", "target": 1,
	},
	"first_raid": {
		"name": "一局终章",
		"description": "完成一局并产生结算。",
		"event": "raid_resolved", "target": 1,
	},
}

var _unlocked: Dictionary = {}
var _counters: Dictionary = {}


func _ready() -> void:
	_load()


func definitions() -> Dictionary:
	return DEFS.duplicate(true)


func unlock(id: String) -> bool:
	if not DEFS.has(id) or _unlocked.has(id):
		return false
	var data: Dictionary = (DEFS[id] as Dictionary).duplicate(true)
	data["id"] = id
	data["unlocked_at"] = Time.get_datetime_string_from_system()
	_unlocked[id] = data
	_save()
	unlocked.emit(id, data)
	print("[achievement] unlocked %s %s" % [id, data["name"]])
	return true


func notify(event: String, amount := 1) -> void:
	var n := int(_counters.get(event, 0)) + amount
	_counters[event] = n
	for id in DEFS.keys():
		var d: Dictionary = DEFS[id] as Dictionary
		if str(d.get("event", "")) == event and n >= int(d.get("target", 1)):
			unlock(str(id))
	_save()


func has(id: String) -> bool:
	return _unlocked.has(id)


func count() -> int:
	return _unlocked.size()


func state() -> Dictionary:
	return {
		"unlocked": _unlocked.duplicate(true),
		"counters": _counters.duplicate(true),
		"total": DEFS.size(),
	}


func reset_for_tests() -> void:
	_unlocked.clear()
	_counters.clear()
	_save()


func _load() -> void:
	if not FileAccess.file_exists(SAVE_PATH):
		return
	var f := FileAccess.open(SAVE_PATH, FileAccess.READ)
	if f == null:
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if parsed is Dictionary:
		var d := parsed as Dictionary
		_unlocked = d.get("unlocked", {}) as Dictionary
		_counters = d.get("counters", {}) as Dictionary


func _save() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://eng"))
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f == null:
		push_warning("[achievement] 无法写入 %s" % SAVE_PATH)
		return
	f.store_string(JSON.stringify(state(), "\t"))
	f.close()
