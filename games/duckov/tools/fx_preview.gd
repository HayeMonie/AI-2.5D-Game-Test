extends Node3D
## 枪械弹道特效预览 / 截图工具。
##
## 一排四把枪（AR / 冲锋枪 / 霰弹 / 栓狙）朝 40 m 外的一面金属墙开火，
## 按时间轴抓四类图：枪口焰特写、在飞曳光、弹着、四档画质降级对比。
## 这里只关心"看得见什么"，不跑完整关卡，所以启动快、结果稳定。
##
## 用法（要真实窗口，离屏 SubViewport 抓不到根视口）：
##   godot --path <proj> --resolution 1280x720 --fixed-fps 60 \
##     res://games/duckov/tools/fx_preview.tscn
##
## 输出：docs/04_开发报告/FX_截图/*.png

const WEAPON_SCENE := "res://games/duckov/scenes/weapon.tscn"
const OUT_DIR := "res://docs/04_开发报告/FX_截图"
## 四把代表枪：火焰尺寸系数不同，一张图能看出枪种差异
const GUN_IDS: Array[String] = ["m4", "vector9", "toz66", "m700"]
const GUN_X: Array[float] = [-6.0, -2.0, 2.0, 6.0]
const WALL_Z := 14.0
## 长曳光跑道：放在原有 14m 墙的 X 范围之外，避免被近墙截断。
const RANGE_X := 40.0
const RANGE_FAR := 60.0

var _weapons: Array[Weapon] = []
var _range_weapon: Weapon = null
var _hold := false
var _cam_muzzle: Camera3D = null
var _cam_side: Camera3D = null
var _cam_impact: Camera3D = null
var _cam_range: Camera3D = null
var _out_abs := ""
var _tier_counts: Dictionary = {}
var _done := false


func _ready() -> void:
	_out_abs = ProjectSettings.globalize_path(OUT_DIR)
	DirAccess.make_dir_recursive_absolute(_out_abs)
	_build_world()
	# 看门狗：脚本中途报错会让协程停住，进程不能就这么挂着
	get_tree().create_timer(150.0).timeout.connect(func() -> void:
		if not _done:
			print("[fx-shot] TIMEOUT（脚本中途出错？看上面的 SCRIPT ERROR）")
			get_tree().quit(1)
	)
	_run()


func _process(delta: float) -> void:
	var held := _hold
	_hold = false
	for w in _weapons:
		w.update(delta, held, held)


# ---------------------------------------------------------------- 场景


