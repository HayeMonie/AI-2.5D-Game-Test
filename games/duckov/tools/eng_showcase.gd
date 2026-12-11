extends Node3D
## 生成 ENG 验收截图：高/低/极高画质、设置与 Mod、成就弹条。

const MAIN := preload("res://games/duckov/scenes/main.tscn")
const OVERLAY := preload("res://games/duckov/scripts/eng/eng_overlay.gd")
const OUT_DIR := "res://docs/04_开发报告/ENG_截图"

var _eng = null
var _overlay: CanvasLayer = null


func _ready() -> void:
	_eng = get_node_or_null("/root/EngRuntime")
	add_child(MAIN.instantiate())
	_overlay = OVERLAY.new()
	add_child(_overlay)
	await _frames(40)
	await _shot("01_main_high.png")
	_eng.call("set_quality", "low")
	# 性能监控按渲染帧更新，等稳定后再截图，避免档位标签与 DrawCall 不同步。
	await _frames(45)
	await _shot("02_main_low.png")
	_eng.call("set_quality", "ultra")
	await _frames(45)
	await _shot("03_main_ultra.png")
	_eng.call("set_quality", "high")
	_eng.get("mods").set_enabled("eng_demo", true)
	_eng.get("mods").load_enabled()
	if _overlay != null:
		_overlay.visible = false
	_show_settings()
	await _frames(45)
	await _shot("04_settings_quality_mods.png")
	_hide_settings()
	if _overlay != null:
		_overlay.visible = true
	_eng.get("achievements").reset_for_tests()
	_eng.get("achievements").unlock("first_blood")
	await _frames(10)
	await _shot("05_achievement_toast.png")
	_eng.get("mods").set_enabled("eng_demo", false)
	print("[eng-shot] done dir=%s" % OUT_DIR)
	get_tree().quit(0)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _shot(file: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var p := OUT_DIR.path_join(file)
	var err := img.save_png(p)
	print("[eng-shot] %s err=%d size=%dx%d" % [p, err, img.get_width(), img.get_height()])


func _settings_panel() -> Control:
	for n in get_tree().root.find_children("*", "SettingsPanel", true, false):
		return n as Control
	return null


func _show_settings() -> void:
	var p := _settings_panel()
	if p == null:
		return
	p.visible = true
	if p.has_method("_sync_controls"):
		p.call("_sync_controls")
	if p.has_method("_fill_mods"):
		p.call("_fill_mods")
	if p.has_method("_fill_binds"):
		p.call("_fill_binds")


func _hide_settings() -> void:
	var p := _settings_panel()
	if p != null:
		p.visible = false
