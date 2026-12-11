extends Node3D
## 验证假设：BoneAttachment 下的子节点朝向，被对齐器在 _process(priority=1000) 写完后，
## 是否会在下一帧被骨骼/动画树覆盖。若是，则对齐器方案失效，必须脱离 BoneAttachment。

var _mount: Node3D = null
var _sk: Skeleton3D = null
var _ap: AnimationPlayer = null
var _lib: AnimationLibrary = null
var _frames := 0

func _ready() -> void:
	var model := (load("res://games/duckov/art/character/palworld_poc/models/Traveler_PoC_Baked.tscn") as PackedScene).instantiate()
	add_child(model)
	for c in model.get_children():
		if c is Skeleton3D:
			_sk = c
			break
	if _sk == null:
		print("BOVT no skeleton")
		get_tree().quit(1)
		return
	var bank := Node.new()
	bank.set_script(load("res://games/duckov/scripts/palworld_anim_bank.gd"))
	add_child(bank)
	await get_tree().process_frame
	_ap = AnimationPlayer.new()
	model.add_child(_ap)
	_lib = AnimationLibrary.new()
	_ap.add_animation_library("", _lib)
	var a: Animation = bank.call("get_animation", "AS_Player_Female_WalkFwd_Aim_AssaultRifle")
	_lib.add_animation("walk", a)
	_ap.play("walk", -1, 1.0)
	var socket := BoneAttachment3D.new()
	socket.bone_name = "weapon_r"
	_sk.add_child(socket)
	_mount = Node3D.new()
	socket.add_child(_mount)
	# 模拟对齐器：priority 1000 的 _process 子节点
	var aligner := Aligner.new()
	aligner.mount = _mount
	aligner.process_priority = 1000
	add_child(aligner)
	set_process(true)
	process_priority = 999  # 主脚本在对齐器之前跑，检查"上一帧对齐后"的残留

func _process(_d: float) -> void:
	_frames += 1
	if _frames in [5, 10, 20, 30]:
		var gf: Vector3 = _mount.global_transform.basis.z.normalized()
		var want := Vector3.LEFT  # 对齐器强制设成 -X
		var ang := rad_to_deg(acos(clampf(gf.dot(want), -1.0, 1.0)))
		print("BOVT frame=%d gunFwd=%s angle_to_wanted=%.1fdeg" % [
			_frames, str(Vector3(roundf(gf.x*100)/100,0,roundf(gf.z*100)/100)), ang])
	if _frames >= 30:
		print("BOVT DONE")
		get_tree().quit(0)

class Aligner extends Node:
	var mount: Node3D = null
	func _process(_d: float) -> void:
		if mount == null:
			return
		var z := Vector3.LEFT
		var x := Vector3.UP.cross(z).normalized()
		var y := z.cross(x).normalized()
		var t := mount.global_transform
		t.basis = Basis(x, y, z)
		mount.global_transform = t
