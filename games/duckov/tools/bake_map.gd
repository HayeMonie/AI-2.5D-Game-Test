extends Node3D
## 把关卡从正上方用正交相机渲成一张俯视贴图，存成 PNG，并顺手写好
## data/level_map.tres（世界矩形 + 出生点），供游戏内小地图 / 大地图直接用。
##
## 范围不再写死成单图的 x∈[60,740] / z∈[-720,180]：现在由 world_tiles.gd
## 里各图世界矩形取并集，拼进来的图越多这里自动跟着变大。
##
## BUG.55~58：底图必须来自当前运行时同一份地形与静态设施。旧版只塞了
## `ground_base.tscn` 的大平面和 10 月 25 日烘的 world_render，地形重做、
## 安全区机坪和后续静态摆件都不在图上，所以同一栋楼在游戏里和地图上对不上。
## 现在改为 terrain.tscn + world_render.scn + 安全区机坪，并把 world_rect /
## 贴图尺寸 / 机坪位置写进 `map_world_meta.json`，供对拍探针复核。
##
## 用法（必须前台窗口，headless 渲不出东西）:
##   godot --path <proj> --rendering-driver d3d12 --resolution 1024x640 \
##         res://games/duckov/tools/bake_map.tscn

## 用 preload 而不是 class_name：脚本刚建时全局类缓存可能还没刷新
const WORLD_TILES := preload("res://games/duckov/scripts/world_tiles.gd")
const RENDER_SCENE := "res://games/duckov/scenes/world_render.scn"
const TERRAIN_SCENE := "res://games/duckov/scenes/terrain.tscn"
const HELIPAD_SCRIPT := preload("res://games/duckov/scripts/vehicle/helipad.gd")
const FACTION_DEFS := preload("res://games/duckov/scripts/raid/faction_defs.gd")
const OUT_PNG := "res://games/duckov/art/level/map_world.png"
const OUT_TRES := "res://games/duckov/data/level_map.tres"
const OUT_META := "res://games/duckov/art/level/map_world_meta.json"
const MAP_SCRIPT := "res://games/duckov/scripts/level_map.gd"
## 机坪摆点和 main._pad_spot() 同一组候选；在没有车辆 / 停车场实体的
## 烘焙场景里，(0,-16) 是第一个不会被 3×3 车位占住的点。
const PAD_OFFSET := Vector2(0.0, -16.0)

# 覆盖范围：拼接后的世界矩形，两张图并起来是 x[-40,2180] z[-950,260]
var X0 := 0.0
var X1 := 0.0
var Z0 := 0.0
var Z1 := 0.0
## 每贴图像素覆盖多少米。单图时是 0.4 m/px（1700x2250）；拼成两张后世界横向
## 翻了三倍，再按 0.4 烘就是 5450x3025，贴图和小地图都扛不住，所以放到
## 1 m/px：2220x1210，总量反而比单图小，小地图（3 px/m）是 3 倍放大依然清楚
const CELL := 1.0
const WARMUP := 8
const CAM_ALT := 520.0
## 调试：在世界里插两根纯色柱子，渲完后核对它们落在贴图的哪个像素上，
## 用来确认"世界 (x,z) → 贴图像素"的换算没搞反、没偏移。
const VERIFY := false
const VERIFY_POINTS: Array[Vector2] = [Vector2(220.0, -620.0), Vector2(600.0, 100.0)]

var _vp: SubViewport = null
var _frames := 0
var _done := false


