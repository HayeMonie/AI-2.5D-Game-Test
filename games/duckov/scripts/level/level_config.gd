extends Resource
# 不用 class_name：本目录是新增的，.godot/global_script_class_cache.cfg 不入库，
# 换台机器/换 clone 缓存里就没有 Level*，class_name 会报“找不到类型”。
# 所以统一 preload；自身类型用 load(SCRIPT_PATH) 在运行时取（编译期自引用同样解析不了）。
const LevelMeshRules := preload("res://games/duckov/scripts/level/level_mesh_rules.gd")
const LevelCollisionSpec := preload("res://games/duckov/scripts/level/level_collision_spec.gd")
const LevelDoorSpec := preload("res://games/duckov/scripts/level/level_door_spec.gd")
const LevelSpawnSpec := preload("res://games/duckov/scripts/level/level_spawn_spec.gd")
const LevelAuditSpec := preload("res://games/duckov/scripts/level/level_audit_spec.gd")
const LevelTerrainSpec := preload("res://games/duckov/scripts/level/level_terrain_spec.gd")
const LevelMarkerSpec := preload("res://games/duckov/scripts/level/level_marker_spec.gd")
## M-13：材质库规范（Unity→Godot 材质参数对照的产物形状与审计阈值）
const LevelMaterialSpec := preload("res://games/duckov/scripts/level/level_material_spec.gd")
## 世界地形高度场：M-06（bake_terrain 参数化）落地前，单图没有自己的高度场，
## 但地面是运行时 terrain.tscn 铺的（世界坐标），所以审计要按世界平移量去查它。
const WORLD_TILES := preload("res://games/duckov/scripts/world_tiles.gd")
const WORLD_TERRAIN_HEIGHT := "res://games/duckov/data/terrain_height_world.res"
const SCRIPT_PATH := "res://games/duckov/scripts/level/level_config.gd"
## MAP.0 / M-01 —— 关卡配置：一张图一份，烘焙 / 地形 / 俯视图 / 审计全读它。
##
## 之前链路是"只服务 level34"：`unity_level34.tscn` / `level34_render.scn` /
## `level_material_lib.gd` 里的 `level34_materials.tres` 散在各处当 const 写死，
## 60 多处 .gd 各写各的。现在统一到这份资源：换 id 就换一整条链路。
##
## 产物命名规范（详见 docs/03_规范标准/MAP0_关卡量产规范.md）：
##   源场景   res://games/duckov/art/level/unity_<id>.tscn
##   渲染层   res://games/duckov/scenes/levels/<id>/<id>_render.scn
##   碰撞层   res://games/duckov/scenes/levels/<id>/<id>_collision.scn
##   材质库   res://games/duckov/art/level/materials/<id>_materials.tres
##   报告     res://tools/_out/level/<id>/<name>.csv
##
## level34 是唯一的历史遗留：它的产物早在规范之前就落在 scenes/ 根目录、
## 材质库也叫 level34_materials.tres。为避免动到线上场景，level34.tres 里
## 把这些路径显式钉住（legacy_paths=true），新图一律走规范路径。

## 关卡 id，同时是产物前缀。只能是小写字母 / 数字 / 下划线
@export var id := ""
@export var display_name := ""
## 归属主图（level3 / level11 / level33 ...），子场景填主图 id，主图填自己
@export var main_map := ""
## 原作地图尺寸（米），来自 docs/ref/levels/levels.md 的 MiniMapSettings
@export var map_size := Vector2.ZERO
## 关卡实际内容的世界矩形（x0, z0, w, h），俯视图与可达性审计用
@export var world_rect := Rect2()
## 出生点（世界坐标）
@export var spawn := Vector3.ZERO
## 源场景（Unity 导出物）
@export var source_scene := ""
@export var render_out := ""
@export var collision_out := ""
@export var material_lib := ""
@export var map_png := ""
@export var map_tres := ""
@export var terrain_height_out := ""
@export var terrain_mesh_out := ""
@export var terrain_mask_out := ""
## M-10 标记清单（可破坏墙 / 钥匙门 / 凭证门）落盘位置
@export var markers_out := ""
## 烘焙 / 审计报告目录
@export var reports_dir := ""
## 路径是不是历史遗留布局（level34 专用，跳过规范校验）
@export var legacy_paths := false
## 已经烘过（审计 / 测试据此跳过未烘焙的图）
@export var baked := false
@export var notes := ""
## 拼图 tile 列表：每张源图一份，字段见 tile_defaults()。
## 单图关卡只有一项（等于 source_scene + 零偏移）；多图拼接世界有多项。
## 烘焙 / 地形 / 俯视图全部按它展开，不再各自维护一份图列表。
## 用非类型化 Array：Godot 4 的导出不支持 Array[Dictionary]，而 Dictionary
## 本身是 Variant，存 .tres 没问题。
@export var tiles: Array = []

## S-59：每图天气 profile（bright / default / dim）。照原作 time_of_day_entries
## 每张图一套 entries 的形态：换图只切本图的表现基线，改一张图不污染全图。
## WeatherView 读它调 SUN_ENERGY / 环境光的乘区；没写的图走 default。
@export var weather_profile := "default"

@export var mesh_rules: LevelMeshRules = null
@export var collision_spec: LevelCollisionSpec = null
@export var door_spec: LevelDoorSpec = null
@export var spawn_spec: LevelSpawnSpec = null
@export var audit_spec: LevelAuditSpec = null
@export var terrain_spec: LevelTerrainSpec = null
@export var marker_spec: LevelMarkerSpec = null
@export var material_spec: LevelMaterialSpec = null

var _resolved := false


# ---------- 路径 ----------

func resolve() -> Resource:
	if _resolved:
		return self
	_resolved = true
	if source_scene.is_empty():
		source_scene = "res://games/duckov/art/level/unity_%s.tscn" % id
	if render_out.is_empty():
		render_out = "res://games/duckov/scenes/levels/%s/%s_render.scn" % [id, id]
	if collision_out.is_empty():
		collision_out = "res://games/duckov/scenes/levels/%s/%s_collision.scn" % [id, id]
	if material_lib.is_empty():
		material_lib = "res://games/duckov/art/level/materials/%s_materials.tres" % id
	if map_png.is_empty():
		map_png = "res://games/duckov/art/level/map_%s.png" % id
	if map_tres.is_empty():
		map_tres = "res://games/duckov/data/levels/%s_map.tres" % id
	if terrain_height_out.is_empty():
		terrain_height_out = "res://games/duckov/data/levels/%s_terrain_height.res" % id
	if terrain_mesh_out.is_empty():
		terrain_mesh_out = "res://games/duckov/art/level/%s_terrain_mesh.res" % id
	if terrain_mask_out.is_empty():
		terrain_mask_out = "res://games/duckov/art/level/%s_terrain_mask.res" % id
	if markers_out.is_empty():
		markers_out = "res://games/duckov/data/levels/%s_markers.tres" % id
	if reports_dir.is_empty():
		reports_dir = "res://tools/_out/level/%s" % id
	if mesh_rules == null:
		mesh_rules = LevelMeshRules.defaults()
	if collision_spec == null:
		collision_spec = LevelCollisionSpec.defaults()
	if door_spec == null:
		door_spec = LevelDoorSpec.defaults()
	if spawn_spec == null:
		spawn_spec = LevelSpawnSpec.defaults()
	if audit_spec == null:
		audit_spec = LevelAuditSpec.defaults()
	if terrain_spec == null:
		terrain_spec = LevelTerrainSpec.defaults()
	if marker_spec == null:
		marker_spec = LevelMarkerSpec.defaults()
	if material_spec == null:
		material_spec = LevelMaterialSpec.defaults()
	if tiles.is_empty() and not source_scene.is_empty():
		# 单图关卡：把自己补成唯一一张 tile，下游只写一遍遍历逻辑
		tiles = [tile_defaults(id, source_scene)]
	return self


# ---------- 拼图 tile ----------

## 一张 tile 的字段。offset 是 XZ 平移（米），rect 是这张图在**自身局部
## 坐标**里的烘焙矩形，cull 是可选的实例剔除框（也是局部坐标）。
## 与 world_tiles.gd 的 TILES 字段一一对应，语义不变。
static func tile_defaults(tile_id: String, scene: String,
		offset := Vector2.ZERO, rect := Rect2(), cull := Rect2()) -> Dictionary:
	return {
		"name": tile_id,
		"scene": scene,
		"offset": offset,
		"rect": rect,
		"cull": cull,
	}


func tile_count() -> int:
	return tiles.size()


func tile(i: int) -> Dictionary:
	return tiles[i] as Dictionary


func tile_name(i: int) -> String:
	return (tiles[i] as Dictionary).get("name", "") as String


func tile_scene(i: int) -> String:
	return (tiles[i] as Dictionary).get("scene", "") as String


## 世界平移量：各图地面同高，只有 XZ
func tile_offset(i: int) -> Vector3:
	var o: Vector2 = (tiles[i] as Dictionary).get("offset", Vector2.ZERO) as Vector2
	return Vector3(o.x, 0.0, o.y)


