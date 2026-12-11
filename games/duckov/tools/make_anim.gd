extends SceneTree
# Regenerates the six duck clips.
#
# IMPORTANT: a Skeleton3D bone track REPLACES the bone pose, so every key has to
# carry the bone's rest pose plus the animated delta:
#   position = rest_pos + delta
#   rotation = rest_quat * delta_quat
# Writing zeros (the previous version) collapses the whole rig.
# The FBX-local unit is tiny: the character is ~0.0162 units tall and player.tscn
# scales it by 108.79, so 1 local unit = 108.79 m. DELTA_* below are in metres and
# get converted with 1.0 / CHAR_SCALE.
#
# Usage: godot --headless --path <proj> --script res://games/duckov/tools/make_anim.gd
const MODEL := "res://games/duckov/art/character/DuckV2_2.fbx"
const OUT_DIR := "res://games/duckov/anim/"
const CHAR_SCALE := 108.79469
const SKELETON_PATH := "Duck/Art/DuckV2_2/Skeleton3D"
# Roll geometry, measured with tools/roll_fit.gd and tools/roll_measure.gd:
#   hip bone rest height      0.513 m above the model origin
#   feet (lowest mesh point)  0.427 m  -> the model origin sits on the floor and
#                                        the duck stands 0.43 m above it
#   tucked ball, centre offset from the hip   (0, +0.20, +0.15)
#   tucked ball, enclosing radius             ~0.55 m
const DODGE_LEN := 0.35
const HIP_REST_Y := 0.513
const ROLL_CENTER_Y := 0.66
const ROLL_C := Vector3(0.0, 0.11, 0.06)
# 翻滚中髋骨要抬多高（米），按转动相位 s=转角/360 取值、控制点之间线性插值。
# 蜷起来的鸭子不是球：转到侧躺（约 1/4 圈）时它朝下的伸展最长，所以抬升在那附近
# 最高；倒着过来时短一些。数值是按 tools/roll_measure 的渲染轮廓实测标定的，
# 目标是让轮廓底一直贴着可视地面（模型空间 y≈0.424）。
const ROLL_LIFT_KEYS := [
	Vector2(0.00, 0.00), Vector2(0.05, 0.06), Vector2(0.11, 0.34),
	Vector2(0.22, 0.60), Vector2(0.38, 0.36), Vector2(0.55, 0.25),
	Vector2(0.71, 0.30), Vector2(0.87, 0.10), Vector2(1.00, 0.00)]
const B := {
	"hip": "Hip", "spine2": "Spine.002",
	"spine1": "Spine.001", "spine3": "Spine.003",
	"legUL": "Leg.Upper.L", "legLL": "Leg.Lower.L", "footL1": "Foot.L.001",
	"legUR": "Leg.Upper.R", "legLR": "Leg.Lower.R", "footR1": "Foot.R.001",
	"armUpperL": "Arm.Upper.L", "armUpperR": "Arm.Upper.R",
	"armForeL": "Arm.Fore.L", "armForeR": "Arm.Fore.R",
	"head": "Head", "tail1": "Tail.001", "tail2": "Tail.002",
}
# metres -> FBX-local units
const M := 1.0 / CHAR_SCALE
var _rest_pos := {}
var _rest_quat := {}
var _out_count := 0
func _initialize() -> void:
	var ps := load(MODEL) as PackedScene
	var inst := ps.instantiate()
	root.add_child(inst)
	var skel := _find(inst, "Skeleton3D") as Skeleton3D
	if skel == null:
		push_error("no skeleton in " + MODEL)
		quit(1)
		return
	for key in B:
		var bone: String = B[key] as String
		var idx: int = skel.find_bone(bone)
		if idx < 0:
			push_error("bone not found: " + bone)
			quit(1)
			return
		var rest: Transform3D = skel.get_bone_rest(idx)
		_rest_pos[bone] = rest.origin
		_rest_quat[bone] = rest.basis.get_rotation_quaternion()
	_build_idle()
	_build_walk("Walk_Forward", 0.40, "forward")
	_build_walk("Walk_Backward", 0.38, "backward")
	_build_walk("Walk_Left", 0.32, "left")
	_build_walk("Walk_Right", 0.30, "right")
	_build_dodge_roll()
	print("generated %d clips -> %s" % [_out_count, OUT_DIR])
	quit(0)
func _mk(name: String, length: float, loop: bool) -> Animation:
	var a := Animation.new()
	a.resource_name = name
	a.length = length
	a.loop_mode = Animation.LOOP_LINEAR if loop else Animation.LOOP_NONE
	return a
func _save(a: Animation, filename: String) -> void:
	var path := OUT_DIR + filename
	var err: int = ResourceSaver.save(a, path)
	if err != OK:
		push_error("save failed %s (err=%d)" % [path, err])
	else:
		_out_count += 1
		print("  -> %s len=%.2f tracks=%d" % [path, a.length, a.get_track_count()])
