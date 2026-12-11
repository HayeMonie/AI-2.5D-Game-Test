extends Node3D
## AID.1 / AID.2 无头冒烟：导航（同块 / 跨缝 / 三尺寸 / 100 次寻路耗时 / 动态阻挡重烘 / 掩体点）
## + 感知行为（视觉 / 夜视 / 听觉 / 警觉扩散 / 战斗转移 / 受击）。
## 结果写 res://tools/_out/nav/nav_smoke.txt（每行 PASS/FAIL + 数字），最后一行 summary。
##
## 用法：run_scene headless res://games/duckov/tools/nav_smoke.tscn

const NavDefs := preload("res://games/duckov/scripts/nav/nav_defs.gd")
const NavServiceScript := preload("res://games/duckov/scripts/nav/nav_service.gd")
const AiWorldScript := preload("res://games/duckov/scripts/ai/ai_world.gd")
const AiCover := preload("res://games/duckov/scripts/ai/ai_cover.gd")
const EnemyDefs := preload("res://games/duckov/scripts/ai/enemy_defs.gd")
const SoldierScript := preload("res://games/duckov/scripts/ai/ai_soldier.gd")
const TargetScript := preload("res://games/duckov/scripts/ai/ai_test_target.gd")

const COLLISION := "res://games/duckov/scenes/world_collision.scn"
const TERRAIN := "res://games/duckov/data/terrain_height_world.res"
const OUT := "res://tools/_out/nav/nav_smoke.txt"
const SPAWN := Vector3(220.0, 0.0, -620.0)

var _lines := PackedStringArray()
var _pass := 0
var _fail := 0
var _svc: Node = null
var _world: Node = null
var _terrain: Resource = null


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var t0 := Time.get_ticks_msec()
	var lc := (load(COLLISION) as PackedScene).instantiate()
	lc.name = "LevelCollision"
	add_child(lc)
	_terrain = load(TERRAIN)
	_add_terrain_body()
	_svc = NavServiceScript.new()
	_svc.name = "NavService"
	add_child(_svc)
	_world = AiWorldScript.new()
	_world.name = "AiWorld"
	add_child(_world)
	var focus := Node3D.new()
	add_child(focus)
	focus.global_position = SPAWN
	_svc.call("add_focus", focus)
	_svc.call("preload_around", SPAWN, 2)
	# 地图异步合并：等三张图都出第一版
	var t_ready := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t_ready < 15000:
		await get_tree().physics_frame
		var all_ready := true
		for s in NavDefs.SIZES:
			all_ready = all_ready and bool(_svc.call("is_ready", s))
			if all_ready:
				var pa: Vector3 = _svc.call("closest_point", _g(SPAWN.x, SPAWN.z), s)
				var pb: Vector3 = _svc.call("closest_point", _g(SPAWN.x + 8.0, SPAWN.z + 8.0), s)
				all_ready = not (_svc.call("path", pa, pb, s) as PackedVector3Array).is_empty()
		if all_ready:
			break
	_note("setup", true, "collision+terrain+nav %d ms，地图首版合并 %d ms" % [
		Time.get_ticks_msec() - t0, Time.get_ticks_msec() - t_ready])
	_test_manifest()
	_test_paths()
	_test_sizes()
	_test_perf()
	_test_cover()
	await _test_blocker()
	await _test_ai()
	_lines.append("summary pass=%d fail=%d total_ms=%d" % [_pass, _fail, Time.get_ticks_msec() - t0])
	var f := FileAccess.open(OUT, FileAccess.WRITE)
	f.store_string("\n".join(_lines))
	f.close()
	print("\n".join(_lines))
	get_tree().quit(0 if _fail == 0 else 1)


func _note(name: String, ok: bool, detail := "") -> void:
	if ok:
		_pass += 1
	else:
		_fail += 1
	_lines.append("%s %-28s %s" % ["PASS" if ok else "FAIL", name, detail])


func _add_terrain_body() -> void:
	if _terrain == null:
		return
	var body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var sh := HeightMapShape3D.new()
	sh.map_width = _terrain.width
	sh.map_depth = _terrain.depth
	sh.map_data = _terrain.heights
	col.shape = sh
	var cell: float = _terrain.cell_size
	col.scale = Vector3(cell, 1.0, cell)
	col.position = Vector3(
		(_terrain.world_rect as Rect2).position.x + cell * float(_terrain.width - 1) * 0.5, 0.0,
		(_terrain.world_rect as Rect2).position.y + cell * float(_terrain.depth - 1) * 0.5)
	body.add_child(col)
	add_child(body)


