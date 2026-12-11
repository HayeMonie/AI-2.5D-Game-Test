extends Node3D
## 地形验收：
##   1) 高度场 vs 物理：网格打射线，比对 HeightMapShape3D 的实际碰撞高度
##      （这一步专门验证碰撞体的缩放/原点有没有算错）；
##   2) 覆盖率：区域内还有没有"脚下没地面"的地方；
##   3) 行走：从出生点朝 8 个方向各走 3 秒，看有没有卡住 / 掉出世界；
##   4) 坡度：统计高度场里超过角色上台能力的坎和超过 50 度的陡坡。
## 用法: godot --headless --path <proj> res://games/duckov/tools/verify_terrain.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const GRID_STEP := 10.0
const RAY_TOP := 200.0
const RAY_BOTTOM := -120.0
const SETTLE_FRAMES := 30
const WALK_FRAMES := 180
const STUCK_SPEED := 0.4
const VOID_Y := -20.0
const KEYS := [
	{"name": "-Z (W)", "keys": [KEY_W]},
	{"name": "+Z (S)", "keys": [KEY_S]},
	{"name": "-X (A)", "keys": [KEY_A]},
	{"name": "+X (D)", "keys": [KEY_D]},
	{"name": "-Z-X (W+A)", "keys": [KEY_W, KEY_A]},
	{"name": "-Z+X (W+D)", "keys": [KEY_W, KEY_D]},
	{"name": "+Z-X (S+A)", "keys": [KEY_S, KEY_A]},
	{"name": "+Z+X (S+D)", "keys": [KEY_S, KEY_D]},
]

var _player: Player = null
## 用 Node3D 而不是 class_name Terrain：新脚本的全局类缓存没刷新时会解析失败
var _terrain: Node3D = null
var _space: PhysicsDirectSpaceState3D = null
var _index := 0
var _timer := 0
var _start := Vector3.ZERO
var _prev := Vector3.ZERO
var _stuck := 0
var _air := 0
var _min_y := 1e9
var _max_y := -1e9
var _stuck_at := Vector3.ZERO
var _block_name := ""


func _ready() -> void:
	var game := (load(MAIN) as PackedScene).instantiate()
	add_child(game)
	_player = game.get_node("Player") as Player
	_terrain = game.get_node("Terrain") as Node3D
	_space = get_world_3d().direct_space_state
	_start = _player.global_position
	print("[vterr] spawn=%s terrain=%s" % [str(_start), str(_terrain != null)])
	_grid_check()


## 1+2：网格打射线，比对碰撞高度与高度场，并统计空洞。
func _grid_check() -> void:
	if _terrain == null:
		print("[vterr] 没有 Terrain 节点，跳过")
		return
	var rect: Rect2 = _terrain.data.world_rect
	var worst := 0.0
	var worst_at := Vector2.ZERO
	var mism := 0
	var voids := 0
	var n := 0
	var x: float = rect.position.x
	while x <= rect.end.x:
		var z: float = rect.position.y
		while z <= rect.end.y:
			var q := PhysicsRayQueryParameters3D.create(
				Vector3(x, RAY_TOP, z), Vector3(x, RAY_BOTTOM, z), 1)
			q.collide_with_bodies = true
			var r := _space.intersect_ray(q)
			n += 1
			if r.is_empty():
				voids += 1
			else:
				var hy: float = (r["position"] as Vector3).y
				var ty: float = _terrain.height_at(x, z)
				# 射线可能先打到建筑屋顶 / 栏杆，所以只统计"比地形低"的情况之外的偏差
				var diff: float = hy - ty
				if diff > worst:
					worst = diff
					worst_at = Vector2(x, z)
				if absf(diff) > 0.25:
					mism += 1
			z += GRID_STEP
		x += GRID_STEP
	print("[vterr] 网格 %d 点: 无地面(空洞) %d (%.2f%%)  高度偏差 >0.25 m 的点 %d  最大正偏差 %.2f @ %s" % [
		n, voids, 100.0 * float(voids) / float(maxi(n, 1)), mism, worst, str(worst_at)])
	_slope_check()


