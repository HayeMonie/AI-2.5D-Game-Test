extends Node3D
## MAP.0 / M-16 —— 视觉对拍图集：每图 20 个固定机位。
##
## 机位不是手填的坐标，而是"关卡矩形 + 高度场"推出来的：同一张图任何时候跑，
## 机位都一样；换一张图不用改脚本，换个 id 就行。这跟烘焙链路的规矩一致——
## 量产的时候没人有空给每张图摆 20 个相机。
##
## 产物（都按 id 落盘，见量产规范 §2）：
##   tools/_out/level/<id>/shots/shot_00.png .. shot_19.png
##   tools/_out/level/<id>/shots/shots.json   机位、变换、PNG 的 sha256
##
## 用法（要 GPU，不能加 --headless）：
##   godot --path . --rendering-driver d3d12 --resolution 960x540 \
##         res://games/duckov/tools/map0_shots.tscn -- --level <id>
##   ... -- --level <id> --size 1280x720 --scatter --only 0,1,2
##   ... -- --level <id> --tag _game   产物落到 shots_game/，方便多套图集并存
##   ... -- --level <id> --terrain-data none   地形不换成本图数据（拿世界地形做 A/B）
##
## --scatter 会把近景草石也铺上（草石是运行时按玩家半径生成的，默认关）。
## --env sky|linear|none 选环境（game 是 sky 的别名）：
##   sky（默认）跟 main.gd::_setup_environment 一模一样（procedural sky +
##       天空环境光 + filmic），也就是"玩家实际看到的画面"，默认用它
##   linear  同上但线性 tonemap，用来量"filmic 压暗了多少"
##   none    不挂环境，只有太阳（用来量环境光贡献了多少）
## 退出码：0 出图成功；2 关卡配置读不出来 / 没有渲染层。

const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")

const TERRAIN_SCENE := "res://games/duckov/scenes/terrain.tscn"
## shader 编译和纹理上传都在头几帧，少等几帧第一张图就是黑的
const WARMUP := 40
## 挪完相机等几帧再抓：渲染是异步的，当帧抓到的是上一帧的画面
const SETTLE := 3
const FOV := 70.0
const NEAR := 0.1
const FAR := 4000.0
## 鸟瞰：高 90 m、水平 110 m、俯角看焦点
const AERIAL_H := 90.0
const AERIAL_R := 110.0
## 正俯视高度
const TOP_H := 320.0
## 人眼：贴地 1.7 m，平视线看图心
const EYE_H := 1.7
## 图集默认尺寸：对拍要的是"同一台相机同一块地方"，像素够看清材质就行
const DEFAULT_SIZE := Vector2i(960, 540)

## 20 个机位：[u, v, 类型, yaw]。
## u/v 是关卡矩形内的归一化坐标（0=一条边，1=另一条边），yaw 只对鸟瞰生效
## （0 = 相机在焦点南侧往北看）。人眼机位一律平视关卡中心，这样每张图集里
## 的"看向哪"也是确定的，不靠手感。
const POSES := [
	[0.15, 0.15, "aerial", 45.0],
	[0.50, 0.15, "aerial", 135.0],
	[0.85, 0.15, "aerial", 225.0],
	[0.85, 0.50, "aerial", 315.0],
	[0.85, 0.85, "aerial", 45.0],
	[0.50, 0.85, "aerial", 135.0],
	[0.15, 0.85, "aerial", 225.0],
	[0.15, 0.50, "aerial", 315.0],
	[0.35, 0.35, "aerial", 90.0],
	[0.65, 0.35, "aerial", 180.0],
	[0.65, 0.65, "aerial", 270.0],
	[0.35, 0.65, "aerial", 0.0],
	[0.50, 0.50, "top", 0.0],
	[0.20, 0.20, "eye", 0.0],
	[0.80, 0.20, "eye", 0.0],
	[0.80, 0.80, "eye", 0.0],
	[0.20, 0.80, "eye", 0.0],
	[0.50, 0.25, "eye", 0.0],
	[0.50, 0.75, "eye", 0.0],
	[-1.0, -1.0, "spawn", 0.0],
]

