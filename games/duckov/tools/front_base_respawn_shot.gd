extends Node3D
## 前线基地「按本队复活次数消费」截图验收：跑真实 main 场景和真实后勤面板。
##
## 第一张：静置 10 分钟 + 守军回补调用后，兵员补给仍为 20。
## 第二张：本队玩家复活一次后，兵员补给 20 → 19，敌队请求被拒且不再扣减。
## 两张图都从实际游戏面板读数，底部只是截图夹具的说明条。
##
## 带窗运行：
##   godot --path D:\GodotProject\warducks --resolution 1280x720 \
##         res://games/duckov/tools/front_base_respawn_shot.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const SITE_ID := "base_bridge"
const SIZE := Vector2i(1280, 720)
const WARMUP := 80
const BEFORE_PNG := "res://games/duckov/tools/_front_base_respawn_before.png"
const AFTER_PNG := "res://games/duckov/tools/_front_base_respawn_after.png"
const REPORT_JSON := "res://games/duckov/tools/_front_base_respawn_shot_report.json"

var _frames := 0
var _vp: SubViewport = null
var _game: Node = null
var _svc: LogiServiceV2 = null
var _overlay: Label = null
var _done := false
var _shirts_before := 0.0
var _shirts_after_tick := 0.0
var _other_before := 0.0
var _garrison_result := true
var _shirts_after_respawn := 0.0
var _shirts_after_post_tick := 0.0
var _enemy_rejected := false
var _respawn_ok := false
var _team := ""


func _ready() -> void:
	LogiVersionState.set_v2(true)
	get_window().size = SIZE
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)
	_make_overlay()


func _make_overlay() -> void:
	var layer := CanvasLayer.new()
	layer.name = "FrontBaseShotCaption"
	layer.layer = 140
	add_child(layer)
	var box := Panel.new()
	box.anchor_left = 0.0
	box.anchor_right = 1.0
	box.anchor_top = 1.0
	box.anchor_bottom = 1.0
	box.offset_left = 40.0
	box.offset_right = -40.0
	box.offset_top = -170.0
	box.offset_bottom = -30.0
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.06, 0.08, 0.92)
	style.set_corner_radius_all(8)
	style.border_color = Color(0.95, 0.74, 0.26, 0.9)
	style.set_border_width_all(2)
	box.add_theme_stylebox_override("panel", style)
	layer.add_child(box)
	_overlay = Label.new()
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.offset_left = 18.0
	_overlay.offset_top = 12.0
	_overlay.offset_right = -18.0
	_overlay.offset_bottom = -12.0
	_overlay.add_theme_font_size_override("font_size", 20)
	_overlay.add_theme_color_override("font_color", Color(0.95, 0.96, 0.98))
	_overlay.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_overlay.text = "正在载入前线基地验收场景…"
	box.add_child(_overlay)


func _process(_delta: float) -> void:
	_frames += 1
	if _done:
		return
	match _frames:
		WARMUP:
			if not _setup():
				_done = true
				get_tree().quit(1)
				return
			_open_panel()
		WARMUP + 8:
			_save(BEFORE_PNG)
		WARMUP + 10:
			_do_respawn()
		WARMUP + 18:
			_save(AFTER_PNG)
			_write_report()
			_done = true
			get_tree().quit(0)


func _setup() -> bool:
	_svc = LogiServiceV2.of(_game.get_tree())
	if _svc == null:
		print("[front-base-shot] 没有后勤 v2 服务")
		return false
	_svc.reset_all()
	_svc.set_auto(false)
	for k in LogiMats.KINDS:
		_svc.gm_fill(SITE_ID, k, -9999.0)
	_svc.gm_fill(SITE_ID, "shirt", LogiMats.num("scale", "shirt_start", 20.0))
	_shirts_before = _svc.stock_of(SITE_ID, "shirt")
	_svc.tick(600.0)
	_garrison_result = _svc.garrison_restock(SITE_ID)
	_shirts_after_tick = _svc.stock_of(SITE_ID, "shirt")
	for k in ["ammo", "repair", "energy", "fuel"]:
		_other_before += _svc.stock_of(SITE_ID, k)
	var player := _player()
	if player != null and FactionDefs.faction_of(player) == "":
		FactionDefs.assign(player, FactionDefs.ALLY)
	_team = FactionDefs.faction_of(player) if player != null else FactionDefs.ALLY
	_overlay.text = "验收 A｜非复活期间 · tick 600 秒 + 调用守军回补\n" \
		+ "兵员补给 %.0f → %.0f ｜ 四类旧补给合计 %.0f ｜ 守军回补=%s ｜ 面板：不随时间自动消耗" % [
			_shirts_before, _shirts_after_tick, _other_before, str(_garrison_result)]
	print("[front-base-shot] A %s" % _overlay.text.replace("\n", " ｜ "))
	return true


func _open_panel() -> void:
	var site := _site(SITE_ID)
	if site == null:
		print("[front-base-shot] 找不到站点 %s" % SITE_ID)
		_done = true
		get_tree().quit(1)
		return
	LogiV2Panel.open_for(site)


func _do_respawn() -> void:
	var r := _svc.respawn_at(SITE_ID, _team)
	_respawn_ok = bool(r.get("ok", false))
	_shirts_after_respawn = _svc.stock_of(SITE_ID, "shirt")
	var enemy := _svc.respawn_at(SITE_ID, FactionDefs.ENEMY)
	_enemy_rejected = not bool(enemy.get("ok", false))
	_svc.tick(60.0)
	_shirts_after_post_tick = _svc.stock_of(SITE_ID, "shirt")
	if LogiV2Panel.current != null and is_instance_valid(LogiV2Panel.current):
		LogiV2Panel.current.refresh()
	var heading := "验收 B｜%s玩家在 %s 复活一次 · 随后再 tick 60 秒\n" % [
		FactionDefs.display_name(_team), SITE_ID]
	var numbers := "兵员补给 %.0f → %.0f → %.0f ｜ 每次成本 %.0f ｜ 复活=%s ｜ 敌队请求被拒=%s" % [
		_shirts_after_tick, _shirts_after_respawn, _shirts_after_post_tick,
		LogiMats.respawn_cost(), str(_respawn_ok), str(_enemy_rejected)]
	_overlay.text = heading + numbers
	print("[front-base-shot] B %s" % _overlay.text.replace("\n", " ｜ "))


func _player() -> Node:
	return _game.get_tree().get_first_node_in_group("player")


func _site(id: String) -> Node3D:
	for n in _game.get_tree().get_nodes_in_group("logi_v2_site"):
		var s := n as Node3D
		if s != null and is_instance_valid(s) and str(s.get("site_id")) == id:
			return s
	return null


func _save(path: String) -> void:
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	print("[front-base-shot] %s err=%d" % [path, err])


func _write_report() -> void:
	var data := {
		"site": SITE_ID,
		"team": _team,
		"respawn_cost": LogiMats.respawn_cost(),
		"shirts_before": _shirts_before,
		"shirts_after_600s_tick": _shirts_after_tick,
		"garrison_restock_result": _garrison_result,
		"other_supplies_total": _other_before,
		"shirts_after_own_respawn": _shirts_after_respawn,
		"shirts_after_60s_post_tick": _shirts_after_post_tick,
		"enemy_request_rejected": _enemy_rejected,
		"before_png": BEFORE_PNG,
		"after_png": AFTER_PNG,
	}
	var f := FileAccess.open(REPORT_JSON, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(data, "\t"))
		f.close()
	print("[front-base-shot] report=%s data=%s" % [REPORT_JSON, JSON.stringify(data)])
