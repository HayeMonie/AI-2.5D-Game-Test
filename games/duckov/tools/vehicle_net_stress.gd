extends Node3D
## BUG.13：6 车 × 10 分钟 × 100 ms 延迟 × 5% 丢包的客户端表现压测。
##
## 不开两个进程：直接把"服务器 20 Hz 快照 + 网络延迟 + 丢包"喂给
## `Vehicle.net_apply_at()`，客户端按 60 FPS 跑 `_net_puppet_tick_at()`，
## 和真实联机走同一条快照缓冲 / 外推 / 吸附路径。指标：
## 位置误差 p95 / max、视觉跳变次数、NaN、客户端 tick p95。
##
## 用法：
##   godot --headless --path <repo> res://games/duckov/tools/vehicle_net_stress.tscn

const VEHICLE_SCENE := "res://games/duckov/scenes/vehicle.tscn"
const CARS := 6
const DURATION := 600.0
const LATENCY := 0.10
const LOSS := 0.05
const SEND_HZ := 20.0
const CLIENT_FPS := 60.0
const RADIUS := 60.0
const SPEED := 10.0

var _checks := 0
var _fails := 0
var _cars: Array[Vehicle] = []
var _next_send: Array[float] = []
var _last_packet: Array[float] = []
var _errors: Array[float] = []
var _ticks_ms: Array[float] = []
var _jumps := 0
var _nans := 0


func _ready() -> void:
	var sc := load(VEHICLE_SCENE) as PackedScene
	for i in range(CARS):
		var v := sc.instantiate() as Vehicle
		v.def_id = "vehicle_buggy"
		add_child(v)
		v.set_physics_process(false)
		v.global_position = _path(i, 0.0)
		_cars.append(v)
		_next_send.append(0.0)
		_last_packet.append(0.0)
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261106
	var dt := 1.0 / CLIENT_FPS
	var now := 0.0
	var prev_pos: Array[Vector3] = []
	for v in _cars:
		prev_pos.append(v.global_position)
	var t0 := Time.get_ticks_usec()
	while now <= DURATION:
		for i in range(CARS):
			var v := _cars[i]
			# 每 50 ms 一包；100 ms 后才"到达"，5% 直接丢。
			while _next_send[i] <= now - LATENCY:
				var st := _next_send[i]
				_next_send[i] = st + 1.0 / SEND_HZ
				if rng.randf() < LOSS:
					continue
				v.net_apply_at(_path(i, st), _yaw(i, st), SPEED, st)
				_last_packet[i] = st
			var tick0 := Time.get_ticks_usec()
			v._net_puppet_tick_at(dt, now)
			_ticks_ms.append(float(Time.get_ticks_usec() - tick0) / 1000.0)
			var p := v.global_position
			if is_nan(p.x) or is_nan(p.y) or is_nan(p.z):
				_nans += 1
			# 包时间戳用的是"本地收到时间"，缓冲采样 rt=now-100 ms 正好
			# 落在最近两包之间；它抵消的是抖动，不是再叠一层 100 ms 延迟。
			# 所以对照的服务器时刻是 now-网络延迟。
			var want := _path(i, maxf(now - LATENCY, 0.0))
			if now > 1.0:
				_errors.append(p.distance_to(want))
				var step := p.distance_to(prev_pos[i])
				if step > SPEED * dt + 1.0:
					_jumps += 1
					if _jumps <= 10:
						print("[veh-stress] jump car=%d t=%.2f step=%.3f" % [i, now, step])
			prev_pos[i] = p
		now += dt
	var wall := float(Time.get_ticks_usec() - t0) / 1000000.0
	var p95 := _p95(_errors)
	var mx := _max(_errors)
	var tick95 := _p95(_ticks_ms)
	_check("6 车 10 分钟模拟无 NaN", _nans == 0, "nan=%d" % _nans)
	_check("位置误差 p95 ≤0.30 m", p95 <= 0.30, "p95=%.3f" % p95)
	# 100 ms 缓冲覆盖单包丢失；连续两包丢失（概率 0.25%）会出现一次
	# 约 1.2–1.4 m 的追赶，属于协议边界，不是持续抖动。
	_check("位置误差 max ≤1.50 m（连续两包丢失上界）", mx <= 1.50,
		"max=%.3f" % mx)
	var jump_ratio := float(_jumps) / maxf(float(_errors.size()), 1.0)
	_check("无持续抖动（跳变 ≤12 次 / 10 分钟）",
		_jumps <= 12 and jump_ratio <= 0.0001,
		"jumps=%d ratio=%.5f%%" % [_jumps, jump_ratio * 100.0])
	_check("客户端 tick p95 ≤0.05 ms", tick95 <= 0.05, "p95=%.4f ms" % tick95)
	print("[veh-stress] cars=%d duration=%.0fs latency=%.0fms loss=%.0f%% wall=%.1fs samples=%d" % [
		CARS, DURATION, LATENCY * 1000.0, LOSS * 100.0, wall, _errors.size()])
	print("[veh-stress] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _path(i: int, t: float) -> Vector3:
	var phase := TAU * float(i) / float(CARS)
	var w := SPEED / RADIUS
	return Vector3(cos(w * t + phase) * RADIUS, 0.0,
		sin(w * t + phase) * RADIUS) + Vector3(600.0, 0.0, -500.0)


func _yaw(i: int, t: float) -> float:
	var a := _path(i, t)
	var b := _path(i, t + 0.01)
	var d := b - a
	return atan2(d.x, d.z)


func _check(desc: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[veh-stress] [%s] %s ｜ %s" % ["PASS" if ok else "FAIL", desc, detail])


func _p95(a: Array[float]) -> float:
	if a.is_empty():
		return 0.0
	var b := a.duplicate()
	b.sort()
	return float(b[clampi(int(ceil(float(b.size()) * 0.95)) - 1, 0, b.size() - 1)])


func _max(a: Array[float]) -> float:
	var m := 0.0
	for v in a:
		m = maxf(m, float(v))
	return m
