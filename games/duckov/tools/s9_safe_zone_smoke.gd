extends Node3D
## 安全区禁入烟雾测试（S-37 硬边界）。
##
## 用受控平地和玩家标记跑生产 AI 代码，不依赖主场景 / 医疗 / UI 在途改动。
## 覆盖四件事：
##   ① 生成：补簇采样、人形 AI 生成点都不落进安全区
##   ② 行为：目标 / 路径点进安全区时，屠夫、锈行者、蜂群、啃食者、人形 AI
##      都不会把圆心带过圆环，并回到自己的分区
##   ③ 传送：`place_at()` / `net_apply()` 把安全区圆心当落点也不会进去
##   ④ 正对照：安全区外的残骸仍然能被啃食者锁定，正常行为没被一起锁死
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         res://games/duckov/tools/s9_safe_zone_smoke.tscn

const WORLD_ZONES := "res://games/duckov/data/rust_zones_world.tres"
const SWARM_SCENE := "res://games/duckov/scenes/rust_swarm.tscn"
const GNAWER_SCENE := "res://games/duckov/scenes/rust_gnawer.tscn"
const BUTCHER_SCENE := "res://games/duckov/scenes/rust_butcher.tscn"
const HUSK_SCENE := "res://games/duckov/scenes/rust_husk.tscn"
const WRECK_SCENE := preload("res://games/duckov/scenes/rust_wreck.tscn")
const AI_SPAWNER := preload("res://games/duckov/scripts/ai/ai_spawner.gd")

const ZONE_IDS := ["resource", "energy", "city"]
const BODY_AI := 0.35
const BODY_SWARM_UNIT := 0.18

var _asserts := 0
var _fails := 0
var _player: Node3D = null
var _safe_center := Vector3.ZERO
var _safe_r := 0.0
var _inward := Vector2.ZERO
var _watching: Array = []
var _watch_bad := 0
var _watch_detail := ""


