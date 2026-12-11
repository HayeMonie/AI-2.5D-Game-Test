extends SceneTree
## MAP.0 / M-01 —— 生成 `data/levels/*.tres`（关卡配置）。
##
## 之前"换一张图"要改散在 60 处 .gd 里的 level34 常量；现在每张图一份配置，
## 烘焙 / 地形 / 俯视图 / 审计都从 LevelRegistry 读它。本脚本负责把这些配置
## 落盘。
##
## 验收口径是 M-01 的"换 id 即可跑通另一张图"，所以脚本本身**不认识任何关卡
## id**：该生成谁、每个字段取什么，全部问事实源：
##   图清单      docs/ref/levels/levels.json 有条目 且 art/level/unity_<id>.tscn 在
##               今天命中两张真图（level10 / level34）；合成夹具（m0e2e / m0synth*）
##               不在真相源里，不会被自动发现，也不会被本脚本碰。
##   中文名/归属/尺寸  levels.json（display_name_zh + key / belongs_to_main / map_size）
##   世界矩形    先 data/levels/<id>_map.tres，没有再取 world_tiles.gd 同名 tile 的局部 rect
##   出生点      同一份 map.tres 的 spawn；Y 再向碰撞产物问一次
##
## 唯一的历史包袱是 level34（见 LEGACY 注释）：它早于规范，产物路径与矩形都得
## 钉住。新图不需要往 LEGACY 里加任何东西。
##
## 幂等：盘上那份配置的值跟派生结果一致时**不重写**。三条理由——
##   1. 真图配置是别人也可能在手改的共享产物，没变化就别动它的字节；
##   2. 序列化会带上一轮 schema 演进的噪声（新加的 spec 子资源），值没变就不该刷；
##   3. 于是"跑一遍生成器 → git diff 为空"本身成了 M-01 的回归判据。
##
## `--check` 只体检不落盘：派生结果跟盘上不一致时报 FAIL 并退出 1，一个字节都
## 不写。CI（map0_gen）走这条 —— 门禁不该在别人的工作区里改文件。
##
## world_tiles.gd 是别人的地盘（拼图世界的事实源），这里只读不写；它正在被改
## 时本脚本会跳过"取自 world_tiles"的字段而不是崩掉。
##
## 用法: godot --headless --path . --script res://games/duckov/tools/gen_level_configs.gd
##       ... gen_level_configs.gd -- --check   # 只体检，不写盘

const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")
const LevelConfig := preload("res://games/duckov/scripts/level/level_config.gd")

const WORLD_TILES_PATH := "res://games/duckov/scripts/world_tiles.gd"
## 原作侧关卡清单：id 与元数据的唯一事实源
const LEVELS_JSON := "res://docs/ref/levels/levels.json"
const SCENE_FMT := "res://games/duckov/art/level/unity_%s.tscn"
const MAP_TRES_FMT := "res://games/duckov/data/levels/%s_map.tres"
const COLLISION_FMT := "res://games/duckov/scenes/levels/%s/%s_collision.scn"

## 历史遗留钉子（只有 level34 一条）。
##
## level34 的产物早于 M-01 的产物命名规范：俯视图资源叫 data/level_map.tres 而
## 不叫 <id>_map.tres，碰撞产物在 scenes/ 根目录。更要紧的是那份 level_map.tres
## 现在已经被拼接世界复用（world_rect 是世界矩形），再照它取值会把 level34 的
## 矩形撑成整张世界 —— 所以这里把 M-01 之前的实测值钉住，只从 map.tres 取出生点。
## 新图一律走规范路径，不用往这里加东西。
const LEGACY := {
	"level34": {
		"map_tres": "res://games/duckov/data/level_map.tres",
		"collision": "res://games/duckov/scenes/level34_collision.scn",
		# levels.json 里 level34 的 display_name_zh 是空的，"沙漠"是既有文案
		"display_name": "沙漠 Level_Desert",
		"world_rect": Rect2(60.0, -720.0, 680.0, 900.0),
	},
}

var _ok := 0
var _skip := 0
var _fail := 0
## --check：只报告漂移，不落盘
var _check := false
## level_file -> levels.json 条目
var _ref: Dictionary = {}


