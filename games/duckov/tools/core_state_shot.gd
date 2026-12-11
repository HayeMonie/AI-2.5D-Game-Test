extends Node3D
## 截图工具：核心在主城装置里的近景 + 镜头外时的 HUD 方位提示。
## 用法（窗口）：godot --path <repo> --resolution 1280x720 res://games/duckov/tools/core_state_shot.tscn

const MAIN_SCENE := preload("res://games/duckov/scenes/main.tscn")
const OUT_DIR := "res://docs/04_开发报告/核心复位截图"


func _ready() -> void:
	var main := MAIN_SCENE.instantiate()
	add_child(main)
	for _i in 180:
		await get_tree().process_frame
	var core := RustCore.first()
	var p := main.get("_player") as Player
	if core == null or p == null:
		print("[core-shot] core=%s player=%s" % [str(core), str(p)])
		get_tree().quit(2)
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	# 截图时把镜头焦点钉在核心上：真实游戏里它由鼠标决定，工具里不能靠
	# 桌面光标碰运气。主场景停止更新瞄准后，相机仍会按 target / aim 跟随。
	main.set_process(false)
	p.set_aim_point(core.global_position)
	var cam := main.get_node_or_null("Camera3D")
	if cam != null and cam.has_method("set_aim_point"):
		cam.call("set_aim_point", core.global_position)
	# 近景用一台独立相机，避免俯视机位把核心推到屏幕角落。
	var view := Camera3D.new()
	view.name = "CoreShotCam"
	add_child(view)
	view.global_position = core.global_position + Vector3(9.0, 9.0, 9.0)
	view.look_at(core.global_position + Vector3(0.0, 1.8, 0.0))
	view.current = true
	# 相机 yaw=30°，往 +X/+Z 退才能让核心落在画面正上方。
	p.global_position = core.global_position + Vector3(4.0, 0.2, 8.0)
	p.velocity = Vector3.ZERO
	for _i in 120:
		await get_tree().process_frame
	await _save("核心_主城装置.png")
	view.queue_free()
	if cam != null:
		cam.current = true
	p.global_position = core.global_position + Vector3(0.0, 0.2, 45.0)
	p.velocity = Vector3.ZERO
	for _i in 120:
		await get_tree().process_frame
	await _save("核心_镜头外指示.png")
	get_tree().quit(0)


func _save(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := ProjectSettings.globalize_path(OUT_DIR.path_join(name))
	img.save_png(path)
	print("[core-shot] %s" % path)