func _ready() -> void:
	var r: Rect2 = (WORLD_TILES as GDScript).world_rect() as Rect2
	X0 = r.position.x
	Z0 = r.position.y
	X1 = r.end.x
	Z1 = r.end.y
	var w := int(round((X1 - X0) / CELL))
	var h := int(round((Z1 - Z0) / CELL))
	_vp = SubViewport.new()
	_vp.size = Vector2i(w, h)
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp.disable_3d = false
	add_child(_vp)

	_vp.add_child(_make_environment())
	_vp.add_child(_make_sun())
	_vp.add_child((load(TERRAIN_SCENE) as PackedScene).instantiate())
	_vp.add_child((load(RENDER_SCENE) as PackedScene).instantiate())
	_add_helipads()
	var cam := _make_camera()
	_vp.add_child(cam)
	# 必须在进树之后再摆位姿，否则 global_position 拿不到父级变换
	cam.global_position = Vector3((X0 + X1) * 0.5, CAM_ALT, (Z0 + Z1) * 0.5)
	cam.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	print("[bake_map] camera=%s" % str(cam.global_position))
	print("[bake_map] viewport=%dx%d world x=(%.0f, %.0f) z=(%.0f, %.0f) cell=%.3f m/px" % [
		w, h, X0, X1, Z0, Z1, CELL])
	if VERIFY:
		for i in range(VERIFY_POINTS.size()):
			var p: Vector2 = VERIFY_POINTS[i] as Vector2
			_vp.add_child(_marker(p, i))


func _marker(p: Vector2, index: int) -> MeshInstance3D:
	var box := BoxMesh.new()
	box.size = Vector3(6.0, 160.0, 6.0)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.0, 0.0) if index == 0 else Color(0.0, 1.0, 0.0)
	var mi := MeshInstance3D.new()
	mi.mesh = box
	mi.material_override = mat
	mi.position = Vector3(p.x, 60.0, p.y)
	return mi


func _make_environment() -> WorldEnvironment:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.46, 0.58, 0.74)
	sky_mat.sky_horizon_color = Color(0.78, 0.80, 0.82)
	sky_mat.ground_bottom_color = Color(0.42, 0.40, 0.36)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.0
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var node := WorldEnvironment.new()
	node.environment = env
	return node


func _make_sun() -> DirectionalLight3D:
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-45.0, 30.0, 0.0)
	sun.light_energy = 1.35
	sun.shadow_enabled = false
	return sun


## 安全区机坪是运行时几何，旧底图没有它；这里按 main._spawn_helipads() 的
## 摆点规则补进底图。地图 UI 仍会按真实运行节点画 H，两者位置一致。
func _add_helipads() -> void:
	for f in FACTION_DEFS.factions():
		if f == FACTION_DEFS.RUST:
			continue
		var c := FACTION_DEFS.safe_circle(f) as Dictionary
		if c.is_empty():
			continue
		var x := float(c.get("x", 0.0)) + PAD_OFFSET.x
		var z := float(c.get("z", 0.0)) + PAD_OFFSET.y
		HELIPAD_SCRIPT.place(_vp, f, x, z)
		print("[bake_map] helipad %s at (%.1f, %.1f)" % [f, x, z])


## 正交俯视相机：rotation_degrees=(-90,0,0) 时像右 = +X、像下 = +Z，
## 所以世界矩形和贴图像素是一一对齐的（uv.x 沿 +X，uv.y 沿 +Z）。
func _make_camera() -> Camera3D:
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.keep_aspect = Camera3D.KEEP_HEIGHT
	cam.size = Z1 - Z0
	cam.near = 1.0
	cam.far = 1400.0
	return cam


func _process(_delta: float) -> void:
	_frames += 1
	if _frames < WARMUP or _done:
		return
	_done = true
	var img := _vp.get_texture().get_image()
	_post(img)
	var err := img.save_png(OUT_PNG)
	print("[bake_map] png=%s err=%d size=%s" % [OUT_PNG, err, str(img.get_size())])
	if VERIFY:
		_verify(img)
	_save_res(img.get_size())
	_save_meta(img.get_size())
	# 这是个一次性烘焙工具：贴图和资源写完就收工，不用等人来关窗口
	get_tree().quit(0)


