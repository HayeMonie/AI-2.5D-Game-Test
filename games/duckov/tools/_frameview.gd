extends Node3D
## 候选确认：把可疑的"没有实体的墙面"投影到屏幕坐标，看有没有落在玩家那一帧里。
##
##   godot --path D:\GodotProject\warducks --resolution 1024x576 res://games/duckov/tools/_frameview.tscn
##   FV_YAW / FV_POS 覆盖视角，_frame_cands.txt 提供候选点

const MAIN := "res://games/duckov/scenes/main.tscn"
const CANDS := "res://_frame_cands.txt"
const SIZE := Vector2i(1024, 576)
const WARMUP := 130
const SETTLE := 90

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
	if _player == null:
		return
	if _frames < SETTLE:
		return
	_report()
	set_process(false)
	await get_tree().create_timer(0.2).timeout
	get_tree().quit(0)


func _setup() -> void:
	_player = _game.get_node("Player") as Node3D
	_cam = _game.get_node("Camera3D") as Camera3D
	_terrain = _game.get_node("Terrain") as Node
	var raw := OS.get_environment("FV_POS")
	var px := 260.8
	var pz := -523.6
	if not raw.is_empty():
		var q := raw.split(",", false)
		px = float(q[0])
		pz = float(q[1])
	var gy: float = float(_terrain.call("height_at", px, pz))
	_player.global_position = Vector3(px, gy + 0.2, pz)
	var yaw: float = float(OS.get_environment("FV_YAW")) if not OS.get_environment("FV_YAW").is_empty() else 180.0
	_cam.set("yaw_degrees", yaw)
	_cam.set("_smooth_target", _player.global_position)
	_cam.set("_initialized", true)
	print("[frameview] player=(%.1f,%.1f,%.1f) yaw=%.0f" % [px, gy + 0.2, pz, yaw])


func _report() -> void:
	var f := FileAccess.open(CANDS, FileAccess.READ)
	if f == null:
		print("[frameview] 读不到候选文件")
		return
	var st := get_viewport().get_world_3d().direct_space_state
	while not f.eof_reached():
		var line := f.get_line()
		if line.is_empty() or line.begins_with("#"):
			continue
		var p := line.split("|", false)
		if p.size() < 4:
			continue
		var xyz := (p[1] as String).split(",", false)
		var pt := Vector3(float(xyz[0]), float(xyz[1]), float(xyz[2]))
		var scr := _cam.unproject_position(pt)
		var inside := scr.x >= 0.0 and scr.y >= 0.0 and scr.x <= SIZE.x and scr.y <= SIZE.y
		var dist: float = (_cam.global_position - pt).length()
		var vis := "no"
		if inside:
			vis = "yes"
		var occ := "-"
		if inside and st != null:
			var q := PhysicsRayQueryParameters3D.create(_cam.global_position, pt)
			q.collide_with_bodies = true
			q.collide_with_areas = false
			var hit := st.intersect_ray(q)
			if hit.is_empty():
				occ = "ray-none"
			else:
				var hp: Vector3 = hit["position"] as Vector3
				occ = "%.1f" % hp.distance_to(pt)
		print("[frameview] %-24s 屏内=%s 屏幕=(%4.0f,%4.0f) 距 camera=%5.1f 遮挡余量=%s  %s" % [
			(p[0] as String).replace("|", "").substr(0, 24), vis, scr.x, scr.y, dist, occ, line.split("|", false)[-1]])
	f.close()
	var img := _vp.get_texture().get_image()
	print("[frameview] 画面已存 err=%d" % img.save_png("res://games/duckov/tools/_fv.png"))
