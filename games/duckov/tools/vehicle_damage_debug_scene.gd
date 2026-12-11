extends Node3D
## V-19 ｜ 分区损伤调试场景：`vehicle_damage_debug.tscn` 的根脚本。
##
## 手动跑（编辑器里 F6，或 headless 看日志）：
##   godot --path D:/GodotProject/warducks res://games/duckov/tools/vehicle_damage_debug.tscn
##
## 场景里刷一台轿车 + 一台皮卡，各挂一个 V-19 调试面板；
## 开一枪打车身不同高度/位置，面板会显示「命中 → 分区 → 溢流」的完整链路。
## 也提供 GM 风格的脚本注入：按 1/2/3 分别给轿车打 引擎 / 油箱 / 左前轮 一发大伤。

const VehicleScene := preload("res://games/duckov/scenes/vehicle.tscn")
const DamageDebug := preload("res://games/duckov/tools/vehicle_damage_debug.gd")

var _sedan: Node = null
var _pickup: Node = null


func _ready() -> void:
	_sedan = _spawn("vehicle_sedan", Vector3(0.0, 0.4, 0.0), 0.0)
	_pickup = _spawn("vehicle_pickup", Vector3(6.0, 0.4, 0.0), 0.0)
	DamageDebug.attach(_sedan)
	DamageDebug.attach(_pickup)
	var cam := Camera3D.new()
	cam.position = Vector3(6.0, 9.0, 12.0)
	cam.rotation_degrees = Vector3(-35.0, 0.0, 0.0)
	add_child(cam)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55.0, -30.0, 0.0)
	add_child(sun)
	print("[damage-debug] 轿车在 (0,0)，皮卡在 (6,0)；按 1=引擎 2=油箱 3=左前轮 注入伤害")


func _spawn(def_id: String, pos: Vector3, heading_deg: float) -> Node:
	var v := VehicleScene.instantiate()
	v.def_id = def_id
	v.start_heading_degrees = heading_deg
	add_child(v)
	v.global_position = pos
	return v


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	match key.keycode:
		KEY_1:
			_hit_local(_sedan, Vector3(0.0, 0.9, 1.4))   # 车头 → 引擎
		KEY_2:
			_hit_local(_sedan, Vector3(0.0, 0.4, 0.0))   # 中轴低位 → 油箱
		KEY_3:
			_hit_local(_sedan, Vector3(0.9, 0.3, 1.1))   # 左前轮区（驾驶员左 = 局部 +X）→ wheel_fl
		_:
			pass


func _hit_local(v: Node, local: Vector3) -> void:
	if v == null:
		return
	var world: Vector3 = v.to_global(local)
	# 走真实命中链路：分区映射 → 软目标倍率 → 溢流（V-12/V-13/V-17 全链路）
	var dmg := preload("res://games/duckov/scripts/vehicle/vehicle_damage.gd")
	var part: String = dmg.hit_at(v, world, 80.0)
	print("[damage-debug] 注入 80 点 @局部 %s → 分区 %s" % [local, part])
