extends Node3D
## 联机 GM 客户端探针：连上专用服务器后发两条自身向指令，打印回执与落点。
## 用法：
##   godot --headless --path <repo> res://games/duckov/tools/gm_client_probe.tscn -- \
##     --client=127.0.0.1 --port=7933 --team=ally
## 服务器侧日志里会同时出现 `[gm] self.god ...` / `[gm] self.teleport ...`。

const MAIN := preload("res://games/duckov/scenes/main.tscn")

var _net: NetService = null
var _player: Player = null


func _ready() -> void:
	add_child(MAIN.instantiate())
	await get_tree().create_timer(0.8).timeout
	_net = NetService.of(get_tree())
	if _net == null:
		print("[gm-probe] 没有 NetService")
		get_tree().quit(1)
		return
	if _net.role != NetDefs.Role.CLIENT:
		# 服务器也用同一个探针场景跑：这样 RPC 节点路径和客户端一致。
		print("[gm-probe] server idle")
		await get_tree().create_timer(600.0).timeout
		get_tree().quit(0)
		return
	_net.gm_result.connect(_on_ack)
	for _i in 1800:
		if _net.local_player() != null:
			break
		await get_tree().process_frame
	_player = _net.local_player()
	if _player == null:
		print("[gm-probe] 等不到本机替身")
		get_tree().quit(1)
		return
	print("[gm-probe] ready id=%d role=%s" % [_player.net_id,
		NetDefs.Role.keys()[_net.role]])
	await get_tree().create_timer(1.0).timeout
	var s1 := _net.request_gm("self.god", {"on": true})
	print("[gm-probe] send god seq=%d" % s1)
	await get_tree().create_timer(0.6).timeout
	var s2 := _net.request_gm("self.teleport", {"x": 120.0, "z": -80.0})
	print("[gm-probe] send teleport seq=%d" % s2)
	await get_tree().create_timer(2.5).timeout
	var p := _player.global_position
	print("[gm-probe] pos %.1f %.1f %.1f" % [p.x, p.y, p.z])
	print("[gm-probe] flags=%d" % _player.gm_flags())
	get_tree().quit(0)


func _on_ack(seq: int, ok: bool, reason: String, result: Dictionary) -> void:
	print("[gm-probe] ack seq=%d ok=%s reason=%s result=%s" % [
		seq, str(ok), reason, str(result)])