func _initialize() -> void:
	_check = OS.get_cmdline_user_args().has("--check")
	_load_ref()
	var ids := _discover()
	print("[gen-level-configs] 真相源条目=%d 有源场景=%d [%s]" % [
		_ref.size(), ids.size(), ", ".join(ids)])
	for id in ids:
		_gen_standalone(id as String)
	_gen_world()
	if _check:
		print("[gen-level-configs] 体检：自动发现=%d 待改=%d 未变=%d 失败=%d" % [
			ids.size(), _ok, _skip, _fail])
	else:
		print("[gen-level-configs] 自动发现=%d 生成=%d 未变=%d 失败=%d" % [
			ids.size(), _ok, _skip, _fail])
	print(LevelRegistry.table())
	quit(1 if _fail > 0 else 0)


## 该生成哪些图：真相源里有条目、且源场景真的导出来了
func _discover() -> Array[String]:
	var out: Array[String] = []
	for lf in _ref.keys():
		var id := lf as String
		if FileAccess.file_exists(SCENE_FMT % id):
			out.append(id)
	out.sort()
	return out


func _load_ref() -> void:
	if not FileAccess.file_exists(LEVELS_JSON):
		push_warning("[gen-level-configs] 缺真相源：%s" % LEVELS_JSON)
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(LEVELS_JSON))
	if not (parsed is Dictionary):
		push_warning("[gen-level-configs] 真相源解析失败：%s" % LEVELS_JSON)
		return
	for e in ((parsed as Dictionary).get("levels", []) as Array):
		var d := e as Dictionary
		var lf := (d.get("level_file", "") as String).strip_edges()
		if lf.is_empty():
			continue
		if d.has("exists") and not (d.get("exists", true) as bool):
			continue
		_ref[lf] = d


func _gen_standalone(id: String) -> void:
	var meta: Dictionary = _ref.get(id, {}) as Dictionary
	var legacy: Dictionary = LEGACY.get(id, {}) as Dictionary
	var cfg: LevelConfig = LevelConfig.new()
	cfg.id = id
	var dn := legacy.get("display_name", "") as String
	cfg.display_name = dn if not dn.is_empty() else _display_name(meta)
	cfg.main_map = _main_map(meta, id)
	cfg.map_size = _map_size(meta)
	cfg.source_scene = SCENE_FMT % id

	var rect := Rect2()
	var spawn := Vector3.ZERO
	var src := ""
	var spawn_src := ""
	# 俯视图资源：规范路径优先，level34 走历史路径
	var lm_path := legacy.get("map_tres", "") as String
	if lm_path.is_empty():
		lm_path = MAP_TRES_FMT % id
	var lm: Resource = load(lm_path) if FileAccess.file_exists(lm_path) else null
	if lm != null:
		var s2 := lm.get("spawn") as Vector2
		spawn = Vector3(s2.x, 0.0, s2.y)
		src = lm_path.get_file()
		spawn_src = src
		if legacy.has("world_rect"):
			# level_map.tres 已经归拼接世界，矩形只能用 M-01 之前钉住的历史值
			rect = legacy.get("world_rect", Rect2()) as Rect2
			print("[gen-level-configs] 钉子 %s：world_rect=%s 取自历史值（%s 现属拼接世界）" % [
				id, rect, src])
		else:
			rect = lm.get("world_rect") as Rect2
	if rect == Rect2():
		var tr := _tile_local_rect(cfg.source_scene)
		if tr != Rect2():
			rect = tr
			src = "world_tiles.gd" if src.is_empty() else src + "+world_tiles.gd"
	cfg.world_rect = rect
	# 出生点是 (x,y,z) 三元组：xz 没有事实源时只补一个 y，等于造了个"看起来有
	# 出生点"的假值（x=z=0 不是任何图的真实落点）。所以 y 只在 xz 有源时才问。
	if not spawn_src.is_empty():
		spawn.y = _spawn_y(id, legacy, spawn)
		if spawn.y != 0.0:
			spawn_src += "+碰撞产物"
	cfg.spawn = spawn
	if not (legacy.get("map_tres", "") as String).is_empty():
		cfg.map_tres = legacy.get("map_tres", "") as String
	cfg.notes = "world_rect 来自 %s；spawn 来自 %s；未烘焙（baked=false）" % [
		src if not src.is_empty() else "（无事实源，待补）",
		spawn_src if not spawn_src.is_empty() else "（无事实源，待烘焙探测）",
	]
	cfg.baked = false
	_save(cfg)


func _gen_world() -> void:
	var cfg: LevelConfig = LevelRegistry.from_world_tiles("world")
	if cfg == null:
		print("[gen-level-configs] 跳过 world：world_tiles.gd 不可用")
		return
	cfg.map_size = Vector2(2440.0, 1200.0)
	_save(cfg)


func _save(cfg: LevelConfig) -> void:
	if _same_as_disk(cfg):
		_skip += 1
		print("[gen-level-configs] 未变 %s（值与盘上一致，不重写）" % cfg.id)
		return
	if _check:
		_fail += 1
		print("[gen-level-configs] FAIL %s：配置已与事实源脱节（--check 不写盘）" % cfg.id)
		print("[gen-level-configs]   %s" % _drift_desc(cfg))
		return
	var err := LevelRegistry.save(cfg)
	if not err.is_empty():
		_fail += 1
		print("[gen-level-configs] FAIL %s：%s" % [cfg.id, err])
		return
	_ok += 1
	print("[gen-level-configs] ok %s tiles=%d rect=%s spawn=%s -> %s" % [
		cfg.id, cfg.tile_count(), cfg.effective_world_rect(), cfg.spawn,
		LevelRegistry.config_path(cfg.id)])


## 体检模式下把"哪里脱节"说清楚，省得 CI 红了还得人肉二分
func _drift_desc(cfg: LevelConfig) -> String:
	var p := LevelRegistry.config_path(cfg.id)
	if not FileAccess.file_exists(p):
		return "盘上还没有 %s（跑一次生成器即可）" % p
	var old: Resource = load(p)
	if not (old is LevelConfig):
		return "盘上 %s 不是 LevelConfig" % p
	var a := (old as LevelConfig).resolve()
	var b := cfg.resolve()
	var parts: Array[String] = []
	if a.display_name != b.display_name:
		parts.append("display_name 盘上=%s 派生=%s" % [a.display_name, b.display_name])
	if a.main_map != b.main_map:
		parts.append("main_map 盘上=%s 派生=%s" % [a.main_map, b.main_map])
	if not _v2_eq(a.map_size, b.map_size):
		parts.append("map_size 盘上=%s 派生=%s" % [a.map_size, b.map_size])
	if not _r2_eq(a.world_rect, b.world_rect):
		parts.append("world_rect 盘上=%s 派生=%s" % [a.world_rect, b.world_rect])
	if not _v3_eq(a.spawn, b.spawn):
		parts.append("spawn 盘上=%s 派生=%s" % [a.spawn, b.spawn])
	if a.source_scene != b.source_scene:
		parts.append("source_scene 盘上=%s 派生=%s" % [a.source_scene, b.source_scene])
	if a.map_tres != b.map_tres:
		parts.append("map_tres 盘上=%s 派生=%s" % [a.map_tres, b.map_tres])
	if a.tile_count() != b.tile_count():
		parts.append("tiles 盘上=%d 派生=%d" % [a.tile_count(), b.tile_count()])
	else:
		for i in b.tile_count():
			var ta: Dictionary = a.tile(i) as Dictionary
			var tb: Dictionary = b.tile(i) as Dictionary
			if ta != tb:
				parts.append("tile[%d] 盘上=%s 派生=%s" % [i, ta, tb])
				break
	return " | ".join(parts) if not parts.is_empty() else "字段都一致，但二进制/序列化层面有差异"


## 派生结果跟盘上那份比：值一样就不重写（见文件头"幂等"三条理由）
func _same_as_disk(cfg: LevelConfig) -> bool:
	var p := LevelRegistry.config_path(cfg.id)
	if not FileAccess.file_exists(p):
		return false
	var old: Resource = load(p)
	if not (old is LevelConfig):
		return false
	var a := (old as LevelConfig).resolve()
	var b := cfg.resolve()
	if a.id != b.id or a.display_name != b.display_name or a.main_map != b.main_map:
		return false
	if not _v2_eq(a.map_size, b.map_size) or not _r2_eq(a.world_rect, b.world_rect):
		return false
	if not _v3_eq(a.spawn, b.spawn):
		return false
	if a.source_scene != b.source_scene or a.map_tres != b.map_tres:
		return false
	if a.notes != b.notes or a.baked != b.baked or a.legacy_paths != b.legacy_paths:
		return false
	if a.tile_count() != b.tile_count():
		return false
	for i in b.tile_count():
		var ta: Dictionary = a.tile(i) as Dictionary
		var tb: Dictionary = b.tile(i) as Dictionary
		if (ta.get("name", "") as String) != (tb.get("name", "") as String):
			return false
		if (ta.get("scene", "") as String) != (tb.get("scene", "") as String):
			return false
		if not _v2_eq(ta.get("offset", Vector2.ZERO) as Vector2,
				tb.get("offset", Vector2.ZERO) as Vector2):
			return false
		if not _r2_eq(ta.get("rect", Rect2()) as Rect2, tb.get("rect", Rect2()) as Rect2):
			return false
		if not _r2_eq(ta.get("cull", Rect2()) as Rect2, tb.get("cull", Rect2()) as Rect2):
			return false
	return true


func _v2_eq(a: Vector2, b: Vector2) -> bool:
	return is_equal_approx(a.x, b.x) and is_equal_approx(a.y, b.y)


func _v3_eq(a: Vector3, b: Vector3) -> bool:
	return is_equal_approx(a.x, b.x) and is_equal_approx(a.y, b.y) and is_equal_approx(a.z, b.z)


func _r2_eq(a: Rect2, b: Rect2) -> bool:
	return _v2_eq(a.position, b.position) and _v2_eq(a.size, b.size)


func _display_name(meta: Dictionary) -> String:
	var zh := (meta.get("display_name_zh", "") as String).strip_edges()
	var key := (meta.get("display_name_key", "") as String).strip_edges()
	if zh.is_empty():
		return key
	if key.is_empty():
		return zh
	return "%s %s" % [zh, key]


## 归属主图：子场景填主图 id（level33 / level11 ...），没有就填自己
func _main_map(meta: Dictionary, id: String) -> String:
	var bm: Variant = meta.get("belongs_to_main", null)
	if bm is Dictionary:
		var bi := int((bm as Dictionary).get("build_index", -1))
		if bi >= 0:
			return "level%d" % bi
	return id


func _map_size(meta: Dictionary) -> Vector2:
	var ms: Variant = meta.get("map_size", null)
	if ms is Dictionary:
		return Vector2(float((ms as Dictionary).get("x", 0.0)),
			float((ms as Dictionary).get("z", 0.0)))
	return Vector2.ZERO


## world_tiles.gd 里该源场景对应的局部烘焙矩形
func _tile_local_rect(scene: String) -> Rect2:
	var wt: Script = load(WORLD_TILES_PATH)
	if wt == null:
		return Rect2()
	for i in wt.count():
		var t: Dictionary = wt.tile(i) as Dictionary
		if (t.get("scene", "") as String) == scene:
			return t.get("rect", Rect2()) as Rect2
	return Rect2()


## 碰撞产物里的出生点高度（不实例化整个场景：只读 SceneState 的属性）
func _spawn_y(id: String, legacy: Dictionary, xz: Vector3) -> float:
	var path := legacy.get("collision", "") as String
	if path.is_empty() or not FileAccess.file_exists(path):
		path = COLLISION_FMT % [id, id]
	if not FileAccess.file_exists(path):
		return xz.y
	var ps := load(path)
	if not (ps is PackedScene):
		return xz.y
	var st := (ps as PackedScene).get_state()
	for i in st.get_node_count():
		for p in st.get_node_property_count(i):
			if st.get_node_property_name(i, p) == "spawn_position":
				var v: Variant = st.get_node_property_value(i, p)
				if v is Vector3:
					return (v as Vector3).y
	return xz.y
