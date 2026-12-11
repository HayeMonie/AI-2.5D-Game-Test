extends Node3D
## 20 人压测（NET-24）：本进程当主机，拉起 N 个 bot 客户端（headless），
## 全员按住 W 跑 10 分钟，统计帧率 / 带宽 / 内存。
##
## 用法:
##   godot --headless --path <repo> res://games/duckov/tools/net/mp_stress.tscn -- --bots=20 --duration=600
## 弱网注入（另开一个终端）:
##   python tools/ci/net_stress_proxy.py --listen 7900 --target 7777 --delay-ms 100 --drop 0.05
## bot 经代理连:  ... -- --bots=20 --proxy-port=7900 --target-port=7777

const MAIN_SCENE := "res://games/duckov/scenes/main.tscn"
const SELF_SCENE := "res://games/duckov/tools/net/mp_stress.tscn"

var _bots := 20
var _duration := 600.0
var _port := 7932
var _proxy_port := 0
var _target_port := 7777
var _net: NetService = null
var _fps_sum := 0.0
var _fps_n := 0
var _tx_sum := 0
var _mem_max := 0.0
var _elapsed := 0.0
var _tx_timer := 0.0


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		var s := a as String
		if s.begins_with("--bots="):
			_bots = clampi(int(s.split("=", false, 1)[1]), 1, 20)
		elif s.begins_with("--duration="):
			_duration = clampf(float(s.split("=", false, 1)[1]), 10.0, 1200.0)
		elif s.begins_with("--port="):
			_port = int(s.split("=", false, 1)[1])
		elif s.begins_with("--proxy-port="):
			_proxy_port = int(s.split("=", false, 1)[1])
		elif s.begins_with("--target-port="):
			_target_port = int(s.split("=", false, 1)[1])
	var sess := get_node("/root/NetSession")
	sess.call("force_role", NetDefs.Role.LISTEN, _port)
	for i in _bots:
		var join_port := _proxy_port if _proxy_port > 0 else _port
		var args := ["--path", ProjectSettings.globalize_path("res://"), SELF_SCENE, "--",
			"--mp-bot", "--client=127.0.0.1", "--port=%d" % join_port, "--name=Bot%02d" % i]
		if "--headless" in OS.get_cmdline_args():
			args.push_front("--headless")
		OS.create_process(OS.get_executable_path(), args)
	var main := (load(MAIN_SCENE) as PackedScene).instantiate()
	add_child(main)
	print("[mp-stress] 主机就绪 bots=%d duration=%.0fs port=%d" % [_bots, _duration, _port])


func _physics_process(delta: float) -> void:
	if _net == null:
		_net = NetService.of(get_tree())
		if _net == null:
			return
	_elapsed += delta
	_fps_sum += Performance.get_monitor(Performance.TIME_FPS)
	_fps_n += 1
	_mem_max = maxf(_mem_max, float(Performance.get_monitor(Performance.MEMORY_STATIC)) / 1048576.0)
	_tx_timer += delta
	if _tx_timer >= 5.0:
		_tx_timer = 0.0
		_tx_sum += int(_net.get("_bytes_out"))
	if _elapsed >= _duration:
		_report()


func _report() -> void:
	var fps := _fps_sum / maxf(float(_fps_n), 1.0)
	var kbps := float(_tx_sum) / maxf(_duration, 1.0) / 1024.0
	print("[mp-stress] ===== 压测结果 =====")
	print("[mp-stress] bots=%d duration=%.0fs" % [_bots, _duration])
	print("[mp-stress] fps_avg=%.1f" % fps)
	print("[mp-stress] tx_total=%.0f KB tx_avg=%.1f KB/s（应用层聚合）" % [
		float(_tx_sum) / 1024.0, kbps])
	print("[mp-stress] mem_static_max=%.1f MB" % _mem_max)
	print("[mp-stress] peers_final=%d" % multiplayer.get_peers().size())
	get_tree().quit(0)