func _g(x: float, z: float) -> Vector3:
	return Vector3(x, _terrain.call("height_at", x, z) if _terrain != null else 0.0, z)


func _plen(p: PackedVector3Array) -> float:
	var s := 0.0
	for i in p.size() - 1:
		s += p[i].distance_to(p[i + 1])
	return s


# ---------------------------------------------------------------- 导航

func _test_manifest() -> void:
	var man := NavDefs.load_manifest()
	var sizes: Dictionary = man.get("sizes", {})
	for s in NavDefs.SIZES:
		var e: Dictionary = sizes.get(s, {})
		var baked := (e.get("baked", []) as Array).size()
		var ne := (e.get("nonempty", []) as Array).size()
		_note("manifest_" + s, baked == NavDefs.NX * NavDefs.NZ and ne > 0, "baked=%d nonempty=%d / %d" % [baked, ne, NavDefs.NX * NavDefs.NZ])


func _test_paths() -> void:
	var a: Vector3 = _svc.call("closest_point", _g(SPAWN.x, SPAWN.z), "duck")
	var b: Vector3 = _svc.call("random_point_near", _g(SPAWN.x + 30.0, SPAWN.z + 10.0), 6.0, "duck")
	var p: PackedVector3Array = _svc.call("path", a, b, "duck")
	var ok := p.size() >= 2 and p[0].distance_to(a) < 1.0 and p[p.size() - 1].distance_to(b) < 1.5
	_note("path_same_area", ok, "pts=%d len=%.1f straight=%.1f" % [p.size(), _plen(p), a.distance_to(b)])
	# 跨块缝：块 (2,2) 与 (3,2) 的分界 x = -40 + 3 × 128 = 344
	var seam := NavDefs.ORIGIN.x + 3.0 * NavDefs.CHUNK
	var best_ok := false
	var detail := ""
	for dz in [0.0, 12.0, -12.0, 24.0, -24.0, 36.0]:
		var c: Vector3 = _svc.call("closest_point", _g(seam - 12.0, SPAWN.z + dz), "duck")
		var d: Vector3 = _svc.call("closest_point", _g(seam + 12.0, SPAWN.z + dz), "duck")
		if NavDefs.chunk_of(c).x != 2 or NavDefs.chunk_of(d).x != 3:
			continue
		var q: PackedVector3Array = _svc.call("path", c, d, "duck")
		var crosses := false
		for i in q.size() - 1:
			if (q[i].x - seam) * (q[i + 1].x - seam) <= 0.0:
				crosses = true
		var reach := q.size() >= 2 and Vector2(q[q.size() - 1].x - d.x, q[q.size() - 1].z - d.z).length() < 1.0
		detail = "z=%.0f pts=%d len=%.1f straight=%.1f crosses=%s" % [c.z, q.size(), _plen(q), c.distance_to(d), str(crosses)]
		if reach and crosses:
			best_ok = true
			break
	_note("path_cross_chunk_seam", best_ok, detail)


## 三尺寸差异：同一批 120 对随机点的可达率与平均路径长。大尺寸可走面更少 → 可达率不高于小尺寸
func _test_sizes() -> void:
	seed(1234)
	var pairs: Array = []
	for i in 120:
		var a := _g(SPAWN.x + randf_range(-60, 60), SPAWN.z + randf_range(-60, 60))
		var b := _g(a.x + randf_range(-30, 30), a.z + randf_range(-30, 30))
		pairs.append([a, b])
	var rates := {}
	for s in NavDefs.SIZES:
		var ok := 0
		var area := 0.0
		for pr in pairs:
			if bool(_svc.call("reachable", _svc.call("closest_point", pr[0], s), pr[1], s, 1.0)):
				ok += 1
		for c in (_svc.call("loaded_navmeshes", s) as Dictionary):
			area += _area((_svc.call("loaded_navmeshes", s) as Dictionary)[c] as NavigationMesh)
		rates[s] = [ok, area]
	var detail := ""
	for s in NavDefs.SIZES:
		detail += "%s=%d/120 area=%.0fm² " % [s, int(rates[s][0]), float(rates[s][1])]
	var mono := float(rates["duck"][1]) > float(rates["large"][1]) and float(rates["large"][1]) > float(rates["boss"][1])
	_note("three_sizes_area_order", mono, detail)
	_note("three_sizes_reachability", int(rates["duck"][0]) >= int(rates["boss"][0]) and int(rates["duck"][0]) > 0, detail)


func _area(nm: NavigationMesh) -> float:
	var v := nm.get_vertices()
	var s := 0.0
	for i in nm.get_polygon_count():
		var p := nm.get_polygon(i)
		for k in range(1, p.size() - 1):
			s += 0.5 * absf((v[p[k]] - v[p[0]]).cross(v[p[k + 1]] - v[p[0]]).y)
	return s


## A-03：100 个单位各寻一次 ≤ 40 m 的路。验收口径 = 100 单位同屏的稳态每帧成本：
## NavAgent 每 0.6~1.0 s（均 0.8 s）重规划一次 → 60 fps 下每帧 ≈ 100 / 0.8 / 60 ≈ 2.1 条，
## 预算每帧 2 ms（16.7 ms 帧的 12%）。起终点先贴好网，只计寻路本身。
func _test_perf() -> void:
	seed(99)
	for s in NavDefs.SIZES:
		var pairs: Array = []
		for i in 100:
			var a := _g(SPAWN.x + randf_range(-50, 50), SPAWN.z + randf_range(-50, 50))
			var b := _g(a.x + randf_range(-40, 40), a.z + randf_range(-40, 40))
			pairs.append([_svc.call("closest_point", a, s), b])
		var t0 := Time.get_ticks_usec()
		var got := 0
		for pr in pairs:
			var p: PackedVector3Array = _svc.call("path", pr[0], pr[1], s)
			if not p.is_empty():
				got += 1
		var ms := float(Time.get_ticks_usec() - t0) / 1000.0
		var per_frame := ms / 100.0 * (100.0 / 0.8 / 60.0)
		_note("perf_100_units_" + s, per_frame < 2.0 and got > 50,
			"100 条共 %.1f ms（%.0f µs/条）→ 100 单位稳态 %.2f ms/帧，%d/100 有路" % [ms, ms * 10.0, per_frame, got])


func _test_cover() -> void:
	var pts := AiCover.points_near(SPAWN, 90.0)
	var full := 0
	for e in pts:
		if bool((e as Dictionary)["full"]):
			full += 1
	var total := 0
	for c in NavDefs.all_chunks():
		total += AiCover.points_in_chunk(c).size()
	_note("cover_points", pts.size() > 0 and total > 1000, "near_spawn=%d (full %d), world=%d" % [pts.size(), full, total])


## A-04：路中间放一道 24 m 宽的墙，线程重烘后路径必须绕开（变长或断开），撤掉后恢复；
## 重烘期间记最大帧间隔，证明不卡帧
func _test_blocker() -> void:
	var a: Vector3 = _svc.call("closest_point", _g(SPAWN.x - 15.0, SPAWN.z - 60.0), "duck")
	var b: Vector3 = _svc.call("closest_point", _g(SPAWN.x + 15.0, SPAWN.z - 60.0), "duck")
	var before: PackedVector3Array = _svc.call("path", a, b, "duck")
	var mid := (a + b) * 0.5
	var box := AABB(Vector3(mid.x - 1.0, mid.y - 2.0, mid.z - 12.0), Vector3(2.0, 6.0, 24.0))
	_svc.call("set_blocker", "smoke_wall", box)
	var worst := 0.0
	var t0 := Time.get_ticks_msec()
	var last := Time.get_ticks_usec()
	var started := false
	while Time.get_ticks_msec() - t0 < 30000:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		worst = maxf(worst, float(now - last) / 1000.0)
		last = now
		var running := int(_svc.call("rebakes_running"))
		if running > 0:
			started = true
		if started and running == 0 and int((_svc.call("stats") as Dictionary)["rebakes"]) > 0:
			break
	# 区域换网后地图要再异步合并一轮；最多等 3 s 看路径变化
	var after: PackedVector3Array = _svc.call("path", a, b, "duck")
	var t_merge := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t_merge < 3000:
		await get_tree().physics_frame
		after = _svc.call("path", a, b, "duck")
		if after.is_empty() or absf(_plen(after) - _plen(before)) > 0.5:
			break
	var detoured := after.is_empty() or _plen(after) > _plen(before) + 2.0 \
		or Vector2(after[after.size() - 1].x - b.x, after[after.size() - 1].z - b.z).length() > 1.0
	var crosses_wall := false
	for p in after:
		if box.grow(-0.2).has_point(Vector3(p.x, box.get_center().y, p.z)):
			crosses_wall = true
	_note("dynamic_blocker_detour", started and detoured and not crosses_wall,
		"before=%.1fm after=%.1fm rebake=%d ms merge=%d ms" % [_plen(before), _plen(after),
		t_merge - t0, Time.get_ticks_msec() - t_merge])
	_note("dynamic_blocker_no_hitch", worst < 33.4, "重烘期间最长帧 %.1f ms（预算 33 ms = 30 fps 下一帧）" % worst)
	_svc.call("clear_blocker", "smoke_wall")


