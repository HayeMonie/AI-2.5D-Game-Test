extends RefCounted
const LevelConfig := preload("res://games/duckov/scripts/level/level_config.gd")
const SCRIPT_PATH := "res://games/duckov/scripts/level/level_registry.gd"
## MAP.0 / M-01 —— 关卡配置注册表：id → LevelConfig 的唯一入口。
##
## 之前"换一张图"要改 60 处 .gd 里的 level34 常量；现在所有工具只问这里要
## 配置。约定：
##   配置目录   res://games/duckov/data/levels/
##   配置文件   <id>.tres            （一份 LevelConfig 资源）
##   当前关卡   ProjectSettings "map0/level_id"，缺省 "world"
##
## 与拼图世界的关系：world_tiles.gd 仍然是拼接世界的事实源，本注册表**只读**
## 它（from_world_tiles），不写它。这样"单图量产"与"多图拼接"共用一套
## LevelConfig，而不是各有一份会漂移的图列表。

const CONFIG_DIR := "res://games/duckov/data/levels"
const WORLD_TILES_SCRIPT := "res://games/duckov/scripts/world_tiles.gd"
## 当前关卡 id 存在 ProjectSettings 里，运行时可改、不进版本冲突
const SETTING_LEVEL_ID := "map0/level_id"
const DEFAULT_LEVEL_ID := "world"


# ---------- 路径 / 存在性 ----------

static func config_path(id: String) -> String:
	return "%s/%s.tres" % [CONFIG_DIR, id]


static func exists(id: String) -> bool:
	return ResourceLoader.exists(config_path(id)) or FileAccess.file_exists(config_path(id) + ".remap")


static func ensure_dir() -> String:
	var abs := ProjectSettings.globalize_path(CONFIG_DIR)
	DirAccess.make_dir_recursive_absolute(abs)
	return abs


# ---------- 读写 ----------

## 读一份配置并 resolve（填默认路径 / 默认 tile）。不存在返回 null。
static func load_config(id: String) -> LevelConfig:
	var p := config_path(id)
	if not exists(id):
		push_warning("[level_registry] 配置不存在：%s" % p)
		return null
	var r := load(p)
	if r == null:
		var remap := ConfigFile.new()
		if remap.load(p + ".remap") == OK:
			var target := str(remap.get_value("remap", "path", ""))
			if target != "":
				r = load(target)
	if r is LevelConfig:
		return (r as LevelConfig).resolve()
	push_warning("[level_registry] 不是 LevelConfig：%s" % p)
	return null


## 写盘。id 为空 / 校验不过都不写，返回错误串；成功返回 ""
static func save(cfg: LevelConfig) -> String:
	if cfg == null:
		return "配置为 null"
	cfg.resolve()
	var errs := cfg.validate()
	if not errs.is_empty():
		return "配置校验不过：" + "; ".join(errs)
	ensure_dir()
	var e := ResourceSaver.save(cfg, config_path(cfg.id))
	if e != OK:
		return "写盘失败(err=%d)：%s" % [e, config_path(cfg.id)]
	return ""


## 列出所有已登记的配置（按 id 排序）
static func all() -> Array[LevelConfig]:
	var out: Array[LevelConfig] = []
	var da := DirAccess.open(CONFIG_DIR)
	if da == null:
		return out
	da.list_dir_begin()
	var n := da.get_next()
	while n != "":
		if (n as String).ends_with(".tres") and not (n as String).begins_with("."):
			var r := load("%s/%s" % [CONFIG_DIR, n])
			if r is LevelConfig:
				out.append((r as LevelConfig).resolve())
		n = da.get_next()
	da.list_dir_end()
	out.sort_custom(func(a, b): return (a as LevelConfig).id < (b as LevelConfig).id)
	return out


static func ids() -> Array[String]:
	var out: Array[String] = []
	for c in all():
		out.append((c as LevelConfig).id)
	return out


# ---------- 构造 ----------

## 一张单图关卡的最小配置
static func single(id: String, scene: String, display_name := "") -> LevelConfig:
	var c := LevelConfig.new()
	c.id = id
	c.display_name = display_name if not display_name.is_empty() else id
	c.main_map = id
	c.source_scene = scene
	c.tiles = [LevelConfig.tile_defaults(id, scene)]
	return c.resolve()


## 从 world_tiles.gd 生成一份多图拼接世界的配置。
## 只读 WorldTiles，不动它 —— 拼图那边改平移量，这里重新生成一次即可。
## WorldTiles 当前不可用时（例如正在被改到一半）返回 null。
static func from_world_tiles(id: String = "world", display_name := "拼接世界") -> LevelConfig:
	var wt: Script = load(WORLD_TILES_SCRIPT)
	if wt == null:
		push_warning("[level_registry] world_tiles.gd 加载失败")
		return null
	var c := LevelConfig.new()
	c.id = id
	c.display_name = display_name
	c.main_map = id
	c.notes = "由 world_tiles.gd 生成：改拼接请动 world_tiles.gd 后重新生成"
	var n: int = wt.count()
	if n <= 0:
		push_warning("[level_registry] world_tiles 为空")
		return null
	var tiles: Array = []
	var first_scene := ""
	for i in n:
		var t: Dictionary = wt.tile(i) as Dictionary
		var raw_cull: Variant = t.get("cull", null)
		var cull := Rect2()
		if raw_cull != null:
			cull = raw_cull as Rect2
		tiles.append(LevelConfig.tile_defaults(
			t.get("name", "tile%d" % i) as String,
			t.get("scene", "") as String,
			t.get("offset", Vector2.ZERO) as Vector2,
			t.get("rect", Rect2()) as Rect2,
			cull))
		if first_scene.is_empty():
			first_scene = t.get("scene", "") as String
	c.tiles = tiles
	# 源场景沿用首张 tile，方便只看 source_scene 的旧工具不出错
	c.source_scene = first_scene
	c.world_rect = c.tiles_world_rect()
	# 拼接世界的产物不落 scenes/levels/，沿用既有 world_* 路径
	c.legacy_paths = true
	c.render_out = "res://games/duckov/scenes/world_render.scn"
	c.collision_out = "res://games/duckov/scenes/world_collision.scn"
	return c.resolve()


# ---------- 当前关卡 ----------

## 运行时"当前是那张图"。工具与游戏都读它，不再各写各的 const。
static func current_id() -> String:
	if ProjectSettings.has_setting(SETTING_LEVEL_ID):
		var v := ProjectSettings.get_setting(SETTING_LEVEL_ID, DEFAULT_LEVEL_ID) as String
		if not v.is_empty():
			return v
	return DEFAULT_LEVEL_ID


static func current() -> LevelConfig:
	return load_config(current_id())


static func set_current(id: String) -> void:
	ProjectSettings.set_setting(SETTING_LEVEL_ID, id)


# ---------- 校验 ----------

## 全库体检：返回 [{id, config_errors, artifacts}]
static func validate_all() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c in all():
		out.append({
			"id": (c as LevelConfig).id,
			"config_errors": (c as LevelConfig).validate(),
			"artifacts": (c as LevelConfig).artifacts(),
		})
	return out


## 简短登记表，写报告 / 打印用
static func table() -> String:
	var lines: Array[String] = []
	for c in all():
		var cfg := c as LevelConfig
		var art: Dictionary = cfg.artifacts()
		lines.append("%-12s tiles=%d source=%s render=%s collision=%s" % [
			cfg.id, cfg.tile_count(),
			"Y" if art["source"] else "-",
			"Y" if art["render"] else "-",
			"Y" if art["collision"] else "-",
		])
	return "\n".join(lines)
