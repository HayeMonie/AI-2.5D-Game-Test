extends SceneTree
# Dev tool: sizes up the tucked "ball" the dodge roll has to orbit.
# The mesh AABB is unreliable in this build (see roll_measure.gd for the
# render-based ruler), so the body is approximated by its key bones: the roll
# reads correctly as long as the bones stay inside a sphere that touches the
# ground. Prints, for each candidate tuck:
#   centre of the smallest enclosing sphere, relative to the hip bone
#   its radius, and the lowest bone height above the model origin
#
# Usage: godot --headless --path <proj> --script res://games/duckov/tools/roll_fit.gd

const MODEL := "res://games/duckov/art/character/DuckV2_2.fbx"
const CHAR_SCALE := 108.79469
const M := 1.0 / CHAR_SCALE

const KEY_BONES := [
	"Hip", "Spine.001", "Spine.002", "Spine.003", "Head", "HairTip",
	"Arm.Upper.L", "Arm.Fore.L", "Hand.L", "Arm.Upper.R", "Arm.Fore.R", "Hand.R",
	"Leg.Upper.L", "Leg.Lower.L", "Foot.L.001", "Leg.Upper.R", "Leg.Lower.R", "Foot.R.001",
	"Tail.001", "Tail.002",
]

var _skel_xf := Transform3D.IDENTITY
var _globals := {}


func _initialize() -> void:
	var root := Node3D.new()
	get_root().add_child(root)
	var inst := (load(MODEL) as PackedScene).instantiate() as Node3D
	inst.scale = Vector3(CHAR_SCALE, CHAR_SCALE, CHAR_SCALE)
	root.add_child(inst)
	var skel := _find(inst, "Skeleton3D") as Skeleton3D
	_skel_xf = inst.transform * _xf_from(inst, skel)

	print("=== rest ===")
	_reset(skel)
	_report(skel, "rest")

	print("=== tuck candidates (spine curl / head / legs / arms) ===")
	for k in [0.5, 0.75, 1.0]:
		_reset(skel)
		_tuck(skel, k)
		_report(skel, "tuck %.2f" % k)

	print("=== arm fold: which delta pulls the hand in? ===")
	for d in [Vector3(-60.0, 0.0, 0.0), Vector3(60.0, 0.0, 0.0)]:
		_reset(skel)
		_bend(skel, "Arm.Upper.L", d)
		_bend(skel, "Arm.Fore.L", d)
		var hand: Vector3 = _bone(skel, "Hand.L")
		var hip: Vector3 = _bone(skel, "Hip")
		print("  arm %-22s -> hand=%s dist=%.3f" % [str(d), _s(hand), hand.distance_to(hip)])

	print("=== tighter tuck variants ===")
	_variant(skel, "A base", 22.0, 28.0, 22.0, 40.0, -75.0, -85.0, 0.0)
	_variant(skel, "B stronger", 26.0, 34.0, 30.0, 55.0, -85.0, -95.0, -60.0)
	_variant(skel, "C max", 30.0, 40.0, 35.0, 65.0, -95.0, -105.0, -75.0)

	print("=== tuck + hip lowered to rolling height ===")
	for k in [0.75]:
		for lift in [0.0, 0.15, 0.30]:
			_reset(skel)
			_tuck(skel, k)
			_lift(skel, lift)
			_report(skel, "tuck %.2f hip %+.2f" % [k, lift])
	quit(0)


func _reset(skel: Skeleton3D) -> void:
	for i in skel.get_bone_count():
		skel.reset_bone_pose(i)
	_globals.clear()


func _bend(skel: Skeleton3D, bone: String, deg: Vector3) -> void:
	var i: int = skel.find_bone(bone)
	if i < 0:
		return
	var dq := Quaternion.from_euler(Vector3(deg_to_rad(deg.x), deg_to_rad(deg.y), deg_to_rad(deg.z)))
	skel.set_bone_pose_rotation(i, skel.get_bone_rest(i).basis.get_rotation_quaternion() * dq)
	_globals.clear()


func _lift(skel: Skeleton3D, metres: float) -> void:
	var i: int = skel.find_bone("Hip")
	skel.set_bone_pose_position(i, skel.get_bone_rest(i).origin + Vector3(0.0, metres * M, 0.0))
	_globals.clear()