func _build_world() -> void:
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.20, 0.30, 0.44)
	sky_mat.sky_horizon_color = Color(0.52, 0.56, 0.60)
	sky_mat.ground_bottom_color = Color(0.12, 0.13, 0.14)
	sky_mat.ground_horizon_color = Color(0.44, 0.45, 0.46)
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.62, 0.66, 0.72)
	env.ambient_light_energy = 1.15
	env.glow_enabled = true
	env.glow_intensity = 1.0
	env.glow_bloom = 0.16
	env.glow_hdr_threshold = 0.9
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-46.0, -34.0, 0.0)
	sun.light_energy = 1.35
	sun.shadow_enabled = true
	add_child(sun)

	_add_slab(Vector3(64.0, 1.0, 60.0), Vector3(0.0, -0.5, 4.0),
		Color(0.33, 0.33, 0.32), "stone")
	_add_slab(Vector3(64.0, 9.0, 1.0), Vector3(0.0, 4.5, WALL_Z),
		Color(0.50, 0.50, 0.49), "metal")
	# 墙面加几道竖向肋 + 一道横梁：空墙上看不出比例，加了才知道弹着有多大
	for i in 9:
		_add_slab(Vector3(0.14, 9.0, 0.22), Vector3(-9.0 + float(i) * 2.0, 4.5, WALL_Z - 0.55),
			Color(0.30, 0.31, 0.33), "metal")
	_add_slab(Vector3(64.0, 0.35, 0.26), Vector3(0.0, 4.4, WALL_Z - 0.55),
		Color(0.28, 0.29, 0.31), "metal")
	# 几块箱子给画面一点尺度参照，也顺便测木材质弹着
	for i in 3:
		_add_slab(Vector3(2.2, 2.2, 2.2), Vector3(-14.0 + float(i) * 3.6, 1.1, WALL_Z - 3.0),
			Color(0.46, 0.33, 0.20), "wood")
	# 长曳光跑道：和 14m 近墙隔开，子弹沿 +Z 直线飞到 60m 外的背墙。
	_add_slab(Vector3(20.0, 1.0, 80.0), Vector3(RANGE_X, -0.5, 25.0),
		Color(0.30, 0.31, 0.30), "stone")
	_add_slab(Vector3(20.0, 9.0, 1.0), Vector3(RANGE_X, 4.5, RANGE_FAR + 10.0),
		Color(0.46, 0.46, 0.45), "metal")
	# 10 / 30 / 45m 三个距离桩，截图时能直接看出光带走了多远。
	for dz in [10.0, 30.0, 45.0]:
		_add_slab(Vector3(0.18, 0.8, 0.18), Vector3(RANGE_X + 1.4, 0.4, dz),
			Color(0.75, 0.62, 0.30), "metal")

	_cam_muzzle = _make_cam(Vector3(GUN_X[0] + 1.35, 1.85, -1.55),
		Vector3(GUN_X[0] + 0.35, 1.36, 0.35), 42.0)
	_cam_side = _make_cam(Vector3(11.0, 4.2, 4.4), Vector3(-1.5, 1.4, 9.0), 46.0)
	_cam_impact = _make_cam(Vector3(2.4, 2.35, 9.3), Vector3(0.0, 1.62, WALL_Z - 0.4), 44.0)
	_cam_range = _make_cam(Vector3(RANGE_X + 30.0, 14.0, 25.0),
		Vector3(RANGE_X, 1.5, 25.0), 65.0)

	var packed := load(WEAPON_SCENE) as PackedScene
	for i in GUN_IDS.size():
		var w := packed.instantiate() as Weapon
		var ids: Array[String] = [GUN_IDS[i]]
		w.loadout_ids = ids
		add_child(w)
		w.global_position = Vector3(GUN_X[i], 1.15, 0.0)
		w.set_aim_direction(Vector3(0.0, 0.0, 1.0))
		w.set_aim_point(Vector3(GUN_X[i], 1.2, WALL_Z))
		_weapons.append(w)
	var range_weapon := packed.instantiate() as Weapon
	range_weapon.loadout_ids = ["m4"]
	add_child(range_weapon)
	range_weapon.global_position = Vector3(RANGE_X, 1.15, 0.0)
	range_weapon.set_aim_direction(Vector3(0.0, 0.0, 1.0))
	range_weapon.set_aim_point(Vector3(RANGE_X, 1.6, RANGE_FAR))
	_range_weapon = range_weapon

	_cam_impact.current = true


func _make_cam(pos: Vector3, look: Vector3, fov: float) -> Camera3D:
	var cam := Camera3D.new()
	cam.fov = fov
	add_child(cam)
	cam.global_position = pos
	cam.look_at(look, Vector3.UP)
	cam.current = false
	return cam


## 一块带碰撞的实体板（地面 / 墙）。`meta material` 是弹着材质判定的来源。
func _add_slab(size: Vector3, pos: Vector3, color: Color, mat: String) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	body.set_meta(&"material", mat)
	add_child(body)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	var mesh := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mesh.mesh = bm
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.85
	mesh.material_override = material
	body.add_child(mesh)


# ---------------------------------------------------------------- 时间轴


