extends Node3D
## 遮挡系统体检：把角色瞬移到指定点，等淡入淡出跑完，然后打印
## LevelOcclusion 的内部状态（多少实例被遮挡、幽灵副本的 alpha / 网格 / 包围盒），
## 顺手截一张图。用来查"画面被一个白色长方体糊住 / 透视失效"。
## 用法:
##   godot --path D:\GodotProject\warducks --resolution 1280x720 \
##         res://games/duckov/tools/_occ_diag.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const SIZE := Vector2i(1280, 720)
const WARMUP := 140
const SETTLE := 150
const SPOTS := [
	{"name": "town", "pos": Vector3(687.0, 0.0, -472.0)},
	{"name": "house", "pos": Vector3(603.0, 0.0, -458.0)},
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
		print("[occ] 全部完成")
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
	_report(sp)
	_busy = false
	_step()


func _settle() -> void:
	for _i in range(SETTLE):
		await RenderingServer.frame_post_draw


func _report(sp: Dictionary) -> void:
	var tag: String = sp["name"] as String
	var img := _vp.get_texture().get_image()
	img.save_png("res://games/duckov/tools/_occ_%s.png" % tag)
	# 画面里纯白像素占比：幽灵副本是无光照纯白，糊住画面时这一项会飙高
	var white := 0
	var tot := 0
	for y in range(0, img.get_height(), 4):
		for x in range(0, img.get_width(), 4):
			var c := img.get_pixel(x, y)
			tot += 1
			if c.r > 0.86 and c.g > 0.86 and c.b > 0.86:
				white += 1
	if _occ == null:
		print("[occ] 找不到 LevelOcclusion")
		return
	var hidden := _occ.call("hidden_count") as int
	var states: Dictionary = _occ.get("_states") as Dictionary
	var slots: Array = _occ.get("_slots") as Array
	var alphas: Array = []
	for raw in states:
		var st: Dictionary = states[raw] as Dictionary
		alphas.append("%.2f" % float(st["alpha"]))
	print("[occ] %s 角色=%s  纯白像素=%.1f%%  遮挡中=%d  幽灵槽=%d  alpha=[%s]" % [
		tag, str(_player.global_position), 100.0 * float(white) / float(tot),
		hidden, slots.size(), ",".join(alphas)])
	var busy := 0
	for s in slots:
		var sd := s as Dictionary
		if not bool(sd["busy"]):
			continue
		busy += 1
		var mi := sd["mi"] as MeshInstance3D
		var mat := sd["mat"] as ShaderMaterial
		if mi == null:
			continue
		var ab := mi.global_transform * mi.mesh.get_aabb() if mi.mesh != null else AABB()
		print("[occ]   幽灵 mesh=%s alpha=%.2f 中心=(%.1f, %.1f, %.1f) 尺寸=(%.1f, %.1f, %.1f)" % [
			mi.mesh.resource_name if mi.mesh != null else "?",
			float(mat.get_shader_parameter("alpha")) if mat != null else -1.0,
			ab.get_center().x, ab.get_center().y, ab.get_center().z,
			ab.size.x, ab.size.y, ab.size.z])
	print("[occ]   在用幽灵槽 %d / %d" % [busy, slots.size()])
