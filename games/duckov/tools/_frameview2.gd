extends Node3D
## 把候选墙面投影到玩家那一帧里，同时用物理查询问"这堵墙到底有没有碰撞体"。
##
##   godot --path D:\GodotProject\warducks --resolution 1024x576 res://games/duckov/tools/_frameview2.tscn
##   FV_YAW 视角，输入 res://_frame_cands.txt

const MAIN := "res://games/duckov/scenes/main.tscn"
const CANDS := "res://_frame_cands.txt"
const SIZE := Vector2i(1024, 576)
const WARMUP := 130
const SETTLE := 90
const SPHERE_R := 0.25
const HOLLOW_RATIO := 0.15

var _vp: SubViewport = null
var _frames := 0
var _done := false
var _game: Node = null
var _player: Node3D = null
var _cam: Camera3D = null
var _terrain: Node = null


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)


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


func _setup() -> void:
	_player = _game.get_node("Player") as Node3D
	_cam = _game.get_node("Camera3D") as Camera3D
	_terrain = _game.get_node("Terrain") as Node
	var gy: float = float(_terrain.call("height_at", 260.8, -523.6))
	_player.global_position = Vector3(260.8, gy + 0.2, -523.6)
	var yaw: float = float(OS.get_environment("FV_YAW")) if not OS.get_environment("FV_YAW").is_empty() else 180.0
	_cam.set("yaw_degrees", yaw)
	_cam.set("_smooth_target", _player.global_position)
	_cam.set("_initialized", true)
	print("[fv2] player=(260.8,%.2f,-523.6) yaw=%.0f 摄像=(%.1f,%.1f,%.1f)" % [
		gy + 0.2, yaw, _cam.global_position.x, _cam.global_position.y, _cam.global_position.z])


func _hits(st: PhysicsDirectSpaceState3D, p: Vector3) -> bool:
	var shape := SphereShape3D.new()
	shape.radius = SPHERE_R
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.transform = Transform3D(Basis.IDENTITY, p)
	q.collide_with_bodies = true
	q.collide_with_areas = false
	q.margin = 0.02
	return not st.intersect_shape(q, 1).is_empty()


func _coverage(st: PhysicsDirectSpaceState3D, a: Vector3, b: Vector3) -> float:
	var y0 := maxf(a.y, 0.3)
	var y1 := minf(b.y, 2.1)
	if y1 - y0 < 0.3:
		return 1.0
	var total := 0.0
	var hit := 0.0
	var ix := 0
	while ix < 4:
		var iy := 0
		while iy < 2:
			var iz := 0
			while iz < 4:
				var p := Vector3(
					lerpf(a.x, b.x, float(ix) / 3.0),
					lerpf(y0, y1, float(iy) / 1.0),
					lerpf(a.z, b.z, float(iz) / 3.0))
				total += 1.0
				if _hits(st, p):
					hit += 1.0
				iz += 1
			iy += 1
		ix += 1
	if total <= 0.0:
		return 1.0
	return hit / total


func _report() -> void:
	var f := FileAccess.open(CANDS, FileAccess.READ)
	if f == null:
		print("[fv2] 读不到候选文件")
		return
	var st: PhysicsDirectSpaceState3D = _game.get_world_3d().direct_space_state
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
		var scr := _cam.unproject_position(c)
		var inside := scr.x >= 0.0 and scr.y >= 0.0 and scr.x <= SIZE.x and scr.y <= SIZE.y
		var cov := _coverage(st, a, b)
		if not inside:
			continue
		print("[fv2] %-6s 屏幕=(%4.0f,%4.0f) 覆盖率=%.2f %s  x[%.1f..%.1f] y[%.1f..%.1f] z[%.1f..%.1f]" % [
			"在屏内", scr.x, scr.y, cov, (p[1] as String).substr(0, 26),
			a.x, b.x, a.y, b.y, a.z, b.z])
	f.close()
