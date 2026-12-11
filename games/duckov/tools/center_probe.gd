extends Node3D
## 精确测量：正交俯视渲染两次（角色可见 / 角色隐藏），差分得到角色轮廓，
## 再用一根 1 m 处的标柱标定像素比例，算出角色轮廓中心相对旋转轴的水平偏移。

const MAIN := "res://games/duckov/scenes/main.tscn"
const WARMUP := 150
const SIZE := Vector2i(900, 900)
const OUT_DIR := "D:/GodotProject/"

var _frames := 0
var _done := false
var _vp: SubViewport = null
var _game: Node = null
var _post: MeshInstance3D = null


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)


func _process(_delta: float) -> void:
	_frames += 1
	if _frames < WARMUP or _done:
		return
	_done = true
	var player := _game.get_node("Player") as Node3D
	var cam := _game.get_node("Camera3D") as Camera3D
	var level := _game.get_node("LevelRender") as Node3D
	if level != null:
		level.visible = false
	var base := _game.get_node_or_null("Terrain") as Node3D
	if base != null:
		base.visible = false

	# 标定标柱：角色 +X 方向 1 m 处
	_post = MeshInstance3D.new()
	_post.mesh = CylinderMesh.new()
	var cm := _post.mesh as CylinderMesh
	cm.top_radius = 0.03
	cm.bottom_radius = 0.03
	cm.height = 4.0
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.0, 0.0)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_post.material_override = mat
	player.add_child(_post)
	_post.global_position = player.global_position + Vector3(1.0, 2.0, 0.0)

	cam.set_process(false)
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 4.0
	cam.near = 0.05
	cam.far = 60.0
	cam.global_position = player.global_position + Vector3(0.0, 20.0, 0.0)
	cam.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	var duck := player.get_node("ModelPivot/Duck") as Node3D
	var weapon := player.get_node("ModelPivot/Weapon") as Node3D
	# 两次渲染都不显示武器，差分出来的就只是角色本体
	weapon.visible = false
	await _two()
	var a := _vp.get_texture().get_image()
	a.save_png(OUT_DIR + "_probe_a.png")
	duck.visible = false
	await _two()
	var b := _vp.get_texture().get_image()
	b.save_png(OUT_DIR + "_probe_b.png")
	duck.visible = true
	weapon.visible = true
	_measure(a, b)
	get_tree().quit(0)


func _two() -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw


func _measure(a: Image, b: Image) -> void:
	var w := a.get_width()
	var h := a.get_height()
	var sx := 0.0
	var sy := 0.0
	var sn := 0
	var px := 0.0
	var py := 0.0
	var pn := 0
	for y in range(h):
		for x in range(w):
			var ca := a.get_pixel(x, y)
			var cb := b.get_pixel(x, y)
			# 标定的红色标柱
			if ca.r > 0.5 and ca.g < 0.25 and ca.b < 0.25:
				px += x
				py += y
				pn += 1
				continue
			var d := absf(ca.r - cb.r) + absf(ca.g - cb.g) + absf(ca.b - cb.b)
			if d > 0.06:
				sx += x
				sy += y
				sn += 1
	if pn == 0 or sn == 0:
		print("[center] failed: post=%d silhouette=%d" % [pn, sn])
		return
	var post_x := px / float(pn)
	var post_y := py / float(pn)
	var cx := float(w) * 0.5
	var cy := float(h) * 0.5
	var per_m := absf(post_x - cx)  # 标柱在 +X 1 m 处
	var sil_x := sx / float(sn)
	var sil_y := sy / float(sn)
	print("[center] image=%dx%d center=(%.1f, %.1f) post=(%.1f, %.1f) px_per_m=%.2f" % [
		w, h, cx, cy, post_x, post_y, per_m])
	print("[center] silhouette pixels=%d centroid=(%.1f, %.1f)" % [sn, sil_x, sil_y])
	print("[center] offset from rotation axis: x=%+.3f m  z=%+.3f m  (screen down = +Z)" % [
		(sil_x - cx) / per_m, (sil_y - cy) / per_m])
