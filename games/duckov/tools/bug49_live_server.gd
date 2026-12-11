extends Node3D
## BUG.49 端到端本地溯源服：给 join_game.bat --no-update 连进来的真实客户端
## 铺一个「核心已被背上」的现场，等待玩家真实按 T，打印权威裁决读数。
##
## 与 bug49_core_drop_mp.gd 的区别：这里是给人用的图形客户端做真机取证，
## 服务端只铺场、不自己发请求，丢弃意图必须来自桌面包里按下的那一下 T。
## 启动：godot --headless --path <工作区> <本场景> -- --server --port=21008

const MAIN := "res://games/duckov/scenes/main.tscn"
const CORE_X := preload("res://games/duckov/scripts/ai/rust/rust_core.gd")
const RULES := preload("res://games/duckov/scripts/battle_test_rules.gd")
## 出生点 (220,-620) 就在己方安全区，背上核心会立刻判胜利，30 s 后自动
## 开新局把核心收回主城，carrier 变 null 会造成「丢弃成功」的假阳性。
const SPOT := Vector3(991.748, 2.678, -380.228)


func _ready() -> void:
	# C3：RPC 直接打在挂于 Main 下的 net_service 节点上，两端路径必须一致。
	# join_game.bat 客户端的 Main 是 /root 的直接子节点；若把 main.tscn 挂成
	# 本夹具的子节点，服务器路径变成 Bug49LiveServer/Main/NetService，客户端
	# 发来的每个 RPC 都会 "Node not found"（已实测）。所以 main 直挂 root。
	var m := (load(MAIN) as PackedScene).instantiate()
	m.name = "Main"
	# root 在 _ready() 阶段仍在 setup children，直接 add_child 会被拒；
	# 必须延迟一帧，再轮询等 NetService.boot() 完成。
	get_tree().root.add_child.call_deferred(m)
	var net: NetService = null
	var w := 0.0
	while w < 40.0:
		await get_tree().create_timer(0.5).timeout
		w += 0.5
		net = NetService.of(get_tree())
		if net != null:
			break
	if net == null:
		print("[bug49-live] NO_NET_SERVICE waited=%.1fs" % w)
		get_tree().quit(1)
		return
	print("[bug49-live] server_up role=%d pid=%d waited=%.1fs" % [
		net.role, OS.get_process_id(), w])
	var waited := 0.0
	while waited < 90.0 and net.avatar_count() < 1:
		await get_tree().create_timer(0.5).timeout
		waited += 0.5
	var list: Array = NetService.players(get_tree())
	if list.is_empty():
		print("[bug49-live] NO_AVATAR waited=%.1fs" % waited)
		get_tree().quit(1)
		return
	var p := list[0] as Node3D
	RULES.set_player_damage_enabled(false)
	p.global_position = SPOT
	await _frames(4)
	var core := CORE_X.first()
	if core == null:
		print("[bug49-live] NO_CORE")
		get_tree().quit(1)
		return
	core.call("gm_drop", p.global_position + Vector3(1.2, 0.0, 0.0))
	await _frames(20)
	if core.get("carrier") != p:
		core.call("_pick_up", p)
		await _frames(3)
	print("[bug49-live] READY carrier=%s pos=(%.1f, %.1f, %.1f) avatars=%d" % [
		"null" if core.get("carrier") == null else str((core.get("carrier") as Node).name),
		p.global_position.x, p.global_position.y, p.global_position.z, net.avatar_count()])

	# 只观察，不代发请求。客户端真实按 T 才会出现这条读数。
	var t := 0.0
	var observed := false
	while t < 150.0:
		await get_tree().create_timer(0.5).timeout
		t += 0.5
		if core.get("carrier") == null:
			var dbg: Dictionary = core.get("last_drop_debug")
			# 只认本次修复写下的权威读数，杜绝「新一局重置 / 死亡掉落」
			# 造成的 carrier=null 假阳性。
			if bool(dbg.get("authority", false)):
				print("[bug49-live] DROP_OBSERVED after=%.1fs debug=%s" % [t, str(dbg)])
				observed = true
				break
	if not observed:
		print("[bug49-live] DROP_TIMEOUT waited=%.1fs" % t)
	await get_tree().create_timer(3.0).timeout
	get_tree().quit(0 if observed else 1)


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().physics_frame
