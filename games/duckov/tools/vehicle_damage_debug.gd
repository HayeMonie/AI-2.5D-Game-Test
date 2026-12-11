class_name VehicleDamageDebug
extends CanvasLayer
## V-19 ｜ 分区损伤调试可视化面板（行 22：和 V-12/V-13 一起做，别留最后）。
##
## 用法：`VehicleDamageDebug.attach(vehicle)` —— 挂上即用：
##   * 每个部件一根血条，分档变色（绿 = 健康 / 黄 = warn / 红 = dead）；
##   * 命中日志：分区映射结果、伤害量、溢流入 hull 的量（订阅 `part_hit`）；
##   * 油箱点燃倒计时（订阅 `fuel_ignited`）与损毁事件。
##
## 面板只读，不改任何车辆状态 —— 调命中分区映射和 bleed 比例时人眼兜底用。

const PART_LABEL := {
	"hull": "车体", "engine": "引擎", "fuel_tank": "油箱", "armor": "装甲",
	"tire": "轮胎", "wheel_fl": "左前轮", "wheel_fr": "右前轮",
	"wheel_rl": "左后轮", "wheel_rr": "右后轮", "weapon_mount": "武器挂点",
}
const LEVEL_COLOR := [Color(0.35, 0.75, 0.35), Color(0.9, 0.75, 0.2), Color(0.85, 0.25, 0.2)]
const LEVEL_NAME := ["正常", "警告", "报废"]
const MAX_LOG_LINES := 10

var _vehicle: Node = null
var _bars: Dictionary = {}
var _log: RichTextLabel = null
var _title: Label = null


## 给一台车挂面板（重复调用返回已有面板）。返回面板节点，方便测试关闭。
static func attach(v: Node) -> VehicleDamageDebug:
	if v == null or not v.is_inside_tree():
		return null
	for c in v.get_tree().root.get_children():
		if c is VehicleDamageDebug and (c as VehicleDamageDebug)._vehicle == v:
			return c
	var panel := VehicleDamageDebug.new()
	panel._vehicle = v
	# ⚠ 延迟一帧：本函数常从场景 `_ready` 里调（父节点还在装配子节点），
	# 直接往 root 上 add_child 会报 "Parent node is busy setting up children"
	v.get_tree().root.add_child.call_deferred(panel)
	return panel


func _ready() -> void:
	layer = 90
	var root := PanelContainer.new()
	root.name = "DamageDebugPanel"
	root.position = Vector2(12, 60)
	root.custom_minimum_size = Vector2(260, 0)
	var vb := VBoxContainer.new()
	root.add_child(vb)
	add_child(root)

	_title = Label.new()
	vb.add_child(_title)

	var dmg_mod := preload("res://games/duckov/scripts/vehicle/vehicle_damage.gd")
	for part in _vehicle.parts:
		var key := str(part)
		var row := HBoxContainer.new()
		var name_l := Label.new()
		name_l.custom_minimum_size = Vector2(64, 0)
		name_l.text = str(PART_LABEL.get(key, key))
		row.add_child(name_l)
		var bar := ProgressBar.new()
		bar.custom_minimum_size = Vector2(120, 14)
		bar.min_value = 0.0
		bar.max_value = 1.0
		bar.show_percentage = false
		row.add_child(bar)
		var lvl := Label.new()
		lvl.custom_minimum_size = Vector2(36, 0)
		row.add_child(lvl)
		vb.add_child(row)
		_bars[key] = {"bar": bar, "lvl": lvl, "mod": dmg_mod}
	_log = RichTextLabel.new()
	_log.custom_minimum_size = Vector2(250, 110)
	_log.bbcode_enabled = true
	_log.scroll_following = true
	vb.add_child(_log)

	_vehicle.part_hit.connect(_on_part_hit)
	_vehicle.part_broken.connect(_on_part_broken)
	_vehicle.fuel_ignited.connect(_on_ignited)
	_vehicle.vehicle_destroyed.connect(_on_destroyed)
	_log.append_text("[color=#8a8a8a]分区损伤调试面板（V-19）[/color]\n")


func _process(_delta: float) -> void:
	if not is_instance_valid(_vehicle):
		queue_free()
		return
	var dmg_mod := preload("res://games/duckov/scripts/vehicle/vehicle_damage.gd")
	_title.text = "%s  车体HP %d / 油量 %d%s" % [
		_vehicle.def_name(), int(_vehicle.hp), int(_vehicle.fuel),
		"  🔥%ds" % ceili(_vehicle.fuse_left()) if _vehicle.is_burning() else ""]
	for key in _bars:
		if not _vehicle.parts.has(key):
			continue
		var entry: Dictionary = _bars[key]
		var lvl: int = dmg_mod.symptom_level(_vehicle, key)
		(entry["bar"] as ProgressBar).value = _vehicle.part_ratio(key)
		var lbl := entry["lvl"] as Label
		lbl.text = str(LEVEL_NAME[lvl])
		lbl.modulate = LEVEL_COLOR[lvl]


func _line(text: String) -> void:
	if _log != null:
		_log.append_text(text + "\n")


func _part_name(part: String) -> String:
	return str(PART_LABEL.get(part, part))


func _on_part_hit(_v, part: String, amount: float, spill: float) -> void:
	var spill_txt := ""
	if spill > 0.0:
		spill_txt = " [color=#d08a2a]溢流 %.1f → 车体[/color]" % spill
	_line("[color=#6ab0ff]命中[/color] %s  %.1f%s" % [_part_name(part), amount, spill_txt])


func _on_part_broken(_v, part: String) -> void:
	_line("[color=#e05050]打废[/color] %s" % _part_name(part))


func _on_ignited(_v, fuse: float) -> void:
	_line("[color=#ff8030]油箱点燃！%.0f 秒后爆炸 —— 快弃车[/color]" % fuse)


func _on_destroyed(_v) -> void:
	_line("[color=#ff4040]车辆损毁 → 残骸[/color]")
