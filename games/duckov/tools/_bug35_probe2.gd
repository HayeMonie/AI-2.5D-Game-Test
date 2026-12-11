extends Node3D

const RENDER_SCENE := "res://games/duckov/scenes/world_render.scn"
const COLLISION_SCENE := "res://games/duckov/scenes/world_collision.scn"


func _ready() -> void:
	await get_tree().process_frame
	var render := (load(RENDER_SCENE) as PackedScene).instantiate() as LevelRender
	add_child(render)
	var collision := (load(COLLISION_SCENE) as PackedScene).instantiate()
	add_child(collision)
	await get_tree().process_frame
	render.apply_instance_data()
	var point := Vector3(457.346, 1.49091, -100.748)
	var nearest: Array[Dictionary] = []
	for name in render.group_names:
		var mmi := render.get_node_or_null(name) as MultiMeshInstance3D
		if mmi == null or mmi.multimesh == null or mmi.multimesh.mesh == null:
			continue
		var mm := mmi.multimesh
		var local := mm.mesh.get_aabb()
		var root_xf := mmi.global_transform
		for i in mm.instance_count:
			var xf := mm.get_instance_transform(i)
			if xf.basis.x.length() < 0.0001:
				continue
			var ab := root_xf * (xf * local)
			var d := ab.get_center().distance_to(point)
			if d < 50.0:
				nearest.append({"group": str(name), "index": i, "d": d,
					"center": ab.get_center(), "size": ab.size})
	nearest.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["d"]) < float(b["d"]))
	for i in range(mini(20, nearest.size())):
		print("[probe2] %s" % str(nearest[i]))
	print("[probe2] near=%d root=%s" % [nearest.size(), str(render.global_transform)])
	get_tree().quit(0)
