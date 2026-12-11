extends Node3D
## 锈雾出图 + 五分钟漂移账（docs/02_实现移植/锈潮_S2_锈雾_移植说明.md §7）。
##
##   stdout  每 30 秒打一次两团雾的圆心与半径，跑满 5 分钟
##           确认两团都还在图内、没有叠在一起
##   _rust_fog.png      俯视：两团雾压在关卡的哪一块
##   _rust_fog_hud.png  把角色放进雾心：HUD 的腐蚀读数 + 小地图（此时该全是空的）
##
## 用法（必须前台窗口，headless 渲不出东西）:
##   godot --path <proj> --rendering-driver d3d12 --resolution 1280x720 \
##         res://games/duckov/tools/rust_fog_shot.tscn

const TEST_SCENE := "res://games/duckov/scenes/enemy_test.tscn"
const RENDER_SCENE := "res://games/duckov/scenes/level34_render.scn"
const GROUND_SCENE := "res://games/duckov/scenes/ground_base.tscn"
const MAP_RES := "res://games/duckov/data/level_map.tres"
const SIZE := Vector2i(1280, 720)
## 等主场景把碰撞 / 相机 / HUD 都挂好
const WARMUP := 150
## 漂移账：每 30 秒一版，跑 5 分钟
const STEP_SEC := 30.0
const TOTAL_SEC := 300.0
## 俯视相机的高度（正交投影，高度只影响裁剪，不影响比例）
const CAM_ALT := 520.0
## 雾盘的厚度，纯出图用；游戏里雾不在 3D 世界画（可见性走大小地图与 HUD）
const DISC_H := 10.0

var _frames := 0
var _done := false
var _vp: SubViewport = null
var _game: Node = null
var _top: SubViewport = null


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(TEST_SCENE) as PackedScene).instantiate()
	_vp.add_child(_game)


func _process(_delta: float) -> void:
	_frames += 1
	if _frames < WARMUP or _done:
		return
	if _frames == WARMUP:
		_ledger()
		await _shoot_hud()
		return
	if _frames == WARMUP + 12:
		_build_top()
		return
	if _frames > WARMUP + 40 and not _done:
		_done = true
		_save(_top, "res://games/duckov/tools/_rust_fog.png")
		get_tree().quit(0)


# ---------------------------------------------------------------- 漂移账

## 5 分钟漂移账。先掐掉主场景里那个驱动的 tick —— 这边的钟要走 30 s 一步，
## 否则打印出来的圆心和俯视图对不上。
func _ledger() -> void:
	var drv := _game.find_child("RustFogDriver", true, false)
	if drv != null:
		drv.set("enabled", false)
	print("[rust-fog-shot] --- 5 分钟漂移账（每 30 秒一版）---")
	_report(0.0)
	var t := 0.0
	while t < TOTAL_SEC:
		RustFog.tick(STEP_SEC)
		t += STEP_SEC
		_report(t)
	_check_bounds()


## 五分钟之后：两团都还在图内吗？叠在一起了吗？（移植说明 §7）
func _check_bounds() -> void:
	var outside := 0
	for b in RustFog.blobs():
		var c: Vector2 = (b as Dictionary).get("center", Vector2.ZERO)
		if not RustFog.bounds().has_point(c):
			outside += 1
	var r := float(RustDefs.base_group("fog").get("radius", 90.0))
	print("[rust-fog-shot] 5 分钟后：出界 %d 团，圆心距 %.0f m（半径 %.0f → 叠一起要 < %.0f）" % [
		outside, _min_gap(), r, r * 2.0])

