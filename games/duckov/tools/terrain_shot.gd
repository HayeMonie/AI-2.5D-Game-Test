extends Node3D
## 地形目视验收：把主场景渲进离屏 SubViewport，从出生点按人眼高度朝四个方向各拍一张，
## 再补一张 45 度俯视和一张正俯视，用来看地形和建筑地坪接不接得上。
## 用法: godot --path <proj> --rendering-driver d3d12 --resolution 1280x720 \
##            res://games/duckov/tools/terrain_shot.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const WARMUP := 150
const SIZE := Vector2i(1280, 720)
## 眼高（米）：相机架在角色胸口略高的位置，最接近实际游玩视角
const EYE := 1.6

var _vp: SubViewport = null
var _game: Node = null
var _frames := 0
var _done := false
var _terr_mi: MeshInstance3D = null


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
	cam.set_process(false)
	cam.far = 3000.0
	var base := player.global_position
	print("[terr_shot] player=%s" % str(base))
	var terr := _game.get_node_or_null("Terrain") as Node3D
	if terr != null:
		var mi := terr.get_node_or_null("Mesh") as MeshInstance3D
		_terr_mi = mi
		_report_surface(terr, base)
		print("[terr_shot] Terrain=%s mesh_inst=%s visible=%s in_tree=%s" % [
			str(terr), str(mi),
			str(mi.visible) if mi != null else "-",
			str(mi.is_visible_in_tree()) if mi != null else "-"])
		if mi != null and mi.mesh != null:
			print("[terr_shot]   mesh aabb=%s surfaces=%d mat=%s" % [
				str(mi.mesh.get_aabb()), mi.mesh.get_surface_count(),
				str(mi.get_surface_override_material(0))])
	else:
		print("[terr_shot] 没有 Terrain 节点！")
	var dirs := {
		"n": Vector3(0.0, 0.0, -1.0), "e": Vector3(1.0, 0.0, 0.0),
		"s": Vector3(0.0, 0.0, 1.0), "w": Vector3(-1.0, 0.0, 0.0),
	}
	for k in dirs:
		cam.global_position = base + Vector3(0.0, EYE, 0.0)
		cam.look_at(base + Vector3(0.0, 1.2, 0.0) + (dirs[k] as Vector3) * 40.0, Vector3.UP)
		await _two_frames()
		_save("res://games/duckov/tools/_terr_%s.png" % k)
	# 近景特写：装饰物和法线扰动都是"近看才存在"的效果，得有一张贴地的视角
	cam.global_position = base + Vector3(0.0, 2.2, 0.0)
	cam.look_at(base + Vector3(0.0, 0.0, -9.0), Vector3.UP)
	await _two_frames()
	_save("res://games/duckov/tools/_terr_close.png")
	cam.global_position = base + Vector3(0.0, 45.0, 45.0)
	cam.look_at(base, Vector3.UP)
	await _two_frames()
	_save("res://games/duckov/tools/_terr_hi.png")
	# 草地特写：出生点正好压在马路上，站在原地拍到的全是路面，
	# 得先找一片草权重高的地方，才能验证草的颜色和草丛
	var gp := _find_grass(terr, base)
	print("[terr_shot] 草地取样点 %s" % str(gp))
	var gy: float = terr.call("height_at", gp.x, gp.z) if terr != null else 0.0
	gp.y = gy
	cam.global_position = gp + Vector3(0.0, 1.7, 0.0)
	cam.look_at(gp + Vector3(0.0, 0.6, -8.0), Vector3.UP)
	await _two_frames()
	_save("res://games/duckov/tools/_terr_grass.png")
	cam.global_position = gp + Vector3(0.0, 14.0, 14.0)
	cam.look_at(gp, Vector3.UP)
	await _two_frames()
	_save("res://games/duckov/tools/_terr_grass_hi.png")
	cam.global_position = base + Vector3(0.0, 260.0, 0.0)
	cam.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	await _two_frames()
	_save("res://games/duckov/tools/_terr_top.png")
	# 只留地形：关掉关卡渲染层，画面里就只剩地表，方便量化颜色
	var level := _game.get_node_or_null("LevelRender") as Node3D
	if level != null:
		level.visible = false
	cam.global_position = base + Vector3(0.0, 55.0, 55.0)
	cam.look_at(base, Vector3.UP)
	await _two_frames()
	# 先拍一张带装饰物的，再把装饰物藏掉拍纯地表：两张一样就说明草没长出来
	var scatter := terr.get_node_or_null("Scatter") as Node3D if terr != null else null
	print("[terr_shot] Scatter=%s" % str(scatter))
	_save("res://games/duckov/tools/_terr_scatter.png")
	if scatter != null:
		scatter.visible = false
	await _two_frames()
	_save("res://games/duckov/tools/_terr_bare.png")
	cam.global_position = base + Vector3(0.0, 400.0, 0.0)
	cam.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	cam.far = 3000.0
	await _two_frames()
	_save("res://games/duckov/tools/_terr_bare_top.png")
	# 对照：把地形藏掉再拍一张。两张一样就说明画面里压根没画到地形
	if _terr_mi != null:
		_terr_mi.visible = false
	await _two_frames()
	_save("res://games/duckov/tools/_terr_off.png")
	if _terr_mi != null:
		_terr_mi.visible = true
	get_tree().quit(0)


