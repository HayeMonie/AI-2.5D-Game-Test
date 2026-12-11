extends SceneTree
## MAP.0 —— 关卡产物体检：不打开关卡，只读产物本身，把"这份产物里到底
## 有多少体 / 多少三角 / 出生点在哪"打印出来。
##
## 两个用途：
##   1) 烘焙完自检：产物是不是非空、三角数有没有掉到 0
##   2) 新旧对拍：把历史产物（scenes/level34_collision.scn）与新链路产物
##      （scenes/levels/<id>/<id>_collision.scn）并排打印，人工 / CI 比较
##
## 用法:
##   godot --headless --path . --script res://games/duckov/tools/level_stat.gd -- --level level34
##   godot --headless --path . --script res://games/duckov/tools/level_stat.gd -- --scene res://games/duckov/scenes/level34_collision.scn
## 加 --json 输出一行 JSON（CI / 对拍脚本用）

const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")


func _initialize() -> void:
	var as_json := _has("--json")
	var paths := _targets()
	if paths.is_empty():
		print("[level-stat] FAIL 没有产物可查")
		quit(2)
		return
	var rows: Array[Dictionary] = []
	for p in paths:
		rows.append(_stat(p as String))
	if as_json:
		print(JSON.stringify(rows))
	else:
		for r in rows:
			_print_row(r as Dictionary)
	var bad := 0
	for r in rows:
		if not (r as Dictionary)["ok"] as bool:
			bad += 1
	print("[level-stat] 产物=%d 不可用=%d" % [rows.size(), bad])
	quit(0 if bad == 0 else 1)


func _targets() -> Array[String]:
	var out: Array[String] = []
	var sc := _arg("--scene", "")
	if not sc.is_empty():
		out.append(sc)
		return out
	var id := _arg("--level", LevelRegistry.current_id())
	var cfg := LevelRegistry.load_config(id)
	if cfg == null:
		push_error("[level-stat] 配置不存在：%s" % LevelRegistry.config_path(id))
		return out
	out.append(cfg.collision_out)
	out.append(cfg.render_out)
	return out


func _stat(path: String) -> Dictionary:
	var row := {
		"path": path, "ok": false, "exists": FileAccess.file_exists(path),
		"kind": "", "nodes": 0, "bodies": 0, "shapes": 0, "tris": 0,
		"multimeshes": 0, "instances": 0,
		"spawn": [0.0, 0.0, 0.0], "props": {},
	}
	if not (row["exists"] as bool):
		return row
	var ps := load(path)
	if not (ps is PackedScene):
		return row
	row["ok"] = true
	var st := (ps as PackedScene).get_state()
	row["nodes"] = st.get_node_count()
	var props: Dictionary = {}
	for i in st.get_node_count():
		if st.get_node_type(i) == "MultiMeshInstance3D":
			row["multimeshes"] = (row["multimeshes"] as int) + 1
		elif st.get_node_type(i) == "CollisionShape3D":
			row["shapes"] = (row["shapes"] as int) + 1
		elif st.get_node_type(i) == "StaticBody3D":
			row["bodies"] = (row["bodies"] as int) + 1
		if i != 0:
			continue
		for p in st.get_node_property_count(i):
			props[st.get_node_property_name(i, p)] = st.get_node_property_value(i, p)
	row["props"] = props
	if props.has("spawn_position"):
		var v: Vector3 = props["spawn_position"] as Vector3
		row["spawn"] = [v.x, v.y, v.z]
	row["kind"] = "collision" if (row["bodies"] as int) > 0 else "render"
	if (row["kind"] as String) == "collision":
		row["tris"] = int(props.get("collision_triangles", 0))
	else:
		row["instances"] = _sum_counts(props)
	return row


func _sum_counts(props: Dictionary) -> int:
	var n := 0
	var v: Variant = props.get("group_counts", null)
	if v is PackedInt32Array:
		for c in v as PackedInt32Array:
			n += c as int
	return n


func _print_row(r: Dictionary) -> void:
	print("[level-stat] %s" % r["path"])
	if not (r["exists"] as bool):
		print("  （不存在）")
		return
	print("  节点=%d 体=%d 形状=%d 三角=%d MultiMesh=%d 实例=%d spawn=%s" % [
		r["nodes"], r["bodies"], r["shapes"], r["tris"],
		r["multimeshes"], r["instances"], str(r["spawn"])])
	var props: Dictionary = r["props"] as Dictionary
	var keys: Array = props.keys()
	keys.sort()
	var parts: Array[String] = []
	for k in keys:
		if k in ["group_names", "group_counts", "group_aabbs", "instance_transforms"]:
			continue
		parts.append("%s=%s" % [k as String, str(props[k])])
	if not parts.is_empty():
		print("  %s" % " ".join(parts))


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if (args[i] as String) == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback


func _has(flag: String) -> bool:
	return OS.get_cmdline_user_args().has(flag)
