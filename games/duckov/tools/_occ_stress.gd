extends Node3D
## 压测淡出预算：把角色丢进实例最挤的那块地方（多层建筑里一整摞楼板同时压在
## 视线上），看命中数量、淡出预算有没有生效、以及每帧耗时会不会炸。
##
## 用法:
##   godot --path D:\GodotProject\warducks --resolution 1024x640 \
##         res://games/duckov/tools/_occ_stress.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const SIZE := Vector2i(1024, 640)
const WARMUP := 120
const SETTLE := 60
const MEASURE := 40

var _frames := 0
var _vp: SubViewport = null
var _game: Node = null
var _player: Node3D = null
var _cam: Camera3D = null
var _occ: Node = null
var _done := false
var _busy := false


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)


func _process(_delta: float) -> void:
	_frames += 1
	if _done or _busy or _frames < WARMUP:
		return
	if _player == null:
		_player = _game.get_node("Player") as Node3D
		_cam = _game.get_node("Camera3D") as Camera3D
		_occ = _game.get_node_or_null("LevelOcclusion")
	_run()


func _run() -> void:
	_busy = true
	var p := _densest_cell()
	print("[stress] 最密处=%s" % str(p))
	_player.global_position = p
	_cam.set("_smooth_target", p)
	_cam.set("_initialized", true)
	await _settle()
	_dump("遮挡开")
	var t_on := await _measure()
	if _occ != null:
		_occ.set("enabled", false)
		if _occ.has_method("restore_all"):
			_occ.call("restore_all")
	await _settle()
	_dump("遮挡关")
	var t_off := await _measure()
	print("[stress] 平均帧耗时 遮挡开=%.1fms 遮挡关=%.1fms" % [t_on, t_off])
	var img := _vp.get_texture().get_image()
	if img != null:
		img.save_png("res://games/duckov/tools/_stress_dense.png")
	_finish()


func _dump(tag: String) -> void:
	if _occ == null:
		return
	var hidden: Dictionary = _occ.get("_hidden")
	var slots: Array = _occ.get("_slots")
	var busy := 0
	for s in slots:
		if bool((s as Dictionary)["busy"]):
			busy += 1
	print("[stress] %s 命中=%d 槽位=%d/%d 挡路都淡开了=%s" % [
		tag, hidden.size(), busy, slots.size(),
		str(_occ.call("blockers_covered")) if _occ.has_method("blockers_covered") else "-"])


## 连续若干帧的平均耗时（毫秒）
func _measure() -> float:
	var t0 := Time.get_ticks_usec()
	for _i in range(MEASURE):
		await get_tree().process_frame
	return float(Time.get_ticks_usec() - t0) / 1000.0 / float(MEASURE)


## 实例最挤的 8 m 网格中心，落在这个位置能站住的高度上。
func _densest_cell() -> Vector3:
	var tally: Dictionary = {}
	var lr := _game.get_node_or_null("LevelRender")
	if lr != null:
		for child in lr.get_children():
			if not (child is MultiMeshInstance3D):
				continue
			var mm := (child as MultiMeshInstance3D).multimesh
			if mm == null or mm.mesh == null:
				continue
			var cl := mm.mesh.get_aabb().get_center()
			for i in range(mm.instance_count):
				var c := mm.get_instance_transform(i) * cl
				var key := "%d_%d" % [floori(c.x / 8.0), floori(c.z / 8.0)]
				tally[key] = int(tally.get(key, 0)) + 1
	var best_key := ""
	var best_n := 0
	for k in tally:
		if int(tally[k]) > best_n:
			best_n = int(tally[k])
			best_key = String(k)
	if best_key == "":
		return Vector3.ZERO
	var parts := best_key.split("_")
	return Vector3((float(str(parts[0])) + 0.5) * 8.0, 4.0,
		(float(str(parts[1])) + 0.5) * 8.0)


func _finish() -> void:
	print("[stress] 完成")
	_done = true
	get_tree().quit(0)


func _settle() -> void:
	for _i in range(SETTLE):
		await get_tree().process_frame
