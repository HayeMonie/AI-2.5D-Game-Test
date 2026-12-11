extends Node3D
## 临时排查 4：专门看"屋子里面"（头顶有天花板 / 屋顶）的机位距离。
## 用法: godot --headless --path <proj> res://games/duckov/tools/_cam_zoom_probe4.tscn
const MAIN := "res://games/duckov/scenes/main.tscn"
const TERRAIN := "res://games/duckov/data/terrain_height_world.res"
const STEP := 2.0
const RANGE := 60.0


func _ready() -> void:
	var packed := load(MAIN) as PackedScene
	var main := packed.instantiate()
	add_child(main)
	var player := main.get_node("Player") as Node3D
	var cam := main.get_node("Camera3D") as Node3D
	for i in 150:
		await get_tree().physics_frame
	main.set_process(false)
	player.set_physics_process(false)
	_scan(player.global_position, load(TERRAIN) as Resource, cam)
	get_tree().quit(0)


func _scan(base: Vector3, th: Resource, cam: Node3D) -> void:
	var off: Vector3 = cam.get("_offset") as Vector3
	var full := off.length()
	var space := get_world_3d().direct_space_state
	var indoor := 0
	var zoomed := 0
	var worst := full
	var worst_at := base
	var x := -RANGE
	while x <= RANGE:
		var z := -RANGE
		while z <= RANGE:
			var p := Vector3(base.x + x, 0.0, base.z + z)
			p.y = float(th.call("height_at", p.x, p.z))
			# 头顶 0.5 ~ 12 m 之间有东西 = 站在屋里 / 屋檐下
			var up := PhysicsRayQueryParameters3D.create(
				p + Vector3(0.0, 0.5, 0.0), p + Vector3(0.0, 12.0, 0.0),
				FeelTuning.CAM_COLLIDE_MASK)
			up.collide_with_bodies = true
			if space.intersect_ray(up).is_empty():
				z += STEP
				continue
			indoor += 1
			cam.set("_smooth_target", p)
			var d := p.distance_to(cam._avoid_clipping(p + off) as Vector3)
			if d < full - 0.5:
				zoomed += 1
			if d < worst:
				worst = d
				worst_at = p
			z += STEP
		x += STEP
	print("[zoom4] 头顶有遮挡的位置 %d 个" % indoor)
	print("[zoom4] 其中被拉近 %d 个，最近机位 %.2f m @ %s（默认 %.2f m）"
		% [zoomed, worst, str(worst_at), full])
