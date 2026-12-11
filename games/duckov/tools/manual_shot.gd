extends Node
## P 键手册截图台：窗口化运行，输出 1920×1080 与 1024×768 三页。
## usage: godot --path <repo> res://games/duckov/tools/manual_shot.tscn

const OUT_DIR := "res://docs/04_开发报告/TUT_P手册截图"

var _help: TutorialHelp = null


func _ready() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.11, 0.14, 0.12)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	_help = TutorialHelp.new()
	add_child(_help)
	await _shot("quick_start", "01_手册_快速开始_1920x1080.png", 1920, 1080)
	await _shot("combat", "02_手册_战斗页_1920x1080.png", 1920, 1080)
	await _shot("logistics", "03_手册_后勤页_1920x1080.png", 1920, 1080)
	await _shot("quick_start", "04_手册_快速开始_1024x768.png", 1024, 768)
	print("[manual-shot] done")
	get_tree().quit(0)


func _shot(page_id: String, file_name: String, w: int, h: int) -> void:
	DisplayServer.window_set_size(Vector2i(w, h))
	await get_tree().process_frame
	await get_tree().process_frame
	_help.open(page_id, true)
	for _i in 4:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var path := "%s/%s" % [OUT_DIR, file_name]
	var err := get_viewport().get_texture().get_image().save_png(
		ProjectSettings.globalize_path(path))
	print("[manual-shot] %s err=%d" % [path, err])
