class_name BattleTestArena
extends Node3D
## 战斗测试场的敌人容器：生成、清空、按类型统计。
## 不挂 NavService / 大地图，AI 和锈潮都用现有无网兜底直线移动。

const SWARM_SCENE := preload("res://games/duckov/scenes/rust_swarm.tscn")
const GNAWER_SCENE := preload("res://games/duckov/scenes/rust_gnawer.tscn")
const BUTCHER_SCENE := preload("res://games/duckov/scenes/rust_butcher.tscn")
const HUSK_SCENE := preload("res://games/duckov/scenes/rust_husk.tscn")
const TURRET_SCENE := preload("res://games/duckov/scenes/rust_defense.tscn")
const AI_SPAWNER := preload("res://games/duckov/scripts/ai/ai_spawner.gd")

const GROUP_ALL := "battle_test_enemy"
const GROUP_PREFIX := "battle_test_"
const ARENA_HALF := 40.0

const KINDS: Array[Dictionary] = [
	{"id": "swarm", "label": "蜂群"},
	{"id": "gnawer", "label": "啃食者"},
	{"id": "butcher", "label": "屠夫"},
	{"id": "husk", "label": "锈行者"},
	{"id": "scav_squad", "label": "Scav 小队"},
	{"id": "scav_guard", "label": "Scav 哨兵"},
	{"id": "turret", "label": "炮塔"},
]

var player: Player = null
var _serial := 0


func spawn(kind_id: String, count := 1) -> int:
	if kind_id == "all":
		var total := 0
		for _i in maxi(count, 1):
			for k in KINDS:
				total += spawn(str(k["id"]), 1)
		return total
	var n := 0
	for _i in maxi(count, 1):
		match kind_id:
			"swarm":
				n += _spawn_swarm()
			"gnawer":
				n += _spawn_rust_unit(GNAWER_SCENE, kind_id)
			"butcher":
				n += _spawn_rust_unit(BUTCHER_SCENE, kind_id)
			"husk":
				n += _spawn_rust_unit(HUSK_SCENE, kind_id)
			"scav_squad":
				n += _spawn_scav_squad()
			"scav_guard":
				n += _spawn_scav_guard()
			"turret":
				n += _spawn_turret()
	return n


func default_layout() -> void:
	clear("all")
	spawn("all", 1)


func clear(kind_id := "all") -> int:
	var group := GROUP_ALL
	if kind_id != "" and kind_id != "all":
		group = _group(kind_id)
	var n := 0
	for node in get_tree().get_nodes_in_group(group):
		if node != null and is_instance_valid(node):
			node.queue_free()
			n += 1
	return n


func clear_all() -> int:
	return clear("all")


func kinds() -> Array:
	return KINDS


func counts() -> Dictionary:
	var out := {}
	var total := 0
	for k in KINDS:
		var id := str(k["id"])
		var n := alive_count_for(id)
		out[id] = n
		total += n
	out["total"] = total
	return out


func alive_count_for(kind_id: String) -> int:
	var n := 0
	for node in get_tree().get_nodes_in_group(_group(kind_id)):
		if _alive(node):
			n += 1
	return n


func _spawn_swarm() -> int:
	_serial += 1
	var cluster := SWARM_SCENE.instantiate() as Swarm
	if cluster == null:
		return 0
	var p := _spawn_point()
	cluster.name = "Swarm_%d" % _serial
	cluster.zone_id = ""
	cluster.home_zone_radius = 25.0
	cluster.perception_range = 80.0
	cluster.position = p
	add_child(cluster)
	cluster.place_at(p)
	_track(cluster, "swarm")
	for unit in cluster.units():
		if unit != null and is_instance_valid(unit):
			unit.add_to_group(GROUP_ALL)
			unit.add_to_group(_group("swarm"))
	return 1


func _spawn_rust_unit(scene: PackedScene, kind_id: String) -> int:
	_serial += 1
	var unit := scene.instantiate() as RustUnit
	if unit == null:
		return 0
	var p := _spawn_point()
	unit.name = "%s_%d" % [kind_id.capitalize(), _serial]
	unit.zone_id = ""
	unit.home_zone_radius = 25.0
	unit.perception_range = 80.0
	unit.position = p
	add_child(unit)
	unit.place_at(p)
	_track(unit, kind_id)
	return 1


func _spawn_turret() -> int:
	_serial += 1
	var turret := TURRET_SCENE.instantiate() as RustDefense
	if turret == null:
		return 0
	var p := _spawn_point()
	turret.name = "Turret_%d" % _serial
	turret.zone_id = ""
	turret.kind = "turret"
	turret.base_yaw = randf() * 360.0
	turret.position = p
	add_child(turret)
	turret.global_position = p
	_track(turret, "turret")
	return 1


func _spawn_scav_squad() -> int:
	var members: Array = AI_SPAWNER.spawn_squad(self, _spawn_point(), 3, 4.0, randf() * 360.0)
	for m in members:
		if m != null and is_instance_valid(m):
			_assign_rust_faction(m as Node3D)
			_track(m as Node3D, "scav_squad")
	return members.size()


func _spawn_scav_guard() -> int:
	_serial += 1
	var s := AI_SPAWNER.spawn_one(self, _spawn_point(), "EnemyPreset_Scav",
		["vector9"], false, randf() * 360.0, "Scav 哨兵") as Node3D
	if s == null:
		return 0
	_assign_rust_faction(s)
	_track(s, "scav_guard")
	return 1


func _assign_rust_faction(node: Node3D) -> void:
	if node == null:
		return
	node.set("faction", FactionDefs.RUST)
	FactionDefs.assign(node, FactionDefs.RUST)


func _track(node: Node3D, kind_id: String) -> void:
	if node == null:
		return
	node.add_to_group(GROUP_ALL)
	node.add_to_group(_group(kind_id))


func _group(kind_id: String) -> String:
	return GROUP_PREFIX + kind_id


func _alive(node: Node) -> bool:
	if node == null or not is_instance_valid(node):
		return false
	if "alive" in node:
		return bool(node.get("alive"))
	if "destroyed" in node:
		return not bool(node.get("destroyed"))
	return true


func _spawn_point() -> Vector3:
	var center := Vector3.ZERO
	if player != null and is_instance_valid(player):
		center = player.global_position
	var a := randf() * TAU
	var r := randf_range(12.0, 20.0)
	var p := center + Vector3(cos(a) * r, 0.2, sin(a) * r)
	p.x = clampf(p.x, -ARENA_HALF + 6.0, ARENA_HALF - 6.0)
	p.z = clampf(p.z, -ARENA_HALF + 6.0, ARENA_HALF - 6.0)
	return p