# Curled into a ball. Signs were measured with this tool: positive spine / head
# bend the trunk forward, negative leg deltas fold the legs up and forward.
func _tuck(skel: Skeleton3D, k: float) -> void:
	_bend(skel, "Spine.001", Vector3(22.0 * k, 0.0, 0.0))
	_bend(skel, "Spine.002", Vector3(28.0 * k, 0.0, 0.0))
	_bend(skel, "Spine.003", Vector3(22.0 * k, 0.0, 0.0))
	_bend(skel, "Head", Vector3(40.0 * k, 0.0, 0.0))
	_bend(skel, "Leg.Upper.L", Vector3(-75.0 * k, 0.0, 0.0))
	_bend(skel, "Leg.Upper.R", Vector3(-75.0 * k, 0.0, 0.0))
	_bend(skel, "Leg.Lower.L", Vector3(-85.0 * k, 0.0, 0.0))
	_bend(skel, "Leg.Lower.R", Vector3(-85.0 * k, 0.0, 0.0))
	_bend(skel, "Arm.Upper.L", Vector3(-45.0 * k, 0.0, 30.0 * k))
	_bend(skel, "Arm.Upper.R", Vector3(-45.0 * k, 0.0, -30.0 * k))
	_bend(skel, "Tail.001", Vector3(-25.0 * k, 0.0, 0.0))
	_globals.clear()


func _report(skel: Skeleton3D, label: String) -> void:
	var hip: Vector3 = _bone(skel, "Hip")
	var lo := Vector3(1e9, 1e9, 1e9)
	var hi := Vector3(-1e9, -1e9, -1e9)
	for b in KEY_BONES:
		var p: Vector3 = _bone(skel, b as String)
		lo = lo.min(p)
		hi = hi.max(p)
	var c := (lo + hi) * 0.5
	var r := 0.0
	for b in KEY_BONES:
		r = maxf(r, (_bone(skel, b as String)).distance_to(c))
	print("  %-22s hip=%s  low=%.3f  centre-hip=%s  r=%.3f  head=%s foot=%s tail=%s" % [
		label, _s(hip), lo.y, _s(c - hip), r,
		_s(_bone(skel, "Head")), _s(_bone(skel, "Foot.L.001")), _s(_bone(skel, "Tail.002"))])


func _variant(skel: Skeleton3D, label: String, s1: float, s2: float, s3: float,
		hd: float, lu: float, ll: float, af: float) -> void:
	_reset(skel)
	_bend(skel, "Spine.001", Vector3(s1, 0.0, 0.0))
	_bend(skel, "Spine.002", Vector3(s2, 0.0, 0.0))
	_bend(skel, "Spine.003", Vector3(s3, 0.0, 0.0))
	_bend(skel, "Head", Vector3(hd, 0.0, 0.0))
	_bend(skel, "Leg.Upper.L", Vector3(lu, 0.0, 0.0))
	_bend(skel, "Leg.Upper.R", Vector3(lu, 0.0, 0.0))
	_bend(skel, "Leg.Lower.L", Vector3(ll, 0.0, 0.0))
	_bend(skel, "Leg.Lower.R", Vector3(ll, 0.0, 0.0))
	_bend(skel, "Arm.Upper.L", Vector3(-50.0, 0.0, 35.0))
	_bend(skel, "Arm.Upper.R", Vector3(-50.0, 0.0, -35.0))
	if af != 0.0:
		_bend(skel, "Arm.Fore.L", Vector3(af, 0.0, 0.0))
		_bend(skel, "Arm.Fore.R", Vector3(af, 0.0, 0.0))
	_report(skel, label)


func _s(v: Vector3) -> String:
	return "(%6.3f,%6.3f,%6.3f)" % [v.x, v.y, v.z]


func _bone(skel: Skeleton3D, bone: String) -> Vector3:
	var idx: int = skel.find_bone(bone)
	if idx < 0:
		return Vector3.ZERO
	return _skel_xf * _global(skel, idx).origin


func _global(skel: Skeleton3D, idx: int) -> Transform3D:
	if _globals.has(idx):
		return _globals[idx] as Transform3D
	var p: int = skel.get_bone_parent(idx)
	var g: Transform3D = skel.get_bone_pose(idx)
	if p >= 0:
		g = _global(skel, p) * g
	_globals[idx] = g
	return g


func _xf_from(from: Node, target: Node) -> Transform3D:
	var chain: Array = []
	var cur := target
	while cur != null and cur != from:
		chain.append(cur)
		cur = cur.get_parent()
	var xf := Transform3D.IDENTITY
	for i in range(chain.size() - 1, -1, -1):
		xf = xf * (chain[i] as Node3D).transform
	return xf


func _find(root_node: Node, cls: String) -> Node:
	if root_node.get_class() == cls:
		return root_node
	for c in root_node.get_children():
		var r := _find(c, cls)
		if r != null:
			return r
	return null
