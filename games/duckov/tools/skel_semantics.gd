extends SceneTree
# Tiny experiment: how does Skeleton3D expose an animated bone pose in 4.7?

const MODEL := "res://games/duckov/art/character/DuckV2_2.fbx"
const SCALE := 108.79469


func _initialize() -> void:
	var inst := (load(MODEL) as PackedScene).instantiate() as Node3D
	get_root().add_child(inst)
	var skel := _find(inst, "Skeleton3D") as Skeleton3D
	var hi: int = skel.find_bone("Hip")
	print("parent of Hip = %d, bones=%d" % [skel.get_bone_parent(hi), skel.get_bone_count()])
	print("rest      = ", str(skel.get_bone_rest(hi).origin))
	print("pose_pos  = ", str(skel.get_bone_pose_position(hi)))
	print("pose      = ", str(skel.get_bone_pose(hi).origin))
	print("global    = ", str(skel.get_bone_global_pose(hi).origin))
	skel.set_bone_pose_position(hi, Vector3(0.0, 0.5, 0.0))
	print("--- after set (no force) ---")
	print("pose_pos  = ", str(skel.get_bone_pose_position(hi)))
	print("pose      = ", str(skel.get_bone_pose(hi).origin))
	print("global    = ", str(skel.get_bone_global_pose(hi).origin))
	skel.force_update_all_bone_transforms()
	print("--- after force_update ---")
	print("pose      = ", str(skel.get_bone_pose(hi).origin))
	print("global    = ", str(skel.get_bone_global_pose(hi).origin))
	print("global_no_override = ", str(skel.get_bone_global_pose(hi).origin))
	quit(0)


func _find(n: Node, cls: String) -> Node:
	if n.get_class() == cls:
		return n
	for c in n.get_children():
		var r := _find(c, cls)
		if r != null:
			return r
	return null
