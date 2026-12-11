extends Node3D
## 扫描 mount 局部 rotation.y 补偿：让枪口(+Z)在各动画下最接近角色前方(-Z)。
## 位置由 weapon_r 骨骼给（握把跟手），只补偿朝向的偏航。

const CLIPS := [
	"AS_Player_Female_Idle_AssaultRifle",
	"AS_Player_Female_Aim_AssaultRifle",
	"AS_Player_Female_WalkFwd_Aim_AssaultRifle",
	"AS_Player_Female_WalkBwd_Aim_AssaultRifle",
	"AS_Player_Female_WalkLeft_Aim_AssaultRifle",
	"AS_Player_Female_WalkRight_Aim_AssaultRifle",
]

var _sk: Skeleton3D = null
var _ap: AnimationPlayer = null
var _lib: AnimationLibrary = null
var _socket: BoneAttachment3D = null
var _mount: Node3D = null
var _bank: Node = null
var _anims: Dictionary = {}

func _ready() -> void:
	var model := (load("res://games/duckov/art/character/palworld_poc/models/Traveler_PoC_Baked.tscn") as PackedScene).instantiate()
	add_child(model)
	for c in model.get_children():
		if c is Skeleton3D:
			_sk = c
			break
	if _sk == null:
		print("COMP no skeleton")
		get_tree().quit(1)
		return
	_bank = Node.new()
	_bank.set_script(load("res://games/duckov/scripts/palworld_anim_bank.gd"))
	add_child(_bank)
	await get_tree().process_frame
	_ap = AnimationPlayer.new()
	model.add_child(_ap)
	_lib = AnimationLibrary.new()
	_ap.add_animation_library("", _lib)
	for cn in CLIPS:
		var a: Animation = _bank.call("get_animation", cn)
		if a != null:
			_anims[cn] = a
			_lib.add_animation(cn, a)
	_socket = BoneAttachment3D.new()
	_socket.bone_name = "weapon_r"
	_sk.add_child(_socket)
	_mount = Node3D.new()
	_socket.add_child(_mount)

	var best_score := 999.0
	var best_y := 0.0
	var y := -180.0
	while y <= 180.0:
		var score := _score(y)
		if score < best_score:
			best_score = score
			best_y = y
		y += 5.0
	print("COMP BEST rotY=%.1f avgAngle=%.1fdeg" % [best_y, best_score])
	# 每个 clip 在最佳值下的单独夹角
	_mount.rotation_degrees.y = best_y
	for cn in CLIPS:
		if not _anims.has(cn):
			continue
		_ap.play(cn, -1, 1.0)
		_ap.seek((_anims[cn] as Animation).length * 0.5, true)
		await get_tree().process_frame
		var gf: Vector3 = _mount.global_transform.basis.z.normalized()
		var dot := gf.dot(Vector3.FORWARD)
		print("COMP   %-34s angle=%.1fdeg" % [cn.substr(cn.find("_Female_")+8), rad_to_deg(acos(clampf(dot,-1.0,1.0)))])
	print("COMP DONE")
	get_tree().quit(0)

func _score(y: float) -> float:
	_mount.rotation_degrees.y = y
	var total := 0.0
	var n := 0
	for cn in CLIPS:
		if not _anims.has(cn):
			continue
		_ap.play(cn, -1, 1.0)
		_ap.seek((_anims[cn] as Animation).length * 0.5, true)
		var gf: Vector3 = _mount.global_transform.basis.z.normalized()
		var dot := gf.dot(Vector3.FORWARD)
		total += rad_to_deg(acos(clampf(dot, -1.0, 1.0)))
		n += 1
	return total / maxf(1.0, float(n))