func _ready() -> void:
	_build_floor()
	ZoneMap.load_from(WORLD_ZONES)
	var c := FactionDefs.safe_circle(FactionDefs.ALLY)
	_safe_center = Vector3(float(c.get("x", 0.0)), 0.0, float(c.get("z", 0.0)))
	_safe_r = float(c.get("r", 0.0))
	var rc := ZoneMap.center_of("resource")
	_inward = Vector2(rc.x - _safe_center.x, rc.z - _safe_center.z).normalized()
	_safe_center.y = _ground_y(_safe_center.x, _safe_center.z)
	_player = Node3D.new()
	_player.name = "SafeZoneTestPlayer"
	_player.add_to_group("player")
	add_child(_player)
	_player.global_position = _safe_center + Vector3(0.0, 0.1, 0.0)
	await _sec(0.2)
	print("[s9-safe-zone-smoke] 蓝队安全区 (%.0f, %.0f) r%.0f" % [
		_safe_center.x, _safe_center.z, _safe_r])
	await _phase_geometry()
	await _phase_teleport()
	await _phase_behavior()
	print("[s9-safe-zone-smoke] 断言=%d 失败=%d" % [_asserts, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _build_floor() -> void:
	var body := StaticBody3D.new()
	body.name = "SafeZoneTestFloor"
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(4000.0, 1.0, 4000.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	body.add_child(shape)
	add_child(body)


# ---------------------------------------------------------------- ① 生成

func _phase_geometry() -> void:
	print("[s9-safe-zone-smoke] --- ① 生成落点 / 圆心推出 ---")
	var sp := RustSpawner.new()
	sp.name = "SafeSpawnProbe"
	sp.ground_height = func(_p: Vector3) -> float: return 0.0
	add_child(sp)
	var bad := 0
	for zid in ZONE_IDS:
		for _i in 120:
			var p := sp.point_in(str(zid))
			if not RaidZone.is_clear(p, 1.0):
				bad += 1
	_check("补簇采样 360 次全部在安全区外", bad == 0, "区内 %d 次" % bad)
	sp.queue_free()

	var pushed := RaidZone.keep_out(_safe_center, 1.0)
	_check("安全区圆心也能被推到边界外",
		RaidZone.safe_owner_at(pushed) == "" and RaidZone.is_clear(pushed, 1.0),
		"推到 (%.1f, %.1f) 距圆心 %.1f m" % [
			pushed.x, pushed.z, Vector2(pushed.x - _safe_center.x,
				pushed.z - _safe_center.z).length()])
	var ec := FactionDefs.safe_circle(FactionDefs.ENEMY)
	var enemy_center := Vector3(float(ec.get("x", 0.0)), 0.0, float(ec.get("z", 0.0)))
	var enemy_out := RaidZone.keep_out(enemy_center, 1.0)
	_check("橙队安全区圆心同样推得出",
		RaidZone.safe_owner_at(enemy_out) == "" and RaidZone.is_clear(enemy_out, 1.0),
		"推到 (%.1f, %.1f)" % [enemy_out.x, enemy_out.z])

	var soldier := AI_SPAWNER.spawn_one(self, _safe_center + Vector3(0.0, 0.2, 0.0),
		"EnemyPreset_Scav", ["vector9"], false, 0.0, "safe_probe") as Node3D
	_check("人形 AI 在圆心生成后落在区外",
		soldier != null and RaidZone.is_clear(soldier.global_position, BODY_AI, 0.0),
		"spawn=%s" % str(soldier))
	if soldier != null:
		soldier.queue_free()
	await _sec(0.1)


# ---------------------------------------------------------------- ③ 传送 / 联机

func _phase_teleport() -> void:
	print("[s9-safe-zone-smoke] --- ③ place_at / net_apply 硬钳制 ---")
	var units: Array[RustUnit] = []
	units.append(_spawn_rust(SWARM_SCENE, _edge_point(4.0), "Swarm", 2))
	units.append(_spawn_rust(GNAWER_SCENE, _edge_point(4.0), "Gnawer"))
	units.append(_spawn_rust(BUTCHER_SCENE, _edge_point(4.0), "Butcher"))
	units.append(_spawn_rust(HUSK_SCENE, _edge_point(4.0), "Husk"))
	for u in units:
		if u == null:
			continue
		var tag := str(u.name)
		u.place_at(_safe_center)
		var ok := RaidZone.is_clear(u.global_position, u.hit_radius(), 0.0)
		if u is Swarm:
			for child in (u as Swarm).units():
				ok = ok and RaidZone.is_clear(child.global_position, BODY_SWARM_UNIT, 0.0)
		_check("%s place_at(圆心) 仍在区外" % tag, ok,
			"pos=(%.1f, %.1f)" % [u.global_position.x, u.global_position.z])
		u.net_apply(_safe_center, 0.0, 1.0)
		ok = RaidZone.is_clear(u.global_position, u.hit_radius(), 0.0)
		if u is Swarm:
			for child in (u as Swarm).units():
				ok = ok and RaidZone.is_clear(child.global_position, BODY_SWARM_UNIT, 0.0)
		_check("%s net_apply(圆心) 仍在区外" % tag, ok,
			"pos=(%.1f, %.1f)" % [u.global_position.x, u.global_position.z])
		u.queue_free()
	await _sec(0.1)


# ---------------------------------------------------------------- ② 行为

func _phase_behavior() -> void:
	print("[s9-safe-zone-smoke] --- ② 目标 / 路径点进区 ---")
	await _phase_butcher()
	await _phase_husk()
	await _phase_swarm()
	await _phase_gnawer()
	await _phase_ai_soldier()
	await _phase_gnawer_outside_control()


func _phase_butcher() -> void:
	var b := _spawn_rust(BUTCHER_SCENE, _edge_point(4.0), "Butcher") as Butcher
	_clear_watch()
	_watch(b, b.hit_radius(), "Butcher")
	b.state = Butcher.St.CHASE
	b.set("_goal", _safe_center)
	await _sec(0.7)
	_check("屠夫目标进区立即掉头回巢",
		b.state == Butcher.St.RETURN or b.state == Butcher.St.PATROL, b.state_name())
	_check("屠夫圆心始终在安全区外", _watch_bad == 0, _watch_detail)
	b.queue_free()
	await _sec(0.1)


func _phase_husk() -> void:
	var h := _spawn_rust(HUSK_SCENE, _edge_point(4.0), "Husk") as Husk
	_clear_watch()
	_watch(h, h.hit_radius(), "Husk")
	h.state = Husk.St.FOLLOW
	h.set("_poi", {"pos": _edge_point(8.0), "score": 1.0, "hits": 1})
	_player.global_position = _safe_center + Vector3(0.0, 0.1, 0.0)
	await _sec(0.6)
	_check("锈行者看到玩家进区就断目标",
		h.state == Husk.St.LOSE or h.state == Husk.St.WANDER, h.state_name())
	_check("锈行者没有进安全区", _watch_bad == 0, _watch_detail)
	h.queue_free()
	await _sec(0.1)


func _phase_swarm() -> void:
	var s := _spawn_rust(SWARM_SCENE, _edge_point(4.0), "Swarm", 2) as Swarm
	_clear_watch()
	_watch(s, s.hit_radius(), "Swarm脑")
	for u in s.units():
		_watch(u, BODY_SWARM_UNIT, "Swarm个体")
	s.state = Swarm.St.CONVERGE
	s.set("_goal", _safe_center)
	await _sec(0.8)
	_check("蜂群目标进区后改回本区巡逻",
		s.state == Swarm.St.PATROL or s.state == Swarm.St.SEARCH or s.state == Swarm.St.LOST,
		s.state_name())
	_check("蜂群脑和每只个体都没进安全区", _watch_bad == 0, _watch_detail)
	s.queue_free()
	await _sec(0.1)


func _phase_gnawer() -> void:
	var g := _spawn_rust(GNAWER_SCENE, _edge_point(4.0), "Gnawer") as Gnawer
	_clear_watch()
	_watch(g, g.hit_radius(), "Gnawer")
	var wreck := WRECK_SCENE.instantiate() as RustWreck
	add_child(wreck)
	wreck.global_position = _safe_center + Vector3(0.0, 0.2, 0.0)
	await _sec(2.2)
	_check("安全区内的残骸不进入啃食者目标表",
		g.state != Gnawer.St.APPROACH and g.state != Gnawer.St.DISMANTLE, g.state_name())
	_check("啃食者没有进安全区", _watch_bad == 0, _watch_detail)
	wreck.queue_free()
	g.queue_free()
	await _sec(0.1)


func _phase_ai_soldier() -> void:
	var s := AI_SPAWNER.spawn_one(self, _edge_point(8.0), "EnemyPreset_Scav",
		["vector9"], false, 0.0, "safe_ai") as Node3D
	if s == null:
		_check("人形 AI 摆得出来", false, "spawn_one 返回 null")
		return
	_clear_watch()
	_watch(s, BODY_AI, "AiSoldier")
	var outside := _edge_point(12.0)
	_player.global_position = outside + Vector3(0.0, 0.1, 0.0)
	await _sec(0.1)
	var p: RefCounted = s.get("perception") as RefCounted
	if p != null:
		p.call("notify", outside, _player, 1.0)
		s.get("fsm").call("go", "CHASE", "safe_zone_test")
	_player.global_position = _safe_center + Vector3(0.0, 0.1, 0.0)
	await _sec(1.0)
	var fsm: RefCounted = s.get("fsm") as RefCounted
	var state := str(fsm.get("state")) if fsm != null else ""
	_check("人形 AI 目标进区后回巢",
		fsm != null and bool(fsm.call("is_in", ["RETURN", "LOST", "PATROL"])), state)
	_check("人形 AI 没有进安全区", _watch_bad == 0, _watch_detail)
	s.queue_free()
	await _sec(0.1)


func _phase_gnawer_outside_control() -> void:
	var g := _spawn_rust(GNAWER_SCENE, _edge_point(4.0), "GnawerControl") as Gnawer
	var wreck := WRECK_SCENE.instantiate() as RustWreck
	add_child(wreck)
	wreck.global_position = _edge_point(14.0) + Vector3(0.0, 0.2, 0.0)
	await _sec(2.2)
	_check("安全区外的残骸仍可被啃食者锁定（正对照）",
		g.state == Gnawer.St.APPROACH or g.state == Gnawer.St.DISMANTLE, g.state_name())
	wreck.queue_free()
	g.queue_free()
	await _sec(0.1)


# ---------------------------------------------------------------- 小工具

func _physics_process(_delta: float) -> void:
	for w in _watching:
		var raw: Variant = (w as Dictionary).get("node")
		if raw == null or not is_instance_valid(raw):
			continue
		var n := raw as Node3D
		var radius := float((w as Dictionary).get("radius", 0.0))
		if RaidZone.safe_owner_at(n.global_position) != "" \
				or not RaidZone.is_clear(n.global_position, radius, 0.0):
			_watch_bad += 1
			if _watch_detail == "":
				_watch_detail = "%s 在区内 (%.1f, %.1f)" % [
					str((w as Dictionary).get("label", n.name)),
					n.global_position.x, n.global_position.z]


func _clear_watch() -> void:
	_watching.clear()
	_watch_bad = 0
	_watch_detail = ""


func _watch(n: Node3D, radius: float, label := "") -> void:
	if n == null:
		return
	_watching.append({"node": n, "radius": radius,
		"label": label if label != "" else String(n.name)})


func _spawn_rust(scene_path: String, pos: Vector3, label: String, cluster := 0) -> RustUnit:
	var ps := load(scene_path) as PackedScene
	if ps == null:
		_check("%s 场景能载入" % label, false, scene_path)
		return null
	var u := ps.instantiate() as RustUnit
	if u == null:
		_check("%s 能实例化" % label, false, scene_path)
		return null
	if cluster > 0 and u is Swarm:
		(u as Swarm).cluster_size = cluster
	add_child(u)
	u.place_at(pos)
	u.zone_id = "resource"
	u.home_zone_radius = ZoneMap.radius_of("resource")
	u.name = "%s_SafeTest" % label
	return u


func _edge_point(extra: float) -> Vector3:
	var p := _safe_center + Vector3(_inward.x, 0.0, _inward.y) * (_safe_r + extra)
	p.y = _ground_y(p.x, p.z)
	return p


func _ground_y(x: float, z: float) -> float:
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(x, 300.0, z), Vector3(x, -100.0, z), 1)
	q.collide_with_bodies = true
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return 0.0
	return float((hit["position"] as Vector3).y) + 0.05


func _check(title: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	print("  %-58s %s  %s" % [title, "OK" if ok else "BAD", detail])


func _sec(t: float) -> void:
	var end := Time.get_ticks_msec() + int(t * 1000.0)
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame
