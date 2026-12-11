extends Node3D
## 锈雾的**地面视角**出图（docs/02_实现移植/锈潮_S2_锈雾_移植说明.md §3.4）。
## 相机参数照 top_down_camera.gd 的默认（俯角 62° / 距离 19 m / FOV 35 / yaw 30），
## 拍的就是玩家实际看到的画面 —— 不是俯视示意图。
##
##   _rust_fog_ground_t0.png    t=0
##   _rust_fog_ground_t30.png   雾漂了 30 秒之后（同一机位，同一块地）
##   _rust_fog_edge.png         站在雾的软边上
##
## 前两张的差别只该是"那片锈云挪过去了"。
##
## 用法（必须前台窗口，headless 渲不出东西）:
##   godot --path <proj> --rendering-driver d3d12 --resolution 1280x720 \
##         res://games/duckov/tools/rust_fog_ground_shot.tscn

const TERRAIN_SCENE := "res://games/duckov/scenes/terrain.tscn"
const VIEW_SCENE := "res://games/duckov/scenes/rust_fog_view.tscn"
const MAP_RES := "res://games/duckov/data/level_map.tres"
const SIZE := Vector2i(1280, 720)
## 与 top_down_camera.gd 的默认值一致
const PITCH := -62.0
const YAW := 30.0
const DIST := 19.0
const FOV := 35.0
const WARMUP := 10
## 两张间隔多少秒（雾漂移速度 3.2 m/s → 30 s 走 96 m，正好一个半径）
const GAP_SEC := 30.0

var _frames := 0
var _stage := 0
var _busy := false
var _vp: SubViewport = null
var _terr: Node = null
var _scatter: Node = null
var _cam: Camera3D = null
var _spot := Vector2.ZERO
var _radius := 90.0


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_vp.add_child(_make_environment())
	_vp.add_child(_make_sun())
	var t := (load(TERRAIN_SCENE) as PackedScene).instantiate()
	_vp.add_child(t)
	_terr = t
	_scatter = t.find_child("Scatter", true, false)
	if _scatter != null:
		_scatter.set_process(false)
	var map := load(MAP_RES) as LevelMap
	var bounds := Rect2(60.0, -720.0, 680.0, 900.0)
	if map != null and map.world_rect.size.x > 0.001:
		bounds = map.world_rect
	_spot = _pick_spot(bounds)
	_radius = RustDefs.num("fog", "radius", 90.0)
	# 两团：一团压在镜头前（看雾），一团在旁边（看它们各走各的）
	var drift := RustDefs.num("fog", "drift_speed", 3.2)
	RustFog.configure(bounds, [
		{"center": _spot, "vel": Vector2(drift, 0.0)},
		{"center": _spot + Vector2(300.0, -260.0), "vel": Vector2(0.0, drift)},
	])
	_vp.add_child((load(VIEW_SCENE) as PackedScene).instantiate())
	_build_chunks_near(_spot)
	_add_camera()


func _process(_delta: float) -> void:
	if _busy:
		return
	_frames += 1
	if _frames < WARMUP:
		return
	if _stage == 0:
		_stage = 1
		await _snap("res://games/duckov/tools/_rust_fog_ground_t0.png")
		return
	if _stage == 1:
		_stage = 2
		RustFog.tick(GAP_SEC)
		return
	if _stage == 2:
		_stage = 3
		await _snap("res://games/duckov/tools/_rust_fog_ground_t30.png")
		return
	if _stage == 3:
		_stage = 4
		_aim_at_edge()
		return
	if _stage == 4 and _frames > WARMUP + 8:
		_stage = 5
		await _snap("res://games/duckov/tools/_rust_fog_edge.png")
		_report()
		get_tree().quit(0)


func _snap(path: String) -> void:
	_busy = true
	await _two_frames()
	_save(path)
	_busy = false


func _report() -> void:
	var all := RustFog.blobs()
	var parts := PackedStringArray()
	for i in all.size():
		var c: Vector2 = (all[i] as Dictionary).get("center", Vector2.ZERO)
		parts.append("#%d (%.0f, %.0f)" % [i, c.x, c.y])
	var at := Vector3(_spot.x, 0.0, _spot.y)
	print("[fog-shot] %.0f 秒后 雾心：%s" % [GAP_SEC, " | ".join(parts)])
	print("[fog-shot] 落点 (%.0f, %.0f) 处浓度 %.2f（世界雾毯画的是同一个数）" % [
		_spot.x, _spot.y, RustFogView.visual_density(at)])


# ---------------------------------------------------------------- 取景

## 挑一块会长草的地（路面 / 夯实土 / 泥上不长装饰物），顺带当雾心
func _pick_spot(bounds: Rect2) -> Vector2:
	var c := bounds.get_center()
	for dz in range(-3, 4):
		for dx in range(-3, 4):
			var p := c + Vector2(float(dx) * 45.0, float(dz) * 45.0)
			if not bounds.grow(-120.0).has_point(p):
				continue
			var w: Color = _terr.weight_at(p.x, p.y)
			if w.r <= 0.25 and w.g <= 0.35 and w.a <= 0.35 and w.b >= 0.30:
				return p
	return c


func _build_chunks_near(p: Vector2) -> void:
	if _scatter == null:
		return
	var cell := 32.0
	var ci := Vector2i(int(floor(p.x / cell)), int(floor(p.y / cell)))
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			_scatter._build_chunk(ci + Vector2i(dx, dz), 0)


## 与 top_down_camera._update_offset 同一套算法：先按俯角算远与高，再绕 Y 轴摆
func _add_camera() -> void:
	_cam = Camera3D.new()
	_cam.near = 0.1
	_cam.far = 800.0
	_cam.fov = FOV
	_vp.add_child(_cam)
	_aim(_spot)


func _aim(p: Vector2) -> void:
	var pitch := deg_to_rad(PITCH)
	var yaw := deg_to_rad(YAW)
	var horiz := cos(-pitch) * DIST
	var off := Vector3(sin(yaw) * horiz, sin(-pitch) * DIST, cos(yaw) * horiz)
	var target := Vector3(p.x, _terr.height_at(p.x, p.y), p.y)
	_cam.global_position = target + off
	_cam.look_at(target, Vector3.UP)
	_cam.rotation.z = 0.0


## 站到雾的软边上。注意 smoothstep 让边缘附近浓度衰减得很快：
## 0.98R 处浓度只有 0.001，什么也看不见；真正"能看出边界"的是 0.6~0.8R，
## 所以取景点压在 0.7R，让那条软边正好横穿画面。
func _aim_at_edge() -> void:
	var c: Vector2 = (RustFog.blobs()[0] as Dictionary).get("center", Vector2.ZERO)
	_build_chunks_near(c + Vector2(_radius * 0.7, 0.0))
	_aim(c + Vector2(_radius * 0.70, 0.0))


func _make_environment() -> WorldEnvironment:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.36, 0.52, 0.72)
	sky_mat.sky_horizon_color = Color(0.62, 0.72, 0.82)
	sky_mat.ground_bottom_color = Color(0.22, 0.20, 0.18)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.0
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var node := WorldEnvironment.new()
	node.environment = env
	return node


func _make_sun() -> DirectionalLight3D:
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-45.0, 30.0, 0.0)
	sun.light_energy = 1.6
	sun.shadow_enabled = false
	return sun


func _two_frames() -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	print("[fog-shot] %s err=%d size=%s" % [path, img.save_png(path), str(img.get_size())])