func _run() -> void:
	await _wait(12)

	# ① 枪口焰特写：开火后 1 帧抓，焰形 0.05 s 只剩三帧
	_use_cam(_cam_muzzle)
	_fire_all()
	await _wait(1)
	await _save("01_枪口焰.png")
	await _wait(30)

	# ② 在飞曳光：侧机位，子弹横穿画面
	_use_cam(_cam_side)
	_fire_all()
	await _wait(5)
	await _save("02_曳光.png")

	# ③ 弹着：等第一组特效落地后再抓两帧（火花还在飞）
	_use_cam(_cam_impact)
	_aim_all(Vector3(0.0, 1.6, WALL_Z - 0.4))
	_fire_all()
	await _wait_for_impact(120)
	await _wait(1)
	await _save("03_弹着.png")
	await _wait(40)

	# ④ 四档画质对比：同一把 AR 打同一面墙，看图也看计数
	for tier in FxLib.TIER_PARAMS.keys():
		FxLib.clear_decals()
		await _wait(3)
		FxLib.quality_override = str(tier)
		FxLib.reset_budget()
		_use_cam(_cam_impact)
		_weapons[0].set_aim_point(Vector3(0.0, 1.6, WALL_Z - 0.4))
		_fire_one(_weapons[0])
		await _wait_for_impact(120)
		await _wait(2)
		_tier_counts[str(tier)] = {
			"vfx": get_tree().get_nodes_in_group("vfx").size(),
			"decals": FxLib.decal_stats(),
		}
		await _save("04_画质_%s.png" % tier)
		print("[fx-shot] tier=%s vfx=%d decals=%s" % [
			tier, int(_tier_counts[str(tier)]["vfx"]), str(FxLib.decal_stats())])
		await _wait(40)
	FxLib.quality_override = ""
	# ⑤ 长曳光：同一发 M4 在 10m / 30m / 淡出段 / 44m 四个时刻。
	_use_cam(_cam_range)
	_fire_one(_range_weapon)
	await _wait(7)
	await _save("08_长曳光_10m.png")
	await _wait(13)
	await _save("09_长曳光_30m.png")
	await _wait(6)
	await _save("10_长曳光_淡出.png")
	await _wait(3)
	await _save("11_长曳光_44m.png")
	await _wait(12)

	_report()
	_done = true
	get_tree().quit(0)


func _fire_all() -> void:
	_hold = true


## 把四把枪都对准墙上的同一点：弹着图才会聚成一团，而不是稀稀拉拉铺一排。
func _aim_all(p: Vector3) -> void:
	for w in _weapons:
		w.set_aim_direction(Vector3(0.0, 0.0, 1.0))
		w.set_aim_point(p)


func _fire_one(w: Weapon) -> void:
	# 只让这一把开火：别的枪这一帧不吃输入
	_hold = false
	w.update(0.016, true, true)


func _use_cam(cam: Camera3D) -> void:
	cam.current = true


func _wait(frames: int) -> void:
	for i in frames:
		await get_tree().process_frame


## 等子弹全部消失（= 都打完了），比按距离硬算命中时刻可靠：
## 低画质档只有 2 颗火星，靠"特效节点变多"是等不到的。
func _wait_for_impact(max_frames: int) -> void:
	var seen := false
	for i in max_frames:
		await get_tree().process_frame
		var flying := get_tree().get_nodes_in_group("bullets").size()
		if flying > 0:
			seen = true
		elif seen:
			return


func _save(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := _out_abs.path_join(name)
	var err := img.save_png(path)
	print("[fx-shot] %s err=%d" % [path, err])


## 降级是否真的生效：弹孔上限必须随档位单调不减，低档不能比高档还多。
func _report() -> void:
	var order: Array[String] = ["low", "medium", "high", "ultra"]
	var prev := -1
	var ok := true
	for tier in order:
		if not _tier_counts.has(tier):
			continue
		var cap := int((_tier_counts[tier]["decals"] as Dictionary)["cap"])
		if cap < prev:
			ok = false
			print("[fx-shot] FAIL 弹孔上限没有随档位递增: %s cap=%d < %d" % [tier, cap, prev])
		prev = cap
	print("[fx-shot] 降级检查 %s（low≤medium≤high≤ultra）" % ("PASS" if ok else "FAIL"))
	print("[fx-shot] counts=%s" % str(_tier_counts))