## 从出生点往外找一片真正的草地（草权重高、不在路上也不在建筑裙边），
## 否则拍到的永远是脚下那条马路。
func _find_grass(terr: Node3D, base: Vector3) -> Vector3:
	if terr == null:
		return base
	for r in range(12, 220, 12):
		for deg in range(0, 360, 24):
			var a: float = deg_to_rad(float(deg) + float(r) * 0.37)
			var p: Vector3 = base + Vector3(cos(a), 0.0, sin(a)) * float(r)
			var v = terr.call("weight_at", p.x, p.z)
			if not (v is Color):
				continue
			var w: Color = v as Color
			if w.b > 0.62 and w.r < 0.04 and w.g < 0.10 and w.a < 0.05:
				return p
	return base


func _two_frames() -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	print("[terr_shot] %s err=%d" % [path, img.save_png(path)])
	print("[terr_shot]   %s" % _avg_color(img))


## 画面中央那块（避开 HUD 和小地图）的平均色 + 绿色优势：
## 用来客观判断地形到底是绿的还是棕的，不靠肉眼看描述。
func _avg_color(img: Image) -> String:
	var w: int = img.get_width()
	var h: int = img.get_height()
	var x0: int = int(float(w) * 0.10)
	var x1: int = int(float(w) * 0.72)
	var y0: int = int(float(h) * 0.10)
	var y1: int = int(float(h) * 0.62)
	var sr := 0.0
	var sg := 0.0
	var sb := 0.0
	var green := 0
	var brown := 0
	var grey := 0
	var n := 0
	var detail := 0.0
	var dn := 0
	for y in range(y0, y1, 3):
		for x in range(x0, x1, 3):
			var c := img.get_pixel(x, y)
			sr += c.r
			sg += c.g
			sb += c.b
			n += 1
			if c.g > c.r * 1.08 and c.g > c.b * 1.15:
				green += 1
			elif c.r > c.g * 1.06 and c.g >= c.b:
				brown += 1
			elif absf(c.r - c.g) < 0.05 and absf(c.g - c.b) < 0.07:
				grey += 1
			# 细节度：和右/下邻居的亮度差。地面越糊这个值越接近 0
			if x + 3 < x1 and y + 3 < y1:
				var lr: float = c.r * 0.3 + c.g * 0.6 + c.b * 0.1
				var r: Color = img.get_pixel(x + 3, y)
				var d: Color = img.get_pixel(x, y + 3)
				detail += absf(lr - (r.r * 0.3 + r.g * 0.6 + r.b * 0.1))
				detail += absf(lr - (d.r * 0.3 + d.g * 0.6 + d.b * 0.1))
				dn += 2
	if n == 0:
		return "no pixels"
	return "平均色 rgb=(%.3f, %.3f, %.3f) 绿 %.0f%% 棕 %.0f%% 灰 %.0f%% 细节度 %.4f" % [
		sr / float(n), sg / float(n), sb / float(n),
		100.0 * float(green) / float(n), 100.0 * float(brown) / float(n),
		100.0 * float(grey) / float(n), detail / float(maxi(dn, 1))]


## 出生点周围的地表构成：直接读掩码，判断"脚下到底是什么地"，
## 比盯着截图猜可信得多。
func _report_surface(terr: Node3D, base: Vector3) -> void:
	for p in [Vector2(0.0, 0.0), Vector2(15.0, 0.0), Vector2(-15.0, 0.0), Vector2(0.0, 15.0),
			Vector2(0.0, -15.0), Vector2(40.0, 40.0), Vector2(-60.0, 60.0), Vector2(120.0, -80.0)]:
		var v = terr.call("weight_at", base.x + (p as Vector2).x, base.z + (p as Vector2).y)
		if not (v is Color):
			continue
		var w: Color = v as Color
		print("[terr_shot] 地表 @(%+6.0f,%+6.0f) 路%.2f 夯实土%.2f 草%.2f 泥%.2f" % [
			(p as Vector2).x, (p as Vector2).y, w.r, w.g, w.b, w.a])
