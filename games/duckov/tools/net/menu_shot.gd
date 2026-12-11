extends Node
## 主菜单截图工具（NET-04 验证用）：窗口模式跑，
##   godot --path <repo> res://games/duckov/tools/net/menu_shot.tscn
## 载入真实主菜单场景，等它构建完自动存 docs/img/net_main_menu.png 后退出。

const MENU_SCENE := "res://games/duckov/scenes/main_menu.tscn"


func _ready() -> void:
	var menu := (load(MENU_SCENE) as PackedScene).instantiate()
	add_child(menu)
	await get_tree().create_timer(2.0).timeout
	var dir := ProjectSettings.globalize_path("res://").path_join("docs/img")
	DirAccess.make_dir_recursive_absolute(dir)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := ProjectSettings.globalize_path("res://").path_join("docs/img/net_main_menu.png")
	img.save_png(path)
	print("[menu-shot] 截图 %s" % path)
	get_tree().quit()
