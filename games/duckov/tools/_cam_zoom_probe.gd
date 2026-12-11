extends Node3D
## 临时排查：俯视相机靠近 / 进入建筑时机位被拉近（画面放大）与抖动。
## 用法: godot --headless --path <proj> res://games/duckov/tools/_cam_zoom_probe.tscn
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
	var off: Vector3 = cam.get("_offset") as Vector3
	var full := off.length()
	print("[zoom] 默认机位距离 %.2f m  offset=%s" % [full, str(off)])

	var base := player.global_position
	print("[zoom] 出生点 %s" % str(base))
	var zoomed := 0
	var total := 0
	var worst := full
	var worst_at := Vector3.ZERO
	var dir_h := Vector3(off.x, 0.0, off.z).normalized()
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
	var p90 := jumps[int(jumps.size() * 0.9)] if jumps.size() > 0 else 0.0
	print("[zoom] 采样 %d 点，被拉近 %d 点（%.1f%%），最近机位 %.2f m @ %s"
		% [total, zoomed, 100.0 * float(zoomed) / float(total), worst, str(worst_at)])
	print("[zoom] 相邻 %.1f m 采样点的机位跳变：中位 %.2f m，p90 %.2f m，最大 %.2f m"
		% [STEP, jumps[int(jumps.size() * 0.5)] if jumps.size() > 0 else 0.0, p90,
			jumps[jumps.size() - 1] if jumps.size() > 0 else 0.0])

	# 在最差位置沿相机水平方向来回走一小段，看机位是否连续
	var line: Array[float] = []
	var t := -2.0
	while t <= 2.0:
		var p := worst_at + dir_h * t
		cam.set("_smooth_target", p)
		line.append(p.distance_to(cam._avoid_clipping(p + off) as Vector3))
		t += 0.25
	print("[zoom] 沿相机方向 0.25 m 步进扫描：")
	for i in line.size():
		print("   %+5.2f m -> 机位 %6.2f m" % [-2.0 + 0.25 * float(i), line[i]])
	get_tree().quit(0)
