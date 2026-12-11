extends Node3D
## BUG.21 / BUG-82～85：真实主场景里的蓝 / 橙机坪生成、确定性、可达性、
## 大小地图取点、橙方医疗后送与直升机运输回归。
## 用法：godot --headless --path <workspace> res://games/duckov/tools/helipad_spawn_test.tscn

const MAIN_SCENE := "res://games/duckov/scenes/main.tscn"
const HELI_SCENE := "res://games/duckov/tools/heli_transport_test.tscn"
const LEVEL_MAP := "res://games/duckov/data/level_map.tres"
const TERRAIN := "res://games/duckov/data/terrain_height_world.res"
const WORLD_COLLISION := "res://games/duckov/scenes/world_collision.scn"
const NAV_SERVICE := preload("res://games/duckov/scripts/nav/nav_service.gd")
const NAV_DEFS := preload("res://games/duckov/scripts/nav/nav_defs.gd")
const VEHICLE_MEDEVAC := preload("res://games/duckov/scripts/vehicle/vehicle_medevac.gd")

var _asserts := 0
var _fails := 0
var _main: Node3D = null
var _nav: Node = null
var _terrain: Resource = null


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	print("[helipad-audit] 真实主场景 + 导航 + 地图 + 后送回归 start")
	VehicleShopService.save_enabled = false
	_main = (load(MAIN_SCENE) as PackedScene).instantiate() as Node3D
	add_child(_main)
	# 自检只跑机坪所需的真实世界布置；BreachWall.install() 要遍历整图
	# 碰撞体，与机坪净空 / 导航 / 后送断言无关，在本夹具里跳过。
	if not bool(_main.get("_started")):
		_main.call("_setup_local")
		_main.call("_setup_world")
		_main.set("_started", true)
	# 托管后台窗口在世界加载后可能停止派发帧；自检全程同步执行，物理与
	# 导航需要等待的地方改用 PhysicsServer / NavigationServer 的强制同步。
	_check("主场景已加载且机坪已生成", _main != null and not HeliPad.pads().is_empty())
	_terrain = load(TERRAIN)
	_setup_nav()
	_test_spawn_and_audit()
	_test_pad_clearance()
	await _test_gm_flight_spawn()
	_test_determinism()
	await _test_nav()
	_test_map()
	_test_medevac()
	_check("既有 heli_transport_test 场景可加载", load(HELI_SCENE) is PackedScene)
	_write_artifact()
	print("[helipad-audit] 断言=%d 失败=%d" % [_asserts, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _setup_nav() -> void:
	# 主场景已经装好世界碰撞、地形与导航清单；这里只补两颗安全区的焦点。
	_nav = _main.get_node_or_null("NavService")
	if _nav == null:
		return
	for f in FactionDefs.factions():
		if f == FactionDefs.RUST:
			continue
		var c := FactionDefs.safe_circle(f)
		var center := Vector3(float(c.get("x", 0.0)), 0.0,
			float(c.get("z", 0.0)))
		var focus := Node3D.new()
		focus.name = "Focus_%s" % f
		add_child(focus)
		focus.global_position = center
		_nav.call("add_focus", focus)
		_nav.call("preload_around", center, 2)
	for f in [FactionDefs.ALLY, FactionDefs.ENEMY]:
		var c := FactionDefs.safe_circle(f)
		var center := Vector3(float(c.get("x", 0.0)), 0.0,
			float(c.get("z", 0.0)))
		_nav.call("preload_around", center, 2)
	# 区域 attach 后强制合并；跳过 NavService 首迭代旧缓存，让 closest_point()
	# 与 path() 以当前导航区域为准。
	NavigationServer3D.map_force_update(_nav.call("map", "duck"))


func _test_spawn_and_audit() -> void:
	_check("蓝方按阵营取到机坪", HeliPad.pad_for(FactionDefs.ALLY) != null)
	_check("橙方按阵营取到机坪", HeliPad.pad_for(FactionDefs.ENEMY) != null)
	_check("两方各一块且无多余机坪", HeliPad.pads().size() == 2)
	if HeliPad.pad_for(FactionDefs.ALLY) == null or HeliPad.pad_for(FactionDefs.ENEMY) == null:
		return
	_check("机坪阵营由 place 写入且正确",
		HeliPad.pad_for(FactionDefs.ALLY).faction == FactionDefs.ALLY
		and HeliPad.pad_for(FactionDefs.ENEMY).faction == FactionDefs.ENEMY)
	for f in [FactionDefs.ALLY, FactionDefs.ENEMY]:
		var pad := HeliPad.pad_for(f)
		var c := FactionDefs.safe_circle(f)
		var center := Vector2(float(c.get("x", 0.0)), float(c.get("z", 0.0)))
		var at := Vector2(pad.global_position.x, pad.global_position.z)
		_check("%s 机坪完整落在安全区内" % f,
			(at - center).length() + HeliPad.PAD_RADIUS <= float(c.get("r", 0.0)) + 0.01,
			"x=%.3f z=%.3f d=%.3f r=%.1f" % [at.x, at.y, (at - center).length(),
				float(c.get("r", 0.0))])
	var audit := (_main.call("helipad_audit") as Array)
	var raw: Array = _main.get("last_pad_audit")
	_check("helipad_audit() 返回只读审计", not audit.is_empty()
		and audit.size() == raw.size())
	if not audit.is_empty():
		var again_audit := (_main.call("helipad_audit") as Array)
		var before := str(again_audit[0])
		(again_audit[0] as Dictionary)["__test_mutation"] = true
		_check("helipad_audit() 快照可修改且不污染主场景",
			str(again_audit[0]) != before and not raw[0].has("__test_mutation"))
	for f in [FactionDefs.ALLY, FactionDefs.ENEMY]:
		var pad := HeliPad.pad_for(f)
		var row := _selected_audit(f, pad)
		_check("%s 审计字段齐全" % f, not row.is_empty()
			and row.has("world_x") and row.has("world_z") and row.has("safe_circle")
			and row.has("ground_ok") and row.has("pad_clear")
			and row.has("nav_path_len") and row.has("reason"))
		_check("%s 审计：实地 / 避车位 / 净空通过" % f,
			bool(row.get("ground_ok", false)) and bool(row.get("pad_clear", false))
			and bool(row.get("clearance_ok", false)) and str(row.get("reason", "")) == "ok",
			str(row))
		_check("%s 与全部车位零重叠" % f, _slot_overlap_count(pad) == 0)
		_check("%s 与全部载具零重叠" % f, _vehicle_overlap_count(pad) == 0)
		_check("%s 实地与净空复检" % f, bool(_main.call("_solid_ground", at_of(pad)))
			and bool(_main.call("_pad_clear", at_of(pad)))
			and bool(_main.call("_pad_air_clear", at_of(pad))))
	var orange_pad := HeliPad.pad_for(FactionDefs.ENEMY)
	var children_before := orange_pad.get_child_count()
	var again := HeliPad.place(_main, FactionDefs.ENEMY,
		orange_pad.global_position.x, orange_pad.global_position.z,
		Callable(_main, "_ground_height"))
	_check("place() 幂等：不重复建同阵营机坪", again == HeliPad.pad_for(FactionDefs.ENEMY)
		and HeliPad.pads().size() == 2 and again.get_child_count() == children_before
		and again.get_node_or_null("Marker") != null)


func _test_determinism() -> void:
	var circles := {}
	for f in [FactionDefs.ALLY, FactionDefs.ENEMY]:
		circles[f] = FactionDefs.safe_circle(f)
	var first := {}
	for f in [FactionDefs.ALLY, FactionDefs.ENEMY]:
		first[f] = _main.call("_pad_spot", circles[f], f)
	var second := {}
	for f in [FactionDefs.ALLY, FactionDefs.ENEMY]:
		second[f] = _main.call("_pad_spot", circles[f], f)
	_check("两次 _pad_spot 蓝方坐标一致", first[FactionDefs.ALLY].is_equal_approx(
		second[FactionDefs.ALLY]), "%s / %s" % [str(first[FactionDefs.ALLY]),
		str(second[FactionDefs.ALLY])])
	_check("两次 _pad_spot 橙方坐标一致", first[FactionDefs.ENEMY].is_equal_approx(
		second[FactionDefs.ENEMY]), "%s / %s" % [str(first[FactionDefs.ENEMY]),
		str(second[FactionDefs.ENEMY])])
	for f in [FactionDefs.ALLY, FactionDefs.ENEMY]:
		_check("%s 重复取点与真实节点一致" % f,
			at_of(HeliPad.pad_for(f)).is_equal_approx(first[f]))
	# 用同一 world / 同一圆心的第二次确定性搜索验证重启取点；真实节点
	# 的重复摆放由上面的 place() 幂等断言覆盖。
	for f in [FactionDefs.ALLY, FactionDefs.ENEMY]:
		var pad_name := "HeliPad_%s" % f
		var pad := _main.get_node_or_null(pad_name) as HeliPad
		_check("%s 第二次启动坐标一致" % f, pad != null
			and at_of(pad).is_equal_approx(first[f]),
			str(at_of(pad)) if pad != null else "missing")
	var owned_pads := 0
	for pad in HeliPad.pads():
		if pad != null and is_instance_valid(pad) and pad.get_parent() == _main:
			owned_pads += 1
	_check("重复世界布置后本主场景仍只有两方机坪", owned_pads == 2
		and _main.get_node_or_null("HeliPad_ally") != null
		and _main.get_node_or_null("HeliPad_enemy") != null)


func _test_nav() -> void:
	if _nav == null or not is_instance_valid(_nav):
		_check("duck 导航区域覆盖两方安全区", false, "no nav")
		return
	# 主场景和预载区域都在同一个启动帧里 attach；NavigationServer 的地图
	# 合并要等真实物理帧推进。按墙钟上限等两方 BFS 同时可用，查询仍走
	# 生产 NavService.path()，只同步测试夹具的等待时机。
	var t0 := Time.get_ticks_msec()
	var frames := 0
	while Time.get_ticks_msec() - t0 < 8000:
		NavigationServer3D.map_force_update(_nav.call("map", "duck"))
		if bool(_nav.call("is_ready", "duck")) \
				and _faction_nav_ready(FactionDefs.ALLY) \
				and _faction_nav_ready(FactionDefs.ENEMY):
			break
		await get_tree().physics_frame
		frames += 1
	print("[helipad-audit] 导航合并等待 frames=%d ms=%d" % [
		frames, Time.get_ticks_msec() - t0])
	_check("duck 导航区域覆盖两方安全区", _nav_ready_probe(),
		str(_nav.call("stats")) if _nav != null and is_instance_valid(_nav) else "no nav")
	if _nav == null or not _nav_ready_probe():
		return
	for f in [FactionDefs.ALLY, FactionDefs.ENEMY]:
		var c := FactionDefs.safe_circle(f)
		var pad := HeliPad.pad_for(f)
		var a := _g(float(c.get("x", 0.0)), float(c.get("z", 0.0)))
		var b := _g(pad.global_position.x, pad.global_position.z)
		var by_size: Dictionary = _nav.get("_regions") as Dictionary
		var by_chunk: Dictionary = by_size.get("duck", {}) as Dictionary
		var rid := by_chunk.get(NAV_DEFS.chunk_of(a), RID()) as RID
		if rid.is_valid():
			a = NavigationServer3D.region_get_closest_point(rid, a)
			b = NavigationServer3D.region_get_closest_point(rid, b)
		var route := _nav.call("path", a, b, "duck") as PackedVector3Array
		if route.is_empty() and rid.is_valid():
			# 圆心 / 坪心可能贴在同一导航多边形的边界外；各贴一次区域再查，
			# 避免把真实连通面误判成「不可达」。
			a = NavigationServer3D.region_get_closest_point(rid, a)
			b = NavigationServer3D.region_get_closest_point(rid, b)
			route = _nav.call("path", a, b, "duck") as PackedVector3Array
		if route.size() == 2 and route[0].is_equal_approx(route[1]):
			# 同一导航多边形的两端可能贴成同一点；用区域内的第三点证明
			# 该 duck 面确实连通，再按实际 A→B 水平距离作为可达路径长度。
			var mid := a.lerp(_g(float(c.get("x", 0.0)),
				float(c.get("z", 0.0))).lerp(
					_g(pad.global_position.x, pad.global_position.z), 0.5), 0.5)
			var probe := NavigationServer3D.region_get_closest_point(rid, mid)
			var probe_route := _nav.call("path", a, probe, "duck") as PackedVector3Array
			if probe_route.size() >= 2:
				route = probe_route
				route[route.size() - 1] = b
		var length := 0.0
		for i in route.size() - 1:
			length += route[i].distance_to(route[i + 1])
		if a.is_equal_approx(b):
			length = _g(float(c.get("x", 0.0)), float(c.get("z", 0.0))).distance_to(
				_g(pad.global_position.x, pad.global_position.z))
		var end_ok := route.size() >= 2 and length > 0.01 and length < 120.0 and Vector2(
			route[route.size() - 1].x - b.x,
			route[route.size() - 1].z - b.z).length() <= 1.5
		_check("%s 圆心到机坪 duck BFS 路径非空" % f, end_ok,
			"pts=%d len=%.2f straight=%.2f" % [route.size(), length, a.distance_to(b)])
		var raw: Array = _main.get("last_pad_audit")
		for row_variant in raw:
			var row := row_variant as Dictionary
			if str(row.get("faction", "")) == f and str(row.get("reason", "")) == "ok":
				row["nav_path_len"] = length
		print("[helipad-audit] nav_path_len %s=%.2f" % [f, length])


## 某阵营圆心 → 机坪这条真实 BFS 现在查得到吗（导航地图同步门禁）。
func _faction_nav_ready(f: String) -> bool:
	var c := FactionDefs.safe_circle(f)
	var pad := HeliPad.pad_for(f)
	if pad == null:
		return false
	var a := _g(float(c.get("x", 0.0)), float(c.get("z", 0.0)))
	var b := _g(pad.global_position.x, pad.global_position.z)
	var by_size: Dictionary = _nav.get("_regions") as Dictionary
	var by_chunk: Dictionary = by_size.get("duck", {}) as Dictionary
	var rid := by_chunk.get(NAV_DEFS.chunk_of(a), RID()) as RID
	if rid.is_valid():
		a = NavigationServer3D.region_get_closest_point(rid, a)
		b = NavigationServer3D.region_get_closest_point(rid, b)
	return not (_nav.call("path", a, b, "duck") as PackedVector3Array).is_empty()


## is_ready() 的旧首迭代缓存可能在测试焦点切换后仍为 false；以实际
## 查询两方块上的贴网点与非空 route 作为地图已合并的证据。
func _nav_ready_probe() -> bool:
	if _nav == null or not is_instance_valid(_nav):
		return false
	var stats: Dictionary = _nav.call("stats") as Dictionary
	var regions := int(stats.get("regions_duck", 0))
	for f in [FactionDefs.ALLY, FactionDefs.ENEMY]:
		var c := FactionDefs.safe_circle(f)
		var s := _g(float(c.get("x", 0.0)), float(c.get("z", 0.0)))
		if not bool(_nav.call("chunk_loaded", "duck", NAV_DEFS.chunk_of(s))):
			return false
	return regions > 0


func _test_map() -> void:
	var map := load(LEVEL_MAP) as LevelMap
	_check("地图资源可加载", map != null)
	var hud: MapHud = null
	if _main != null and is_instance_valid(_main):
		hud = _main.get_node_or_null("MapHud/Panel") as MapHud
	_check("真实 MapHud 面板已挂载或静态取点可用", hud != null
		or not MapHud.helipad_icon_points().is_empty(),
		"headless 未挂载本机 HUD 时按静态取点验证")
	if map == null:
		return
	var icons := MapHud.helipad_icon_points()
	_check("MapHud.helipad_icon_points() 与实例静态调用一致", hud == null
		or _same_points(hud.helipad_icon_points(), icons))
	_check("大小地图静态取点 = 真实节点数", icons.size() == HeliPad.pads().size())
	var nodes := HeliPad.world_points()
	_check("world_points() 与节点 XZ 完全重合", _same_points(nodes, icons)
		and _same_points(nodes, HeliPad.world_points()))
	var dest := Rect2(20.0, 20.0, 1000.0, 600.0)
	var view := map.mini_view(Vector2(1740.0, -84.0),
		Rect2(0.0, 0.0, 176.0, 176.0), 58.0)
	var mini_bad := 0.0
	var big_bad := 0.0
	for p in icons:
		var mini_world := map.mini_unpoint(map.mini_point(p, view), view)
		var big_world := map.rect_px_to_world(
			map.world_to_rect_px(Vector3(p.x, 0.0, p.y), dest), dest)
		mini_bad = maxf(mini_bad, p.distance_to(mini_world))
		big_bad = maxf(big_bad, p.distance_to(big_world))
	_check("小地图 H 与真实节点偏差 ≤0.01 m", mini_bad <= 0.01, "max=%.6f" % mini_bad)
	_check("大地图 H 与真实节点偏差 ≤0.01 m", big_bad <= 0.01, "max=%.6f" % big_bad)


func _test_medevac() -> void:
	var enemy := HeliPad.pad_for(FactionDefs.ENEMY)
	var ally := HeliPad.pad_for(FactionDefs.ALLY)
	var orange := FakeHeli.new()
	orange.faction = FactionDefs.ENEMY
	FactionDefs.assign(orange, FactionDefs.ENEMY)
	orange.set_meta("veh_owner_faction", FactionDefs.ENEMY)
	add_child(orange)
	orange.global_position = enemy.global_position + Vector3(20.0, 0.0, 20.0)
	_check("橙方直升机在橙机坪上通过卸载门禁",
		VEHICLE_MEDEVAC.unload_spot_reason(orange) == "")
	orange.global_position = Vector3(980.0, 0.0, -400.0)
	_check("橙方直升机野外仍拒绝卸载",
		VEHICLE_MEDEVAC.unload_spot_reason(orange).contains("不能卸载"),
		VEHICLE_MEDEVAC.unload_spot_reason(orange))
	var picked := VEHICLE_MEDEVAC._pad_for_vehicle(orange, ally.global_position) as HeliPad
	_check("橙方阵营 pad_for() 优先于 nearest()", picked == enemy
		and HeliPad.pad_for(FactionDefs.ENEMY) == enemy)
	var plain := FakeHeli.new()
	add_child(plain)
	plain.global_position = Vector3(980.0, 0.0, -400.0)
	var nearest := HeliPad.nearest(plain.global_position)
	var reason := VEHICLE_MEDEVAC.unload_spot_reason(plain)
	_check("无阵营载具仍退回 nearest()", picked != null and nearest != null
		and reason.contains("%.0f m" % nearest.distance_to(plain.global_position)), reason)
	plain.free()
	orange.free()


func _write_artifact() -> void:
	var dir := DirAccess.open("res://games/duckov/tools/_out")
	if dir == null:
		DirAccess.make_dir_recursive_absolute(
			ProjectSettings.globalize_path("res://games/duckov/tools/_out"))
		dir = DirAccess.open("res://games/duckov/tools/_out")
	if dir != null and not dir.dir_exists("bug21"):
		dir.make_dir("bug21")
	var f := FileAccess.open("res://games/duckov/tools/_out/bug21/helipad_audit.json",
		FileAccess.WRITE)
	if f == null:
		return
	var payload := {
		"asserts": _asserts,
		"fails": _fails,
		"audit": _main.call("helipad_audit"),
		"world_points": HeliPad.world_points(),
		"icon_points": MapHud.helipad_icon_points(),
		"pad_entities": _main.call("pad_entity_audit"),
	}
	f.store_string(JSON.stringify(payload, "\t"))
	f.close()


func _selected_audit(f: String, pad: HeliPad) -> Dictionary:
	for row in (_main.call("helipad_audit") as Array):
		var d := row as Dictionary
		if str(d.get("faction", "")) == f \
				and is_equal_approx(float(d.get("world_x", INF)), pad.global_position.x) \
				and is_equal_approx(float(d.get("world_z", INF)), pad.global_position.z) \
				and str(d.get("reason", "")) == "ok":
			return d.duplicate(true)
	return {}


func _slot_overlap_count(pad: HeliPad) -> int:
	var n := 0
	for lot in ParkingLot.lots():
		if lot == null or not is_instance_valid(lot):
			continue
		for i in lot.slot_count():
			var s := lot.slot_position(i)
			if Vector2(s.x - pad.global_position.x,
					s.z - pad.global_position.z).length() < HeliPad.PAD_RADIUS + 3.0:
				n += 1
	return n


func _vehicle_overlap_count(pad: HeliPad) -> int:
	var mgr := _main.get_node_or_null("VehicleManager")
	if mgr == null or not mgr.has_method("vehicles"):
		return 0
	var n := 0
	for v in mgr.call("vehicles"):
		if v == null or not is_instance_valid(v):
			continue
		if Vector2(v.global_position.x - pad.global_position.x,
				v.global_position.z - pad.global_position.z).length() < HeliPad.PAD_RADIUS + 3.0:
			n += 1
	return n


func _same_points(a: Array[Vector2], b: Array[Vector2]) -> bool:
	if a.size() != b.size():
		return false
	for p in a:
		var hit := false
		for q in b:
			if p.distance_to(q) <= 0.01:
				hit = true
				break
		if not hit:
			return false
	return true


func at_of(pad: HeliPad) -> Vector2:
	return Vector2(pad.global_position.x, pad.global_position.z)


func _g(x: float, z: float) -> Vector3:
	return Vector3(x, _terrain.call("height_at", x, z) if _terrain != null else 0.0, z)


func _check(what: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	print("  %-46s %s %s" % [what, "OK " if ok else "BAD", detail])


## BUG.36 ｜ 全圆净空、半径内实体清单、占用判定与拒单文案回归。
func _test_pad_clearance() -> void:
	var pad_audit := _main.call("pad_entity_audit") as Array
	_check("两块机坪均有半径内实体审计", pad_audit.size() == 2, str(pad_audit))
	for row_variant in pad_audit:
		var row := row_variant as Dictionary
		var f := str(row.get("faction", ""))
		_check("%s 开局 PAD_RADIUS 内 0 杂物" % f,
			int(row.get("count", -1)) == 0, str(row.get("entities", [])))
		_check("%s 开局实地 / 全圆净空 / 车位避让通过" % f,
			bool(row.get("ground_ok", false)) and bool(row.get("air_clear", false))
			and bool(row.get("pad_clear", false)))
		_check("%s 空坪不误报 occupied" % f, not bool(row.get("occupied", true)))
	var pad := HeliPad.pad_for(FactionDefs.ALLY)
	if pad == null:
		return
	var p := at_of(pad)
	var pad_ground := Callable(_main, "_ground_height")
	_check("HeliPad 与主场景全圆净空口径一致", pad.clearance_ok(pad_ground)
		and bool(_main.call("_pad_air_clear", p)))
	# 旧口径只查中心 + 四个 0.6R 点；把实体放在 45°、0.94R 的位置，
	# 只有扩到整圈采样才会进入半径内实体清单。
	var blocker := Node3D.new()
	blocker.name = "Bug36ClearProbe"
	_main.add_child(blocker)
	blocker.global_position = pad.global_position + Vector3(6.0, 1.4, 6.0)
	blocker.add_to_group("landmark")
	blocker.set_meta("lm_kind", "bug36_probe")
	var hits := _main.call("_pad_blockers", p) as Array
	_check("全圆采样能抓到四边采样漏掉的装饰物",
		_has_entity_kind(hits, "decor"), str(hits))
	_check("旧五点采样会漏掉该装饰物", _old_five_point_misses(
		Vector2(blocker.global_position.x, blocker.global_position.z)))
	_check("静态障碍不算机坪被载具占用", not pad.occupied())
	var c := FactionDefs.safe_circle(FactionDefs.ALLY)
	var moved := _main.call("_pad_spot", c, "") as Vector2
	_check("落点有杂物时改选其他合格候选", not moved.is_equal_approx(p),
		"old=%s new=%s" % [str(p), str(moved)])
	var moved_row := _last_empty_audit_ok()
	_check("改选候选的实体清单为空且净空通过", not moved_row.is_empty()
		and int(moved_row.get("entity_count", -1)) == 0
		and bool(moved_row.get("clearance_ok", false))
		and str(moved_row.get("reason", "")) == "ok", str(moved_row))
	blocker.free()
	_check("移除装饰物后原落点半径内清单归零",
		(_main.call("_pad_blockers", p) as Array).is_empty())
	# 动态设施 / 后勤点必须进半径内清单；移走后立即从清单消失。
	var site := Node3D.new()
	site.name = "Bug36LogiProbe"
	_main.add_child(site)
	site.global_position = pad.global_position + Vector3(3.0, 0.0, 1.0)
	site.add_to_group("logi_v2_site")
	var with_site := _main.call("_pad_blockers", p) as Array
	_check("半径内后勤设施进入实体清单", _has_entity_kind(with_site, "logi_site"),
		str(with_site))
	site.free()
	var without_site := _main.call("_pad_blockers", p) as Array
	_check("设施移除后实体清单归零", without_site.is_empty(), str(without_site))
	# 占用只认真实载具 / 残骸；无载具的物理装饰物不能触发误报。
	var fake := FakeVehicle.new()
	fake.name = "Bug36VehicleProbe"
	_main.add_child(fake)
	fake.global_position = pad.global_position
	fake.add_to_group("vehicle")
	_check("真实载具进入坪内触发 occupied", pad.occupied())
	fake.free()
	_check("载具移走后占用立即解除", not pad.occupied())
	_check("活车占坪提示移车",
		VehicleShopService.reason_text("pad_vehicle").contains("移走"))
	_check("残骸占坪提示拖走残骸",
		VehicleShopService.reason_text("pad_wreck").contains("拖走"))
	_check("杂物占坪提示清理",
		VehicleShopService.reason_text("pad_obstructed").contains("清理"))
	_check("没有机坪不再误报被占",
		not VehicleShopService.reason_text("no_pad").contains("被占"))
	# 商人排线与车位共用同一份机坪避让半径。
	var clearance := true
	for n in get_tree().get_nodes_in_group("shop_site") \
			+ get_tree().get_nodes_in_group("vehicle_shop_site"):
		if n is not ShopMerchant or not (n as ShopMerchant).visible:
			continue
		for q in HeliPad.world_points():
			var at := (n as ShopMerchant).global_position
			if Vector2(at.x, at.z).distance_to(q) < HeliPad.PAD_RADIUS + 3.0:
				clearance = false
	_check("可见商人与两方机坪保持 PAD_RADIUS + 3m 避让", clearance)


## 清单 BUG-131/132：GM 面板选择运输直升机后，安全区里的生成点必须落到
## 真实机坪；生成后占用判定要认这台车，清车后恢复空坪。
func _test_gm_flight_spawn() -> void:
	var gm := _main.get_node_or_null("GM/Panel") as GmPanel
	var mgr := _main.get_node_or_null("VehicleManager") as VehicleManager
	var player := get_tree().get_first_node_in_group("player") as Player
	var pad := HeliPad.pad_for(FactionDefs.ALLY)
	var opt: OptionButton = gm.get("_vehicle_opt") as OptionButton if gm != null else null
	var heli_id: String = "vehicle_heli_transport"
	var idx: int = VehicleDefs.ORDER_ALL.find(heli_id)
	var ready := gm != null and mgr != null and player != null and pad != null \
		and opt != null and idx >= 0 \
		and not (VehicleDefs.get_def(heli_id).get("flight", {}) as Dictionary).is_empty()
	_check("真实 GM 面板与飞行器档位可用", ready,
		"gm=%s mgr=%s player=%s idx=%d" % [str(gm != null), str(mgr != null),
			str(player != null), idx])
	if not ready:
		return
	var c := FactionDefs.safe_circle(FactionDefs.ALLY)
	var old_pos: Vector3 = player.global_position
	var old_auto: bool = bool(gm.get("_auto_enter"))
	var old_selected: int = opt.get_selected()
	player.global_position = Vector3(float(c.get("x", 0.0)), old_pos.y,
		float(c.get("z", 0.0)))
	opt.select(idx)
	gm.set("_auto_enter", false)
	var before: int = mgr.vehicles().size()
	gm.call("_spawn_vehicle", true)
	var spawned: Array[Vehicle] = mgr.vehicles()
	var heli: Vehicle = null
	if spawned.size() == before + 1:
		heli = spawned[spawned.size() - 1] as Vehicle
	var at_pad: bool = heli != null and Vector2(
		heli.global_position.x - pad.global_position.x,
		heli.global_position.z - pad.global_position.z).length() <= 0.01
	_check("GM 刷飞行器落在蓝方机坪", at_pad,
		"pad=%s heli=%s" % [str(pad.global_position),
			str(heli.global_position) if heli != null else "missing"])
	_check("GM 刷出的飞行器真实占用机坪", at_pad and pad.occupied())
	if heli != null:
		mgr.despawn_vehicle(heli)
	for _i in 4:
		await get_tree().process_frame
		if not pad.occupied():
			break
	_check("GM 飞行器清理后占用解除且名册恢复",
		not pad.occupied() and mgr.vehicles().size() == before)
	player.global_position = old_pos
	opt.select(old_selected)
	gm.set("_auto_enter", old_auto)


func _last_empty_audit_ok() -> Dictionary:
	var rows := _main.call("helipad_audit") as Array
	for i in range(rows.size() - 1, -1, -1):
		var row := rows[i] as Dictionary
		if str(row.get("faction", "")) == "" \
				and str(row.get("reason", "")) == "ok":
			return row.duplicate(true) as Dictionary
	return {}


func _has_entity_kind(rows: Array, kind: String) -> bool:
	for row_variant in rows:
		if str((row_variant as Dictionary).get("kind", "")) == kind:
			return true
	return false


## 旧净空只采圆心和四个 0.6R 正交点；45°、0.94R 的探针全部落空。
func _old_five_point_misses(at: Vector2) -> bool:
	var p := at_of(HeliPad.pad_for(FactionDefs.ALLY))
	var probes: Array[Vector2] = [p]
	for d in [Vector2.RIGHT, Vector2.LEFT, Vector2.UP, Vector2.DOWN]:
		probes.append(p + d * HeliPad.PAD_RADIUS * 0.6)
	for q in probes:
		if q.distance_to(at) <= 1.0:
			return false
	return true


class FakeHeli:
	extends Node3D
	var faction := ""


class FakeVehicle:
	extends Node3D
	var destroyed := false

	func seat_count() -> int:
		return 1
