extends Node3D
## v13 验证：对齐器改用「枪口 muzzle → 准星」方向，与弹道 _shot_direction 同源。
## 覆盖准星在左侧近距离（用户截图场景）—— 旧版用 player原点→准星会分叉。

var _weapon: Node3D = null
var _mount: Node3D = null
var _muzzle: Node3D = null

func _ready() -> void:
	_weapon = (load("res://games/duckov/scenes/weapon.tscn") as PackedScene).instantiate()
	_weapon.name = "Weapon"
	add_child(_weapon)
	await get_tree().process_frame
	var model := _weapon.get_node_or_null("Model") as Node3D
	_muzzle = _weapon.get_node_or_null("Model/Muzzle") as Node3D
	if model == null or _muzzle == null:
		print("V13 missing")
		get_tree().quit(1)
		return
	_mount = Node3D.new()
	_mount.name = "Mount"
	add_child(_mount)
	var comp := -Vector3(0.0, -0.09, 0.02)
	model.reparent(_mount, true)
	model.position = comp
	model.rotation = Vector3.ZERO
	_weapon.set("hip_position", comp)
	_weapon.set("ads_position", comp)
	# 玩家原点（枪挂右手，muzzle 偏离原点）
	var player_origin := Vector3(0, 0, 0)
	_weapon.global_position = player_origin
	await get_tree().process_frame

	var cases := [
		{"n": "前-远", "p": Vector3(0, 0, -20)},
		{"n": "左-远", "p": Vector3(-20, 0, 0)},
		{"n": "左-近", "p": Vector3(-3, 0, -1)},
		{"n": "左后-近", "p": Vector3(-3, 0, 2)},
		{"n": "右-近", "p": Vector3(3, 0, -1)},
	]
	for c in cases:
		var aim_point: Vector3 = c["p"]
		# 对齐器 v13 方向：muzzle → aim_point
		var old_muzzle: Vector3 = _muzzle.global_position
		var to := aim_point - old_muzzle
		to.y = 0.0
		var aim_dir := to.normalized()
		var z := aim_dir
		var x := Vector3.UP.cross(z).normalized()
		var y := z.cross(x).normalized()
		var t := _mount.global_transform
		t.basis = Basis(x, y, z)
		_mount.global_transform = t
		await get_tree().process_frame
		# 弹道方向（同源：新 muzzle → aim_point）
		var new_muzzle: Vector3 = _muzzle.global_position
		var bullet := aim_point - new_muzzle
		bullet.y = 0.0
		bullet = bullet.normalized()
		var gun_fwd: Vector3 = _mount.global_transform.basis.z.normalized()
		gun_fwd.y = 0.0
		gun_fwd = gun_fwd.normalized()
		var ang_gun_bullet := rad_to_deg(acos(clampf(gun_fwd.dot(bullet), -1.0, 1.0)))
		# 旧方向（player原点→aim）作为对比
		var old_dir := aim_point - player_origin
		old_dir.y = 0.0
		old_dir = old_dir.normalized()
		var ang_old_bullet := rad_to_deg(acos(clampf(old_dir.dot(bullet), -1.0, 1.0)))
		print("V13 %-8s gun↔弹道=%.1fdeg (旧player↔弹道=%.1fdeg) muzzleOff=%.2fm" % [
			c["n"], ang_gun_bullet, ang_old_bullet, new_muzzle.distance_to(player_origin)])
	print("V13 DONE")
	get_tree().quit(0)
