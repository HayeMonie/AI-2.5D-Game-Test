@tool
extends EditorInspectorPlugin
## 给 TuningTable.defaults 里的可识别数组插入只读曲线预览。
## 返回 false，保留 Godot 原生 Dictionary / Array 编辑器。

const PREVIEW := preload("res://addons/tuning_editor/tuning_table_curve_preview.gd")
const TABLE_SCRIPT := preload("res://games/duckov/scripts/tuning_table.gd")


func _can_handle(object: Object) -> bool:
	return true


func _parse_begin(object: Object) -> void:
	if object == null:
		return
	var script: Script = object.get_script()
	var looks_like_table := object.has_method("merged") and object.get("defaults") is Dictionary
	if not (object is TuningTable or script == TABLE_SCRIPT or (script != null and script.resource_path.ends_with("tuning_table.gd")) or looks_like_table):
		return
	print("[tuning_editor] TuningTable Inspector 预览已创建：%s" % str(object))
	var preview: VBoxContainer = PREVIEW.new()
	preview.set_target(object)
	add_custom_control(preview)