var _vp: SubViewport = null
var _root: Node3D = null
var _cam: Camera3D = null
var _terrain: Node3D = null
var _anchor: Node3D = null
var _cfg = null
var _size := DEFAULT_SIZE
var _level := ""
var _scatter := false
var _env := "sky"
var _tag := ""
var _terrain_data := "level"
var _only: Array[int] = []
var _t0 := 0
var _dir := ""
var _shots: Array = []


func _init() -> void:
	_level = _arg("--level", "")
	_scatter = OS.get_cmdline_user_args().has("--scatter")
	_env = _arg("--env", "sky")
	_tag = _arg("--tag", "")
	_terrain_data = _arg("--terrain-data", "level")
	var sz := _arg("--size", "")
	if sz != "":
		var p := sz.split("x")
		if p.size() == 2:
			_size = Vector2i(int(p[0]), int(p[1]))
	var only := _arg("--only", "")
	if only != "":
		for s in only.split(","):
			var v := (s as String).strip_edges()
			if v != "":
				_only.append(int(v))


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if (args[i] as String) == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback


func _ready() -> void:
	_t0 = Time.get_ticks_msec()
	if _level == "":
		print("[shots] 缺 --level <id>")
		get_tree().quit(2)
		return
	if not LevelRegistry.exists(_level):
		print("[shots] 注册表里没有这张图：%s" % _level)
		get_tree().quit(2)
		return
	_cfg = LevelRegistry.load_config(_level)
	_dir = "%s/shots%s" % [_cfg.reports_dir, _tag]
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))

	_vp = SubViewport.new()
	_vp.size = _size
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_root = Node3D.new()
	_root.name = "Atlas"
	_vp.add_child(_root)
	_build_sky()
	_build_sun()
	# 草石是 terrain_scatter.gd 按 current_scene 里叫 Player 的节点生成的，
	# 图集里拿它当"相机看哪儿就铺哪儿"的锚点
	_anchor = Node3D.new()
	_anchor.name = "Player"
	_root.add_child(_anchor)
	_load_terrain()
	var ok := _load_render()
	if not ok:
		get_tree().quit(2)
		return
	_cam = Camera3D.new()
	_cam.fov = FOV
	_cam.near = NEAR
	_cam.far = FAR
	_root.add_child(_cam)
	_cam.make_current()
	await _frames(WARMUP)
	await _shoot_all()
	_write_json()
	print("[shots] 图=%s 机位=%d 分辨率=%dx%d 耗时=%dms 输出=%s" % [
		_level, _shots.size(), _size.x, _size.y,
		Time.get_ticks_msec() - _t0, _dir])
	get_tree().quit(0)


func _build_sky() -> void:
	if _env == "none":
		return
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	# 三个颜色照抄 main.gd：图集跟游玩画面差一点，对拍结论就不可信
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.36, 0.52, 0.72)
	sky_mat.sky_horizon_color = Color(0.62, 0.72, 0.82)
	sky_mat.ground_bottom_color = Color(0.22, 0.20, 0.18)
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.0
	env.ambient_light_sky_contribution = 1.0
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR if _env == "linear" \
		else Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	_root.add_child(we)


## 太阳照抄主场景 main.tscn：同一个方向、同一个能量，图集才跟游玩画面可比
func _build_sun() -> void:
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.transform = Transform3D(
		Vector3(0.8660254, -0.35355338, 0.35355338),
		Vector3(0.0, 0.70710677, 0.70710677),
		Vector3(-0.5, -0.6123724, 0.6123724),
		Vector3.ZERO)
	sun.light_energy = 1.6
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 160.0
	_root.add_child(sun)


## 地形用主场景那份 terrain.tscn（同一套 shader / 掩码传参），只把三份数据
## 换成这张图的；没有自己数据时保留拼图世界那份（比如 world 自己）。
func _load_terrain() -> void:
	if not FileAccess.file_exists(TERRAIN_SCENE):
		print("[shots] 没有 terrain.tscn，跳过地形")
		return
	var t := (load(TERRAIN_SCENE) as PackedScene).instantiate()
	if _terrain_data != "none":
		var th = _cfg.terrain_height()
		if th != null:
			t.set("data", th)
		if FileAccess.file_exists(_cfg.terrain_mesh_out):
			t.set("terrain_mesh", load(_cfg.terrain_mesh_out))
		if FileAccess.file_exists(_cfg.terrain_mask_out):
			t.set("mask", load(_cfg.terrain_mask_out))
	t.name = "Terrain"
	_root.add_child(t)
	_terrain = t


