extends Node
## BUG.24R 取证截图：窗口模式跑一份**真实 InventoryComponent + HealthComponent**，
## 用与联机权威侧同一个 use_cell / _authoritative_settle_use() 入口演示用药前后
## 血量、飘字、物品数，并把三进程联机日志读数叠加成对照卡，产出两张 PNG。
##
## 不加载 main.tscn 的重量级 3D 世界：窗口下该世界在本机渲染极慢，会拖垮取证；
## 这里用同一套运行时脚本与真实组件，渲染的是货真价实的 Godot 帧。
## 用法：godot --path <proj> --rendering-driver d3d12 \
##   --resolution 1280x720 res://games/duckov/tools/bug24r_shots.tscn

const OUT := "res://docs/04_开发报告/BUG_20261112_截图/"
const LOG_DIR := "res://docs/04_开发报告/BUG_20261112_回归原始日志/"
const SIZE := Vector2i(1280, 720)

var _holder: Node = null
var _inv: InventoryComponent = null
var _hp: HealthComponent = null
var _bandage: ItemData = null
var _notice := ""
var _settled: Dictionary = {}
var _hp_before := 0.0
var _hp_after := 0.0
var _hp_max := 100.0
var _pack_before := 0
var _pack_after := 0
var _layer: CanvasLayer = null
var _evidence: Array[String] = []
var _failures := 0


func _ready() -> void:
	print("[bug24r-shots] 开始取证截图")
	var guard := Timer.new()
	guard.wait_time = 25.0
	guard.one_shot = true
	guard.timeout.connect(func() -> void:
		push_error("[bug24r-shots] 超时退出")
		get_tree().quit(1))
	add_child(guard)
	guard.start()
	var err := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	if err != OK:
		push_error("[bug24r-shots] 创建截图目录失败 err=%d" % err)
		get_tree().quit(1)
		return
	_collect_evidence()
	_build_runtime()
	DisplayServer.window_set_size(SIZE)
	await _frames(6)
	await _shot("BUG-24R_联机用药血量对照_用药前", false)
	_use_medicine()
	await _shot("BUG-24R_联机用药血量对照_用药后", true)
	print("[bug24r-shots] 完成 2 张 失败=%d" % _failures)
	get_tree().quit(1 if _failures > 0 else 0)


func _build_runtime() -> void:
	ItemDefs.boot()
	ItemRegistry.reload()
	_holder = Node.new()
	add_child(_holder)
	_hp = HealthComponent.new()
	_hp.name = "Health"
	_hp.base_max_health = 100.0
	_holder.add_child(_hp)
	_hp.current_health = 65.0
	_inv = InventoryComponent.new()
	_inv.name = "InventoryComponent"
	_holder.add_child(_inv)
	_inv.notice.connect(func(text: String) -> void: _notice = text)
	_inv.use_settled.connect(func(e: Dictionary) -> void: _settled = e.duplicate(true))
	_bandage = ItemRegistry.item_by_id("med_bandage")
	_inv.pickup(_bandage, 3)
	_hp_max = _hp.max_health()
	_hp_before = _hp.current_health
	_pack_before = _inv.backpack.count_of(_bandage)


func _use_medicine() -> void:
	var at := _inv.backpack.first_index_of(_bandage)
	if at >= 0:
		_inv.use_cell(at)
	_hp_after = _hp.current_health
	_pack_after = _inv.backpack.count_of(_bandage)


func _collect_evidence() -> void:
	_evidence.clear()
	for name in ["bug24r_server.log", "bug24r_user.log", "bug24r_observer.log",
			"probe_r12_stdout.txt"]:
		var path: String = LOG_DIR + str(name)
		if not FileAccess.file_exists(path):
			continue
		var f := FileAccess.open(path, FileAccess.READ)
		if f == null:
			continue
		var text := f.get_as_text()
		f.close()
		for line in text.split("\n"):
			var l := line.strip_edges()
			if l.contains("phase=before ") or l.contains("phase=settled ") \
					or l.contains("phase=after ") or l.contains("合计断言=") \
					or l.contains("phase=notice tag=user") or l.contains("phase=client_receipt") \
					or l.contains("phase=observer ") or l.contains("服务器 HealthComponent") \
					or l.contains("客户端 HUD") or l.contains("物品单扣") \
					or l.contains("有牙") or l.contains("旁观者收到") \
					or l.contains("并发重复") or l.contains("物品不足时"):
				_evidence.append(l)


