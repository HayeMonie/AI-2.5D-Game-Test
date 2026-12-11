extends Node3D
## 临时排查 2：换一个中心（建筑密集区）再扫一遍机位拉近情况。
## 用法: godot --headless --path <proj> res://games/duckov/tools/_cam_zoom_probe2.tscn -- 980 -400
const MAIN := "res://games/duckov/scenes/main.tscn"
const TERRAIN := "res://games/duckov/data/terrain_height_world.res"
const STEP := 3.0
const RANGE := 42.0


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
	var th := load(TERRAIN) as Resource
	var args := OS.get_cmdline_user_args()
	var cx := float(args[0]) if args.size() > 0 else player.global_position.x
	var cz := float(args[1]) if args.size() > 1 else player.global_position.z
	_scan(Vector3(cx, 0.0, cz), th, cam)
	get_tree().quit(0)


func _scan(base: Vector3, th: Resource, cam: Node3D) -> void:
	var off: Vector3 = cam.get("_offset") as Vector3
	var full := off.length()
	print("[zoom2] 中心 %s，默认机位 %.2f m" % [str(base), full])
	var zoomed := 0
	var total := 0
	var worst := full
	var worst_at := Vector3.ZERO
	var jumps: Array[float] = []
	var prev_row: Array[float] = []
	var first := true
	var x := -RANGE
	while x <= RANGE:
		var row: Array[float] = []
		var z := -RANGE
		while z <= RANGE:
			var p := Vector3(base.x + x, 0.0, base.z + z)
			p.y = float(th.call("height_at", p.x, p.z))
			cam.set("_smooth_target", p)
			var d := p.distance_to(cam._avoid_clipping(p + off) as Vector3)
			total += 1
			if d < full - 0.5:
				zoomed += 1
			if d < worst:
				worst = d
				worst_at = p
			row.append(d)
			z += STEP
		if not first:
			for i in row.size():
				jumps.append(absf(row[i] - prev_row[i]))
		prev_row = row
		first = false
		x += STEP
	jumps.sort()
	print("[zoom2] 采样 %d 点，被拉近 %d 点（%.1f%%），最近机位 %.2f m @ %s"
		% [total, zoomed, 100.0 * float(zoomed) / float(total), worst, str(worst_at)])
	print("[zoom2] 相邻 %.1f m 的机位跳变：p50 %.2f m，p90 %.2f m，最大 %.2f m"
		% [STEP, jumps[int(jumps.size() * 0.5)] if jumps.size() > 0 else 0.0,
			jumps[int(jumps.size() * 0.9)] if jumps.size() > 0 else 0.0,
			jumps[jumps.size() - 1] if jumps.size() > 0 else 0.0])
