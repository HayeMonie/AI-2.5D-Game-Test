extends CanvasLayer
## ENG 验收浮层：只由 --eng-showcase / --eng-probe 开启，不进入正常游玩。

var _label: Label = null
var _acc := 0.0


func _ready() -> void:
	layer = 35
	var panel := PanelContainer.new()
	panel.position = Vector2(18, 18)
	panel.custom_minimum_size = Vector2(330, 154)
	add_child(panel)
	_label = Label.new()
	_label.add_theme_font_size_override("font_size", 14)
	panel.add_child(_label)


func _process(delta: float) -> void:
	_acc += delta
	if _acc < 0.25:
		return
	_acc = 0.0
	var eng := get_node_or_null("/root/EngRuntime")
	var q := "high"
	if eng != null:
		q = str(eng.get("quality").current_tier)
	var dc := Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
	var prim := Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
	var tex := Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0
	var static_mb := Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0
	var mods := 0
	var ach := 0
	if eng != null:
		mods = (eng.get("mods").active_mods() as Array).size()
		ach = eng.get("achievements").count()
	_label.text = "ENG ACCEPTANCE\n画质  %s\nDraw  %d\n三角  %.2fM\n显存  %.1f MB\n静态  %.1f MB\nMod   %d   成就  %d\n1080p 基线见报告" % [
		q.to_upper(), int(dc), float(prim) / 3000000.0,
		float(tex), float(static_mb), mods, ach]