## 在成图里找纯红 / 纯绿像素的重心，和理论位置比一比
func _verify(img: Image) -> void:
	var w: float = float(img.get_width())
	var h: float = float(img.get_height())
	for i in range(VERIFY_POINTS.size()):
		var p: Vector2 = VERIFY_POINTS[i] as Vector2
		var want := Vector2((p.x - X0) / (X1 - X0) * w, (p.y - Z0) / (Z1 - Z0) * h)
		var sx := 0.0
		var sy := 0.0
		var n := 0
		for y in range(img.get_height()):
			for x in range(img.get_width()):
				var c: Color = img.get_pixel(x, y)
				var is_red: bool = c.r > 0.85 and c.g < 0.15 and c.b < 0.15
				var is_green: bool = c.g > 0.85 and c.r < 0.15 and c.b < 0.15
				if (i == 0 and is_red) or (i == 1 and is_green):
					sx += float(x)
					sy += float(y)
					n += 1
		if n == 0:
			print("[verify] marker%d NOT FOUND (want %s)" % [i, str(want)])
			continue
		var got := Vector2(sx / float(n), sy / float(n))
		print("[verify] marker%d want=%s got=%s delta=%s world=%s" % [
			i, str(want), str(got), str(got - want), str(p)])
	get_tree().quit(0)


## 俯视图通常偏灰，拉一点对比和饱和度，让路网和建筑在缩略尺寸下也分得开。
## BUG.62/65：底图整体偏暗时，小地图 176 px 里会糊成黑块；用 gamma 抬暗部
## 而不是单纯乘亮度，保住屋顶/道路的高光。
func _post(img: Image) -> void:
	var gain := 1.18
	var lift := 0.02
	var gamma := 0.84
	for y in range(img.get_height()):
		for x in range(img.get_width()):
			var c: Color = img.get_pixel(x, y)
			var r: float = clampf((c.r - 0.5) * gain + 0.5 + lift, 0.0, 1.0)
			var g: float = clampf((c.g - 0.5) * gain + 0.5 + lift, 0.0, 1.0)
			var b: float = clampf((c.b - 0.5) * gain + 0.5 + lift, 0.0, 1.0)
			r = pow(r, gamma) * 1.03 + 0.015
			g = pow(g, gamma) * 1.03 + 0.015
			b = pow(b, gamma) * 1.03 + 0.015
			img.set_pixel(x, y, Color(r, g, b, 1.0))


func _save_res(size: Vector2i) -> void:
	var map: LevelMap = (load(MAP_SCRIPT) as GDScript).new() as LevelMap
	map.image_path = OUT_PNG
	map.world_rect = Rect2(X0, Z0, X1 - X0, Z1 - Z0)
	map.texture_size = size
	map.spawn = Vector2(220.0, -620.0)
	map.display_name = "拼接世界"
	var err := ResourceSaver.save(map, OUT_TRES)
	print("[bake_map] tres=%s err=%d rect=%s spawn=%s" % [
		OUT_TRES, err, str(map.world_rect), str(map.spawn)])


## 对拍探针读这份元数据：底图来自哪几份源、世界矩形多少、1 m/px 是否成立、
## 机坪真实落点在哪。`world_rect` / `texture_size` 与 level_map.tres 必须一致。
func _save_meta(size: Vector2i) -> void:
	var pads: Array = []
	for f in ["ally", "enemy"]:
		var c := FACTION_DEFS.safe_circle(f) as Dictionary
		if c.is_empty():
			continue
		pads.append({
			"faction": f,
			"x": float(c.get("x", 0.0)) + PAD_OFFSET.x,
			"z": float(c.get("z", 0.0)) + PAD_OFFSET.y,
		})
	var meta := {
		"image_path": OUT_PNG,
		"world_rect": [X0, Z0, X1 - X0, Z1 - Z0],
		"texture_size": [size.x, size.y],
		"cell_m": CELL,
		"sources": [TERRAIN_SCENE, RENDER_SCENE],
		"helipads": pads,
		"baked_at": Time.get_datetime_string_from_system(true),
	}
	var fa := FileAccess.open(OUT_META, FileAccess.WRITE)
	if fa == null:
		push_warning("[bake_map] 写不了 %s" % OUT_META)
		return
	fa.store_string(JSON.stringify(meta, "  "))
	fa.close()
	print("[bake_map] meta=%s" % OUT_META)
