extends SceneTree
## v8 验证：socket_grip 跟随 weapon_r 完整变换（位置+旋转），手-枪刚性关系在各动画下保持，
## 且物理帧开火读取无延迟。

var pass_count := 0
var fail_count := 0
var _sk: Skeleton3D = null

func _init() -> void:
	call_deferred("_run")

func _check(label: String, ok: bool) -> void:
	if ok:
		pass_count += 1
		print("  PASS ", label)
	else:
		fail_count += 1
		print("  FAIL ", label)

func _run() -> void:
	var packed := load("res://games/duckov/scenes/main.tscn") as PackedScene
	var scene := packed.instantiate()
	root.add_child(scene)
	for _i in range(16):
		await process_frame
	var pl := scene.get_node_or_null("Player")
	_sk = _find_sk(pl)
	var model := pl.get_node_or_null("ModelPivot/Duck") as Node3D
	var bank := pl.get_node_or_null("AnimBank")
	var ap := _find_player(model)
	var tree := pl.get_node_or_null("AnimationTree") as AnimationTree
	if _sk == null or ap == null or bank == null:
		print("RIGIDVERIFY FAIL no nodes")
		quit(1)
		return
	var lib: AnimationLibrary = ap.get_animation_library("")
	var wr := _sk.find_bone("weapon_r")
	var hr := _sk.find_bone("hand_r")
	var gun := _sk.get_node_or_null("WeaponSocket/WeaponMount/Model/Gun") as Node3D
	var weapon_model := _sk.get_node_or_null("WeaponSocket/WeaponMount/Model") as Node3D
	var mount := _sk.get_node_or_null("WeaponSocket/WeaponMount") as Node3D
	var weapon := pl.get_node_or_null("ModelPivot/Weapon")
	var grip_local := Vector3(0.0, -0.09, 0.02)
	if weapon != null and weapon.has_method("get_build"):
		var build: Object = weapon.call("get_build")
		var data: Object = build.get("data") if build != null else null
		if data != null and data.get("socket_grip") is Vector3:
			grip_local = data.get("socket_grip")
	_check("model/gun under WeaponSocket/WeaponMount", gun != null and weapon_model != null and mount != null)
	if gun == null or weapon_model == null or mount == null:
		quit(1)
		return

	# 各动画下：socket_grip 到 weapon_r 恒 0；hand 到 weapon_r 在 0.09~0.11（动画师设计）
	var clips := [
		"AS_Player_Female_Idle_AssaultRifle",
		"AS_Player_Female_Aim_AssaultRifle",
		"AS_Player_Female_Walk_AssaultRifle",
		"AS_Player_Female_JogFwd_Aim_AssaultRifle",
		"AS_Player_Female_Reload_AssaultRifle",
	]
	tree.active = false
	for cn in clips:
		var clip: Animation = bank.call("get_animation", cn)
		if clip == null:
			continue
		if not lib.has_animation(cn):
			lib.add_animation(cn, clip)
		ap.play(cn)
		for _f in range(8):
			await process_frame
		var wr_w: Vector3 = _sk.to_global(_sk.get_bone_global_pose(wr).origin)
		var hr_w: Vector3 = _sk.to_global(_sk.get_bone_global_pose(hr).origin)
		var grip_w: Vector3 = weapon_model.to_global(grip_local)
		var d_grip := grip_w.distance_to(wr_w)
		var d_hand := hr_w.distance_to(wr_w)
		_check("%s grip->wr=%.4f" % [cn.get_file().substr(17, 34), d_grip], d_grip < 0.005)
		_check("%s hand->wr=%.3f" % [cn.get_file().substr(17, 34), d_hand], d_hand > 0.05 and d_hand < 0.15)
	tree.active = true

	# 物理帧：移动中 socket_grip 仍恒跟 weapon_r（无开火延迟）
	var max_gap := 0.0
	for frame in range(20):
		await physics_frame
		pl.global_position.x += 0.05
		var wr_w: Vector3 = _sk.to_global(_sk.get_bone_global_pose(wr).origin)
		max_gap = maxf(max_gap, weapon_model.to_global(grip_local).distance_to(wr_w))
	_check("physics-frame moving max grip->wr=%.4f" % max_gap, max_gap < 0.01)

	print("RIGIDVERIFY RESULT pass=%d fail=%d" % [pass_count, fail_count])
	quit(0 if fail_count == 0 else 1)

func _find_sk(n: Node) -> Skeleton3D:
	if n is Skeleton3D:
		return n
	for c in n.get_children():
		var found := _find_sk(c)
		if found != null:
			return found
	return null

func _find_player(n: Node) -> AnimationPlayer:
	if n is AnimationPlayer:
		return n
	for c in n.get_children():
		var found := _find_player(c)
		if found != null:
			return found
	return null
