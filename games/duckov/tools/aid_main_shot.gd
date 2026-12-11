extends Node
## AID 主场景截图壳：原样加载 main.tscn（真实关卡 / 玩家 / HUD / 锈潮 / 新挂的 NavService + AiWorld），
## 等本机玩家落地、导航就绪后在玩家前方刷一队敌人 + 一个哨兵，打开 AID 调试画面（F9 那一套）。
## run_scene 截图只有 4 s 游戏时间，所以按 time_scale 加速。正常游玩不经过这个壳。

const AiSpawner := preload("res://games/duckov/scripts/ai/ai_spawner.gd")
const NavServiceScript := preload("res://games/duckov/scripts/nav/nav_service.gd")
const AiWorldScript := preload("res://games/duckov/scripts/ai/ai_world.gd")

@export var time_scale := 3.0
## 主场景俯视相机竖直方向只看得到玩家 ±7 m 左右，刷远了截不进画面
@export var squad_offset := Vector3(4.0, 0.0, -6.5)
@export var guard_offset := Vector3(-6.0, 0.0, -2.0)
@export var debug_draw := true

var _t := 0.0
var _done := false


func _ready() -> void:
	add_child((load("res://games/duckov/scenes/main.tscn") as PackedScene).instantiate())
	Engine.time_scale = time_scale


func _exit_tree() -> void:
	Engine.time_scale = 1.0


func _process(delta: float) -> void:
	_t += delta
	if _done:
		return
	var p := get_tree().get_first_node_in_group("player") as Node3D
	var svc := NavServiceScript.of()
	if p == null or svc == null:
		return
	if not (p as CharacterBody3D).is_on_floor() and _t < 3.0:
		return
	if not bool(svc.call("is_ready", "duck")) and _t < 4.0:
		return
	_done = true
	var w := AiWorldScript.of()
	if w != null:
		w.set("debug_draw", debug_draw)
	var main := get_child(0)
	var at := p.global_position + squad_offset
	var yaw := rad_to_deg(atan2(p.global_position.x - at.x, p.global_position.z - at.z))
	AiSpawner.spawn_squad(main, at, 3, 3.5, yaw)
	AiSpawner.spawn_one(main, AiSpawner._snap(p.global_position + guard_offset), "EnemyPreset_USEC_Farm",
		["m4"], true, yaw + 70.0, "USEC 哨兵")
	print("[aid_main_shot] 玩家 %s，敌人已刷在 %s" % [str(p.global_position), str(at)])