## 该图在世界坐标里的烘焙矩形（地形 / 俯视图用）
func tile_world_rect(i: int) -> Rect2:
	var t: Dictionary = tiles[i] as Dictionary
	var r: Rect2 = t.get("rect", Rect2()) as Rect2
	var o: Vector2 = t.get("offset", Vector2.ZERO) as Vector2
	r.position += o
	return r


## 局部剔除框（bake_level 用它丢弃框外的离群实例）。空 Rect2 = 不剔除
func tile_cull(i: int) -> Rect2:
	var v: Variant = (tiles[i] as Dictionary).get("cull", null)
	if v == null:
		return Rect2()
	return v as Rect2


## 所有 tile 的世界矩形并集，地形 / 俯视图的覆盖范围
func tiles_world_rect(margin := 0.0) -> Rect2:
	var r := Rect2()
	var first := true
	for i in tiles.size():
		var c := tile_world_rect(i)
		if first:
			r = c
			first = false
		else:
			r = r.merge(c)
	return r.grow(margin)


## 世界矩形没填时，用 tile 并集兜底（地形 / 俯视图都要它）
func effective_world_rect() -> Rect2:
	if world_rect != Rect2() and (world_rect.size.x > 0.0 or world_rect.size.y > 0.0):
		return world_rect
	if not tiles.is_empty():
		return tiles_world_rect()
	return world_rect


## 全部源场景（可能重复：共享的源图在多张 tile 里出现）
func source_scenes() -> Array[String]:
	var out: Array[String] = []
	for i in tiles.size():
		var s := tile_scene(i)
		if not s.is_empty() and not out.has(s):
			out.append(s)
	if out.is_empty() and not source_scene.is_empty():
		out.append(source_scene)
	return out


## 地面高度场资源：优先本图自己烘的，没有就退回世界地形（运行时真正铺地的那份）。
## 返回 null 表示"这张图目前没有任何地面模型"，依赖地面的门禁要如实说出来。
func terrain_height() -> Resource:
	if not terrain_height_out.is_empty() and FileAccess.file_exists(terrain_height_out):
		return load(terrain_height_out) as Resource
	if FileAccess.file_exists(WORLD_TERRAIN_HEIGHT):
		return load(WORLD_TERRAIN_HEIGHT) as Resource
	return null


## 本图局部坐标 → 地面高度场所在坐标系的 XZ 平移。
## 本图高度场天然对齐（0,0）；用世界地形时按 world_tiles.gd 里这张图的 offset 对齐。
func terrain_offset() -> Vector2:
	if not terrain_height_out.is_empty() and FileAccess.file_exists(terrain_height_out):
		return Vector2.ZERO
	for i in WORLD_TILES.count():
		var t := WORLD_TILES.tile(i) as Dictionary
		if (t.get("scene", "") as String) == source_scene:
			return t.get("offset", Vector2.ZERO) as Vector2
	return Vector2.ZERO


## 地面高度场覆盖到本图局部坐标里的矩形（没有地面模型就是空矩形）
func terrain_rect() -> Rect2:
	var th := terrain_height()
	if th == null:
		return Rect2()
	var r: Rect2 = (th.get("world_rect") as Rect2)
	if r == Rect2():
		return Rect2()
	var o := terrain_offset()
	return Rect2(r.position - o, r.size)


## M-06：单图地形烘焙的覆盖范围，单位是**本图局部坐标**（和源场景实例同一套
## 坐标系）。烘焙出来的高度场 world_rect 就写这个矩形，terrain_offset() 才会
## 是 (0,0)，审计才能直接拿它盖到实例上。
##
## 取值顺序：
##   1) world_tiles.gd 里同场景那张 tile 的 rect（拼图那边的事实源，几何多大
##      由它说了算，本资源不复制一份会漂移的数字）；
##   2) 自己填的 world_rect；
##   3) tile 矩形并集。
## 都没有就返回空矩形 —— 调用方要当成"这张图还没定范围"如实报出来，不要
## 悄悄用别的图的数据。
func terrain_bake_rect() -> Rect2:
	for i in WORLD_TILES.count():
		var t := WORLD_TILES.tile(i) as Dictionary
		if (t.get("scene", "") as String) == source_scene:
			var r: Rect2 = t.get("rect", Rect2()) as Rect2
			if r.size.x > 0.0 and r.size.y > 0.0:
				return r
			break
	var w := effective_world_rect()
	if w.size.x > 0.0 and w.size.y > 0.0:
		return w
	return Rect2()


func report_path(name: String) -> String:
	return "%s/%s" % [reports_dir, name]