# keys: Array of [time, rot_degrees Vector3, delta_pos Vector3 (metres, can be null)]
func _track(a: Animation, bone: String, keys: Array) -> void:
	var path := SKELETON_PATH + ":" + bone
	var ti: int = a.add_track(Animation.TYPE_POSITION_3D)
	a.track_set_path(ti, NodePath(path))
	var ri: int = a.add_track(Animation.TYPE_ROTATION_3D)
	a.track_set_path(ri, NodePath(path))
	var rp: Vector3 = _rest_pos[bone] as Vector3
	var rq: Quaternion = _rest_quat[bone] as Quaternion
	for k in keys:
		var t: float = k[0] as float
		var rot: Vector3 = k[1] as Vector3
		var d: Vector3 = (k[2] as Vector3) if k.size() > 2 else Vector3.ZERO
		var dq := Quaternion.from_euler(Vector3(deg_to_rad(rot.x), deg_to_rad(rot.y), deg_to_rad(rot.z)))
		a.track_insert_key(ti, t, rp + d * M)
		a.track_insert_key(ri, t, rq * dq)
func _build_idle() -> void:
	var a := _mk("Idle", 0.14, true)
	var steps := 7
	var hip: Array = []
	var spine: Array = []
	var head: Array = []
	var tail1: Array = []
	var tail2: Array = []
	var armL: Array = []
	var armR: Array = []
	for i in steps + 1:
		var ph: float = float(i) / float(steps)
		var t: float = ph * 0.14
		var w: float = sin(ph * TAU)
		var w2: float = sin(ph * TAU + PI * 0.5)
		hip.append([t, Vector3(0.0, 0.0, 0.0), Vector3(0.0, 0.03 * w, 0.0)])
		spine.append([t, Vector3(1.2 * w, 0.0, 0.0)])
		head.append([t, Vector3(-1.0 * w2, 2.0 * w, 0.0)])
		tail1.append([t, Vector3(0.0, 6.0 * w, 0.0)])
		tail2.append([t, Vector3(0.0, 8.0 * w2, 0.0)])
		armL.append([t, Vector3(0.0, 0.0, -3.0 * w)])
		armR.append([t, Vector3(0.0, 0.0, 3.0 * w)])
	_track(a, B.hip, hip)
	_track(a, B.spine2, spine)
	_track(a, B.head, head)
	_track(a, B.tail1, tail1)
	_track(a, B.tail2, tail2)
	_track(a, B.armUpperL, armL)
	_track(a, B.armUpperR, armR)
	_save(a, "idle.tres")
func _build_walk(clip_name: String, length: float, mode: String) -> void:
	var a := _mk(clip_name, length, true)
	var steps: int = int(round(length * 50.0))
	var amp: float = -1.0 if mode == "backward" else 1.0
	var hip: Array = []
	var spine: Array = []
	var legUL: Array = []
	var legLL: Array = []
	var legUR: Array = []
	var legLR: Array = []
	var footL: Array = []
	var footR: Array = []
	var armL: Array = []
	var armR: Array = []
	var head: Array = []
	var tail1: Array = []
	for i in steps + 1:
		var ph: float = float(i) / float(steps)
		var t: float = ph * length
		var w: float = sin(ph * TAU)
		var w2: float = sin(ph * TAU + PI)
		var bob: float = absf(sin(ph * TAU * 2.0))
		var swing: float = 1.0
		var sway: float = 0.0
		if mode == "left" or mode == "right":
			sway = 5.0 * (1.0 if mode == "left" else -1.0) * w
			swing = 0.6
		hip.append([t,
			Vector3(0.0, 6.0 * w + sway, 3.0 * w),
			Vector3(0.0, 0.045 * bob, 0.0)])
		spine.append([t, Vector3(2.0 * amp, 0.0, -2.0 * w)])
		legUL.append([t, Vector3(-22.0 * amp * w * swing, 0.0, 0.0)])
		legUR.append([t, Vector3(-22.0 * amp * w2 * swing, 0.0, 0.0)])
		legLL.append([t, Vector3(18.0 * maxf(0.0, -w) + 6.0 * maxf(0.0, w), 0.0, 0.0)])
		legLR.append([t, Vector3(18.0 * maxf(0.0, -w2) + 6.0 * maxf(0.0, w2), 0.0, 0.0)])
		footL.append([t, Vector3(10.0 * w, 0.0, 0.0)])
		footR.append([t, Vector3(10.0 * w2, 0.0, 0.0)])
		armL.append([t, Vector3(20.0 * amp * w2 * swing, 0.0, 0.0)])
		armR.append([t, Vector3(20.0 * amp * w * swing, 0.0, 0.0)])
		head.append([t, Vector3(-2.0 * bob, 1.5 * w, 0.0)])
		tail1.append([t, Vector3(0.0, 7.0 * w, 0.0)])
	_track(a, B.hip, hip)
	_track(a, B.spine2, spine)
	_track(a, B.legUL, legUL)
	_track(a, B.legLL, legLL)
	_track(a, B.legUR, legUR)
	_track(a, B.legLR, legLR)
	_track(a, B.footL1, footL)
	_track(a, B.footR1, footR)
	_track(a, B.armUpperL, armL)
	_track(a, B.armUpperR, armR)
	_track(a, B.head, head)
	_track(a, B.tail1, tail1)
	_save(a, clip_name.to_lower() + ".tres")
