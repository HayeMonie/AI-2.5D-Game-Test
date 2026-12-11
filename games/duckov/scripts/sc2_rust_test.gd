extends Node3D
## A 阶段集成场景：真正的锈潮单位（锈行者 / 啃食者 / 屠夫 / 蜂群）套上 SC2 剪影。
##
## 与 `sc2_unit_yard.tscn` 的分工：那边是"静态摆件看模型本身"（自己挂 glTF），
## 这边是"单位自己走一遍生产路径"—— `RustUnit._ready()` -> `_build_mesh()` ->
## `attach_model()` -> `Sc2Silhouette` 查表 -> `attach_resource()`。
## 要看的就是这条链能不能落地，以及落地之后尺寸 / 脚底 / 碰撞体对不对。
##
## 实测之后这个场景主要当成 **A/B 对照台** 用：`use_sc2` 关掉就是现有 fbx 美术
## （`assets/fbx/Husk-bone.fbx` 等，带贴图、带骨骼，剪影宽/命中体直径 ≈ 1.03~1.07），
## 打开才是 SC2 剪影。两套都跑一遍再决定要不要换。
##
## 用法（编辑器里 F6 直接跑当前场景即可；命令行出图见 _diag/sc2_rust_shot.gd）：
##   godot --path D:\GodotProject\warducks res://games/duckov/scenes/sc2_rust_test.tscn

const HUSK_SCENE := preload("res://games/duckov/scenes/rust_husk.tscn")
const GNAWER_SCENE := preload("res://games/duckov/scenes/rust_gnawer.tscn")
const BUTCHER_SCENE := preload("res://games/duckov/scenes/rust_butcher.tscn")
const SWARM_SCENE := preload("res://games/duckov/scenes/rust_swarm.tscn")
const PLAYER_SCENE := preload("res://games/duckov/scenes/player.tscn")

## 摆成一道弧而不是一条直列：直列要拍全就得退很远，每个单位在画面里只剩一点；
## 弧线上两端的单位离相机近，高矮才看得出来。
const ARC_RADIUS := 9.0
const ARC_SPREAD := 0.95
const ORBIT_SPEED := 0.16
## 相机高度
const CAM_HEIGHT := 6.5
## 跑几秒之后打一次性能快照：A 阶段要确认"摆上去之后帧率没塌"
const FPS_AFTER := 3.0

@export var use_sc2 := true
@export var husks := 2
@export var gnawers := 2
@export var butchers := 1
@export var swarm_clusters := 1
## 摆一只鸭子当比例尺：剪影对不对，最直观的参照就是玩家角色有多高
@export var with_player := true
@export var orbit := true
## 现场试正面补偿角：非 NAN 时覆盖 Sc2Silhouette 表里的值
@export var yaw_override := NAN

var _units: Array = []
var _center := Vector3.ZERO
var _dist := 18.0
var _clock := 0.0
var _fps_done := false
var _cam: Camera3D = null


func _ready() -> void:
	Sc2Silhouette.enabled = use_sc2
	Sc2Silhouette.yaw_override = yaw_override
	_build_ground()
	_build_lights()
	_spawn()
	_build_ruler()
	_place_camera()
	_dump()


func _process(delta: float) -> void:
	if orbit and _cam != null:
		var a := _clock * ORBIT_SPEED
		_cam.look_at_from_position(
			_center + Vector3(sin(a) * _dist, CAM_HEIGHT, cos(a) * _dist),
			_center + Vector3(0.0, 1.1, 0.0), Vector3.UP)
	_clock += delta
	if not _fps_done and _clock >= FPS_AFTER:
		_fps_done = true
		print("[sc2_rust] %.1f s 后：%.0f FPS  场上单位 %d  合计三角面 %d" % [
			_clock, Engine.get_frames_per_second(), _units.size(), _count_tris()])


# ---------------------------------------------------------------- 场地

func _build_ground() -> void:
	var mi := MeshInstance3D.new()
	mi.name = "Ground"
	var pm := PlaneMesh.new()
	pm.size = Vector2(400.0, 400.0)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.12, 0.13, 0.15)
	mat.roughness = 1.0
	mi.material_override = mat
	mi.mesh = pm
	add_child(mi)
	# 单位是 CharacterBody3D，没有地面会直接掉下去
	var body := StaticBody3D.new()
	body.name = "Floor"
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400.0, 1.0, 400.0)
	cs.shape = box
	cs.position = Vector3(0.0, -0.5, 0.0)
	body.add_child(cs)
	add_child(body)


func _build_lights() -> void:
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-42.0, 35.0, 0.0)
	sun.light_energy = 2.4
	add_child(sun)
	var fill := DirectionalLight3D.new()
	fill.name = "Fill"
	fill.rotation_degrees = Vector3(-18.0, -145.0, 0.0)
	fill.light_energy = 0.9
	add_child(fill)
	var env := WorldEnvironment.new()
	env.name = "Env"
	var e := Environment.new()
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.34, 0.37, 0.44)
	e.ambient_light_energy = 0.9
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.05, 0.06, 0.08)
	env.environment = e
	add_child(env)


