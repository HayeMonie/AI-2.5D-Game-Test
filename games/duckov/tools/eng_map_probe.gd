extends Node3D
## 单图性能探针：只加载一张关卡配置的渲染层 + 碰撞层，避免把整局玩法算进地图预算。
##
## godot --rendering-driver d3d12 --resolution 1920x1080 --path <repo> \
##   res://games/duckov/tools/eng_map_probe.tscn -- --level=level34 --out=res://tools/_out/eng/maps/level34.json

const REGISTRY := preload("res://games/duckov/scripts/level/level_registry.gd")

var _level := ""
var _out := ""
var _warmup := 30
var _samples := 60
var _cfg: Resource = null
var _render: Node3D = null
var _collision: Node3D = null
var _t0 := 0
var _load_ms := 0.0
var _frames := 0
var _gaps: Array[float] = []
var _dc: Array[int] = []
var _prims: Array[int] = []
var _objs: Array[int] = []
var _proc: Array[float] = []
var _phys: Array[float] = []
var _nav: Array[float] = []


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--level="):
			_level = a.substr(8)
		elif a.begins_with("--out="):
			_out = a.substr(6)
		elif a.begins_with("--warmup="):
			_warmup = int(a.substr(9))
		elif a.begins_with("--samples="):
			_samples = int(a.substr(10))
	if _level.is_empty():
		_level = "level34"
	_t0 = Time.get_ticks_usec()
	_cfg = REGISTRY.load_config(_level)
	if _cfg == null:
		push_error("[map-perf] 配置不存在：%s" % _level)
		get_tree().quit(1)
		return
	_setup_env()
	_render = _instantiate(_cfg.get("render_out") as String)
	if _render != null:
		_render.name = "LevelRender"
		add_child(_render)
	_collision = _instantiate(_cfg.get("collision_out") as String)
	if _collision != null:
		_collision.name = "LevelCollision"
		add_child(_collision)
	var camera := Camera3D.new()
	camera.name = "ProbeCamera"
	camera.fov = 70.0
	var spawn: Vector3 = _cfg.get("spawn") as Vector3
	add_child(camera)
	camera.look_at_from_position(spawn + Vector3(0.0, 34.0, 22.0), spawn, Vector3.UP)
	camera.current = true
	var eng := get_node_or_null("/root/EngRuntime")
	if eng != null:
		eng.get("quality").bind_world(self)
		eng.call("mark_load", "map_%s_loaded" % _level)
	_run()


func _setup_env() -> void:
	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.42, 0.51, 0.62)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.7, 0.74, 0.8)
	env.ambient_light_energy = 0.8
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true
	env.fog_density = 0.0025
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-55.0, -35.0, 0.0)
	sun.light_energy = 1.3
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 160.0
	add_child(sun)


func _instantiate(path: String) -> Node3D:
	if path.is_empty() or not ResourceLoader.exists(path):
		push_warning("[map-perf] 缺产物：%s" % path)
		return null
	var ps := load(path) as PackedScene
	return ps.instantiate() as Node3D if ps != null else null


func _run() -> void:
	for i in _warmup + _samples + 2:
		await get_tree().process_frame
		_frames += 1
		if _frames == 2:
			_load_ms = float(Time.get_ticks_usec() - _t0) / 1000.0
		if _frames > _warmup:
			_gaps.append(get_process_delta_time() * 1000.0)
			_dc.append(int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)))
			_prims.append(int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)))
			_objs.append(int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)))
			_proc.append(float(Performance.get_monitor(Performance.TIME_PROCESS)) * 1000.0)
			_phys.append(float(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)) * 1000.0)
			_nav.append(float(Performance.get_monitor(Performance.TIME_NAVIGATION_PROCESS)) * 1000.0)
	_report()


func _report() -> void:
	var avg_gap := _avg(_gaps)
	var m := {
		"schema": "eng.map_perf/1",
		"level": _level,
		"quality": _quality(),
		"driver": RenderingServer.get_video_adapter_name(),
		"resolution": "%dx%d" % [get_viewport().size.x, get_viewport().size.y],
		"load_ms": round(_load_ms * 100.0) / 100.0,
		"frames": _samples,
		"avg_frame_ms": round(avg_gap * 100.0) / 100.0,
		"max_frame_ms": round(_max(_gaps) * 100.0) / 100.0,
		"avg_fps": round(1000.0 / maxf(avg_gap, 0.001) * 10.0) / 10.0,
		"triangles": int(_avg(_prims) / 3.0),
		"draw_calls": _max_int(_dc),
		"objects": _max_int(_objs),
		"texture_mem_mb": _mb(Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED)),
		"buffer_mem_mb": _mb(Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED)),
		"static_mem_mb": _mb(Performance.get_monitor(Performance.MEMORY_STATIC)),
		"process_ms": round(_avg(_proc) * 100.0) / 100.0,
		"physics_ms": round(_avg(_phys) * 100.0) / 100.0,
		"navigation_ms": round(_avg(_nav) * 100.0) / 100.0,
	}
	if not _out.is_empty():
		DirAccess.make_dir_recursive_absolute(_out.get_base_dir())
		var f := FileAccess.open(_out, FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify(m, "\t"))
			f.close()
	print("[map-perf] level=%s fps=%.1f tris=%d draw=%d tex=%.1f load=%.1f out=%s" % [
		_level, m["avg_fps"], m["triangles"], m["draw_calls"],
		m["texture_mem_mb"], m["load_ms"], _out])
	get_tree().quit(0)


func _quality() -> String:
	var eng := get_node_or_null("/root/EngRuntime")
	if eng != null:
		return str(eng.get("quality").current_tier)
	return "high"


func _avg(a: Array) -> float:
	if a.is_empty():
		return 0.0
	var s := 0.0
	for v in a:
		s += float(v)
	return s / float(a.size())


func _max(a: Array) -> float:
	var m := 0.0
	for v in a:
		m = maxf(m, float(v))
	return m


func _max_int(a: Array) -> int:
	var m := 0
	for v in a:
		m = maxi(m, int(v))
	return m


func _mb(bytes: float) -> float:
	return round(bytes / 1048576.0 * 100.0) / 100.0
