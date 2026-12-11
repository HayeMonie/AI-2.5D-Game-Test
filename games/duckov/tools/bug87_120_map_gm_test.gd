extends Node
## BUG-90/91/92/93/94/95 + BUG-117 的 headless 地图 / GM 敌情回归。
## 用法: godot --headless --path . res://games/duckov/tools/bug87_120_map_gm_test.tscn

const MAP_SCRIPT := "res://games/duckov/scripts/map_ui.gd"
const MAP_SCENE := "res://games/duckov/scenes/map_ui.tscn"
## C1：跨脚本引用一律 preload，不声明全局类名。
const SignalSourceX := preload("res://games/duckov/scripts/raid/signal_source.gd")
const SearchStateX := preload("res://games/duckov/scripts/search_state.gd")
## BUG-246：图例 / 地图只列 POINT_DEFS 的 5 类点位；区域 ZONE_DEFS 不作散点。
const EXPECTED_KEYS := ["supply", "trader", "container", "turret", "core"]
const EXPECTED_TEXTS := ["补给点", "商人", "可搜刮容器", "炮塔", "能量核心"]
const EXPECTED_SHAPES := ["cross", "shop", "square", "tri", "diamond"]
const EXPECTED_FILLS := [false, false, false, false, false]
const EXPECTED_GM_SHAPES := [
	"swarm", "gnawer", "butcher", "husk", "wreck",
]

var _ok := 0
var _bad := 0
var _fixtures: Array[Node] = []


func _ready() -> void:
	_ck("MapHud 静态接口齐全", _static_api_ready(), "5 个精确接口 + _markers 兼容")
	_test_station_legend()
	_test_legend_bounds()
	_test_markers()
	await _test_draw_resolutions()
	_test_gm_display()
	_cleanup_fixtures()
	MapHud.set_gm_enemy_display(false)
	print("[bug87-120-map-gm] 断言=%d 失败=%d" % [_ok + _bad, _bad])
	get_tree().quit(0 if _bad == 0 else 1)


func _ck(name: String, ok: bool, detail := "") -> void:
	if ok:
		_ok += 1
		print("[bug87-120-map-gm] PASS %s %s" % [name, detail])
	else:
		_bad += 1
		print("[bug87-120-map-gm] FAIL %s %s" % [name, detail])


func _static_api_ready() -> bool:
	var script: Script = load(MAP_SCRIPT) as Script
	if script == null:
		return false
	var methods := [
		"set_gm_enemy_display", "gm_enemy_display_enabled",
		"apply_gm_enemy_markers", "station_legend_rows",
		"categorized_markers",
	]
	var static_ok := true
	var methods_by_name := {}
	for info in script.get_script_method_list():
		methods_by_name[str(info.get("name", ""))] = info
	for m in methods:
		static_ok = static_ok and script.has_method(m) \
			and methods_by_name.has(m) \
			and bool((methods_by_name[m] as Dictionary).get("flags", 0) \
				& METHOD_FLAG_STATIC)
	var marker_info := {}
	if methods_by_name.has("_markers"):
		marker_info = methods_by_name["_markers"] as Dictionary
	return static_ok and not marker_info.is_empty()


func _test_station_legend() -> void:
	var rows := MapHud.station_legend_rows()
	_ck("五类点位图例行数", rows.size() == 5, "rows=%d" % rows.size())
	var keys: Array[String] = []
	var fields_ok := true
	var mapping_ok := true
	var distinct_col := true
	for i in rows.size():
		var r := rows[i] as Dictionary
		fields_ok = fields_ok and r.has("key") and r.has("text") and r.has("col") \
			and r.has("shape") and r.has("fill") and r["col"] is Color \
			and r["fill"] is bool
		if i < EXPECTED_KEYS.size():
			keys.append(str(r["key"]))
			mapping_ok = mapping_ok and str(r["key"]) == EXPECTED_KEYS[i] \
				and str(r["text"]) == EXPECTED_TEXTS[i] \
				and str(r["shape"]) == EXPECTED_SHAPES[i] \
				and bool(r["fill"]) == EXPECTED_FILLS[i]
		for j in range(i + 1, rows.size()):
			distinct_col = distinct_col and (r["col"] as Color) != (rows[j]["col"] as Color)
	_ck("每行五字段且 col/fill 类型正确", fields_ok, "key,text,col,shape,fill")
	_ck("五类映射 key/文案/形状/fill", mapping_ok, ", ".join(keys))
	_ck("五类颜色互不相同", distinct_col, "5×Color")
	_ck("补给 cross / 容器 square / 炮塔 tri / 核心 diamond",
		str(rows[0]["shape"]) == "cross" and str(rows[2]["shape"]) == "square" \
		and str(rows[3]["shape"]) == "tri" and str(rows[4]["shape"]) == "diamond",
		"supply=cross container=square turret=tri core=diamond")
	var copied := rows.duplicate(true)
	(copied[0] as Dictionary)["text"] = "已改"
	_ck("图例返回深拷贝", str(MapHud.station_legend_rows()[0]["text"]) == "补给点",
		"静态定义不被调用方改动")


func _test_legend_bounds() -> void:
	# 5 类点位 + 1 行区域色块说明段 = 6 行（BUG-246）。
	var n := EXPECTED_KEYS.size() + MapHud.ZONE_NOTE_ROWS
	for screen in [Vector2(1280.0, 720.0), Vector2(1600.0, 900.0)]:
		var tag := "%dx%d" % [int(screen.x), int(screen.y)]
		var lay := MapHud.legend_layout(screen, n)
		var box := lay["box"] as Rect2
		var safe := Rect2(Vector2.ZERO, screen).grow(-4.0)
		var map_area := lay["map_area"] as Rect2
		var row_h := float(lay["row_h"])
		var text_wide := float(lay["text_wide"])
		_ck(tag + " 图例在安全边界内",
			bool(lay["inside"]) and safe.encloses(box),
			"box=%s safe=%s" % [str(box), str(safe)])
		_ck(tag + " 图例在独立右侧栏",
			box.position.x >= map_area.end.x and box.end.x <= screen.x,
			"legend.x=%.1f map.end=%.1f" % [box.position.x, map_area.end.x])
		_ck(tag + " 六行按内容自动高度",
			absf(box.size.y - (float(n) * row_h + 2.0 * MapHud.ZONE_LEGEND_PAD)) < 0.01,
			"h=%.1f row=%.1f pad=%.1f n=%d" % [box.size.y, row_h, MapHud.ZONE_LEGEND_PAD, n])
		_ck(tag + " 图例含色块文字内边距",
			box.size.x >= text_wide + MapHud.ZONE_LEGEND_SWATCH \
				+ MapHud.ZONE_LEGEND_GAP + 2.0 * MapHud.ZONE_LEGEND_PAD - 0.01,
			"w=%.1f text=%.1f" % [box.size.x, text_wide])
		_ck(tag + " 色块与文字逐行同中心",
			row_h > 0.0 and MapHud.ZONE_LEGEND_SWATCH <= row_h,
			"row_h=%.1f swatch=%.1f" % [row_h, MapHud.ZONE_LEGEND_SWATCH])


func _test_markers() -> void:
	# 商人（既有 4 类扫描）保持
	var goods := _fixture("ShopGoods", Vector3(100.0, 0.0, 200.0),
		["shop_site", "map_marker"], "site_id", "shop_goods")
	var vehicle := _fixture("ShopVehicle", Vector3(100.4, 0.0, 200.2),
		["vehicle_shop_site", "map_marker"], "site_id", "vehicle_shop")
	var trader := _fixture("LogiTrader", Vector3(100.2, 0.0, 199.8),
		["logi_site", "logi_shared_site", "map_marker"], "site_id", "trader_safe")
	var v2 := _fixture("LogiSiteV2Trader", Vector3(99.8, 0.0, 200.1),
		["logi_v2_site", "map_marker"], "site_id", "trader_park_o")
	# 四类点位实体：turret(静态地标) / core / container(SearchState) / 真实补给点
	var turret := _fixture("Turret", Vector3(320.0, 0.0, 360.0),
		["landmark", "map_marker"], "lm_kind", "turret")
	var core := _fixture("Core", Vector3(340.0, 0.0, 380.0),
		["core", "map_marker"], "site_id", "core_main")
	_loot_fixture("LootBox", Vector3(400.0, 0.0, 420.0))
	# BUG-239 唯一补给点来源：signal_source 组里 KIND_SUPPLY 的真实 Depot 实体。
	var supply_pos: Array[Vector2] = [
		Vector2(220.0, 260.0), Vector2(240.0, 285.0), Vector2(205.0, 305.0),
	]
	var depots: Array[Node3D] = []
	for i in supply_pos.size():
		var p3 := Vector3(supply_pos[i].x, 0.0, supply_pos[i].y)
		depots.append(_supply_fixture("Depot%d" % i, p3))
	var fixture_keys: Array[String] = []
	for n in [goods, vehicle, trader, v2]:
		fixture_keys.append(MapHud.station_key_of(n as Node))
	_ck("三类商人统一 trader", fixture_keys[0] == "trader" \
		and MapHud.station_key_of(vehicle) == "trader" \
		and MapHud.station_key_of(trader) == "trader" \
		and MapHud.station_key_of(v2) == "trader",
		"4 个实体 keys=%s" % str(fixture_keys))
	_ck("点位实体分类 turret/core；Depot 不在本函数判 supply",
		MapHud.station_key_of(turret) == "turret" \
			and MapHud.station_key_of(core) == "core" \
			and MapHud.station_key_of(depots[0]) == "",
		"turret/core；supply 由专门支产出")
	var rows := MapHud.categorized_markers()
	var trader_count := 0
	var required_rows_ok := true
	var point_keys := {}
	for d in MapHud.POINT_DEFS:
		point_keys[str(d["key"])] = true
	var zone_keys := {}
	for d in MapHud.ZONE_DEFS:
		zone_keys[str(d["key"])] = true
	var subset_ok := true
	var zone_scatter := 0
	var legend_match_ok := true
	var supply_rows: Array[Dictionary] = []
	for r in rows:
		required_rows_ok = required_rows_ok and r.has("pos") and r.has("key") \
			and r.has("col") and r.has("shape") and r.has("fill") \
			and r["pos"] is Vector2 and r["col"] is Color and r["fill"] is bool
		var k := str(r["key"])
		# 断言 A：地图标记 key ⊆ POINT_DEFS
		if not point_keys.has(k):
			subset_ok = false
		# 断言 B：区域散点行数 = 0
		if zone_keys.has(k):
			zone_scatter += 1
		# 断言 C：图例 shape/col/fill 与地图绘制入参一致
		var def := MapHud.station_def(k)
		legend_match_ok = legend_match_ok and not def.is_empty() \
			and str(def["shape"]) == str(r["shape"]) \
			and (def["col"] as Color) == (r["col"] as Color) \
			and bool(def["fill"]) == bool(r["fill"])
		var p := r["pos"] as Vector2
		if k == "trader" and p.distance_to(Vector2(100.0, 200.0)) < 5.0:
			trader_count += 1
		if k == "supply":
			supply_rows.append(r)
	_ck("分类 marker 字段齐全(含 fill)", required_rows_ok, "pos,key,col,shape,fill")
	_ck("商人分组去重只剩一个符号", trader_count == 1, "trader=%d" % trader_count)
	# ---- 四类新断言 ----
	_ck("地图标记 key ⊆ POINT_DEFS", subset_ok,
		"point_keys=%s" % str(point_keys.keys()))
	_ck("区域散点行数 = 0", zone_scatter == 0, "zone_scatter=%d" % zone_scatter)
	var hud := _make_hud()
	if hud == null:
		_ck("MapHud 实例化", false, "无法创建 Control")
		return
	# container 走 _loot_markers()，其 shape/col/fill 同样必须来自 POINT_DEFS。
	var loot_rows: Array = hud._loot_markers()
	var cdef := MapHud.station_def("container")
	var loot_ok: bool = loot_rows.size() >= 1
	for lr in loot_rows:
		loot_ok = loot_ok and str(lr["key"]) == "container" \
			and str(lr["shape"]) == str(cdef["shape"]) \
			and (lr["col"] as Color) == (cdef["col"] as Color) \
			and bool(lr["fill"]) == bool(cdef["fill"])
	_ck("图例 shape/col/fill 与地图绘制入参一致",
		legend_match_ok and loot_ok,
		"categorized + _loot_markers(container) 同源 station_def")
	# 断言 D：supply 行数 == KIND_SUPPLY 实体数且位置误差 < 0.01
	var count_ok := supply_rows.size() == supply_pos.size()
	var pos_ok := count_ok
	for e in supply_pos:
		var matched := false
		for r in supply_rows:
			if (r["pos"] as Vector2).distance_to(e) < 0.01:
				matched = true
				break
		pos_ok = pos_ok and matched
	_ck("supply 行数 == KIND_SUPPLY 实体数且位置误差 < 0.01",
		count_ok and pos_ok,
		"rows=%d entities=%d" % [supply_rows.size(), supply_pos.size()])
	var compat: Array[Vector2] = hud._markers(Vector3(0.0, 0.0, 0.0))
	var all_vec := true
	for p in compat:
		all_vec = all_vec and p is Vector2
	_ck("_markers 保持 Array[Vector2]", all_vec, "size=%d" % compat.size())
	_ck("_markers 仍返回测试地图标记", compat.size() >= 5,
		"size=%d" % compat.size())
	hud.queue_free()


func _test_gm_display() -> void:
	MapHud.set_gm_enemy_display(false)
	_ck("普通客户端默认关闭", not MapHud.gm_enemy_display_enabled(), "false")
	var rows: Array = [
		["Swarm_1", 0, 100.0, 200.0, 0.25],
		["Gnawer_2", 1, 150.0, 230.0, 0.50],
		["Butcher_3", 2, 200.0, 260.0, 0.75],
		["Husk_4", 3, 250.0, 290.0, 1.00],
		["Wreck_5", 4, 300.0, 320.0, 1.25],
		["Turret_6", 5, 350.0, 350.0, 1.50],
		["Bad_7", -1, 360.0, 360.0, 1.60],
		["Short", 1, 370.0],
	]
	MapHud.apply_gm_enemy_markers(rows)
	_ck("GM 关闭时拒绝保存权威位姿",
		MapHud.gm_enemy_rows().is_empty(), "rows=0")
	MapHud.set_gm_enemy_display(true)
	_ck("GM 开关可打开", MapHud.gm_enemy_display_enabled(), "true")
	MapHud.apply_gm_enemy_markers(rows)
	var out := MapHud.gm_enemy_rows()
	_ck("仅保留合法五类 / 忽略炮塔与坏行", out.size() == 5,
		"rows=%d kind 5,-1 与短行被过滤" % out.size())
	var kind_ok := true
	var shape_ok := true
	var yaw_ok := true
	var pos_ok := true
	var distinct_shape := true
	var no_turret := true
	var shapes := {}
	for i in out.size():
		var r := out[i] as Dictionary
		kind_ok = kind_ok and int(r["kind"]) == i
		shape_ok = shape_ok and str(r["shape"]) == EXPECTED_GM_SHAPES[i]
		yaw_ok = yaw_ok and absf(float(r["yaw"]) - (0.25 + float(i) * 0.25)) < 0.001
		var expected := Vector2(100.0 + float(i) * 50.0, 200.0 + float(i) * 30.0)
		pos_ok = pos_ok and (r["pos"] as Vector2) == expected \
			and r["col"] is Color
		no_turret = no_turret and str(r["key"]) != "turret"
		if shapes.has(str(r["shape"])):
			distinct_shape = false
		shapes[str(r["shape"])] = true
	_ck("kind 0..4 按序映射", kind_ok, "0,1,2,3,4")
	_ck("五类程序化形状可区分", shape_ok and distinct_shape and shapes.size() == 5,
		", ".join(EXPECTED_GM_SHAPES))
	_ck("五类坐标/yaw/颜色保留", pos_ok and yaw_ok, "x,z,yaw,col")
	_ck("炮塔不纳入五类", no_turret, "no turret")
	var copied := out.duplicate(true)
	(copied[0] as Dictionary)["kind"] = 99
	_ck("GM 快照返回副本", int(MapHud.gm_enemy_rows()[0]["kind"]) == 0,
		"调用方不能改静态缓存")
	MapHud.set_gm_enemy_display(false)
	_ck("GM 关闭立即隐藏并清空",
		not MapHud.gm_enemy_display_enabled() and MapHud.gm_enemy_rows().is_empty(),
		"enabled=false rows=0")


func _test_draw_resolutions() -> void:
	# 用真实 map_ui.tscn 的 MapHud 在 720p / 1600×900 下等一帧，
	# 让引擎走 _process() -> queue_redraw() -> _draw() 这条真正允许的绘制链。
	# 这里验证节点与绘制链能启动；无窗口环境不做像素验收。
	var packed := load(MAP_SCENE) as PackedScene
	_ck("map_ui.tscn 可加载", packed != null, MAP_SCENE)
	if packed == null:
		return
	MapHud.set_gm_enemy_display(true)
	MapHud.apply_gm_enemy_markers([
		["Swarm_Draw", 0, 980.0, -400.0, 0.1],
		["Gnawer_Draw", 1, 1000.0, -380.0, 0.2],
		["Butcher_Draw", 2, 1020.0, -360.0, 0.3],
		["Husk_Draw", 3, 1040.0, -340.0, 0.4],
		["Wreck_Draw", 4, 1060.0, -320.0, 0.5],
	])
	for screen in [Vector2(1280.0, 720.0), Vector2(1600.0, 900.0)]:
		var root: Node = packed.instantiate()
		add_child(root)
		var hud := root.get_node_or_null("Panel") as MapHud
		_ck("%dx%d MapHud 节点可实例化" % [int(screen.x), int(screen.y)],
			hud != null, "Panel/MapHud")
		if hud != null:
			hud.set_anchors_preset(Control.PRESET_TOP_LEFT)
			hud.size = screen
			hud.call("_open")
			hud.queue_redraw()
			await get_tree().process_frame
			_ck("%dx%d 大小地图绘制无异常" % [int(screen.x), int(screen.y)],
				hud.is_open and hud.size.x > 0.0,
				"大地图 + 5 类点位图例 + 区域说明段 + GM 五类绘制链")
			hud.call("_close")
			hud.queue_redraw()
			await get_tree().process_frame
			_ck("%dx%d 小地图绘制链可切换" % [int(screen.x), int(screen.y)],
				not hud.is_open, "大图关闭后回到小地图")
		root.queue_free()
		await get_tree().process_frame
	MapHud.set_gm_enemy_display(false)


func _fixture(node_name: String, p: Vector3, groups: Array,
		meta_key: String, meta_value: Variant) -> Node3D:
	var n := Node3D.new()
	n.name = node_name
	n.position = p
	n.set_meta(meta_key, meta_value)
	for g in groups:
		n.add_to_group(str(g))
	add_child(n)
	_fixtures.append(n)
	return n


## BUG-239：造一份真实的补给点实体（SignalSource，sig_kind = KIND_SUPPLY），
## 进 signal_source / map_marker / global_marker 组，与交互侧同源。
func _supply_fixture(node_name: String, p: Vector3) -> Node3D:
	var s := SignalSourceX.new() as Node3D
	s.name = node_name
	s.set("sig_kind", SignalSourceX.KIND_SUPPLY)
	s.set("auto_lit", true)
	s.position = p
	add_child(s)
	_fixtures.append(s)
	return s


## BUG-246：造一个可搜刮容器（SearchState，进 search_states 组），
## 让 _loot_markers() 产出 container 点位行，host 无 can_search 即不被拦截。
func _loot_fixture(node_name: String, p: Vector3) -> Node3D:
	var host := Node3D.new()
	host.name = node_name + "_Host"
	host.position = p
	add_child(host)
	_fixtures.append(host)
	var s := SearchStateX.new() as Node3D
	s.name = node_name
	host.add_child(s)
	s.call("setup", host, "测试容器", 1.0)
	_fixtures.append(s)
	return s


func _make_hud() -> Control:
	var script: Script = load(MAP_SCRIPT) as Script
	if script == null:
		return null
	var hud := Control.new()
	hud.name = "MapHudFixture"
	for child_name in ["Title", "Hint", "Readout"]:
		var label := Label.new()
		label.name = child_name
		hud.add_child(label)
	hud.set_script(script)
	add_child(hud)
	return hud


func _cleanup_fixtures() -> void:
	for n in _fixtures:
		if is_instance_valid(n):
			n.queue_free()
	_fixtures.clear()