## 身高标尺：1 / 2 / 3 m 三根横杆 + 一根竖杆。剪影缩放到对不对，靠眼睛量不准，
## 旁边有把尺子一眼就能看出来。
func _build_ruler() -> void:
	var root := Node3D.new()
	root.name = "Ruler"
	root.position = _center + Vector3(-ARC_RADIUS - 2.5, 0.0, -ARC_RADIUS * 0.4)
	add_child(root)
	var post := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.05, 3.0, 0.05)
	post.mesh = bm
	post.position = Vector3(0.0, 1.5, 0.0)
	root.add_child(post)
	for h in [1.0, 2.0, 3.0]:
		var bar := MeshInstance3D.new()
		var b := BoxMesh.new()
		b.size = Vector3(0.55, 0.04, 0.04)
		bar.mesh = b
		bar.position = Vector3(0.28, h, 0.0)
		root.add_child(bar)
		var lb := Label3D.new()
		lb.text = "%.0f m" % h
		lb.font_size = 22
		lb.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		lb.modulate = Color(0.8, 0.9, 1.0)
		lb.position = Vector3(0.75, h, 0.0)
		root.add_child(lb)


func _place_camera() -> void:
	_cam = Camera3D.new()
	_cam.name = "TestCamera"
	_cam.fov = 45.0
	_cam.near = 0.05
	_cam.far = 500.0
	add_child(_cam)
	_cam.look_at_from_position(_center + Vector3(0.0, CAM_HEIGHT, _dist),
		_center + Vector3(0.0, 1.1, 0.0), Vector3.UP)
	_cam.make_current()


# ---------------------------------------------------------------- 种群

func _spawn() -> void:
	var plan: Array = []
	for _h in husks:
		plan.append([HUSK_SCENE, "Husk"])
	for _g in gnawers:
		plan.append([GNAWER_SCENE, "Gnawer"])
	for _b in butchers:
		plan.append([BUTCHER_SCENE, "Butcher"])
	for _s in swarm_clusters:
		plan.append([SWARM_SCENE, "Swarm"])
	var total := maxi(plan.size(), 1)
	_center = Vector3(0.0, 0.0, -ARC_RADIUS * 0.35)
	# 弧的两端到相机的横向跨度决定取景距离，单位数量一改不用手调相机
	var span := 2.0 * ARC_RADIUS * sin(minf(ARC_SPREAD, 1.2)) + 7.0
	var need := span / (2.0 * tan(deg_to_rad(45.0) * 0.5) * (16.0 / 9.0))
	_dist = maxf(need * 1.05, ARC_RADIUS + 5.0)
	for i in plan.size():
		var item: Array = plan[i]
		var ps := item[0] as PackedScene
		var label := String(item[1])
		var inst := ps.instantiate() as Node3D
		if inst == null:
			push_error("[sc2_rust] 场景载不进来：%s" % label)
			continue
		inst.name = "%s%d" % [label, i]
		add_child(inst)
		var a := 0.0 if total == 1 else lerpf(-ARC_SPREAD, ARC_SPREAD,
			float(i) / float(total - 1))
		var pos := _center + Vector3(sin(a) * ARC_RADIUS, 1.2, -cos(a) * ARC_RADIUS)
		if inst is RustUnit:
			(inst as RustUnit).place_at(pos)
		else:
			inst.global_position = pos
		_units.append(inst)
	if with_player:
		var p := PLAYER_SCENE.instantiate() as Node3D
		if p != null:
			p.name = "Player"
			add_child(p)
			p.global_position = _center + Vector3(0.0, 1.2, ARC_RADIUS * 0.45)


# ---------------------------------------------------------------- 量一遍

## 逐单位打一行：命中体尺寸是策划定的，剪影按它缩放，两边对不上就该调表。
func _dump() -> void:
	print("[sc2_rust] 剪影映射 %s" % ("开" if Sc2Silhouette.enabled else "关"))
	for n in _units:
		if not is_instance_valid(n):
			continue
		var host := n as Node3D
		var pivot := host.get_node_or_null("ModelPivot")
		var hh := (n as RustUnit).hit_height() if n is RustUnit else 0.0
		var hr := (n as RustUnit).hit_radius() if n is RustUnit else 0.0
		var label := "%-9s" % host.name
		if pivot == null:
			print("[sc2_rust] %s 没有 ModelPivot（退回占位体）  命中体 高%.2f 半径%.2f"
				% [label, hh, hr])
			continue
		var box := RustUnit.model_box_of(pivot)
		var kid := "?"
		if pivot.get_child_count() > 0:
			var c := pivot.get_child(0) as Node
			kid = c.name if c != null else "?"
		print("[sc2_rust] %s 模型=%-13s 命中体 高%4.2f 半径%4.2f | 剪影 宽%5.2f 深%5.2f 高%5.2f"
			% [label, kid, hh, hr, box.size.x, box.size.z, box.size.y]
			+ "  脚底y=%6.3f 顶y=%6.3f  宽/命中直径=%4.2f" % [
				box.position.y, box.end.y, box.size.x / maxf(hr * 2.0, 0.01)])


func _count_tris() -> int:
	var total := 0
	for n in _units:
		if not is_instance_valid(n):
			continue
		for d in RustUnit.descendants_of(n):
			var mi := d as MeshInstance3D
			if mi == null or mi.mesh == null:
				continue
			for s in mi.mesh.get_surface_count():
				var arrays := mi.mesh.surface_get_arrays(s)
				var idx = arrays[Mesh.ARRAY_INDEX]
				if idx == null:
					continue
				total += (idx as PackedInt32Array).size() / 3
	return total
