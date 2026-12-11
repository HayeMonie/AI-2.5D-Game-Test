extends Node
## 临时线上验收 autoload：主场景保持 /root/Main，NetService 路径与服务端一致。
## 连线上 v15，GM 传送到核心旁 1.3 m，贴脸打 6 发，打印客户端核心血量。


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	await get_tree().create_timer(1.0).timeout
	var net := NetService.of(get_tree())
	if net == null:
		print("[live] no NetService")
		get_tree().quit(1)
		return
	var end := Time.get_ticks_msec() + 60000
	var picked := false
	while Time.get_ticks_msec() < end and not picked:
		var ui := get_tree().root.get_node_or_null("TeamPick")
		if ui != null:
			await get_tree().create_timer(0.6).timeout
			ui.call("_choose", "enemy")
			picked = true
			break
		await get_tree().create_timer(0.2).timeout
	print("[live] picked=%s" % str(picked))
	end = Time.get_ticks_msec() + 60000
	var p: Player = null
	while Time.get_ticks_msec() < end:
		p = net.local_player()
		if p != null:
			break
		await get_tree().create_timer(0.2).timeout
	var core := RustCore.first()
	if p == null or core == null:
		print("[live] missing player/core p=%s core=%s" % [str(p), str(core)])
		get_tree().quit(1)
		return
	var before := core.hp
	var target := core.global_position + Vector3(1.3, 0.0, 0.0)
	net.request_gm("self.teleport", {"x": target.x, "z": target.z})
	await get_tree().create_timer(3.0).timeout
	p = net.local_player()
	print("[live] pos=%s core=%s hp=%.1f" % [str(p.global_position),
		str(core.global_position), before])
	var aim := core.global_position + Vector3(0.0, 1.6, 0.0)
	p.set_aim_point(aim)
	var w := p.get_weapon()
	if w == null:
		print("[live] no weapon")
		get_tree().quit(1)
		return
	w.set("_mag", 20)
	w.set_aim_point(aim)
	w.set_aim_direction(aim - p.global_position)
	for i in 6:
		w.call("_fire")
		await get_tree().create_timer(0.12).timeout
	await get_tree().create_timer(1.5).timeout
	var after := core.hp
	print("[live] core hp %.1f -> %.1f pass=%s" % [before, after, str(after < before)])
	get_tree().quit(0 if after < before else 1)
