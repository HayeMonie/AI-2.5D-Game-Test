@tool
extends EditorPlugin
## 把数值配置表面板挂到编辑器的底部面板栏（和"输出 / 调试器"同一栏）。
## 启用方式：项目设置 -> 插件 -> 数值配置表 -> 启用。
##
## V-06：再挂一页「载具数值」（`vehicle_parts` + `vehicle_defs`）。
## 载具这两张表是按**档位 id** 覆盖的，和通用面板那套"物品单件 / 枪种分组"
## 的条目语义对不上，所以单开一页；热重载走同一条路（改完 0.5 s 自动落盘
## + 推给场上载具），不重启、不跑生成器。
##
## 另外监听 `EditorFileSystem`：在编辑器外用文本编辑器改了那两个 .tres，
## 切回编辑器也会自动重读（面板上的「热重载」得是开着的）。

const PANEL_TITLE := "数值配置"
const PANEL := preload("res://games/duckov/tools/tuning_editor.gd")
const INSPECTOR := preload("res://addons/tuning_editor/tuning_table_inspector_plugin.gd")

const VPANEL_TITLE := "载具数值"
const VPANEL := preload("res://addons/tuning_editor/vehicle_tuning_panel.gd")

## 监听这两个文件的落盘变化（载具数值表）。
const WATCH_SUFFIX := ["vehicle_parts.tres", "vehicle_defs.tres"]

var _panel: Control = null
var _inspector: EditorInspectorPlugin = null
var _vpanel: Control = null
var _efs: Node = null


func _enter_tree() -> void:
	_panel = PANEL.new() as Control
	_panel.name = PANEL_TITLE
	add_control_to_bottom_panel(_panel, PANEL_TITLE)
	_inspector = INSPECTOR.new()
	add_inspector_plugin(_inspector)
	print("[tuning_editor] 已挂到底部面板：%s；Inspector 插件已注册" % PANEL_TITLE)

	_vpanel = VPANEL.new() as Control
	_vpanel.name = VPANEL_TITLE
	add_control_to_bottom_panel(_vpanel, VPANEL_TITLE)
	print("[tuning_editor] 已挂到底部面板：%s" % VPANEL_TITLE)
	_watch_filesystem()


func _exit_tree() -> void:
	if _inspector != null:
		remove_inspector_plugin(_inspector)
		_inspector = null
	_unwatch_filesystem()
	for p in [_panel, _vpanel]:
		if p != null:
			remove_control_from_bottom_panel(p)
			p.free()
	_panel = null
	_vpanel = null


func _make_visible(visible: bool) -> void:
	if _panel != null:
		_panel.visible = visible
	if _vpanel != null:
		_vpanel.visible = visible


func _get_plugin_name() -> String:
	return PANEL_TITLE


# ------------------------------------------------------------------ 文件监听

func _watch_filesystem() -> void:
	_efs = EditorInterface.get_resource_filesystem()
	if _efs == null:
		return
	if _efs.has_signal("resources_reload"):
		_efs.resources_reload.connect(_on_resources_reload)
	if _efs.has_signal("filesystem_changed"):
		_efs.filesystem_changed.connect(_on_filesystem_changed)


func _unwatch_filesystem() -> void:
	if _efs == null:
		return
	if _efs.has_signal("resources_reload") and _efs.resources_reload.is_connected(_on_resources_reload):
		_efs.resources_reload.disconnect(_on_resources_reload)
	if _efs.has_signal("filesystem_changed") and _efs.filesystem_changed.is_connected(_on_filesystem_changed):
		_efs.filesystem_changed.disconnect(_on_filesystem_changed)
	_efs = null


func _on_resources_reload(files: PackedStringArray) -> void:
	for f in files:
		var s := str(f)
		for suf in WATCH_SUFFIX:
			if s.ends_with(str(suf)):
				_note_external()
				return


## `filesystem_changed` 不带参数（任何文件落盘都会响），靠面板里的 mtime 判重。
func _on_filesystem_changed() -> void:
	_note_external()


func _note_external() -> void:
	if _vpanel == null or not (_vpanel.has_method("note_external_change")):
		return
	_vpanel.call("note_external_change")
