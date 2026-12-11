extends Node3D
## 导线草出图（docs/02_实现移植/锈潮_S2_锈雾_移植说明.md §8）。
##
##   _rust_wire_before.png  同一块地：雾还没来（只有普通草和碎石）
##   _rust_wire.png         雾在这块地上压了 200 秒之后（多出一丛锈色导线草）
##
## 两图相机完全不动，差别只该是"雾航迹上多了一层草"。
## 顺便打一份 stdout：草量、导线草实例数、载具极速的前后对比。
##
## 用法（必须前台窗口，headless 渲不出东西）:
##   godot --path <proj> --rendering-driver d3d12 --resolution 1280x720 \
##         res://games/duckov/tools/rust_wire_shot.tscn

const TERRAIN_SCENE := "res://games/duckov/scenes/terrain.tscn"
const MAP_RES := "res://games/duckov/data/level_map.tres"
const SIZE := Vector2i(1280, 720)
## 雾在这块地上压多久（秒）。生长率 0.02/s，200 s 足够长满
const GROW_SEC := 200.0
const GROW_STEP := 25.0
## 相机：眼高、离草丛中心的距离、俯角
const EYE_H := 1.7
const CAM_BACK := 26.0
const CAM_PITCH := -9.0
const WARMUP := 8

var _frames := 0
var _stage := 0
## `await` 不会挡住 `_process` 的下一帧调用：不挂闸的话 stage 1 会在
## "before" 那张图落盘之前就跑完，两张图就都带着草了（查这个查了半天）。
var _busy := false
var _vp: SubViewport = null
var _terr: Node = null
var _scatter: Node = null
var _spot := Vector2.ZERO
var _keys: Array = []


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
	_scatter.set_process(false)
	var map := load(MAP_RES) as LevelMap
	var bounds := Rect2(60.0, -720.0, 680.0, 900.0)
	if map != null and map.world_rect.size.x > 0.001:
		bounds = map.world_rect
	_spot = _pick_spot(bounds)
	# 雾钉死在这一点不动：这张图要验的是"雾走过的地方长了草"，
	# 雾要是还在飘，前后两张图的草就不在同一块地上了。
	RustFog.configure(bounds, [{"center": _spot, "vel": Vector2.ZERO}])
	RustWire.configure(bounds)
	_keys = _chunks_around(_spot)
	for k in _keys:
		_scatter._build_chunk(k, 0)
	_add_camera()


func _process(_delta: float) -> void:
	if _busy:
		return
	_frames += 1
	if _frames < WARMUP:
		return
	if _stage == 0:
		_stage = 1
		await _snap("res://games/duckov/tools/_rust_wire_before.png")
		return
	if _stage == 1:
		_stage = 2
		_grow()
		return
	if _stage == 2 and _frames > WARMUP + 10:
		_stage = 3
		await _snap("res://games/duckov/tools/_rust_wire.png")
		_report()
		get_tree().quit(0)


func _snap(path: String) -> void:
	_busy = true
	await _two_frames()
	_save(path)
	_busy = false


## 让雾在原地压 GROW_SEC 秒，然后把导线草那一层重铺一遍。
func _grow() -> void:
	var t := 0.0
	while t < GROW_SEC:
		RustWire.tick(GROW_STEP)
		t += GROW_STEP
	for k in _keys:
		_scatter._rebuild_wire(k)
	_dump()


## 重铺完立刻核对一遍：实例在不在树里、在哪、网格多大。
## 出图上万一看不到草，靠这几行就能分清是"没造出来"还是"造了没画"。
func _dump() -> void:
	print("[wire-shot] Scatter 子节点 %d 个" % _scatter.get_child_count())
	for k in _keys:
		var e := _scatter._wire_chunks.get(k, {}) as Dictionary
		var mmi := e.get("mmi", null) as MultiMeshInstance3D
		if mmi == null:
			print("[wire-shot] 块 %s 没有导线草" % str(k))
			continue
		var aabb := mmi.multimesh.mesh.get_aabb()
		print("[wire-shot] 块 %s 实例 %d  在树内=%s 可见=%s  网格 AABB=%s" % [
			str(k), mmi.multimesh.instance_count, str(mmi.is_inside_tree()),
			str(mmi.visible), str(aabb.size)])


func _report() -> void:
	var at := Vector3(_spot.x, 0.0, _spot.y)
	var n := 0
	for k in _keys:
		var e := _scatter._wire_chunks.get(k, {}) as Dictionary
		var mmi := e.get("mmi", null) as MultiMeshInstance3D
		if mmi != null and is_instance_valid(mmi):
			n += mmi.multimesh.instance_count
	var w_speed := RustDefs.num("fog", "wire_speed_mult", 0.55)
	var w_foot := RustDefs.num("fog", "wire_foot_mult", 0.75)
	print("[wire-shot] 落点 (%.0f, %.0f)  草量=%.2f  导线草实例 %d 株" % [
		_spot.x, _spot.y, RustWire.growth_at(at), n])
	print("[wire-shot] 乘区：载具 ×%.2f（极速 9.00 → %.2f m/s）、徒步 ×%.2f" % [
		RustWire.speed_mult(at), 9.0 * w_speed, RustWire.foot_mult(at)])
	print("[wire-shot] 徒步乘区 %.2f 比载具 %.2f 轻 —— 草主要缠轮子" % [w_foot, w_speed])


# ---------------------------------------------------------------- 取景

## 挑一块"会长草"的地：路面 / 夯实土 / 泥上不长装饰物，草权重太低也不长。
## 直接按 scatter 自己的门槛筛，省得选到一块光秃秃的柏油路上出不了图。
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


func _chunks_around(p: Vector2) -> Array:
	var out: Array = []
	var cell := 32.0
	var ci := Vector2i(int(floor(p.x / cell)), int(floor(p.y / cell)))
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			out.append(ci + Vector2i(dx, dz))
	return out


func _add_camera() -> void:
	var cam := Camera3D.new()
	cam.near = 0.1
	cam.far = 900.0
	_vp.add_child(cam)
	var h: float = _terr.height_at(_spot.x, _spot.y)
	cam.global_position = Vector3(_spot.x, h + EYE_H, _spot.y + CAM_BACK)
	cam.rotation_degrees = Vector3(CAM_PITCH, 0.0, 0.0)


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


func _two_frames() -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	print("[wire-shot] %s err=%d size=%s" % [path, img.save_png(path), str(img.get_size())])
