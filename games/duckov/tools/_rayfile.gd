extends Node3D
## 按文件里的一条条线段打射线，报告撞到了谁（body 名里带来源网格名）。
##
##   godot --headless --path D:\GodotProject\warducks res://games/duckov/tools/_rayfile.tscn
##   输入 _rays.txt：标签|a点x,y,z|b点x,y,z  输出 _rays_out.txt

const MAIN := "res://games/duckov/scenes/main.tscn"
const SRC := "res://_rays.txt"
const OUT := "res://_rays_out.txt"
const SIZE := Vector2i(800, 450)
const WARMUP := 130
const SETTLE := 40

var _vp: SubViewport = null
var _frames := 0
var _done := false
var _game: Node = null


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
		_done = true
		_frames = 0
		return
	if _frames < SETTLE:
		return
	_report()
	set_process(false)
	get_tree().quit(0)


func _report() -> void:
	var f := FileAccess.open(SRC, FileAccess.READ)
	if f == null:
		print("[ray] 读不到 " + SRC)
		return
	var out := FileAccess.open(OUT, FileAccess.WRITE)
	var st: PhysicsDirectSpaceState3D = _game.get_world_3d().direct_space_state
	var n := 0
	while not f.eof_reached():
		var line := f.get_line()
		if line.length() < 5:
			continue
		var p := line.split("|", false)
		if p.size() < 3:
			continue
		var a := (p[1] as String).split(",", false)
		var b := (p[2] as String).split(",", false)
		var pa := Vector3(float(a[0]), float(a[1]), float(a[2]))
		var pb := Vector3(float(b[0]), float(b[1]), float(b[2]))
		var q := PhysicsRayQueryParameters3D.create(pa, pb)
		q.collide_with_bodies = true
		q.collide_with_areas = false
		var r := st.intersect_ray(q)
		if r.is_empty():
			out.store_line("%s|-|-|%.2f" % [p[0], pa.distance_to(pb)])
		else:
			var body := r["collider"] as Node
			out.store_line("%s|%s|%.2f|%.2f" % [
				p[0], body.name if body != null else "?",
				(pa.distance_to(r["position"] as Vector3)), pa.distance_to(pb)])
		n += 1
	f.close()
	out.close()
	print("[ray] 打完 %d 条射线 -> %s" % [n, OUT])
