extends Node3D
## AID 验收场景（导航 + 感知 + 行为一屏看全）：
##   真实关卡（world 渲染层 / 碰撞层 / 地形）+ NavService + AiWorld + AiDebug 全开。
##   一支 3 人小队在 center 附近巡逻，另有 1 个驻守；"玩家替身"从东南方沿导航网走进来，
##   第 2 s 开一枪（听觉 → 警觉 / 搜查），走进视野后小队进入战斗（掩体 / 探头 / 侧翼）。
##
## 画面上：导航网（青 = 鸭子，黄 = 大型，粉 = Boss）、各单位路径、视锥（按状态着色）、
## 噪声圈、最后看见点 ×、选中掩体 ◆、烘焙掩体点 ■，左上角状态面板与转移时间线。
##
## 导出参数：
##   center      场景中心（默认出生点）
##   time_scale  >1 时整体加速（run_scene 截图只有 4 s 游戏时间，截图变体用 4×）
##   sizes       画哪几层导航网
##   night       强制夜晚（光照 0.15，验视距缩短）

const AiSpawner := preload("res://games/duckov/scripts/ai/ai_spawner.gd")
const TargetScript := preload("res://games/duckov/scripts/ai/ai_test_target.gd")

@export var center := Vector3(220.0, 0.0, -620.0)
@export var time_scale := 1.0
@export var sizes: Array[String] = ["duck"]
@export var night := false
@export var cam_height := 30.0
@export var cam_back := 17.0
@export var target_start := Vector3(24.0, 0.0, 14.0)
@export var target_route: Array[Vector3] = [Vector3(9.0, 0.0, 5.0), Vector3(-3.0, 0.0, -1.0), Vector3(-14.0, 0.0, -8.0)]
@export var fire_at := 2.0

@onready var _svc: Node = $NavService
@onready var _world: Node = $AiWorld
@onready var _debug: Node3D = $AiDebug
@onready var _cam: Camera3D = $Camera3D
@onready var _occ: Node = get_node_or_null("LevelOcclusion")

var _focus: Node3D = null
var _target: Node3D = null
var _t := 0.0
var _phase := 0
var _fired := false
var _look := Vector3.INF


func _ready() -> void:
	_setup_env()
	Engine.time_scale = time_scale
	var th := ($Terrain as Node).get("data") as Resource if has_node("Terrain") else null
	if th != null:
		center.y = float(th.call("height_at", center.x, center.z))
	_focus = Node3D.new()
	_focus.name = "Focus"
	add_child(_focus)
	_focus.global_position = center
	_svc.call("add_focus", _focus)
	_svc.call("preload_around", center, 1)
	_world.set("debug_draw", true)
	if night:
		_world.set("light_override", 0.15)
		($Sun as DirectionalLight3D).light_energy = 0.35
	_debug.set("focus", _focus)
	(_debug.get("nav_debug") as Node).call("set_sizes", sizes)
	_place_camera(center)


func _exit_tree() -> void:
	Engine.time_scale = 1.0


func _setup_env() -> void:
	var we := get_node_or_null("WorldEnvironment") as WorldEnvironment
	if we == null:
		return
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
	env.ambient_light_energy = 0.15 if night else 1.0
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	we.environment = env


func _process(delta: float) -> void:
	_t += delta
	match _phase:
		0:
			if bool(_svc.call("is_ready", "duck")) or _t > 3.0:
				_spawn_all()
				_phase = 1
		1:
			if not _fired and _t >= fire_at and _target != null:
				_fired = true
				_target.call("fire_noise", "pistol")
	# 取景：所有单位（敌人 + 替身）的中点，镜头平滑跟过去
	var sum := Vector3.ZERO
	var n := 0
	for g in ["ai_soldier", "player"]:
		for u in get_tree().get_nodes_in_group(g):
			sum += (u as Node3D).global_position
			n += 1
	var want := sum / float(n) if n > 0 else center
	_look = want if _look == Vector3.INF else _look.lerp(want, clampf(delta * 2.0, 0.0, 1.0))
	var look := _look
	_place_camera(look)
	if _occ != null and _occ.has_method("set_view"):
		_occ.call("set_view", _cam.global_position, look + Vector3(0.0, 1.0, 0.0))


func _place_camera(look: Vector3) -> void:
	_cam.global_position = look + Vector3(0.0, cam_height, cam_back)
	_cam.look_at(look, Vector3.UP)


func _spawn_all() -> void:
	var squad := AiSpawner.spawn_squad(self, center + Vector3(-2.0, 0.0, -2.0), 3, 4.0, 135.0)
	var g := AiSpawner.spawn_one(self, AiSpawner._snap(center + Vector3(-9.0, 0.0, 7.0)), "EnemyPreset_USEC_Farm",
		["m4"], true, 90.0, "USEC 哨兵")
	_target = TargetScript.new()
	_target.name = "PlayerStandIn"
	add_child(_target)
	_target.global_position = AiSpawner._snap(center + target_start) + Vector3(0.0, 0.3, 0.0)
	var route: Array[Vector3] = []
	for p in target_route:
		route.append(AiSpawner._snap(center + p))
	_target.call("set_route", route)
	print("[aid_test] 小队 %d 人 + 哨兵 %s，替身在 %s" % [squad.size(), g.name, str(_target.global_position)])