func _load_render() -> bool:
	if not FileAccess.file_exists(_cfg.render_out):
		print("[shots] 没有渲染层产物：%s（先跑 level_bake.gd -- --level %s）" % [
			_cfg.render_out, _level])
		return false
	var r := (load(_cfg.render_out) as PackedScene).instantiate()
	r.name = "LevelRender"
	_root.add_child(r)
	return true


func _shoot_all() -> void:
	for i in POSES.size():
		if not _only.is_empty() and not _only.has(i):
			continue
		await _shoot(i)


func _shoot(i: int) -> void:
	var p: Array = POSES[i]
	var kind: String = p[2] as String
	var focus := _focus(p)
	var pos := focus
	var target := focus
	if kind == "aerial":
		var rad := deg_to_rad(p[3] as float)
		pos = focus + Vector3(sin(rad) * AERIAL_R, AERIAL_H, cos(rad) * AERIAL_R)
		target = focus + Vector3(0.0, 8.0, 0.0)
	elif kind == "top":
		pos = focus + Vector3(0.0, TOP_H, 0.0)
		_cam.global_position = pos
		_cam.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
		target = focus
	elif kind == "eye" or kind == "spawn":
		pos = focus + Vector3(0.0, EYE_H, 0.0)
		var c := _center()
		target = Vector3(c.x, _ground(c.x, c.y) + EYE_H, c.y)
	if kind != "top":
		_cam.global_position = pos
		_cam.look_at(target, Vector3.UP)
	if _scatter:
		_anchor.global_position = focus
	await _frames(SETTLE)
	var name := "shot_%02d.png" % i
	var path := "%s/%s" % [_dir, name]
	var img := _vp.get_texture().get_image()
	var err := img.save_png(path)
	_shots.append({
		"index": i,
		"kind": kind,
		"u": p[0] as float,
		"v": p[1] as float,
		"yaw": p[3] as float,
		"focus": _arr(focus),
		"position": _arr(_cam.global_position),
		"target": _arr(target),
		"file": name,
		"sha256": FileAccess.get_sha256(path) if err == OK else "",
	})
	print("[shots] %s %s focus=%s sha=%s" % [
		name, kind, str(focus), (_shots[-1] as Dictionary)["sha256"] as String])


func _focus(p: Array) -> Vector3:
	if (p[2] as String) == "spawn":
		var s: Vector3 = _cfg.spawn
		return Vector3(s.x, _ground(s.x, s.z), s.z)
	var r: Rect2 = _cfg.effective_world_rect()
	var x := r.position.x + r.size.x * (p[0] as float)
	var z := r.position.y + r.size.y * (p[1] as float)
	return Vector3(x, _ground(x, z), z)


func _center() -> Vector2:
	var r: Rect2 = _cfg.effective_world_rect()
	return r.get_center()


func _ground(x: float, z: float) -> float:
	if _terrain == null:
		return 0.0
	if not _terrain.has_method("height_at"):
		return 0.0
	return (_terrain.call("height_at", x, z) as float)


func _arr(v: Vector3) -> Array:
	return [v.x, v.y, v.z]


func _frames(n: int) -> void:
	for _i in n:
		await RenderingServer.frame_post_draw


func _write_json() -> void:
	var r: Rect2 = _cfg.effective_world_rect()
	var d := {
		"level": _level,
		"spec": {
			"fov": FOV,
			"near": NEAR,
			"far": FAR,
			"size": [_size.x, _size.y],
			"aerial_h": AERIAL_H,
			"aerial_r": AERIAL_R,
			"top_h": TOP_H,
			"eye_h": EYE_H,
			"pose_count": POSES.size(),
			"scatter": _scatter,
			"env": _env,
		},
		"world_rect": [r.position.x, r.position.y, r.size.x, r.size.y],
		"shots": _shots,
	}
	var path := "%s/shots.json" % _dir
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		print("[shots] 写不进 %s" % path)
		return
	f.store_string(JSON.stringify(d, "\t"))
	f.close()
	print("[shots] 机位清单 %s" % path)