## 门洞清单 / 无碰撞清单 / 开凿账 / 审计总表
func door_report() -> String:
	return report_path("doors.csv")


func nocollision_report() -> String:
	return report_path("nocollision.csv")


func carve_report() -> String:
	return report_path("carve.csv")


func audit_report() -> String:
	return report_path("audit.json")


## M-10 标记清单报告（统一字段表）
func markers_report() -> String:
	return report_path("markers.csv")


## M-10 人工标记输入（不存在就是全靠命名自动识别）
func markers_manual_path() -> String:
	return "res://games/duckov/data/levels/%s_markers_manual.json" % id


## M-14 块产物目录：整图碰撞层所在目录下的 chunks/
func chunk_dir() -> String:
	return "%s/chunks" % collision_out.get_base_dir()


## M-14 块清单资源（streamer 唯一该读的东西）
func chunk_lib_out() -> String:
	return "res://games/duckov/data/levels/%s_chunks.tres" % id


## M-14 单块碰撞层命名：`<id>_collision_<cx>_<cz>.scn`（cx/cz 可为负）
func chunk_scene(cx: int, cz: int) -> String:
	return "%s/%s_collision_%d_%d.scn" % [chunk_dir(), id, cx, cz]


func bake_manifest() -> String:
	return report_path("bake_manifest.json")


## 报告目录（res:// 转绝对路径），写盘前先建好
func ensure_report_dir() -> String:
	var abs := ProjectSettings.globalize_path(reports_dir)
	DirAccess.make_dir_recursive_absolute(abs)
	return abs


## 产物所在目录，烘焙前先建好
func ensure_output_dirs() -> void:
	_mkdir(render_out.get_base_dir())
	_mkdir(collision_out.get_base_dir())


func _mkdir(res_dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(res_dir))


# ---------- 校验 ----------

## 配置自身的问题（不碰文件系统之外的东西）。空数组 = 通过。
func validate() -> Array[String]:
	var errs: Array[String] = []
	if id.is_empty():
		errs.append("id 为空")
	else:
		var re := RegEx.create_from_string("^[a-z0-9_]+$")
		if re.search(id) == null:
			errs.append("id 含非法字符（只允许小写字母/数字/下划线）：%s" % id)
	if source_scene.is_empty():
		errs.append("source_scene 为空")
	if render_out.is_empty() or collision_out.is_empty():
		errs.append("产物路径为空")
	if not legacy_paths and not id.is_empty():
		if render_out != "res://games/duckov/scenes/levels/%s/%s_render.scn" % [id, id]:
			errs.append("render_out 不符合命名规范：%s" % render_out)
		if collision_out != "res://games/duckov/scenes/levels/%s/%s_collision.scn" % [id, id]:
			errs.append("collision_out 不符合命名规范：%s" % collision_out)
		if markers_out != "res://games/duckov/data/levels/%s_markers.tres" % id:
			errs.append("markers_out 不符合命名规范：%s" % markers_out)
	for pair in [["mesh_rules", mesh_rules], ["collision_spec", collision_spec],
			["door_spec", door_spec], ["spawn_spec", spawn_spec], ["audit_spec", audit_spec],
			["terrain_spec", terrain_spec], ["marker_spec", marker_spec],
			["material_spec", material_spec]]:
		if (pair as Array)[1] == null:
			errs.append("缺少 %s" % (pair as Array)[0] as String)
	for i in tiles.size():
		var t: Dictionary = tiles[i] as Dictionary
		var tname: String = t.get("name", "") as String
		if tname.is_empty():
			errs.append("tile#%d 缺 name" % i)
		var tscene: String = t.get("scene", "") as String
		if tscene.is_empty():
			errs.append("tile#%d(%s) 缺 scene" % [i, tname])
		elif not tscene.begins_with("res://"):
			errs.append("tile#%d(%s) scene 不是 res:// 路径：%s" % [i, tname, tscene])
	return errs


## 源场景 / 产物是否真的在盘上。返回 {source, render, collision}
func artifacts() -> Dictionary:
	return {
		"source": FileAccess.file_exists(source_scene),
		"render": FileAccess.file_exists(render_out),
		"collision": FileAccess.file_exists(collision_out),
		"material_lib": FileAccess.file_exists(material_lib),
	}


func summary() -> Dictionary:
	return {
		"id": id, "display_name": display_name, "main_map": main_map,
		"source_scene": source_scene, "render_out": render_out,
		"collision_out": collision_out, "material_lib": material_lib,
		"world_rect": world_rect, "spawn": spawn, "baked": baked,
		"legacy_paths": legacy_paths,
	}
