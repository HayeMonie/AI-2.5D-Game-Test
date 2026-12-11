extends Node3D
# Dev tool: measures the duck's on-screen silhouette while a clip plays.
# An orthographic side camera plus a flat unlit material turns the render into a
# ruler: the silhouette bounding box is converted straight back to metres, so we
# get ground contact, body height and how far the body reaches forward/backward
# for every sampled time. Image right = +Z = the dodge direction.
# 高度基准（实测）：可视地面在模型空间 y≈0.424；Idle 站立时轮廓底在 0.376~0.432
# 之间起伏，所以翻滚时轮廓底落在这一带就算"贴地"。
#
# Usage: godot --path <proj> --resolution 800x600 res://games/duckov/tools/roll_measure.tscn

const MODEL := "res://games/duckov/art/character/DuckV2_2.fbx"
const LIB := "res://games/duckov/anim/duck_anim_lib.tres"
const CLIP := "DodgeRoll_Forward"
const CHAR_SCALE := 108.79469
const ORTHO := 2.4
const SHOTS := 8
# 诊断开关：true = 隐藏模型自带的 MachineGun03，用来区分"身体"和"自带枪"谁碰地
const HIDE_GUN := false
const BG := Color(0.0, 0.0, 0.05)
const LOG := "res://games/duckov/tools/_measure.log"

var _frames := 0
var _shot := 0
var _busy := false
var _ap: AnimationPlayer = null
var _cam: Camera3D = null
var _duck: Node3D = null
var _ref: MeshInstance3D = null
var _log_file: FileAccess = null
var _bone_globals := {}


func _log(line: String) -> void:
	print(line)
	if _log_file != null:
		_log_file.store_line(line)
		_log_file.flush()


func _ready() -> void:
	if DisplayServer.get_name() == "headless":
		set_process(false)
		_run_headless_regression()
		return
	_log_file = FileAccess.open(LOG, FileAccess.WRITE)
	_log("start")
	_duck = _create_duck_model()
	_flatten(_duck)

	_ap = AnimationPlayer.new()
	add_child(_ap)
	_ap.add_animation_library("duck", load(LIB) as AnimationLibrary)

	# 1.00 m calibration bar standing on y = 0, shown only on the calibration frame
	_ref = _bar(Vector3(0.0, 0.0, 1.0), 1.0)
	_ref.visible = false

	var world := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = BG
	world.environment = env
	add_child(world)

	_cam = Camera3D.new()
	_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	_cam.size = ORTHO
	_cam.near = 0.01
	_cam.far = 100.0
	add_child(_cam)
	_cam.make_current()


## CI 无渲染窗口时用同一段动画的骨骼姿态作数值回归；可视轮廓截图仍由
## 普通窗口路径保留，避免把无图的 headless 帧误判为“贴地”。
func _run_headless_regression() -> void:
	_duck = _create_duck_model()
	var library := load(LIB) as AnimationLibrary
	var anim := library.get_animation(CLIP) if library != null else null
	var skeleton := _find_skeleton(_duck)
	var checked := 0
	var failed := 0
	var duration_ok := anim != null and absf(anim.length - 0.35) <= 0.08
	checked += 1
	failed += 0 if duration_ok else 1
	print("[roll] %s duration=%.3f" % ["PASS" if duration_ok else "FAIL",
		anim.length if anim != null else -1.0])
	var skeleton_ok := skeleton != null and skeleton.get_bone_count() > 5
	checked += 1
	failed += 0 if skeleton_ok else 1
	print("[roll] %s skeleton bones=%d" % ["PASS" if skeleton_ok else "FAIL",
		skeleton.get_bone_count() if skeleton != null else 0])
	if anim == null or skeleton == null:
		print("[roll] result: %d/%d passed" % [checked - failed, checked])
		get_tree().quit(1)
		return
	var samples: Array[Dictionary] = []
	for fraction in [0.0, 0.25, 0.5, 0.75, 0.99]:
		_apply_clip(anim, skeleton, float(fraction) * anim.length)
		samples.append(_pose_sample(skeleton))
	var mid_motion := _pose_difference(samples[0], samples[2])
	var end_motion := _pose_difference(samples[0], samples[4])
	var animated := mid_motion > 0.08 and end_motion < 1.8
	checked += 1
	failed += 0 if animated else 1
	print("[roll] %s pose mid=%.3f end=%.3f" % ["PASS" if animated else "FAIL",
		mid_motion, end_motion])
	var min_y := INF
	var max_y := -INF
	for sample in samples:
		min_y = minf(min_y, float(sample.get("min_y", INF)))
		max_y = maxf(max_y, float(sample.get("max_y", -INF)))
	var ground_ok := min_y > -0.75 and min_y < 0.8 and max_y > 0.4 and max_y < 3.5
	checked += 1
	failed += 0 if ground_ok else 1
	print("[roll] %s bounds y=[%.3f,%.3f]" % ["PASS" if ground_ok else "FAIL",
		min_y, max_y])
	print("[roll] result: %d/%d passed" % [checked - failed, checked])
	get_tree().quit(0 if failed == 0 else 1)


