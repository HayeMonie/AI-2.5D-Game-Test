class_name AudioConfig
extends RefCounted
## 运行时入口：读生成好的音频资源，不解析 CSV。
##
## 用法（替换现有 procedural_sfx 的调用点时从这里取参数）：
##   var row := AudioConfig.event(&"evt:SFX.Combat.Gun.Shoot.ak47")
##   player.bus = row.get("bus", "SFX")
##   player.max_distance = float(row.get("max_distance", "20"))
##
## 音频节点挂 main.tscn（和 WeatherService 同层），不新增 autoload。

const TABLE_PATH := "res://games/duckov/data/audio/audio_events.tres"
const LAYOUT_PATH := "res://games/duckov/data/audio/default_bus_layout.tres"

static var _table: AudioEventTable = null


static func table() -> AudioEventTable:
	if _table == null:
		_table = load(TABLE_PATH) as AudioEventTable
	return _table


static func event(id: StringName) -> Dictionary:
	var t := table()
	return {} if t == null else t.get_event(id)


static func bus(bus_name: StringName) -> Dictionary:
	var t := table()
	return {} if t == null else t.get_bus(bus_name)


static func global_value(key: StringName, fallback := "") -> String:
	var t := table()
	return fallback if t == null else t.get_global(key, fallback)


## 把生成的七条总线装进 AudioServer。
## project.godot 里已经指向 default_bus_layout.tres，这里只是兜底：
## headless / 老存档 / 手工改坏 bus_layout 的情况下也能恢复。
static func ensure_bus_layout() -> bool:
	var has_all := AudioServer.bus_count >= AudioEventTable.BUS_NAMES.size()
	if has_all:
		for name in AudioEventTable.BUS_NAMES:
			if AudioServer.get_bus_index(name) < 0:
				has_all = false
				break
	if has_all:
		return false
	# 先吃 project.godot 指向的布局文件，读不到再按表现场建。
	var layout := load(LAYOUT_PATH) as AudioBusLayout
	if layout != null:
		AudioServer.set_bus_layout(layout)
		return true
	return build_bus_layout_from_table()


## 兜底：用表里的数据在 AudioServer 上现建七条总线。
## 生成 .tres 那条路在别的 Godot 实例占着音频设备时会死锁，这里保证游戏里还能起来。
static func build_bus_layout_from_table() -> bool:
	var t := table()
	if t == null:
		return false
	var names := AudioEventTable.BUS_NAMES
	for idx in names.size():
		if AudioServer.get_bus_index(names[idx]) >= 0:
			continue
		AudioServer.add_bus(AudioServer.bus_count - 1)
		AudioServer.set_bus_name(AudioServer.bus_count - 1, names[idx])
	for idx in names.size():
		var target := AudioServer.get_bus_index(names[idx])
		if target < 0:
			continue
		var row := t.get_bus(StringName(names[idx]))
		AudioServer.set_bus_volume_db(target, float(row.get("gain_db", 0.0)))
		var parent := String(row.get("parent", ""))
		if parent != "":
			AudioServer.set_bus_send(target, parent)
	return true
