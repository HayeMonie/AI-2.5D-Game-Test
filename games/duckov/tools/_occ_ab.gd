extends Node3D
## 遮挡系统 A/B 体检：同一个机位，先按现状（遮挡开）截一张，再把遮挡
## 整个关掉（restore_all + enabled=false）截一张，对比两张图的
##   - 纯白像素占比（幽灵副本是无光照纯白，糊住画面时这项会飙升）
##   - 亮度均值 / 亮度标准差（标准差低 = 画面被拍平成一片，没有纵深）
## 用来定位"画面被白色长方体包住 / 透视（看穿）失效"。
## 用法:
##   godot --path D:\GodotProject\warducks --resolution 1280x720 \
##         res://games/duckov/tools/_occ_ab.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const SIZE := Vector2i(1280, 720)
const WARMUP := 140
const SETTLE := 150
const SPOTS := [
	{"name": "town", "pos": Vector3(687.0, 0.0, -472.0)},
	{"name": "gate", "pos": Vector3(96.0, 0.0, -276.0)},
]

var _frames := 0
var _vp: SubViewport = null
var _game: Node = null
var _player: Node3D = null
var _cam: Camera3D = null
var _terrain: Node = null
var _occ: Node = null
var _queue: Array = []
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
		_terrain = _game.get_node("Terrain") as Node
		_occ = _game.get_node("LevelOcclusion") as Node
		for sp in SPOTS:
			_queue.append(sp)
	_step()


func _step() -> void:
	if _queue.is_empty():
		print("[ab] 全部完成")
		_done = true
		get_tree().quit(0)
		return
	_busy = true
	var sp: Dictionary = _queue.pop_front()
	var p: Vector3 = sp["pos"] as Vector3
	var gy := _terrain.call("height_at", p.x, p.z) as float
	_player.global_position = Vector3(p.x, gy + 0.2, p.z)
	_cam.set("_smooth_target", _player.global_position)
	_cam.set("_initialized", true)
	await _settle()
	_report(sp, "on")
	# 彻底关掉遮挡：还原所有被缩零的实例 + 停掉 process
	if _occ != null:
		_occ.set("enabled", false)
		if _occ.has_method("restore_all"):
			_occ.call("restore_all")
	await _settle()
	_report(sp, "off")
	if _occ != null:
		_occ.set("enabled", true)
	await _settle()
	_busy = false
	_step()


func _settle() -> void:
	for _i in range(SETTLE):
		await RenderingServer.frame_post_draw


## 统计一张图的"糊白 / 拍平"程度。只看画面中央区域，避开 HUD。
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
	var varc := maxf(sum2 / float(maxf(tot, 1)) - mean * mean, 0.0)
	return {
		"white": 100.0 * float(white) / float(maxf(tot, 1)),
		"mean": mean,
		"sd": sqrt(varc),
	}


func _report(sp: Dictionary, mode: String) -> void:
	var tag: String = sp["name"] as String
	var img := _vp.get_texture().get_image()
	img.save_png("res://games/duckov/tools/_occab_%s_%s.png" % [tag, mode])
	var st := _stats(img)
	print("[ab] %-6s %-3s 纯白=%.1f%%  亮度均值=%.3f  对比度(sd)=%.3f" % [
		tag, mode, st["white"], st["mean"], st["sd"]])
	if mode != "on" or _occ == null:
		return
	var hidden := _occ.call("hidden_count") as int
	var states: Dictionary = _occ.get("_states") as Dictionary
	var slots: Array = _occ.get("_slots") as Array
	print("[ab]   遮挡中=%d  幽灵槽=%d" % [hidden, slots.size()])
	var big := 0
	var busy := 0
	for s in slots:
		var sd := s as Dictionary
		if not bool(sd["busy"]):
			continue
		busy += 1
		var mi := sd["mi"] as MeshInstance3D
		var mat := sd["mat"] as ShaderMaterial
		if mi == null or mi.mesh == null:
			continue
		var ab := mi.global_transform * mi.mesh.get_aabb()
		var mx := maxf(ab.size.x, maxf(ab.size.y, ab.size.z))
		if mx > 4.0:
			big += 1
		print("[ab]   幽灵 alpha=%.2f 尺寸=(%.1f, %.1f, %.1f) 最大边=%.1f" % [
			float(mat.get_shader_parameter("alpha")) if mat != null else -1.0,
			ab.size.x, ab.size.y, ab.size.z, mx])
	print("[ab]   在用幽灵=%d  其中最大边>4m 的=%d" % [busy, big])
