extends Node3D
## 全图排查"幽灵副本糊屏"：先把渲染层里所有"房间尺寸的大盒"实例挑出来
## （三边都 >= 2.5 m、最大边 <= 24 m、盒高 >= 2 m，正好是外壳规则会整体淡出的
## 那一类），去重后挑一批代表点，把角色放进盒子中心，同一机位截两张：
## 遮挡开 / 遮挡关。两张做逐像素比较，差异大的就说明那个白色幽灵盒确实把
## 画面糊住了。用差异比例而不是"纯白占比"，因为小镇那片建筑本身就是白的，
## 纯白占比看不出差别。
## 用法:
##   godot --path D:\GodotProject\warducks --resolution 1280x720 \
##         res://games/duckov/tools/_ghost_hunt.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const SIZE := Vector2i(1280, 720)
const WARMUP := 140
const SETTLE := 110
const MAX_SPOTS := 12
const DEDUP_CELL := 40.0

var _frames := 0
var _vp: SubViewport = null
var _game: Node = null
var _player: Node3D = null
var _cam: Camera3D = null
var _terrain: Node = null
var _occ: Node = null
var _queue: Array = []
var _results: Array = []
var _done := false
var _busy := false
var _img_on: Image = null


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
		_terrain = _game.get_node("Terrain") as Node
		_occ = _game.get_node("LevelOcclusion") as Node
		_queue = _pick_spots()
		print("[hunt] 候选点=%d" % _queue.size())
	_step()


## 挑"房间尺寸大盒"的代表点：按 40 m 网格去重，最多 MAX_SPOTS 个。
func _pick_spots() -> Array:
	var lr := _game.get_node_or_null("LevelRender")
	var out: Array = []
	if lr == null:
		return out
	if lr.has_method("apply_instance_data"):
		lr.call("apply_instance_data")
	var seen: Dictionary = {}
	for child in lr.get_children():
		if not (child is MultiMeshInstance3D):
			continue
		var mmi := child as MultiMeshInstance3D
		var mm := mmi.multimesh
		if mm == null or mm.mesh == null:
			continue
		var la := mm.mesh.get_aabb()
		var cl := la.get_center()
		var hl := la.size * 0.5
		for i in range(mm.instance_count):
			var t := mm.get_instance_transform(i)
			var c := t * cl
			var half := t.basis.x.abs() * hl.x + t.basis.y.abs() * hl.y + t.basis.z.abs() * hl.z
			var sz := half * 2.0
			var mn := minf(sz.x, minf(sz.y, sz.z))
			var mx := maxf(sz.x, maxf(sz.y, sz.z))
			if mn < 2.5 or mx > 24.0 or sz.y < 2.0:
				continue
			var key := "%d_%d" % [floori(c.x / DEDUP_CELL), floori(c.z / DEDUP_CELL)]
			if seen.has(key):
				continue
			seen[key] = true
			out.append({"pos": Vector3(c.x, c.y - half.y + 0.9, c.z), "size": sz})
			if out.size() >= MAX_SPOTS:
				return out
	return out


func _step() -> void:
	if _queue.is_empty():
		_finish()
		return
	_busy = true
	var sp: Dictionary = _queue.pop_front()
	var p: Vector3 = sp["pos"] as Vector3
	var gy := _terrain.call("height_at", p.x, p.z) as float
	var yy := maxf(p.y, gy + 0.2)
	_player.global_position = Vector3(p.x, yy, p.z)
	_cam.set("_smooth_target", _player.global_position)
	_cam.set("_initialized", true)
	await _settle()
	_img_on = _vp.get_texture().get_image()
	_img_on.save_png("res://games/duckov/tools/_hunt_%02d_on.png" % _results.size())
	var st_on := _stats(_img_on)
	var ghosts := _ghost_sizes()
	if _occ != null:
		_occ.set("enabled", false)
		if _occ.has_method("restore_all"):
			_occ.call("restore_all")
	await _settle()
	var img_off := _vp.get_texture().get_image()
	img_off.save_png("res://games/duckov/tools/_hunt_%02d_off.png" % _results.size())
	var st_off := _stats(img_off)
	var diff := _diff(_img_on, img_off)
	var rec := {
		"pos": "%.0f,%.0f" % [p.x, p.z],
		"size": "%.1fx%.1fx%.1f" % [sp["size"].x, sp["size"].y, sp["size"].z],
		"white_on": st_on["white"], "white_off": st_off["white"],
		"sd_on": st_on["sd"], "sd_off": st_off["sd"],
		"diff": diff, "ghosts": ghosts,
		"idx": _results.size(),
	}
	_results.append(rec)
	print("[hunt] %02d 点=(%s) 盒=%s 差异=%.1f%% 纯白 on/off=%.1f/%.1f 对比度 on/off=%.3f/%.3f 幽灵=%s" % [
		rec["idx"], rec["pos"], rec["size"], diff,
		st_on["white"], st_off["white"], st_on["sd"], st_off["sd"], ghosts])
	if _occ != null:
		_occ.set("enabled", true)
	await _settle()
	_busy = false
	_step()


