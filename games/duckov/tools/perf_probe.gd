extends Node3D
## R-26 性能预算探针：在主视口里跑真实主场景，量出预算要的五项。
##
## 与 `fps_test.gd` 的分工：fps_test 只管帧率，本探针管「预算」——
## 三角面 / drawcall / 贴图内存 / 加载时长 + 帧时间，一次性写成 JSON，
## 交给 `tools/ref/perf_budget.py` 与预算表比对，超了就红。
##
## 必须带渲染驱动跑（headless 的 Dummy 驱动没有真实渲染统计）：
##   godot --rendering-driver d3d12 --resolution 1920x1080 --path <proj> \
##         res://games/duckov/tools/perf_probe.tscn -- --out=res://docs/ref/perf/perf_metrics.json
##
## 可选参数：--warmup=N（预热帧，默认 120） --samples=N（采样帧，默认 180）

const MAIN := "res://games/duckov/scenes/main.tscn"
const DEFAULT_OUT := "res://docs/ref/perf/perf_metrics.json"
const WARMUP := 30
const SAMPLES := 180

var _out := DEFAULT_OUT
var _warmup := WARMUP
var _samples := SAMPLES

var _t0 := 0
var _load_ms := 0.0
var _frames := 0
var _last := 0
var _armed := false
var _arm_frame := 0
var _gaps: Array[int] = []
var _draw_calls: Array[int] = []
var _primitives: Array[int] = []
var _objects: Array[int] = []
var _process_ms: Array[float] = []
var _physics_ms: Array[float] = []
var _navigation_ms: Array[float] = []
var _no_shadow := false


func _ready() -> void:
	# 性能探针测的是上限制，不受 VSync 的 60Hz 限制与丢帧取整影响。
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			_out = a.substr(len("--out="))
		elif a.begins_with("--warmup="):
			_warmup = int(a.substr(len("--warmup=")))
		elif a.begins_with("--samples="):
			_samples = int(a.substr(len("--samples=")))
		elif a == "--no-shadow":
			_no_shadow = true
	_t0 = Time.get_ticks_usec()
	add_child((load(MAIN) as PackedScene).instantiate())
	if _no_shadow:
		var sun := get_node_or_null("Main/Sun") as DirectionalLight3D
		if sun == null:
			for n in get_children():
				sun = n.get_node_or_null("Sun") as DirectionalLight3D
				if sun != null:
					break
		if sun != null:
			sun.shadow_enabled = false


func _process(_delta: float) -> void:
	_frames += 1
	var now := Time.get_ticks_usec()
	if not _armed:
		var eng := get_node_or_null("/root/EngRuntime")
		if eng != null:
			var prof: Dictionary = eng.call("profile")
			var marks: Dictionary = prof.get("load", {}) as Dictionary
			if marks.has("playable"):
				_armed = true
				_arm_frame = _frames
				_load_ms = float(marks["playable"])
		if not _armed and _frames > 360:
			# 工具场景没有 EngRuntime 时的兜底
			_armed = true
			_arm_frame = _frames
			_load_ms = (now - _t0) / 1000.0
	if _armed and _frames > _arm_frame + _warmup:
		if _last > 0:
			_gaps.append(now - _last)
		_draw_calls.append(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
		_primitives.append(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
		_objects.append(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME))
		_process_ms.append(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0)
		_physics_ms.append(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0)
		_navigation_ms.append(Performance.get_monitor(Performance.TIME_NAVIGATION_PROCESS) * 1000.0)
	_last = now
	if _armed and _gaps.size() >= _samples:
		_report()
		get_tree().quit(0)


func _report() -> void:
	var dc := _max_of(_draw_calls)
	var prim := _max_of(_primitives)
	var obj := _max_of(_objects)
	var avg_gap := _avg(_gaps) / 1000.0
	var max_gap := float(_max_of(_gaps)) / 1000.0
	var eng := get_node_or_null("/root/EngRuntime")
	var quality := "high"
	if eng != null:
		quality = str(eng.get("quality").current_tier)
	var shadow_on := not _no_shadow
	for n in find_children("*", "DirectionalLight3D", true, false):
		shadow_on = (n as DirectionalLight3D).shadow_enabled
		break
	var m := {
		"map": MAIN,
		"quality": quality,
		"shadow": shadow_on,
		"resolution": "%dx%d" % [get_viewport().size.x, get_viewport().size.y],
		"driver": RenderingServer.get_current_rendering_driver_name(),
		"godot": Engine.get_version_info().get("string", "unknown"),
		"physics_engine": ProjectSettings.get_setting("physics/3d/physics_engine", "unknown"),
		"warmup_frames": _warmup,
		"sample_frames": _samples,
		"triangles": int(prim / 3),
		"primitives": prim,
		"draw_calls": dc,
		"objects_in_frame": obj,
		"texture_mem_mb": _mb(Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED)),
		"buffer_mem_mb": _mb(Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED)),
		"video_mem_mb": _mb(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)),
		"load_ms": round(_load_ms * 100.0) / 100.0,
		"avg_frame_ms": round(avg_gap * 100.0) / 100.0,
		"max_frame_ms": round(max_gap * 100.0) / 100.0,
		"avg_fps": round(1000.0 / maxf(avg_gap, 0.001) * 10.0) / 10.0,
		"process_ms": round(_avg(_process_ms) * 100.0) / 100.0,
		"physics_ms": round(_avg(_physics_ms) * 100.0) / 100.0,
		"navigation_ms": round(_avg(_navigation_ms) * 100.0) / 100.0,
		"static_mem_mb": _mb(Performance.get_monitor(Performance.MEMORY_STATIC)),
	}
	var text := JSON.stringify(m, "\t")
	print("[perf] triangles=%d draw_calls=%d objects=%d tex_mem=%.1fMB load_ms=%.1f avg_fps=%.1f max_frame_ms=%.1f" % [
		m["triangles"], m["draw_calls"], m["objects_in_frame"], m["texture_mem_mb"],
		m["load_ms"], m["avg_fps"], m["max_frame_ms"]])
	print("[perf] process_ms=%.2f physics_ms=%.2f nav_ms=%.2f static_mb=%.1f" % [
		m["process_ms"], m["physics_ms"], m["navigation_ms"], m["static_mem_mb"]])
	var err := _write_out(text)
	print("[perf] json=%s err=%d" % [_out, err])


func _write_out(text: String) -> int:
	DirAccess.make_dir_recursive_absolute(_out.get_base_dir())
	var f := FileAccess.open(_out, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(text)
	f.close()
	return OK


func _mb(bytes: float) -> float:
	return round(bytes / 1048576.0 * 100.0) / 100.0


func _avg(a: Array) -> float:
	if a.is_empty():
		return 0.0
	var s := 0
	for v in a:
		s += int(v)
	return float(s) / float(a.size())


func _max_of(a: Array) -> int:
	var m := 0
	for v in a:
		m = maxi(m, int(v))
	return m
