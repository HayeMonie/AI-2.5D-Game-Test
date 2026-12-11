extends RefCounted
## AID.1 导航的唯一事实源：分块网格、三种 agent 尺寸、产物路径、NavigationMesh 参数。
##
## 烘焙工具（tools/nav_bake.gd）与运行时（nav_service.gd）都 preload 这一份，
## 不许各写一份常量。不用 class_name：本目录是新增的，全局类缓存不入库（同 level_config.gd）。
##
## 分块：锚点 = world.tres 的 world_rect 左上角 (-40, -950)，128 m 一格（同 collision_spec.chunk_size），
## 2220×1210 m → 18×10 = 180 块。每块按 border_size 贴块烘焙（探针实测：
## filter_baking_aabb = 块矩形外扩 BORDER、border_size = BORDER 时产物边界恰好等于块边界），
## 相邻块的边重合，NavigationServer 的边连接把它们缝成一张连续导航图。
## 块边与 BORDER 都必须是 cell_size 的整数倍，所以 large/boss 用 0.5 而不是 0.6。

const LEVEL_ID := "world"
const ORIGIN := Vector2(-40.0, -950.0)
const WORLD_SIZE := Vector2(2220.0, 1210.0)
const CHUNK := 128.0
const NX := 18
const NZ := 10
## 贴块烘焙的不可走边框（米）。须 ≥ 最大 agent 半径，且是各 cell_size 的整数倍
const BORDER := 2.0
## 取几何时块矩形再外扩多少（边框外还要有墙，否则贴边的墙会被当成不存在）
const GEOM_MARGIN := 4.0
## 烘焙的竖直范围。level_min_y/max_y 被零星碎片拉到 -232/332，实际地面在 -40..80
const Y_MIN := -80.0
const Y_MAX := 160.0
const CELL_HEIGHT := 0.25

const OUT_DIR := "res://games/duckov/data/nav/world"
const COVER_DIR := "res://games/duckov/data/nav/world/cover"
const MANIFEST := "res://games/duckov/data/nav/world/nav_manifest.json"
const FORKLAND_NAV_DIR := "res://games/duckov/data/nav/forkland"
const REPORT_DIR := "res://tools/_out/nav"

const SIZES: Array[String] = ["duck", "large", "boss"]
## 鸭子 = 玩家同款胶囊（0.4 × 1.5，台阶 0.7 → 取 cell_height 的整数倍 0.75）。
## 半径向上取到 cell 的整数倍，否则 Recast 也会向上取整，写成整数倍免得读数和实际不一致。
const AGENTS := {
	"duck": {"radius": 0.4, "height": 1.5, "climb": 0.75, "slope": 50.0, "cell": 0.4, "label": "鸭子"},
	"large": {"radius": 1.0, "height": 2.25, "climb": 0.75, "slope": 45.0, "cell": 0.5, "label": "大型单位"},
	"boss": {"radius": 1.5, "height": 3.0, "climb": 0.75, "slope": 40.0, "cell": 0.5, "label": "Boss"},
}


static func agent(size: String) -> Dictionary:
	return AGENTS.get(size, AGENTS["duck"]) as Dictionary


static func cell_size(size: String) -> float:
	return float(agent(size)["cell"])


## 按碰撞半径挑尺寸：能用小的就用小的（大网格只会更保守）
static func size_for_radius(r: float) -> String:
	for s in SIZES:
		if r <= float((AGENTS[s] as Dictionary)["radius"]) + 0.001:
			return s
	return "boss"


static func chunk_of(p: Vector3) -> Vector2i:
	var origin := _origin()
	return Vector2i(int(floor((p.x - origin.x) / CHUNK)), int(floor((p.z - origin.y) / CHUNK)))


static func valid(c: Vector2i) -> bool:
	var count := _counts()
	return c.x >= 0 and c.y >= 0 and c.x < count.x and c.y < count.y


static func chunk_rect(c: Vector2i) -> Rect2:
	return Rect2(_origin() + Vector2(c) * CHUNK, Vector2(CHUNK, CHUNK))


static func all_chunks() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var count := _counts()
	for cz in count.y:
		for cx in count.x:
			out.append(Vector2i(cx, cz))
	return out


static func navmesh_path(size: String, c: Vector2i) -> String:
	return "%s/%s/nav_%s_%d_%d.res" % [FORKLAND_NAV_DIR if _forkland() else OUT_DIR, size, size, c.x, c.y]


static func cover_path(c: Vector2i) -> String:
	var dir := FORKLAND_NAV_DIR + "/cover" if _forkland() else COVER_DIR
	return "%s/cover_%d_%d.json" % [dir, c.x, c.y]


## 一块一尺寸的烘焙参数。边界 = 块矩形外扩 BORDER，border_size = BORDER → 产物恰好贴块边
static func make_navmesh(size: String, c: Vector2i) -> NavigationMesh:
	var a := agent(size)
	var nm := NavigationMesh.new()
	nm.cell_size = float(a["cell"])
	nm.cell_height = CELL_HEIGHT
	nm.agent_radius = float(a["radius"])
	nm.agent_height = float(a["height"])
	nm.agent_max_climb = float(a["climb"])
	nm.agent_max_slope = float(a["slope"])
	# 贴块烘焙要求 edge_max_error ≤ 1（Godot 文档），否则块边会被简化掉而对不上
	nm.edge_max_error = 1.0
	nm.edge_max_length = 12.0
	nm.region_min_size = 4.0
	nm.region_merge_size = 20.0
	nm.vertices_per_polygon = 6.0
	nm.detail_sample_distance = 6.0
	nm.detail_sample_max_error = 1.0
	nm.filter_low_hanging_obstacles = true
	nm.filter_ledge_spans = true
	nm.filter_walkable_low_height_spans = true
	nm.border_size = BORDER
	var r := chunk_rect(c).grow(BORDER)
	nm.filter_baking_aabb = AABB(Vector3(r.position.x, Y_MIN, r.position.y),
		Vector3(r.size.x, Y_MAX - Y_MIN, r.size.y))
	return nm


## 由块号算出"该块取几何的范围"（块矩形 + BORDER + GEOM_MARGIN）
static func geom_rect(c: Vector2i) -> Rect2:
	return chunk_rect(c).grow(BORDER + GEOM_MARGIN)


## 读清单。没烘过返回空字典，调用方据此走"无导航"退化路径
static func load_manifest() -> Dictionary:
	if _forkland():
		var path := FORKLAND_NAV_DIR + "/manifest.tres"
		if ResourceLoader.exists(path):
			var manifest := load(path) as JSON
			return manifest.data if manifest != null else {}
		return {}
	if not FileAccess.file_exists(MANIFEST):
		return {}
	var f := FileAccess.open(MANIFEST, FileAccess.READ)
	if f == null:
		return {}
	var v: Variant = JSON.parse_string(f.get_as_text())
	return v as Dictionary if v is Dictionary else {}


static func _forkland() -> bool:
	return str(ProjectSettings.get_setting("map0/level_id", "world")) == "forkland"


static func _origin() -> Vector2:
	return Vector2(-1024, -1024) if _forkland() else ORIGIN


static func _counts() -> Vector2i:
	return Vector2i(16, 16) if _forkland() else Vector2i(NX, NZ)
