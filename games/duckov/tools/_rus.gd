extends Node3D
## 渲染自检 + 指定视角出图：确认 headless 下能不能拿到真实画面。
##
##   godot --headless --path D:\GodotProject\warducks --resolution 1280x720 res://games/duckov/tools/_rus.tscn
##   RUS_OUT 输出路径，RUS_POS 相机位置 x,y,z，RUS_LOOK 看向点 x,y,z

const MAIN := "res://games/duckov/scenes/main.tscn"
const SIZE := Vector2i(1280, 720)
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
		_setup()
		_done = true
		_frames = 0
		return
	if _frames < SETTLE:
		return
	_save()
	set_process(false)
	get_tree().quit(0)


func _vec(key: String, fallback: String) -> Vector3:
	var s := OS.get_environment(key)
	if s.is_empty():
		s = fallback
	var p := s.split(",")
	return Vector3(float(p[0]), float(p[1]), float(p[2]))


func _setup() -> void:
	var cam := _game.get_node("Camera3D") as Camera3D
	if OS.get_environment("RUS_POS").is_empty():
		# 跟随相机模式：把玩家摆好，让相机脚本自己算出机位
		var pv := _vec("RUS_PLAYER", "260.8,0.0,-523.6")
		var terrain := _game.get_node("Terrain") as Node
		pv.y = float(terrain.call("height_at", pv.x, pv.z)) + float(_envf("RUS_LIFT", "0.2"))
		var player := _game.get_node("Player") as Node3D
		player.global_position = pv
		cam.set("yaw_degrees", _envf("RUS_YAW", "180.0"))
		cam.set("pitch_degrees", _envf("RUS_PITCH", "-62.0"))
		cam.set("distance", _envf("RUS_DIST", "19.0"))
		cam.set("_smooth_target", pv)
		cam.set("_initialized", true)
		print("[rus] follow 玩家=%s yaw=%.0f pitch=%.0f dist=%.1f" % [
			str(pv), float(cam.get("yaw_degrees")), float(cam.get("pitch_degrees")),
			float(cam.get("distance"))])
		return
	cam.set_process(false)
	var pos := _vec("RUS_POS", "260.8,30.0,-523.6")
	var look := _vec("RUS_LOOK", "260.8,0.0,-523.6")
	cam.far = 3000.0
	cam.global_position = pos
	cam.look_at(look, Vector3(0.0, 1.0, 0.0))
	print("[rus] cam=%s -> %s" % [str(pos), str(look)])


func _envf(key: String, fallback: String) -> float:
	var s := OS.get_environment(key)
	if s.is_empty():
		s = fallback
	return float(s)


func _save() -> void:
	var img := _vp.get_texture().get_image()
	var path := OS.get_environment("RUS_OUT")
	if path.is_empty():
		path = "res://games/duckov/tools/_rus.png"
	var err := img.save_png(path)
	print("[rus] save=%s err=%d size=%s" % [path, err, str(img.get_size())])
