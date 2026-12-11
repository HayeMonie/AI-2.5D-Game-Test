extends Node3D
## 真实联机伤害溯源：服务器权威侧注入一笔无来源伤害，客户端侧的血量镜像覆盖
## 由同一套 DamageTrace 按 PID 分流记录，跨进程对拍即可确定完整来源链。
##
## 由 tools/ci/damage_trace_net_probe.py 驱动，参数沿用 NetService 的 CLI：
##   --server --port=N                          专用服务器
##   --client=127.0.0.1 --port=N --team=enemy --auto-team   纯客户端

const MAIN := "res://games/duckov/scenes/main.tscn"
const PEER_WAIT_SEC := 90.0
const CLIENT_OBSERVE_SEC := 26.0

var _net: NetService = null


func _ready() -> void:
	OS.set_environment("DUCKOV_DAMAGE_TRACE", "1")
	# tag 由驱动写入环境变量，保证本轮三份日志与历史轮次隔离。
	add_child((load(MAIN) as PackedScene).instantiate())
	await get_tree().create_timer(3.0).timeout
	_net = NetService.of(get_tree())
	if _net == null:
		print("[damage-net] 联机服务没起来")
		get_tree().quit(1)
		return
	var role := str(NetDefs.Role.keys()[_net.role])
	print("[damage-net] role=%s pid=%d trace=%s" % [
		role, OS.get_process_id(), DamageTrace.log_path()])
	if _net.role == NetDefs.Role.CLIENT:
		await _client_side()
	else:
		await _server_side()
	get_tree().quit(0)


func _server_side() -> void:
	# 等远端 PROXY 进场（主场景冷启动慢，按秒轮询）。
	var waited := 0.0
	while waited < PEER_WAIT_SEC and _net.avatar_count() < 1:
		await get_tree().create_timer(1.0).timeout
		waited += 1.0
	print("[damage-net] 服务器 avatars=%d waited=%.0fs" % [
		_net.avatar_count(), waited])
	var p: Player = null
	for k in _net._avatars.keys():
		var cand: Player = _net._avatars.get(k) as Player
		if cand != null and is_instance_valid(cand):
			p = cand
			break
	if p == null:
		print("[damage-net] 服务器侧没有可用 avatar")
		return
	# 给客户端把本地替身建好、开始收状态包的时间。
	await get_tree().create_timer(8.0).timeout
	var attrs := p.get_attributes()
	var h := attrs.health
	var before := h.current_health
	# 出生点在安全区时 _raid_blocked() 会拦掉无来源伤害；把闸门状态打出来，
	# 失败就有据可查，不用猜是 invincible / is_dead / 安全区里的哪一个。
	var zone := RaidZone.safe_owner_at(p.global_position)
	var mine := FactionDefs.faction_of(p)
	var diag := ("[damage-net] 注入前闸门 invincible=%s dead=%s downed=%s "
		+ "simulates=%s faction=%s zone=%s pos=%s hp=%.1f") % [
			str(h.invincible), str(h.is_dead), str(h.downed), str(p.simulates()),
			mine, zone, str(p.global_position), before]
	print(diag)
	# 与截图同款：无来源 REAL 伤害 93 点，200 → 107。
	var applied := p.receive_vehicle_impact(93.0)
	if not applied:
		# 测试夹具：把替身移出安全区并解除出生无敌，再走同一条业务调用点。
		# 第一次被闸门挡下时 hurt() 在 record_hurt 之前就 return，不会污染日志。
		h.invincible = false
		p.global_position = Vector3(1100.0, 2.0, 0.0)
		applied = p.receive_vehicle_impact(93.0)
		print("[damage-net] 原位置被闸门拦下，移出安全区后重试 applied=%s zone=%s" % [
			str(applied), RaidZone.safe_owner_at(p.global_position)])
	var after := h.current_health
	print("[damage-net] 权威侧注入完成 applied=%s hp=%.1f→%.1f net_id=%d" % [
		str(applied), before, after, p.net_id])
	_mark_injected()
	# 留足 20 Hz 状态广播到客户端的时间。
	await get_tree().create_timer(10.0).timeout
	print("[damage-net] 服务器退出")


func _client_side() -> void:
	var waited := 0.0
	while waited < PEER_WAIT_SEC:
		if _net.local_player() != null and _injected():
			break
		await get_tree().create_timer(1.0).timeout
		waited += 1.0
	# 等权威状态包真的把血条压下来再读，而不是固定睡 3 秒：
	# headless --fixed-fps 下 SceneTreeTimer 比墙钟快，固定睡眠容易读在广播之前。
	var p := _net.local_player() as Player
	var hp := -1.0
	var watched := 0.0
	while watched < 30.0:
		if p != null and p.get_attributes() != null:
			hp = p.get_attributes().health.current_health
			if hp < 199.0:
				break
		await get_tree().create_timer(1.0).timeout
		watched += 1.0
	print("[damage-net] 客户端观测 hp=%.1f waited=%.0fs watched=%.0fs local=%s" % [
		hp, waited, watched, str(p != null)])


func _mark_injected() -> void:
	var dir := OS.get_environment("DAMAGE_NET_DIR")
	if dir == "":
		return
	var f := FileAccess.open(dir + "/injected", FileAccess.WRITE)
	if f != null:
		f.store_line("1")
		f.close()


func _injected() -> bool:
	var dir := OS.get_environment("DAMAGE_NET_DIR")
	return dir != "" and FileAccess.file_exists(dir + "/injected")