# ---------------------------------------------------------------- 感知行为

func _spawn_soldier(p: Vector3, yaw_deg: float, guard := true) -> Node3D:
	var s: Node3D = SoldierScript.new()
	s.set("preset", "EnemyPreset_Scav")
	s.set("guard", guard)
	s.set("guard_yaw_deg", yaw_deg)
	add_child(s)
	s.call("place_at", p)
	s.rotation.y = deg_to_rad(yaw_deg)
	return s


## 在出生点附近找一片空地：两点之间无遮挡、都在网上
func _open_spot(dist: float) -> Array:
	var st := get_world_3d().direct_space_state
	for i in 80:
		# AI 单位会被 RaidZone.keep_out 推出安全区；在出生点 90 m 圈里找点，
		# 单位实际会被搬到 90 m 外，9 m 视距测试必然失败。把测试场挪到
		# 出生区东侧 110 m 的野外（仍在 nav 预载半径内）。
		var a: Vector3 = _svc.call("random_point_near", _g(330.0, -620.0), 45.0, "duck")
		if RaidZone.keep_out(a, 0.6).distance_to(a) > 0.01:
			continue
		var ang := randf() * TAU
		var b: Vector3 = _svc.call("closest_point", _g(a.x + sin(ang) * dist, a.z + cos(ang) * dist), "duck")
		if RaidZone.keep_out(b, 0.6).distance_to(b) > 0.01:
			continue
		if Vector2(b.x - a.x, b.z - a.z).length() < dist - 1.0:
			continue
		var q := PhysicsRayQueryParameters3D.create(a + Vector3(0, 1.2, 0), b + Vector3(0, 1.0, 0), 1)
		if st.intersect_ray(q).is_empty():
			return [a, b, rad_to_deg(ang)]
	return []


func _wait_state(s: Node, states: Array, timeout: float) -> float:
	var t0 := Time.get_ticks_msec()
	while (Time.get_ticks_msec() - t0) * 0.001 < timeout:
		await get_tree().physics_frame
		if not is_instance_valid(s):
			return -1.0
		var fsm = s.get("fsm")
		if fsm != null and states.has(str(fsm.get("state"))):
			return (Time.get_ticks_msec() - t0) * 0.001
	return -1.0