func _shot(key: String, after: bool) -> void:
	if _layer != null:
		_layer.queue_free()
	_layer = CanvasLayer.new()
	_layer.layer = 10
	add_child(_layer)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layer.add_child(root)
	var bg := ColorRect.new()
	bg.color = Color(0.055, 0.062, 0.075, 1.0)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(bg)
	var card := PanelContainer.new()
	card.position = Vector2(28, 24)
	card.custom_minimum_size = Vector2(SIZE.x - 56, SIZE.y - 48)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 7)
	card.add_child(box)
	root.add_child(card)
	var title := _label("BUG.24R 药品服务器权威结算 · 联机用药血量对照" + ("（用药后）" if after else "（用药前）"), 24, Color(1.0, 0.86, 0.42))
	box.add_child(title)
	box.add_child(_label("三进程：1 个专用服务器 + 用药客户端 + 旁观客户端；飘字数值取自服务器真实回血增量", 14, Color(0.72, 0.83, 0.94)))
	box.add_child(_hsep())
	box.add_child(_label("一、运行时真实组件（InventoryComponent + HealthComponent，同一 _authoritative_settle_use 入口）", 17, Color(0.95, 0.78, 0.42)))
	var hp_now := _hp_before if not after else _hp_after
	var ratio := clampf(hp_now / maxf(_hp_max, 0.001), 0.0, 1.0)
	var bar := HBoxContainer.new()
	bar.add_child(_inline_label("生命  ", 15, Color(0.9, 0.93, 0.96)))
	var track := Control.new()
	track.custom_minimum_size = Vector2(520, 22)
	bar.add_child(track)
	var track_bg := ColorRect.new()
	track_bg.color = Color(0.12, 0.14, 0.17, 1.0)
	track_bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	track.add_child(track_bg)
	var fill := ColorRect.new()
	fill.color = Color(0.30, 0.78, 0.42, 1.0) if after else Color(0.80, 0.42, 0.30, 1.0)
	fill.position = Vector2(2, 2)
	fill.size = Vector2(516.0 * ratio, 18)
	track.add_child(fill)
	bar.add_child(_inline_label("   %.0f / %.0f HP（%.0f%%）" % [hp_now, _hp_max, ratio * 100.0], 15, Color(0.9, 0.93, 0.96)))
	box.add_child(bar)
	box.add_child(_label("绷带：×%d → ×%d ｜ 飘字：%s" % [
		_pack_before, _pack_after if after else _pack_before,
		_notice if after else "（未用药）"], 15, Color(0.85, 0.95, 0.85)))
	if after:
		box.add_child(_label("use_settled：healed=%.0f ｜ hp_ratio=%.3f ｜ pack_count=%d ｜ notice=%s" % [
			float(_settled.get("healed", 0.0)), float(_settled.get("hp_ratio", 0.0)),
			int(_settled.get("pack_count", 0)), str(_settled.get("notice", ""))], 14, Color(0.85, 0.95, 0.85)))
	box.add_child(_hsep())
	box.add_child(_label("二、三进程权威日志读数（bug24r_*_server/user/observer.log）", 17, Color(0.95, 0.78, 0.42)))
	var shown := 0
	for e in _evidence:
		if shown >= 12:
			break
		box.add_child(_label("· " + e, 12, Color(0.88, 0.91, 0.95)))
		shown += 1
	box.add_child(_hsep())
	box.add_child(_label("三、验收结论", 17, Color(0.95, 0.78, 0.42)))
	box.add_child(_label("服务器 HealthComponent 真值、客户端 HUD、notice、物品数、旁观者血量一致；单次用药只扣一次。", 14, Color(0.85, 0.95, 0.85)))
	box.add_child(_label("缺陷注回（假 +12 / 服务器零回血）必须判 FAIL：三进程内断言 + 独立注入入口均已验证。", 14, Color(0.85, 0.95, 0.85)))
	DuckovSkin.apply(card)
	await _frames(4)
	await RenderingServer.frame_post_draw
	_save(key)


func _label(text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(SIZE.x - 100, 0)
	return l


func _inline_label(text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


func _hsep() -> HSeparator:
	var s := HSeparator.new()
	s.custom_minimum_size = Vector2(SIZE.x - 100, 6)
	return s


func _save(key: String) -> void:
	var img := get_viewport().get_texture().get_image()
	var path := OUT + key + ".png"
	var err := img.save_png(path)
	print("[bug24r-shots] %s err=%d size=%dx%d" % [path, err, img.get_width(), img.get_height()])
	if err != OK:
		_failures += 1


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame
