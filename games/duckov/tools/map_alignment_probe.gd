extends Node3D
## BUG.55~58：地图 ↔ 实际世界对齐探针。
##
## 12 个控制点都取自运行时真实设施坐标（出生点、两座安全区机坪、蓝队基地
## 后勤链、前线站点）。校验：
##   · level_map.tres 的 world_rect == WorldTiles.world_rect()
##   · texture_size / world_rect == 1 m/px（两轴）
##   · 世界 → 贴图像素 → 世界往返误差 ≤ 0.01 m
##   · 小地图 / 大地图在 1×/2×/4×/8× + 拖拽下往返误差 ≤ 2 m
##   · terrain_height_world 在 12 点都落在同一基准面（完全平坦的前提）
##   · 每个控制点在底图上有不透明像素（不是透明/空图）
##
## 用法:
##   godot --headless --path <proj> res://games/duckov/tools/map_alignment_probe.tscn

const MAP_RES := "res://games/duckov/data/level_map.tres"
const TERRAIN_HEIGHT := "res://games/duckov/data/terrain_height_world.res"
const WORLD_TILES := preload("res://games/duckov/scripts/world_tiles.gd")
const OUT_JSON := "res://docs/04_开发报告/BUG_截图/BUG-55_地图对齐.json"
const TOL_WORLD := 0.01
const TOL_SCREEN := 2.0
const MINI_PANEL := Rect2(16.0, 100.0, 176.0, 176.0)
const SCREEN := Vector2(1280.0, 1280.0 / 1.7777778)
const BIG_SIDE := 48.0
const BIG_TOP := 92.0
const BIG_BOTTOM := 74.0

## 12 个同名地物：名字 / 世界 (x,z) / 来源说明
const POINTS := [
	["出生点", Vector2(227.7, -451.6), "LevelConfig.spawn"],
	["蓝队安全区", Vector2(220.0, -620.0), "faction.tres / safe zone"],
	["橙队安全区", Vector2(1740.0, -84.0), "faction.tres / safe zone"],
	["蓝队机坪", Vector2(220.0, -636.0), "HeliPad ally (0,-16 offset)"],
	["橙队机坪", Vector2(1740.0, -100.0), "HeliPad enemy (0,-16 offset)"],
	["蓝队锯木厂", Vector2(232.0, -580.0), "logi_sites_s9 sawmill_safe"],
	["蓝队冶炼厂", Vector2(224.0, -612.0), "logi_sites_s9 smelter_safe"],
	["蓝队装配厂", Vector2(222.0, -634.0), "logi_sites_s9 assembly_safe"],
	["蓝队堆料场", Vector2(232.0, -622.0), "logi_sites_s9 pile_s9_safe"],
	["蓝队商人", Vector2(222.0, -592.0), "logi_sites_s9 trader_safe"],
	["前线锯木厂", Vector2(600.0, -560.0), "logi_sites_s9 sawmill_front"],
	["前线冶炼厂", Vector2(640.0, -330.0), "logi_sites_s9 smelter_front"],
]

var _map: LevelMap = null
var _img: Image = null
var _terrain: Resource = null
var _checks := 0
var _fails := 0
var _rows: Array = []


func _ready() -> void:
	_map = load(MAP_RES) as LevelMap
	_terrain = load(TERRAIN_HEIGHT) as Resource
	if _map == null or _terrain == null:
		print("[map-align] 读不到地图或地形高度场")
		get_tree().quit(1)
		return
	_img = Image.new()
	if _img.load(_map.image_path) != OK:
		print("[map-align] 读不到底图 %s" % _map.image_path)
		get_tree().quit(1)
		return
	var want_rect: Rect2 = WORLD_TILES.world_rect()
	_check("world_rect 与世界瓦片一致", _rect_eq(_map.world_rect, want_rect),
		"%s vs %s" % [str(_map.world_rect), str(want_rect)])
	var sx: float = float(_map.texture_size.x) / maxf(want_rect.size.x, 0.001)
	var sy: float = float(_map.texture_size.y) / maxf(want_rect.size.y, 0.001)
	_check("两轴同为 1 m/px", absf(sx - 1.0) <= 0.001 and absf(sy - 1.0) <= 0.001,
		"sx=%.4f sy=%.4f" % [sx, sy])
	_check("底图尺寸等于世界矩形",
		_map.texture_size == Vector2i(_img.get_width(), _img.get_height()),
		"tres=%s png=%s" % [str(_map.texture_size), str(_img.get_size())])
	# 四角必须有像素：地形覆盖整张 world_rect，透明角就是底图过期 / 空图。
	for corner in [Vector2i(0, 0), Vector2i(_img.get_width() - 1, 0),
			Vector2i(0, _img.get_height() - 1),
			Vector2i(_img.get_width() - 1, _img.get_height() - 1)]:
		_check("底图角 %s 不透明" % str(corner),
			_img.get_pixelv(corner).a > 0.5, "a=%.2f" % _img.get_pixelv(corner).a)

	var big_area := Rect2(BIG_SIDE, BIG_TOP,
		maxf(SCREEN.x - BIG_SIDE * 2.0, 16.0),
		maxf(SCREEN.y - BIG_TOP - BIG_BOTTOM, 16.0))
	for entry in POINTS:
		var name := str((entry as Array)[0])
		var xz: Vector2 = (entry as Array)[1] as Vector2
		var why := str((entry as Array)[2])
		var p := Vector3(xz.x, 0.0, xz.y)
		var px := _map.world_to_px(p)
		var back := _map.px_to_world(px)
		var terr_y := float(_terrain.call("height_at", xz.x, xz.y))
		_check("%s：贴图往返 ≤ %.2f m" % [name, TOL_WORLD],
			back.distance_to(xz) <= TOL_WORLD,
			"px=%s back=%s" % [str(px), str(back)])
		_check("%s：terrain 基准面" % name, absf(terr_y) <= TOL_WORLD,
			"y=%.4f" % terr_y)
		var ipx := Vector2i(clampi(int(round(px.x)), 0, _img.get_width() - 1),
			clampi(int(round(px.y)), 0, _img.get_height() - 1))
		var c := _img.get_pixelv(ipx)
		_check("%s：底图有地物像素" % name, c.a > 0.5,
			"px=%s rgba=%s" % [str(ipx), str(c)])

		# 小地图：玩家在控制点中心，再偏移 20 m；缩放 1× 面板
		var view := _map.mini_view(xz, MINI_PANEL, 58.0)
		var ms := _map.mini_point(xz, view)
		var mb := _map.mini_unpoint(ms, view)
		_check("%s：小地图往返 ≤ %.0f m" % [name, TOL_SCREEN],
			mb.distance_to(xz) <= TOL_SCREEN, "back=%s" % str(mb))
		var view2 := _map.mini_view(xz + Vector2(20.0, -13.0), MINI_PANEL, 58.0)
		var ms2 := _map.mini_point(xz, view2)
		var mb2 := _map.mini_unpoint(ms2, view2)
		_check("%s：小地图偏移视角往返 ≤ %.0f m" % [name, TOL_SCREEN],
			mb2.distance_to(xz) <= TOL_SCREEN, "back=%s" % str(mb2))

		var zoom_err: Array = []
		for z in [1.0, 2.0, 4.0, 8.0]:
			var fit := minf(big_area.size.x / float(_map.texture_size.x),
				big_area.size.y / float(_map.texture_size.y))
			var zf := float(z)
			var d := Vector2(_map.texture_size) * fit * zf
			var pan := Vector2(zf * 31.0, zf * -17.0)
			var dest := Rect2(big_area.get_center() - d * 0.5 + pan, d)
			var bp := _map.world_to_rect_px(p, dest)
			var bb := _map.rect_px_to_world(bp, dest)
			zoom_err.append(roundf(bb.distance_to(xz) * 1000.0) / 1000.0)
			_check("%s：大地图 %.0f× 往返 ≤ %.0f m" % [name, z, TOL_SCREEN],
				bb.distance_to(xz) <= TOL_SCREEN,
				"back=%s" % str(bb))
		_rows.append({
			"name": name, "source": why,
			"world": [xz.x, xz.y], "texture_px": [px.x, px.y],
			"mini_px": [ms.x, ms.y], "terrain_y": terr_y,
			"big_zoom_error_m": zoom_err,
		})
	# 小地图铺满：玩家在世界中心时 dest 必须等于整块面板。旧实现的
	# "面板中心起步" bug 会让地图缩到右下四分之一，这条断言能直接抓住。
	var mid := _map.mini_view(Vector2(1070.0, -345.0), MINI_PANEL, 58.0)
	var md: Rect2 = mid.get("dest", Rect2())
	_check("小地图中心窗口铺满面板",
		absf(md.position.x - MINI_PANEL.position.x) <= 0.01
		and absf(md.position.y - MINI_PANEL.position.y) <= 0.01
		and absf(md.size.x - MINI_PANEL.size.x) <= 0.01
		and absf(md.size.y - MINI_PANEL.size.y) <= 0.01,
		"dest=%s panel=%s" % [str(md), str(MINI_PANEL)])
	for edge in [Vector2(-40.0, -950.0), Vector2(2180.0, -950.0),
			Vector2(-40.0, 260.0), Vector2(2180.0, 260.0)]:
		var ev := _map.mini_view(edge, MINI_PANEL, 58.0)
		var ed: Rect2 = ev.get("dest", Rect2())
		var es := _map.mini_point(edge, ev)
		var eb := _map.mini_unpoint(es, ev)
		_check("小地图边缘 %s 不越界" % str(edge),
			MINI_PANEL.grow(0.01).encloses(ed)
			and eb.distance_to(edge) <= TOL_SCREEN,
			"dest=%s back=%s" % [str(ed), str(eb)])
	_write_json()
	print("[map-align] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _rect_eq(a: Rect2, b: Rect2) -> bool:
	return absf(a.position.x - b.position.x) <= 0.001 \
		and absf(a.position.y - b.position.y) <= 0.001 \
		and absf(a.size.x - b.size.x) <= 0.001 \
		and absf(a.size.y - b.size.y) <= 0.001


func _write_json() -> void:
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path("res://docs/04_开发报告/BUG_截图"))
	var fa := FileAccess.open(OUT_JSON, FileAccess.WRITE)
	if fa == null:
		return
	fa.store_string(JSON.stringify({
		"world_rect": [_map.world_rect.position.x, _map.world_rect.position.y,
			_map.world_rect.size.x, _map.world_rect.size.y],
		"texture_size": [_map.texture_size.x, _map.texture_size.y],
		"pixels_per_meter": _map.pixels_per_meter(),
		"points": _rows, "checks": _checks, "fails": _fails,
	}, "  "))
	fa.close()
	print("[map-align] json=%s" % OUT_JSON)


func _check(desc: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[map-align] [%s] %s ｜ %s" % ["PASS" if ok else "FAIL", desc, detail])
