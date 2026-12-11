extends Node3D
## 逐个问"这块看得见的几何体到底有没有碰撞体"。
##
##   godot --path D:\GodotProject\warducks --headless --resolution 1280x720 res://games/duckov/tools/_wcov.tscn
##   环境变量：FV_X / FV_Z 玩家站位，FV_YAW 视角；候选表 _wcand.txt -> 结果 _wcov.txt

const MAIN := "res://games/duckov/scenes/main.tscn"
const CANDS := "res://_wcand.txt"
const OUT := "res://_wcov.txt"
const SIZE := Vector2i(1280, 720)
const WARMUP := 130
const SETTLE := 90
const SPHERE_R := 0.12
const BAND_LO := 0.35
const BAND_HI := 1.95

var _vp: SubViewport = null
var _frames := 0
var _done := false
var _game: Node = null
var _player: Node3D = null
var _cam: Camera3D = null
var _terrain: Node = null
var _sphere: SphereShape3D = null


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)
	_sphere = SphereShape3D.new()
	_sphere.radius = SPHERE_R


func _process(_delta: float) -> void:
	_frames += 1
	if _frames < WARMUP:
		return
	if not _done:
		_setup()
		_done = true
		_frames = 0
		return
	if _frames < SETTLE:
		return
	_report()
	set_process(false)
	get_tree().quit(0)


func _env(key: String, fallback: String) -> float:
	var s := OS.get_environment(key)
	if s.is_empty():
		return float(fallback)
	return float(s)


func _setup() -> void:
	_player = _game.get_node("Player") as Node3D
	_cam = _game.get_node("Camera3D") as Camera3D
	_terrain = _game.get_node("Terrain") as Node
	var px := _env("FV_X", "260.8")
	var pz := _env("FV_Z", "-523.6")
	var gy: float = float(_terrain.call("height_at", px, pz))
	_player.global_position = Vector3(px, gy + 0.2, pz)
	var yaw := _env("FV_YAW", "180.0")
	_cam.set("yaw_degrees", yaw)
	_cam.set("_smooth_target", _player.global_position)
	_cam.set("_initialized", true)
	print("[wcov] player=(%.1f,%.2f,%.1f) yaw=%.0f" % [px, gy + 0.2, pz, yaw])


func _solid_at(st: PhysicsDirectSpaceState3D, p: Vector3) -> bool:
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = _sphere
	q.transform = Transform3D(Basis.IDENTITY, p)
	q.collide_with_bodies = true
	q.collide_with_areas = false
	q.margin = 0.02
	return not st.intersect_shape(q, 1).is_empty()


## 在实例盒子里撒点，问有多少比例的位置"站进去会被挡住"
func _coverage(st: PhysicsDirectSpaceState3D, a: Vector3, b: Vector3) -> float:
	var y0 := maxf(a.y, BAND_LO)
	var y1 := minf(b.y, BAND_HI)
	if y1 - y0 < 0.2:
		return -1.0
	# 沿长轴走 5 个位置、每个位置量三个高度
	var along_x := (b.x - a.x) >= (b.z - a.z)
	var total := 0.0
	var hit := 0.0
	for i in 5:
		var f := (float(i) + 0.5) / 5.0
		for j in 3:
			var p := Vector3.ZERO
			if along_x:
				p = Vector3(lerpf(a.x, b.x, f), lerpf(y0, y1, float(j) / 2.0), (a.z + b.z) * 0.5)
			else:
				p = Vector3((a.x + b.x) * 0.5, lerpf(y0, y1, float(j) / 2.0), lerpf(a.z, b.z, f))
			total += 1.0
			if _solid_at(st, p):
				hit += 1.0
	return hit / total if total > 0.0 else -1.0


## 沿薄轴穿一条横线，看有没有东西挡住
func _cross_hits(st: PhysicsDirectSpaceState3D, a: Vector3, b: Vector3) -> int:
	var sx := b.x - a.x
	var sz := b.z - a.z
	var c := (a + b) * 0.5
	var y := clampf(c.y, 0.6, 1.8)
	var dir := Vector3(1.0, 0.0, 0.0)
	var half := 2.5
	if sz < sx:
		dir = Vector3(0.0, 0.0, 1.0)
	var from := c - dir * half
	var to := c + dir * half
	from.y = y
	to.y = y
	var hits := 0
	for off in [-0.35, 0.0, 0.35]:
		var q := PhysicsRayQueryParameters3D.create(from + Vector3(0.0, off, 0.0), to + Vector3(0.0, off, 0.0))
		q.collide_with_bodies = true
		q.collide_with_areas = false
		var r := st.intersect_ray(q)
		if not r.is_empty():
			hits += 1
	return hits


func _report() -> void:
	var f := FileAccess.open(CANDS, FileAccess.READ)
	if f == null:
		print("[wcov] 读不到候选表")
		return
	var out := FileAccess.open(OUT, FileAccess.WRITE)
	var st: PhysicsDirectSpaceState3D = _game.get_world_3d().direct_space_state
	var n := 0
	while not f.eof_reached():
		var line := f.get_line()
		if line.is_empty():
			continue
		var p := line.split("|", false)
		if p.size() < 5:
			continue
		var lo := (p[3] as String).split(",", false)
		var hi := (p[4] as String).split(",", false)
		var a := Vector3(float(lo[0]), float(lo[1]), float(lo[2]))
		var b := Vector3(float(hi[0]), float(hi[1]), float(hi[2]))
		var c := (a + b) * 0.5
		var cov := _coverage(st, a, b)
		var cross := _cross_hits(st, a, b)
		var scr := _cam.unproject_position(c)
		var on := 1 if (scr.x >= 0.0 and scr.y >= 0.0 and scr.x <= SIZE.x and scr.y <= SIZE.y) else 0
		out.store_line("%s|%s|%s|%.2f|%d|%d|%.0f,%.0f|%.2f,%.2f,%.2f|%.2f,%.2f,%.2f" % [
			p[0], p[1], p[2], cov, cross, on, scr.x, scr.y,
			a.x, a.y, a.z, b.x, b.y, b.z])
		n += 1
	f.close()
	out.close()
	print("[wcov] 查完 %d 个实例 -> %s" % [n, OUT])