## SceneTree 工具里 AnimationPlayer 的轨道根节点容易和量尺挂点不一致。
## headless 回归直接按骨骼轨道采样，数据与 Player 播放的同一份 Animation 相同。
func _apply_clip(anim: Animation, skeleton: Skeleton3D, t: float) -> void:
	_bone_globals.clear()
	for track in anim.get_track_count():
		var path := anim.track_get_path(track) as NodePath
		if path.get_subname_count() == 0:
			continue
		var bone := skeleton.find_bone(path.get_subname(0) as String)
		if bone < 0:
			continue
		match anim.track_get_type(track):
			Animation.TYPE_POSITION_3D:
				skeleton.set_bone_pose_position(bone, anim.position_track_interpolate(track, t))
			Animation.TYPE_ROTATION_3D:
				skeleton.set_bone_pose_rotation(bone, anim.rotation_track_interpolate(track, t))
			Animation.TYPE_SCALE_3D:
				skeleton.set_bone_pose_scale(bone, anim.scale_track_interpolate(track, t))


func _create_duck_model() -> Node3D:
	# 动画库里的轨道是 Player 场景相对路径，量尺场景要复现这个挂点层级。
	var pivot := Node3D.new()
	pivot.name = "ModelPivot"
	add_child(pivot)
	var duck := Node3D.new()
	duck.name = "Duck"
	pivot.add_child(duck)
	var art := Node3D.new()
	art.name = "Art"
	duck.add_child(art)
	var model := (load(MODEL) as PackedScene).instantiate() as Node3D
	model.name = "DuckV2_2"
	model.scale = Vector3.ONE * CHAR_SCALE
	art.add_child(model)
	return model


func _find_skeleton(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		return node as Skeleton3D
	for child in node.get_children():
		var found := _find_skeleton(child)
		if found != null:
			return found
	return null


func _pose_sample(skeleton: Skeleton3D) -> Dictionary:
	var poses: Array[Transform3D] = []
	var lo := INF
	var hi := -INF
	for bone in skeleton.get_bone_count():
		var pose := skeleton.get_bone_global_pose(bone)
		poses.append(pose)
		var y := (skeleton.global_transform * pose.origin).y
		lo = minf(lo, y)
		hi = maxf(hi, y)
	return {"poses": poses, "min_y": lo, "max_y": hi}


func _sample_global(skeleton: Skeleton3D, bone: int) -> Transform3D:
	if _bone_globals.has(bone):
		return _bone_globals[bone] as Transform3D
	var parent := skeleton.get_bone_parent(bone)
	var pose := skeleton.get_bone_pose(bone)
	if parent >= 0:
		pose = _sample_global(skeleton, parent) * pose
	_bone_globals[bone] = pose
	return pose


func _pose_difference(a: Dictionary, b: Dictionary) -> float:
	var left := a.get("poses", []) as Array
	var right := b.get("poses", []) as Array
	var motion := 0.0
	for i in mini(left.size(), right.size()):
		var x := left[i] as Transform3D
		var y := right[i] as Transform3D
		motion = maxf(motion, x.origin.distance_to(y.origin))
		motion = maxf(motion, x.basis.get_rotation_quaternion().angle_to(
			y.basis.get_rotation_quaternion()))
	return motion


func _bar(at: Vector3, height: float) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.06, height, 0.06)
	mi.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 1.0, 1.0)
	mi.material_override = mat
	mi.position = at + Vector3(0.0, height * 0.5, 0.0)
	add_child(mi)
	return mi


