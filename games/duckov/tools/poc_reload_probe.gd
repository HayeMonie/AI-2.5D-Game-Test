extends SceneTree
## 诊断换弹期间手部/枪骨链的相对位置：hardcode 播放 Reload clip 并逐帧采样。

var _sk: Skeleton3D = null
var _model: Node3D = null

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var packed := load("res://games/duckov/scenes/main.tscn") as PackedScene
	var scene := packed.instantiate()
	root.add_child(scene)
	for _i in range(18):
		await process_frame

	var pl := scene.get_node_or_null("Player")
	_sk = _find_sk(pl)
	_model = pl.get_node_or_null("ModelPivot/Duck") as Node3D
	if _sk == null or _model == null:
		print("RELOADPROBE FAIL missing model")
		quit(1)
		return

	# 走真实 PoC 流程：确保 reload clip 已注册，再通过 AnimationTree 的 OneShot 触发，
	# 否则 AnimationTree 每帧覆盖 AnimationPlayer，看不到真实换弹姿态。
	var visual := pl.get_node_or_null("PalworldPoCVisual")
	var bank := pl.get_node_or_null("AnimBank")
	var clip: Animation = bank.call("get_animation", "AS_Player_Female_Reload_AssaultRifle")
	var ap := _find_player(_model)
	if clip == null or ap == null or visual == null:
		print("RELOADPROBE FAIL no clip/ap/visual")
		quit(1)
		return
	var lib: AnimationLibrary = ap.get_animation_library("")
	if lib != null and not lib.has_animation("AS_Player_Female_Reload_AssaultRifle"):
		lib.add_animation("AS_Player_Female_Reload_AssaultRifle", clip)
	visual.call("_ensure_clip", "AS_Player_Female_Reload_AssaultRifle")
	var tree := pl.get_node_or_null("AnimationTree") as AnimationTree
	tree.set("parameters/Reload/request", AnimationNodeOneShot.ONE_SHOT_REQUEST_FIRE)

	var wr := _sk.find_bone("weapon_r")
	var hr := _sk.find_bone("hand_r")
	var mount := _sk.get_node_or_null("WeaponSocket/WeaponMount") as Node3D
	var gun := _sk.get_node_or_null("WeaponSocket/WeaponMount/Model/Gun") as Node3D
	var muzzle := _sk.get_node_or_null("WeaponSocket/WeaponMount/Model/Muzzle") as Node3D

	for frame in range(10):
		await process_frame
		var t: float = float(frame) / 30.0
		var wr_w: Vector3 = _sk.to_global(_sk.get_bone_global_pose(wr).origin)
		var hr_w: Vector3 = _sk.to_global(_sk.get_bone_global_pose(hr).origin)
		var gun_w: Vector3 = gun.global_position if gun else Vector3.ZERO
		var mz_w: Vector3 = muzzle.global_position if muzzle else Vector3.ZERO
		var mount_basis_z: Vector3 = mount.global_transform.basis.z.normalized() if mount else Vector3.ZERO
		print("RELOADPROBE t=%.2f hand=%s weapon_r=%s gun=%s muzzle=%s hand->wr=%.3f gun->wr=%.3f mount.z=%s" % [
			t, _v(hr_w), _v(wr_w), _v(gun_w), _v(mz_w),
			hr_w.distance_to(wr_w), gun_w.distance_to(wr_w), _v(mount_basis_z)])
	quit(0)

func _v(v: Vector3) -> String:
	return "(%.2f,%.2f,%.2f)" % [v.x, v.y, v.z]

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
