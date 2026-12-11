extends Node3D
## 在主视口里跑真实主场景，统计平均帧率与最大帧间隔（卡顿尖峰）。
## 用法: godot --path <proj> --rendering-driver d3d12 --resolution 1280x720 res://games/duckov/tools/fps_test.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const WARMUP := 90
const RUN := 600

var _frames := 0
var _last := 0
var _max_gap := 0
var _sum := 0
var _samples := 0
var _t0 := 0


func _ready() -> void:
	add_child((load(MAIN) as PackedScene).instantiate())
	_t0 = Time.get_ticks_usec()


func _process(_delta: float) -> void:
	_frames += 1
	var now := Time.get_ticks_usec()
	if _last > 0 and _frames > WARMUP:
		var gap := now - _last
		_max_gap = maxi(_max_gap, gap)
		_sum += gap
		_samples += 1
	_last = now
	if _frames >= WARMUP + RUN:
		var total := (now - _t0) / 1000.0
		var avg_gap := float(_sum) / float(maxi(_samples, 1)) / 1000.0
		print("[fps] frames=%d avg_fps=%.1f avg_frame_ms=%.2f max_frame_ms=%.1f" % [
			_frames, float(_samples) * 1000.0 / (float(_sum) / 1000.0), avg_gap,
			float(_max_gap) / 1000.0])
		print("[fps] total_ms=%.0f" % total)
		get_tree().quit(0)