func _test_ai() -> void:
	_note("enemy_defs", EnemyDefs.count() > 100 and EnemyDefs.has_preset("EnemyPreset_Scav"),
		"presets=%d scav.sight=%.0f angle=%.0f" % [EnemyDefs.count(),
		EnemyDefs.f(EnemyDefs.preset("EnemyPreset_Scav"), "sightDistance"), EnemyDefs.f(EnemyDefs.preset("EnemyPreset_Scav"), "sightAngle")])
	seed(7)
	var spot := _open_spot(9.0)
	if spot.is_empty():
		_note("ai_open_spot", false, "找不到空地")
		return
	var a: Vector3 = spot[0]
	var b: Vector3 = spot[1]
	# 视觉：正前方 9 m（< 15 m 视距）白天 → 进战斗；反应时间按 reactionTime(0.65) 量级
	_world.set("light_override", 1.0)
	var s := _spawn_soldier(a, float(spot[2]))
	var tgt: Node3D = TargetScript.new()
	add_child(tgt)
	tgt.global_position = b
	var dt := await _wait_state(s, ["COMBAT"], 4.0)
	_note("vision_day_detect", dt >= 0.0, "9 m 正前方 → COMBAT 用时 %.2f s" % dt)
	var shot_ok := false
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 6000:
		await get_tree().physics_frame
		if int(tgt.get("hits_taken")) > 0:
			shot_ok = true
			break
	var aimr = s.get("aim")
	_note("combat_fires_and_hits", shot_ok, "hits=%d dmg=%.1f aim=%d/%d" % [int(tgt.get("hits_taken")),
		float(tgt.get("damage_taken")), int(aimr.get("hits")), int(aimr.get("shots"))])
	s.queue_free()
	tgt.queue_free()
	await get_tree().physics_frame
	# 夜视：光照 0.1 → 有效视距 = 15 × clamp(0.1 + 0.5 × 0.9) = 8.25 m；12 m 外看不见
	# （先清掉上一项留下的枪声 POI，否则会因为"听见"而进警觉，测不到视觉）
	NoiseBus.clear()
	_world.set("light_override", 0.1)
	_world.set("_light_left", 0.0)
	var spot2 := _open_spot(12.0)
	if not spot2.is_empty():
		var s2 := _spawn_soldier(spot2[0], float(spot2[2]))
		var t2: Node3D = TargetScript.new()
		add_child(t2)
		t2.global_position = spot2[1]
		var d2 := await _wait_state(s2, ["COMBAT"], 2.5)
		var seen_night := bool((s2.get("perception") as RefCounted).get("seeing"))
		var eff := float((s2.get("perception") as RefCounted).get("eff_dist"))
		_note("vision_night_reduced", d2 < 0.0 and not seen_night and absf(eff - 8.25) < 0.3,
			"light=0.1 eff_dist=%.2f m, 12 m 目标 %s" % [eff, "未察觉" if d2 < 0.0 else "被察觉"])
		_world.set("light_override", 1.0)
		_world.set("_light_left", 0.0)
		var d3 := await _wait_state(s2, ["COMBAT"], 3.0)
		_note("vision_day_same_spot", d3 >= 0.0, "light=1 → 12 m 目标被察觉 %.2f s" % d3)
		s2.queue_free()
		t2.queue_free()
		await get_tree().physics_frame
	# 听觉：背后 30 m 一声步枪（半径 150 m）→ 警觉 / 搜查；脚步（walk 20 m）在 30 m 外听不见
	NoiseBus.clear()
	var s3 := _spawn_soldier(a, float(spot[2]))
	await get_tree().physics_frame
	var behind := a - Vector3(sin(deg_to_rad(float(spot[2]))), 0, cos(deg_to_rad(float(spot[2])))) * 30.0
	NoiseBus.emit("walk", behind, "smoke_step")
	var d4 := await _wait_state(s3, ["ALERT", "SEARCH"], 1.0)
	_note("hearing_footstep_out_of_range", d4 < 0.0, "walk 半径 20 m，30 m 外 → %s" % ("没听见" if d4 < 0.0 else "听见了"))
	NoiseBus.emit("rifle", behind, "smoke_gun")
	var d5 := await _wait_state(s3, ["ALERT", "SEARCH"], 1.5)
	_note("hearing_gunshot", d5 >= 0.0, "rifle 半径 150 m，30 m 外 → ALERT %.2f s" % d5)
	var d6 := await _wait_state(s3, ["SEARCH"], 3.0)
	_note("alert_to_search", d6 >= 0.0, "ALERT → SEARCH %.2f s" % d6)
	s3.queue_free()
	NoiseBus.clear()
	await get_tree().physics_frame
	# 警觉扩散（A-15）：甲看见目标进战斗，背对着的乙（20 m 内）收到 ally 报点 → 追击 / 警觉
	var s4 := _spawn_soldier(a, float(spot[2]))
	var s5 := _spawn_soldier(_svc.call("closest_point", a - Vector3(6, 0, 6), "duck"), float(spot[2]) + 180.0)
	var t4: Node3D = TargetScript.new()
	add_child(t4)
	t4.global_position = b
	await _wait_state(s4, ["COMBAT"], 4.0)
	var d7 := await _wait_state(s5, ["CHASE", "ALERT", "COMBAT", "SEARCH"], 2.0)
	var cause := str((s5.get("fsm") as RefCounted).get("cause")) if is_instance_valid(s5) else ""
	_note("alert_spread_ally", d7 >= 0.0 and cause in ["ally", "noise", "investigate", "sight"],
		"背对的队友 %.2f s 后进入 %s(%s)" % [d7, str((s5.get("fsm") as RefCounted).get("state")), cause])
	# 受击：打乙一枪 → 硬直 + 战斗；打到 0 → 倒地 → 尸体
	var info := DamageInfo.new()
	info.damage_value = 10.0
	info.from_character = t4
	s5.call("hurt", info)
	var st5 := str((s5.get("fsm") as RefCounted).get("state"))
	_note("hit_reaction", st5 == "COMBAT" and float(s5.get("_stagger_left")) > 0.0, "受击后 %s，硬直 %.2f s" % [st5, float(s5.get("_stagger_left"))])
	info.damage_value = 999.0
	s5.call("hurt", info)
	var st6 := str((s5.get("fsm") as RefCounted).get("state"))
	for i in 90:
		await get_tree().physics_frame
	var corpses := 0
	for n in get_tree().root.find_children("*", "", true, false):
		if n is Corpse:
			corpses += 1
	_note("death_corpse", st6 == "DOWN" and not is_instance_valid(s5) and corpses > 0,
		"致死 → %s → 尸体 %d 具" % [st6, corpses])
	var rec := int(_world.call("record_size"))
	var path := str(_world.call("export_record", "user://aid_smoke_record.json"))
	_note("record_export", rec > 10 and path != "", "录像 %d 帧 → %s" % [rec, path])
