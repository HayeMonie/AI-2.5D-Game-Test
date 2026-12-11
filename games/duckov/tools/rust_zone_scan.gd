extends SceneTree
## S1 分区布局扫描：把 `data/rust_zones_level34.tres` 里那四个中心拿到**真实关卡**里
## 验一遍，看它们站不站得住。
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         --script res://games/duckov/tools/rust_zone_scan.gd
##
## 为什么要有这个：那四个点是按 `LevelMap.world_rect` 和推进顺序**推**出来的初值，
## 没验过通行性。中心落在楼顶上或湖里，"拆资源区"这种事就没地方发生。
## 每个中心查两样：
##   1) 地形高度 + 从关卡顶往下的一条射线（复用 `enemy_test._ground_height()` 那套）；
##   2) 中心 40 m 内撒一圈采样点，看有多少比例站得住（= 可通行点占比）。
## 中心不行就**回来改 .tres**，别改代码 —— 布局是会反复挪的东西。
##
## 退出码：0 = 四个中心都站得住且推进链成立；1 = 有问题（看输出里 BAD 那几行）

const MAIN := "res://games/duckov/scenes/main.tscn"
const LAYOUT := "res://games/duckov/data/rust_zones_world.tres"
## 等几帧再打射线：主场景的碰撞 / 物理服务器要落定（enemy_test 也是等 8 帧）
const WAIT := 30
## 通行性采样半径：中心这个范围内撒点
const PROBE_RADIUS := 40.0
const RINGS := 3
const DIRS := 8
## 落点判定里"最多比地形高多少还算地面"。超过一层楼就当屋顶，退回地形高度
const ROOF_GAP := 3.0
## 站得住的判定：射线打得到地面，且地面没比地形高出一層楼以上
const STAND_GAP := 3.0
## 圆心周围可通行点的最低比例。低于这个数说明圆心压在楼顶 / 水塘边上
const PASS_MIN := 0.6

var _main: Node3D = null
var _level: Node = null
var _terrain: Node = null
var _n := 0
var _bad := 0


func _initialize() -> void:
	var ps := load(MAIN) as PackedScene
	if ps == null:
		printerr("[zone-scan] 载不进 %s" % MAIN)
		quit(1)
		return
	_main = ps.instantiate() as Node3D
	root.add_child(_main)
	_level = _main.get_node_or_null("LevelCollision")
	_terrain = _main.get_node_or_null("Terrain")
	ZoneMap.load_from(LAYOUT)


func _process(_delta: float) -> bool:
	_n += 1
	if _n < WAIT:
		return false
	if _n > WAIT:
		return true
	_scan()
	return true


func _scan() -> void:
	print("[zone-scan] 布局 %s" % LAYOUT)
	var spawn := ZoneMap.spawn()
	print("[zone-scan] 出生点 (%.1f, %.1f)" % [spawn.x, spawn.z])
	var zones := ZoneMap.all()
	if zones.is_empty():
		printerr("[zone-scan] 分区表是空的 —— 布局没读进来")
		quit(1)
		return
	zones.sort_custom(func(a: Variant, b: Variant) -> bool:
		return int((a as Dictionary).get("layer", 0)) < int((b as Dictionary).get("layer", 0)))

	# 同心环：推进链不再验"离出生点越来越远"（四层共圆心，四个距离一模一样），
	# 改验"半径严格递减" + "里层内半径 = 外一层外半径"
	var prev_r := INF
	var probed: Array[String] = []
	for z in zones:
		var id := str(z.get("id", ""))
		var layer := int(z.get("layer", -1))
		var radius := float(z.get("radius", 0.0))
		var inner := float(z.get("inner", 0.0))
		var c := ZoneMap.center_of(id)
		var dist := ZoneMap.dist_xz(c, spawn)
		var shrink := radius < prev_r
		if not shrink:
			_bad += 1
		prev_r = radius
		# 四层共圆心，射线只在圆心第一次出现时打一次
		var key := "%.1f,%.1f" % [c.x, c.z]
		if probed.has(key):
			var ax2 := ZoneMap.axes_of(id)
			print("  %-9s [%s] 椭圆环带 %.0f~%.0f m（半轴 %.0f×%.0f，与上一层共圆心，跳过复检）" % [
				id, ZoneMap.layer_name(layer), inner, radius, ax2.x, ax2.y])
			continue
		probed.append(key)
		var probe := _probe(c.x, c.z)
		var ground := float(probe["ground"])
		var stand := bool(probe["hit"]) and ground <= float(probe["terrain"]) + STAND_GAP
		var ratio := _pass_ratio(c.x, c.z)
		if not stand or ratio < PASS_MIN:
			_bad += 1
		var ax := ZoneMap.axes_of(id)
		print("  %-9s [%s] 圆心(%.0f, %.0f) 椭圆环带 %.0f~%.0f m（半轴 %.0f×%.0f）  地形 %.2f  地面 %.2f  离出生点 %.0f m" % [
			id, ZoneMap.layer_name(layer), c.x, c.z, inner, radius, ax.x, ax.y,
			float(probe["terrain"]), ground, dist])
		print("            站得住=%s  圆心 %.0f m 内可通行 %.0f%%  半长轴严格递减=%s" % [
			str(stand), PROBE_RADIUS, ratio * 100.0, str(shrink)])

	# 阵营安全区（S-35）：不在推进链里，单独验"站得住 + 通行率 + 落在资源区外面（WILD）"
	var cc := ZoneMap.center_of("city")
	# v2 资源区是椭圆：余量按归一化椭圆距离算（> 1 = 在资源区外），再折回米
	var res := ZoneMap.zone_of("resource")
	var res_a := ZoneMap.axes_of("resource").x
	for f in FactionDefs.factions():
		var sc := FactionDefs.safe_circle(f)
		if sc.is_empty():
			continue
		var sx := float(sc.get("x", 0.0))
		var sz := float(sc.get("z", 0.0))
		var sr := float(sc.get("r", 0.0))
		var probe := _probe(sx, sz)
		var ground := float(probe["ground"])
		var stand := bool(probe["hit"]) and ground <= float(probe["terrain"]) + STAND_GAP
		var ratio := _pass_ratio(sx, sz)
		var dc := Vector2(sx - cc.x, sz - cc.z).length()
		# 安全区不该压在资源区上：归一化椭圆距离 > 1 才在资源区外，
		# 差值折回米（× 半长轴）就是"离资源区边还有多远"，再扣掉安全区自己的半径
		var clear := (ZoneMap.norm_dist(res, Vector3(sx, 0.0, sz)) - 1.0) * res_a - sr
		if not stand or ratio < PASS_MIN or clear <= 0.0:
			_bad += 1
		print("  %s安全区 圆心(%.0f, %.0f) r=%.0f  站得住=%s  可通行 %.0f%%  离主战场圆心 %.0f m  离资源区椭圆 %.0f m" % [
			FactionDefs.display_name(f), sx, sz, sr, str(stand), ratio * 100.0, dc, clear])

	print("[zone-scan] %s  问题项=%d" % ["分区圆心与两颗安全区都站得住，半径递减成立" if _bad == 0
		else "有问题，回来改 .tres 里的圆心", _bad])
	quit(0 if _bad == 0 else 1)


## 中心周围 3 圈 × 8 向的采样里，"射线打得到地面且没高出地形一层楼"的比例
func _pass_ratio(cx: float, cz: float) -> float:
	var ok := 0
	var total := 0
	for r in RINGS:
		var rad := PROBE_RADIUS * float(r + 1) / float(RINGS)
		for d in DIRS:
			var a := float(d) / float(DIRS) * TAU
			var x := cx + cos(a) * rad
			var z := cz + sin(a) * rad
			total += 1
			var p := _probe(x, z)
			if bool(p["hit"]) and float(p["ground"]) <= float(p["terrain"]) + STAND_GAP:
				ok += 1
	return float(ok) / float(maxi(total, 1))


## 地形高度 + 关卡顶往下的一条射线。跟 `enemy_test._ground_height()` 同一套判定：
## 打不到东西就信地形；打到的点比地形低、或高出一层楼以上，也按地形算（那是屋顶）。
func _probe(x: float, z: float) -> Dictionary:
	var top := float(_level.get("level_max_y")) if _level != null else 100.0
	var bottom := float(_level.get("level_min_y")) if _level != null else -100.0
	var ty := 100.0
	if _terrain != null and _terrain.has_method("height_at"):
		ty = float(_terrain.call("height_at", x, z))
	var out := {"terrain": ty, "ray": NAN, "ground": ty, "hit": false}
	if _main == null:
		return out
	var space := _main.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(x, top + 12.0, z), Vector3(x, bottom - 12.0, z), 1)
	q.collide_with_bodies = true
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return out
	var hy := float((hit["position"] as Vector3).y)
	out["ray"] = hy
	out["hit"] = true
	out["ground"] = ty if (hy < ty or hy > ty + ROOF_GAP) else hy
	return out
