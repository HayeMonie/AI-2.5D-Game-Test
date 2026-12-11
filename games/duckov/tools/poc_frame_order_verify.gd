extends Node3D
## v13b 验证：复刻 player 层级 ModelPivot(转身) → Skeleton → BoneAttachment → mount，
## 交替执行 [对齐器锁朝向] 与 [转身带偏]，检查"开火时刻"枪口世界朝向 vs _aim_dir。

var _pivot: Node3D = null
var _sk: Skeleton3D = null
var _mount: Node3D = null
var _muzzle: Node3D = null
var _aim_point := Vector3(-10, 0, -10)
var _facing_yaw := 0.0
var _player_origin := Vector3.ZERO

func _ready() -> void:
	_pivot = Node3D.new()
	add_child(_pivot)
	var model := (load("res://games/duckov/art/character/palworld_poc/models/Traveler_PoC_Baked.tscn") as PackedScene).instantiate()
	_pivot.add_child(model)
	for c in model.get_children():
		if c is Skeleton3D:
			_sk = c
			break
	if _sk == null:
		print("FRORD no skeleton")
		get_tree().quit(1)
		return
	var bank := Node.new()
	bank.set_script(load("res://games/duckov/scripts/palworld_anim_bank.gd"))
	add_child(bank)
	await get_tree().process_frame
	var ap := AnimationPlayer.new()
	model.add_child(ap)
	var lib := AnimationLibrary.new()
	ap.add_animation_library("", lib)
	var a: Animation = bank.call("get_animation", "AS_Player_Female_WalkFwd_Aim_AssaultRifle")
	lib.add_animation("walk", a)
	ap.play("walk", -1, 1.0)
	var socket := BoneAttachment3D.new()
	socket.bone_name = "weapon_r"
	_sk.add_child(socket)
	_mount = Node3D.new()
	socket.add_child(_mount)
	var weapon := (load("res://games/duckov/scenes/weapon.tscn") as PackedScene).instantiate()
	var wm := weapon.get_node_or_null("Model") as Node3D
	_muzzle = weapon.get_node_or_null("Model/Muzzle") as Node3D
	wm.reparent(_mount, true)
	wm.position = Vector3(0, 0.09, -0.02)
	wm.rotation = Vector3.ZERO
	await get_tree().process_frame

	for frame in range(12):
		# --- 对齐器 -1001：锁 mount 世界朝向 = player原点→准星 ---
		var to := _aim_point - _player_origin
		to.y = 0.0
		var aim := to.normalized()
		var z := aim
		var x := Vector3.UP.cross(z).normalized()
		var y := z.cross(x).normalized()
		var t := _mount.global_transform
		t.basis = Basis(x, y, z)
		_mount.global_transform = t
		# --- 开火时刻：读 muzzle 世界方向（此时应已对齐）---
		var gf: Vector3 = _mount.global_transform.basis.z.normalized()
		gf.y = 0.0
		gf = gf.normalized()
		var fire_ang := rad_to_deg(acos(clampf(gf.dot(aim), -1.0, 1.0)))
		# --- player -1000：转身带偏 ModelPivot ---
		var target_yaw := atan2(to.x, to.z)
		_facing_yaw = lerp_angle(_facing_yaw, target_yaw, 0.2)
		_pivot.rotation.y = _facing_yaw
		await get_tree().process_frame
		if frame in [0, 1, 2, 5, 10, 11]:
			print("FRORD frame=%d fireGunFwd=%.1fdeg facing=%.1fdeg targetYaw=%.1fdeg" % [
				frame, fire_ang, rad_to_deg(_facing_yaw), rad_to_deg(target_yaw)])
	print("FRORD DONE")
	get_tree().quit(0)
