extends Node3D
## 逐个检查"看得见的表面"上有没有碰撞体：球心贴在三角面上，有实体必然相交。
##
##   godot --headless --path D:\GodotProject\warducks res://games/duckov/tools/_wsurf.tscn
##   输入 _wsurf.txt（_gen_surf.py 生成），输出 _wsurf_out.txt

const MAIN := "res://games/duckov/scenes/main.tscn"
const SRC := "res://_wsurf.txt"
const OUT := "res://_wsurf_out.txt"
const SIZE := Vector2i(1280, 720)
const WARMUP := 130
const SETTLE := 60
const SPHERE_R := 0.14

var _vp: SubViewport = null
var _frames := 0
var _done := false
var _game: Node = null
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
		_done = true
		_frames = 0
		return
	if _frames < SETTLE:
		return
	_report()
	set_process(false)
	get_tree().quit(0)


func _solid_at(st: PhysicsDirectSpaceState3D, p: Vector3) -> bool:
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = _sphere
	q.transform = Transform3D(Basis.IDENTITY, p)
	q.collide_with_bodies = true
	q.collide_with_areas = false
	q.margin = 0.04
	return not st.intersect_shape(q, 1).is_empty()


func _report() -> void:
	var f := FileAccess.open(SRC, FileAccess.READ)
	if f == null:
		print("[wsurf] 读不到 " + SRC)
		return
	var out := FileAccess.open(OUT, FileAccess.WRITE)
	var st: PhysicsDirectSpaceState3D = _game.get_world_3d().direct_space_state
	var n := 0
	while not f.eof_reached():
		var line := f.get_line()
		if line.length() < 3:
			continue
		var p := line.split("|", false)
		if p.size() < 3:
			continue
		var pts := (p[2] as String).split(";", false)
		var hit := 0
		for s in pts:
			var c := (s as String).split(",", false)
			if c.size() < 3:
				continue
			if _solid_at(st, Vector3(float(c[0]), float(c[1]), float(c[2]))):
				hit += 1
		out.store_line("%s|%s|%d/%d" % [p[0], p[1], hit, pts.size()])
		n += 1
	f.close()
	out.close()
	print("[wsurf] 查完 %d 个实例 -> %s" % [n, OUT])