func _report(t: float) -> void:
	var parts := PackedStringArray()
	var all := RustFog.blobs()
	for i in all.size():
		var b := all[i] as Dictionary
		var c: Vector2 = b.get("center", Vector2.ZERO)
		var inside := RustFog.bounds().has_point(c)
		parts.append("#%d (%.0f, %.0f) r=%.0f%s" % [
			i, c.x, c.y, float(b.get("radius", 0.0)), "" if inside else " 出界!"])
	# 两团叠在一起 = 安全区被压没了，出图时要能一眼看出来
	var gap := _min_gap()
	print("[rust-fog-shot] t=%3.0f s  %s  最近两团相距 %.0f m" % [
		t, " | ".join(parts), gap])


## 两团圆心之间的最小距离（半径 90 的两团，圆心距 < 180 就是叠了）
func _min_gap() -> float:
	var all := RustFog.blobs()
	if all.size() < 2:
		return 0.0
	var best := INF
	for i in all.size():
		for j in range(i + 1, all.size()):
			var a: Vector2 = (all[i] as Dictionary).get("center", Vector2.ZERO)
			var b: Vector2 = (all[j] as Dictionary).get("center", Vector2.ZERO)
			best = minf(best, a.distance_to(b))
	return best


# ---------------------------------------------------------------- 出图

## 把角色放进雾心：看 HUD 的腐蚀读数、小地图上的雾和"红点全灭"。
func _shoot_hud() -> void:
	var player := _game.find_child("Player", true, false) as Node3D
	if player == null:
		print("[rust-fog-shot] 没找到 Player")
		return
	var all := RustFog.blobs()
	if all.is_empty():
		return
	var c: Vector2 = (all[0] as Dictionary).get("center", Vector2.ZERO)
	player.global_position = Vector3(c.x, player.global_position.y + 0.5, c.y)
	print("[rust-fog-shot] 角色挪到 0 号雾心 (%.0f, %.0f)，雾浓度=%.2f" % [
		c.x, c.y, RustFog.density_at(player.global_position)])
	await _two_frames()
	_save(_vp, "res://games/duckov/tools/_rust_fog_hud.png")


## 俯视：关卡 + 两团雾盘。相机参数照 bake_map（rotation -90 → 像右 = +X、像下 = +Z）。
func _build_top() -> void:
	var map := load(MAP_RES) as LevelMap
	if map == null:
		print("[rust-fog-shot] 读不到 %s" % MAP_RES)
		return
	var r := map.world_rect
	_top = SubViewport.new()
	_top.size = Vector2i(int(r.size.x * 0.6), int(r.size.y * 0.6))
	_top.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_top)
	_top.add_child(_make_environment())
	_top.add_child(_make_sun())
	_top.add_child((load(GROUND_SCENE) as PackedScene).instantiate())
	_top.add_child((load(RENDER_SCENE) as PackedScene).instantiate())
	for b in RustFog.blobs():
		var c: Vector2 = b.get("center", Vector2.ZERO)
		_top.add_child(_disc(c, float(b.get("radius", 90.0))))
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.keep_aspect = Camera3D.KEEP_HEIGHT
	cam.size = r.size.y
	cam.near = 1.0
	cam.far = 1600.0
	_top.add_child(cam)
	cam.global_position = Vector3(r.get_center().x, CAM_ALT, r.get_center().y)
	cam.rotation_degrees = Vector3(-90.0, 0.0, 0.0)


func _disc(c: Vector2, radius: float) -> MeshInstance3D:
	var cyl := CylinderMesh.new()
	cyl.top_radius = radius
	cyl.bottom_radius = radius
	cyl.height = DISC_H
	cyl.radial_segments = 48
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.98, 0.52, 0.16, 0.45)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CullMode.CULL_DISABLED
	mat.no_depth_test = true
	var mi := MeshInstance3D.new()
	mi.mesh = cyl
	mi.material_override = mat
	mi.position = Vector3(c.x, DISC_H * 0.5, c.y)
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


func _two_frames() -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw


func _save(vp: SubViewport, path: String) -> void:
	if vp == null:
		return
	var img := vp.get_texture().get_image()
	print("[rust-fog-shot] %s err=%d size=%s" % [path, img.save_png(path), str(img.get_size())])