func _finish() -> void:
	print("[hunt] ---- 按糊屏程度排序 ----")
	var srt := _results.duplicate()
	srt.sort_custom(func(a, b): return float(a["diff"]) > float(b["diff"]))
	for r in srt:
		print("[hunt] %02d 点=(%s) 差异=%.1f%% 对比度 on/off=%.3f/%.3f 幽灵=%s" % [
			int(r["idx"]), r["pos"], float(r["diff"]),
			float(r["sd_on"]), float(r["sd_off"]), str(r["ghosts"])])
	print("[hunt] 全部完成")
	_done = true
	get_tree().quit(0)


func _settle() -> void:
	for _i in range(SETTLE):
		await RenderingServer.frame_post_draw


## 画面中央区域（避开 HUD）的纯白占比和亮度标准差。
func _stats(img: Image) -> Dictionary:
	var white := 0
	var tot := 0
	var sum := 0.0
	var sum2 := 0.0
	var x0 := int(img.get_width() * 0.22)
	var x1 := int(img.get_width() * 0.78)
	var y0 := int(img.get_height() * 0.10)
	var y1 := int(img.get_height() * 0.72)
	for y in range(y0, y1, 3):
		for x in range(x0, x1, 3):
			var c := img.get_pixel(x, y)
			tot += 1
			if c.r > 0.86 and c.g > 0.86 and c.b > 0.86:
				white += 1
			var l := 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
			sum += l
			sum2 += l * l
	var mean := sum / float(maxf(tot, 1))
	var varr := maxf(sum2 / float(maxf(tot, 1)) - mean * mean, 0.0)
	return {"white": 100.0 * float(white) / float(maxf(tot, 1)), "sd": sqrt(varr)}


## 两张图不一样的像素占比（亮度差 > 0.03 算不一样）。
func _diff(a: Image, b: Image) -> float:
	var changed := 0
	var tot := 0
	var x0 := int(a.get_width() * 0.22)
	var x1 := int(a.get_width() * 0.78)
	var y0 := int(a.get_height() * 0.10)
	var y1 := int(a.get_height() * 0.72)
	for y in range(y0, y1, 3):
		for x in range(x0, x1, 3):
			var ca := a.get_pixel(x, y)
			var cb := b.get_pixel(x, y)
			tot += 1
			var la := 0.2126 * ca.r + 0.7152 * ca.g + 0.0722 * ca.b
			var lb := 0.2126 * cb.r + 0.7152 * cb.g + 0.0722 * cb.b
			if absf(la - lb) > 0.03:
				changed += 1
	return 100.0 * float(changed) / float(maxf(tot, 1))


## 当前在用幽灵副本的尺寸（最大边，米）
func _ghost_sizes() -> String:
	if _occ == null:
		return "-"
	var slots: Array = _occ.get("_slots") as Array
	var out: Array = []
	for s in slots:
		var sd := s as Dictionary
		if not bool(sd["busy"]):
			continue
		var mi := sd["mi"] as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var ab := mi.global_transform * mi.mesh.get_aabb()
		var mx := maxf(ab.size.x, maxf(ab.size.y, ab.size.z))
		out.append("%.1f" % mx)
	return "[" + ",".join(out) + "]" if out.size() > 0 else "[]"
