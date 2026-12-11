extends Node3D
## AID.2 / A-12 敌人投掷物：抛物线飞到目标点，落地后引信 FUSE 秒爆炸。
## 爆炸：CombatFX 爆炸特效 + NoiseBus "explosion" + 半径内（有视线）的敌对目标按距离线性掉伤害。
## 数值 [待调]：原作手雷数据在 AID.3 武器配套里对拍，这里先给一档常规破片雷。

const MESH := "res://games/duckov/art/weapons/Grenade01.obj"
const FLIGHT := 1.0
const ARC := 3.5
const FUSE := 1.2
const RADIUS := 4.0
const DAMAGE := 55.0
const BattleTestRulesScript := preload("res://games/duckov/scripts/battle_test_rules.gd")

var thrower: Node3D = null
var _from := Vector3.ZERO
var _to := Vector3.ZERO
var _t := 0.0
var _landed := false
var _fuse := FUSE
var _mesh: MeshInstance3D = null


static func throw_at(parent: Node, from: Vector3, to: Vector3, who: Node3D) -> Node3D:
	var g: Node3D = (load("res://games/duckov/scripts/ai/ai_grenade.gd") as GDScript).new()
	g.set("thrower", who)
	parent.add_child(g)
	g.call("launch", from, to)
	return g


func launch(from: Vector3, to: Vector3) -> void:
	_from = from
	_to = to
	global_position = from
	_mesh = MeshInstance3D.new()
	var m: Mesh = load(MESH) as Mesh if ResourceLoader.exists(MESH) else null
	if m == null:
		var s := SphereMesh.new()
		s.radius = 0.09
		s.height = 0.18
		m = s
	_mesh.mesh = m
	## Grenade01.obj 没有 .mtl，Godot 导入后是裸网格；不挂材质飞在空中就是纯白块。
	## 用军绿哑光占位色，和 weapon.gd 的纯色占位口径一致。
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.24, 0.27, 0.21, 1.0)
	mat.roughness = 0.85
	_mesh.material_override = mat
	_mesh.scale = Vector3.ONE * (1.0 if m is SphereMesh else 1.6)
	add_child(_mesh)


func _physics_process(delta: float) -> void:
	if not _landed:
		_t = minf(_t + delta / FLIGHT, 1.0)
		var p := _from.lerp(_to, _t)
		p.y += ARC * 4.0 * _t * (1.0 - _t)
		global_position = p
		_mesh.rotation += Vector3(9.0, 4.0, 0.0) * delta
		if _t >= 1.0:
			_landed = true
		return
	_fuse -= delta
	_mesh.visible = fmod(_fuse, 0.2) > 0.1 or _fuse > 0.6
	if _fuse <= 0.0:
		_explode()


func _explode() -> void:
	var p := global_position
	CombatFX.explosion(p, RADIUS, Color(1.0, 0.6, 0.2))
	NoiseBus.emit("explosion", p, str(get_instance_id()))
	if not BattleTestRulesScript.player_damage_enabled:
		queue_free()
		return
	var st := get_world_3d().direct_space_state
	var hit: Array = []
	for g in ["player", "net_player", "ai_soldier", "rust_unit"]:
		for n in get_tree().get_nodes_in_group(g):
			if n is Node3D and not hit.has(n):
				hit.append(n)
	for n in hit:
		var t := n as Node3D
		var d := t.global_position.distance_to(p)
		if d > RADIUS:
			continue
		if thrower != null and is_instance_valid(thrower) and t != thrower and not FactionDefs.nodes_hostile(thrower, t):
			continue
		var q := PhysicsRayQueryParameters3D.create(p + Vector3(0, 0.3, 0), t.global_position + Vector3(0, 0.8, 0), 1)
		if not st.intersect_ray(q).is_empty():
			continue
		var info := DamageInfo.new()
		info.damage_value = DAMAGE * (1.0 - d / RADIUS)
		info.from_character = thrower if thrower != null and is_instance_valid(thrower) else null
		if t.has_method("get_attributes"):
			var attrs := t.call("get_attributes") as Node
			if attrs != null and attrs.has_method("take_damage"):
				attrs.call("take_damage", info)
		elif t.has_method("hurt"):
			t.call("hurt", info)
	queue_free()
