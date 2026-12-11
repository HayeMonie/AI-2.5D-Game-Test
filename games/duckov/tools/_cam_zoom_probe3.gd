extends Node3D
## 临时排查 3（修完之后）：同一片区域再扫一遍，并按 60 帧模拟"走过去"看有没有抖动。
## 用法: godot --headless --path <proj> res://games/duckov/tools/_cam_zoom_probe3.tscn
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
	var worst := _scan(Vector3(cx, 0.0, cz), th, cam)
	_walk(worst, cam)
	get_tree().quit(0)


func _scan(base: Vector3, th: Resource, cam: Node3D) -> Vector3:
	var off: Vector3 = cam.get("_offset") as Vector3
	var full := off.length()
	var dir_h := Vector3(off.x, 0.0, off.z).normalized()
	var zoomed := 0
	var total := 0
	var worst := full
	var worst_at := base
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
	print("[zoom3] 中心 %s：默认机位 %.2f m" % [str(base), full])
	print("[zoom3] 采样 %d 点，被拉近 %d 点（%.1f%%），最近机位 %.2f m @ %s"
		% [total, zoomed, 100.0 * float(zoomed) / float(total), worst, str(worst_at)])
	print("[zoom3] 隔 %.1f m 的机位跳变：最大 %.2f m（修复前 14.20）"
		% [STEP, jumps[jumps.size() - 1] if jumps.size() > 0 else 0.0])

	# 沿相机方向穿过这个点走一遍：每帧 0.12 m（≈7 m/s），看实际机位是否平滑
	var line: Array[float] = []
	var d2 := -3.0
	while d2 <= 3.0:
		var p := worst_at + dir_h * d2
		cam.set("_smooth_target", p)
		line.append(p.distance_to(cam._avoid_clipping(p + off) as Vector3))
		d2 += 0.25
	print("[zoom3] 穿过最差点、沿相机方向每 0.25 m 采样：")
	for i in line.size():
		print("   %+5.2f m -> 目标机位 %6.2f m" % [-3.0 + 0.25 * float(i), line[i]])
	return worst_at


func _walk(worst_at: Vector3, cam: Node3D) -> void:
	var off: Vector3 = cam.get("_offset") as Vector3
	var full := off.length()
	var dir_h := Vector3(off.x, 0.0, off.z).normalized()
	var delta := 1.0 / 60.0
	var prev := -1.0
	var worst_step := 0.0
	var lo := full
	var hi := 0.0
	var p := worst_at - dir_h * 6.0
	for i in 160:
		p += dir_h * 0.12
		cam.set("_smooth_target", p)
		var d: float = cam._step_clip(delta, full)
		if prev >= 0.0:
			worst_step = maxf(worst_step, absf(d - prev))
		prev = d
		lo = minf(lo, d)
		hi = maxf(hi, d)
	print("[zoom3] 走过去（160 帧 × 0.12 m）：机位 %.2f ~ %.2f m，单帧最大变化 %.3f m"
		% [lo, hi, worst_step])
