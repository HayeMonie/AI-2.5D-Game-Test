extends Control
## 把数值配置面板渲染出来存一张图，方便看布局。
## 用法: godot --path <proj> --resolution 1400x900 res://games/duckov/tools/tuning_editor_shot.tscn

const PANEL := preload("res://games/duckov/tools/tuning_editor.gd")
const OUT := "res://games/duckov/tools/_tuning_editor.png"
const OUT_RUST := "res://games/duckov/tools/_tuning_editor_rust.png"


func _ready() -> void:
	var panel := PANEL.new()
	add_child(panel)
	# 默认停在护甲表的某一件上，截图里能看到右边的字段行
	_pick(panel, "by_id", "armor_lv4_snow")
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	print("[shot] %s err=%d" % [OUT, img.save_png(OUT)])
	# 第二张：第九张表"锈潮敌人"，停在蜂群分组上
	panel._load_table(RustTuning.TABLE)
	_pick(panel, "by_key", "swarm")
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img2 := get_viewport().get_texture().get_image()
	print("[shot] %s err=%d" % [OUT_RUST, img2.save_png(OUT_RUST)])
	get_tree().quit(0)


func _pick(panel, scope: String, key: String) -> void:
	var tree := _find(panel, "Tree") as Tree
	if tree == null:
		return
	var root := tree.get_root()
	if root == null:
		return
	for g in root.get_children():
		for it in (g as TreeItem).get_children():
			if str((it as TreeItem).get_metadata(0)) == scope \
					and str((it as TreeItem).get_metadata(1)) == key:
				(it as TreeItem).select(0)
				panel._on_entry_selected()
				return


func _find(root: Node, cls: String) -> Node:
	if root.get_class() == cls:
		return root
	for c in root.get_children():
		var r := _find(c, cls)
		if r != null:
			return r
	return null
