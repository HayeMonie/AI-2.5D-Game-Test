extends SceneTree
func _initialize() -> void:
	var p := "res://docs/ref/data/items.json"
	var f := FileAccess.open(p, FileAccess.READ)
	if f == null:
		print("[t] open fail ", FileAccess.get_open_error())
	else:
		var txt := f.get_as_text()
		f.close()
		var j = JSON.parse_string(txt)
		print("[t] ok len=", txt.length(), " rows=", (j as Array).size())
	quit()