func _flatten(n: Node) -> void:
	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		if mi.name.begins_with("FakeAO"):
			mi.visible = false
			return
		if HIDE_GUN and mi.name.begins_with("MachineGun"):
			mi.visible = false
			return
		# Sphere / Capsule 是源模型里没绑骨骼的静态小辅助体，固定悬在 y≈0.25，
		# 会把"最低点"测量带偏，量翻滚贴地时必须排除。
		if mi.name.begins_with("Sphere") or mi.name.begins_with("Capsule"):
			mi.visible = false
			return
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = Color(0.95, 0.95, 0.95)
		mi.material_override = mat
	for c in n.get_children():
		_flatten(c)


func _process(_delta: float) -> void:
	_frames += 1
	if _frames < 3:
		return
	# _process 里有 await，不加锁会并发跑出多个协程，导致日志与帧号错位
	if _busy:
		return
	_busy = true
	var anim: Animation = _ap.get_animation("duck/" + CLIP)
	if _shot == 0:
		_log("[measure] clip=%s length=%.3f ortho=%.2f" % [CLIP, anim.length, ORTHO])
	if _shot > SHOTS + 1:
		_log("[measure] done")
		get_tree().quit(0)
		_busy = false
		return

	var t: float = -1.0
	var duck_on := true
	if _shot >= 2:
		t = float(_shot - 2) / float(SHOTS) * anim.length
		_ap.play("duck/" + CLIP)
		_ap.pause()
		_ap.seek(t, true)
	if _shot == 1:
		duck_on = false
		_ref.visible = true
	_duck.visible = duck_on
	_cam.global_position = Vector3(-6.0, ORTHO * 0.5, 0.0)
	_cam.look_at(Vector3(0.0, ORTHO * 0.5, 0.0), Vector3.UP)
	_log("[measure] seek t=%.3f shot=%d" % [t, _shot])
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	_log("[measure] awaited shot=%d" % _shot)
	var img := get_viewport().get_texture().get_image()
	_log("[measure] img %dx%d" % [img.get_width(), img.get_height()])

	var box := _silhouette(get_viewport().get_texture().get_image())
	_log("[measure] box=%s" % str(box))
	var scale_y: float = ORTHO / float(img.get_height())
	# pixel 0 is the top of the ortho frustum (world y = ORTHO), the camera looks
	# along +X so image right is +Z.
	var label: String = "rest" if _shot == 0 else ("s%d t=%.3f" % [_shot, t])
	if _shot == 1:
		label = "cal-1m"
		_ref.visible = false
	_log("  %-8s bottom=%6.3f  top=%6.3f  h=%6.3f  z[%6.3f,%6.3f]" % [
		label,
		ORTHO - (box[1] as float) * scale_y,
		ORTHO - (box[0] as float) * scale_y,
		((box[1] - box[0]) as float) * scale_y,
		((box[2] as float) - float(img.get_width()) * 0.5) * scale_y,
		((box[3] as float) - float(img.get_width()) * 0.5) * scale_y])
	img.save_png("res://games/duckov/tools/_measure_%02d.png" % _shot)
	_shot += 1
	_busy = false


# returns [top_px, bottom_px, left_px, right_px] of everything brighter than the
# background; empty frame -> [-1,-1,-1,-1]
func _silhouette(img: Image) -> Array:
	var w := img.get_width()
	var h := img.get_height()
	var top := h
	var bottom := -1
	var left := w
	var right := -1
	# get_pixel() is far too slow for a full frame; read the raw buffer once and
	# step two pixels at a time (a 1-pixel error is way below the tolerance).
	img.convert(Image.FORMAT_RGBA8)
	var buf := img.get_data()
	_log("  [sil] fmt=%d %dx%d bytes=%d expect=%d" % [
		img.get_format(), w, h, buf.size(), w * h * 4])
	for y in range(0, h, 2):
		var row := y * w * 4
		for x in range(0, w, 2):
			var i := row + x * 4
			if (buf[i] as int) + (buf[i + 1] as int) + (buf[i + 2] as int) < 120:
				continue
			if y < top:
				top = y
			if y > bottom:
				bottom = y
			if x < left:
				left = x
			if x > right:
				right = x
	return [top, bottom, left, right]