## 4：高度场自身的坡度统计
func _slope_check() -> void:
	var data = _terrain.data
	var cell: float = data.cell_size
	var bad := 0
	var steep := 0
	var edges := 0
	for j in range(data.depth - 1):
		for i in range(data.width - 1):
			var h0: float = data.heights[i + j * data.width]
			for d in [Vector2i(1, 0), Vector2i(0, 1)]:
				var h1: float = data.heights[(i + d.x) + (j + d.y) * data.width]
				var dh: float = absf(h1 - h0)
				edges += 1
				if dh > 0.6:
					bad += 1
				if dh / cell > 1.19:  # tan(50 度)，超过就爬不上去
					steep += 1
	print("[vterr] 高度场: 落差 >0.6 m 的边 %d/%d (%.2f%%)，坡度 >50 度的边 %d (%.2f%%)" % [
		bad, edges, 100.0 * float(bad) / float(maxi(edges, 1)),
		steep, 100.0 * float(steep) / float(maxi(edges, 1))])


func _physics_process(_delta: float) -> void:
	if _index >= KEYS.size():
		print("[vterr] 行走测试结束")
		get_tree().quit(0)
		return
	_timer += 1
	var d: Dictionary = KEYS[_index] as Dictionary
	if _timer == 1:
		_player.global_position = _start
		_player.velocity = Vector3.ZERO
		_prev = _player.global_position
		_stuck = 0
		_air = 0
		_stuck_at = Vector3.ZERO
		_block_name = ""
		_min_y = 1e9
		_max_y = -1e9
	if _timer == SETTLE_FRAMES:
		for k in (d["keys"] as Array):
			_key(k as int, true)
		_prev = _player.global_position
	if _timer > SETTLE_FRAMES and _timer < SETTLE_FRAMES + WALK_FRAMES:
		var p := _player.global_position
		_min_y = minf(_min_y, p.y)
		_max_y = maxf(_max_y, p.y)
		if not _player.is_on_floor():
			_air += 1
		var flat := Vector2(p.x - _prev.x, p.z - _prev.z).length()
		if flat < STUCK_SPEED / 60.0:
			_stuck += 1
			if _stuck == 12:
				_stuck_at = p
				_block_name = _probe_block(d as Dictionary)
		_prev = p
	if _timer == SETTLE_FRAMES + WALK_FRAMES:
		for k in (d["keys"] as Array):
			_key(k as int, false)
		var p2 := _player.global_position
		var dist := Vector2(p2.x - _start.x, p2.z - _start.z).length()
		var want := 4.5 * (float(WALK_FRAMES) / 60.0)
		var fell: bool = _min_y < VOID_Y
		print("[vterr] %-10s 走了 %5.2f m / %.1f (%.0f%%)  y=(%.2f, %.2f) 卡住 %d 帧 离地 %d 帧 %s%s" % [
			d["name"], dist, want, 100.0 * dist / want, _min_y, _max_y,
			_stuck, _air, "BLOCKED " if dist < want * 0.4 else "",
			"掉出世界!" if fell else ""])
		_index += 1
		_timer = 0
		if _stuck > 12:
			print("[vterr]   堵点 %s 前方撞到 %s" % [str(_stuck_at), _block_name])


## 卡住时往前方打一条射线，判断挡路的是建筑/栅栏还是地形本身的坡度。
func _probe_block(d: Dictionary) -> String:
	var dir := Vector3.ZERO
	for k in (d["keys"] as Array):
		match k as int:
			KEY_W: dir.z -= 1.0
			KEY_S: dir.z += 1.0
			KEY_A: dir.x -= 1.0
			KEY_D: dir.x += 1.0
	if dir.length_squared() < 0.01:
		return ""
	dir = dir.normalized()
	var base := _stuck_at + Vector3.UP * 0.9
	var q := PhysicsRayQueryParameters3D.create(base, base + dir * 1.2, 1)
	q.collide_with_bodies = true
	var r := _space.intersect_ray(q)
	if r.is_empty():
		return "(前方 1.2 m 无碰撞：地形坡度或台阶没迈上去)"
	var c := r["collider"] as Node3D
	if c == null:
		return "?"
	var par := c.get_parent()
	return "%s / %s" % [par.name if par != null else "?", c.name]


func _key(keycode: int, pressed: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = pressed
	Input.parse_input_event(ev)
