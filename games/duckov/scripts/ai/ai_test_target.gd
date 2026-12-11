extends CharacterBody3D
## AID 测试用"玩家替身"：进 player 组（NavService 以它为焦点，敌人把它当目标），
## 阵营 = 己方；按路点沿导航网走（自己也是一条可视化路径），走路 / 跑步发脚步噪声，
## 可以开一枪（只发枪声噪声）。挨打只计数，不会死 —— 测试场景要的是行为，不是输赢。

const NavAgent := preload("res://games/duckov/scripts/nav/nav_agent.gd")
const NavServiceScript := preload("res://games/duckov/scripts/nav/nav_service.gd")

@export var speed := 3.2
@export var running := false
@export var footstep_interval := 0.3

var faction := FactionDefs.ALLY
var waypoints: Array[Vector3] = []
var damage_taken := 0.0
var hits_taken := 0
var crouching := false
var _wp := 0
var _nav: NavAgent = NavAgent.new("duck", 0.6)
var _step_left := 0.0
var _attrs: Node = null


func _ready() -> void:
	add_to_group("player")
	add_to_group("nav_debug_agent")
	FactionDefs.assign(self, FactionDefs.ALLY)
	collision_layer = 2
	collision_mask = 1 | 16
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.4
	cap.height = 1.5
	cs.shape = cap
	cs.position = Vector3(0, 0.75, 0)
	add_child(cs)
	var mi := MeshInstance3D.new()
	var ps := load("res://games/duckov/art/character/DuckV2_2.fbx") as PackedScene
	if ps != null:
		var duck := ps.instantiate() as Node3D
		duck.scale = Vector3.ONE * 84.0
		add_child(duck)
		# 同 ai_soldier：FakeAO_* 假阴影面片整组隐藏，别让它糊在地上。
		_hide_fake_ao(duck)
	else:
		var cm := CapsuleMesh.new()
		cm.radius = 0.4
		cm.height = 1.5
		mi.mesh = cm
		mi.position = Vector3(0, 0.75, 0)
		add_child(mi)
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.5
	tm.outer_radius = 0.64
	ring.mesh = tm
	ring.scale = Vector3(1, 0.15, 1)
	ring.position = Vector3(0, 0.04, 0)
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.2, 0.6, 1.0)
	ring.material_override = m
	add_child(ring)
	_attrs = _Attrs.new()
	_attrs.set("owner_target", self)
	add_child(_attrs)


func _hide_fake_ao(n: Node) -> void:
	if n is MeshInstance3D and (n as MeshInstance3D).name.begins_with("FakeAO"):
		(n as MeshInstance3D).visible = false
	for c in n.get_children():
		_hide_fake_ao(c)


func get_attributes() -> Node:
	return _attrs


func get_faction() -> String:
	return faction


func is_dead() -> bool:
	return false


func is_crouching() -> bool:
	return crouching


func fire_noise(kind := "pistol") -> void:
	NoiseBus.emit(kind, global_position + Vector3(0, 1.2, 0), str(get_instance_id()))


func set_route(points: Array[Vector3]) -> void:
	waypoints = points
	_wp = 0


func debug_path() -> PackedVector3Array:
	return _nav.remaining(global_position) if not _nav.path.is_empty() and _wp < waypoints.size() else PackedVector3Array()


func debug_color() -> Color:
	return Color(0.25, 0.65, 1.0)


func _physics_process(delta: float) -> void:
	var dir := Vector3.ZERO
	if _wp < waypoints.size():
		_nav.set_target(waypoints[_wp])
		dir = _nav.next_direction(NavServiceScript.of(), global_position, delta)
		if _nav.status in ["arrived", "partial", "stuck"]:
			_wp += 1
			_nav.clear()
	var spd := speed * (1.6 if running else 1.0)
	velocity.x = dir.x * spd
	velocity.z = dir.z * spd
	velocity.y = 0.0 if is_on_floor() else velocity.y - 24.0 * delta
	move_and_slide()
	if dir.length_squared() > 0.01:
		rotation.y = lerp_angle(rotation.y, atan2(dir.x, dir.z), clampf(delta * 10.0, 0.0, 1.0))
		_step_left -= delta
		if _step_left <= 0.0:
			_step_left = footstep_interval
			NoiseBus.emit("run" if running else ("crouch" if crouching else "walk"), global_position, str(get_instance_id()))


class _Attrs extends Node:
	var owner_target: Node = null

	func take_damage(info: DamageInfo) -> bool:
		if owner_target != null:
			owner_target.set("damage_taken", float(owner_target.get("damage_taken")) + info.damage_value)
			owner_target.set("hits_taken", int(owner_target.get("hits_taken")) + 1)
			CombatFX.damage_number((owner_target as Node3D).global_position + Vector3(0, 1.7, 0), info.damage_value, false, false)
		return true