# A forward combat roll. The body curls into a ball and the hip rides around the
# centre of that ball, which stays ROLL_CENTER_Y above the ground and travels
# with the character - so the silhouette rolls over the ground instead of
# spinning around the feet. 360 deg over DODGE_LEN matches the 3.33 m the dodge
# covers (2*pi*0.55 = 3.45 m), so the roll barely skids.
# Bone signs were measured with tools/roll_fit.gd: positive spine / head bend the
# trunk forward, negative leg deltas fold the legs up and forward.
func _build_dodge_roll() -> void:
	var a := _mk("DodgeRoll_Forward", DODGE_LEN, false)
	var steps := 28
	var hip: Array = []
	var spine1: Array = []
	var spine2: Array = []
	var spine3: Array = []
	var legUL: Array = []
	var legUR: Array = []
	var legLL: Array = []
	var legLR: Array = []
	var armL: Array = []
	var armR: Array = []
	var foreL: Array = []
	var foreR: Array = []
	var head: Array = []
	var tail1: Array = []
	for i in steps + 1:
		var u: float = float(i) / float(steps)
		var t: float = u * DODGE_LEN
		# how far the body is curled into a ball, 0..1
		var k: float = smoothstep(0.03, 0.16, u) * (1.0 - smoothstep(0.66, 0.92, u))
		# rolled fraction: constant angular speed matches the constant dash speed
		var s: float = clampf((u - 0.05) / 0.70, 0.0, 1.0)
		var th: float = deg_to_rad(360.0 * s)
		var lift: float = _roll_lift(s)
		var cy: float = ROLL_C.y
		var cz: float = ROLL_C.z
		# hip = ball centre - rotation * (centre offset in body space)
		var orbit_y: float = ROLL_CENTER_Y - (cy * cos(th) - cz * sin(th))
		var orbit_z: float = -(cy * sin(th) + cz * cos(th))
		var dy: float = k * (orbit_y - HIP_REST_Y)
		var dz: float = k * orbit_z
		dy += lift
		hip.append([t, Vector3(360.0 * s, 0.0, 0.0), Vector3(0.0, dy, dz)])
		spine1.append([t, Vector3(26.0 * k, 0.0, 0.0)])
		spine2.append([t, Vector3(34.0 * k, 0.0, 0.0)])
		spine3.append([t, Vector3(30.0 * k, 0.0, 0.0)])
		head.append([t, Vector3(55.0 * k, 0.0, 0.0)])
		legUL.append([t, Vector3(-85.0 * k, 0.0, 0.0)])
		legUR.append([t, Vector3(-85.0 * k, 0.0, 0.0)])
		legLL.append([t, Vector3(-95.0 * k, 0.0, 0.0)])
		legLR.append([t, Vector3(-95.0 * k, 0.0, 0.0)])
		armL.append([t, Vector3(-50.0 * k, 0.0, 35.0 * k)])
		armR.append([t, Vector3(-50.0 * k, 0.0, -35.0 * k)])
		foreL.append([t, Vector3(-60.0 * k, 0.0, 0.0)])
		foreR.append([t, Vector3(-60.0 * k, 0.0, 0.0)])
		tail1.append([t, Vector3(-25.0 * k, 0.0, 0.0)])
	_track(a, B.hip, hip)
	_track(a, B.spine1, spine1)
	_track(a, B.spine2, spine2)
	_track(a, B.spine3, spine3)
	_track(a, B.legUL, legUL)
	_track(a, B.legUR, legUR)
	_track(a, B.legLL, legLL)
	_track(a, B.legLR, legLR)
	_track(a, B.armUpperL, armL)
	_track(a, B.armUpperR, armR)
	_track(a, B.armForeL, foreL)
	_track(a, B.armForeR, foreR)
	_track(a, B.head, head)
	_track(a, B.tail1, tail1)
	_save(a, "dodgeroll_forward.tres")


# 翻滚抬升曲线：控制点之间线性插值
func _roll_lift(s: float) -> float:
	if s <= (ROLL_LIFT_KEYS[0] as Vector2).x:
		return (ROLL_LIFT_KEYS[0] as Vector2).y
	for i in ROLL_LIFT_KEYS.size() - 1:
		var a := ROLL_LIFT_KEYS[i] as Vector2
		var b := ROLL_LIFT_KEYS[i + 1] as Vector2
		if s <= b.x:
			return lerpf(a.y, b.y, (s - a.x) / maxf(b.x - a.x, 1e-6))
	return (ROLL_LIFT_KEYS[ROLL_LIFT_KEYS.size() - 1] as Vector2).y


func _find(root_node: Node, cls: String) -> Node:
	if root_node.get_class() == cls:
		return root_node
	for c in root_node.get_children():
		var r := _find(c, cls)
		if r != null:
			return r
	return null
