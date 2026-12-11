extends Node
## Runtime animation bank. Parses UE-exported .tracks姿势数据 into Godot Animation
## resources on demand, avoiding 560 separate glb imports.

const MANIFEST := "res://games/duckov/art/character/palworld_poc/animations/manifest.json"
const ROOT := "res://games/duckov/art/character/palworld_poc/"
const BONE_COUNT := 99
const FRAME_BYTES := 40  # 10 floats: T(3) + Q(4) + S(3)

var _clips: Array[Dictionary] = []
var _by_name: Dictionary = {}
var _bones: PackedStringArray = PackedStringArray()
var _cache: Dictionary = {}
var _target_skeleton: Skeleton3D = null

func _ready() -> void:
	var f := FileAccess.open(MANIFEST, FileAccess.READ)
	if f == null:
		push_error("Cannot open animation manifest")
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if data == null:
		push_error("Bad manifest JSON")
		return
	_bones = PackedStringArray(data["bones"])
	for c in data["clips"]:
		_clips.append(c)
		_by_name[c["name"]] = c
	print("ANIMBANK loaded %d clips, %d bones" % [_clips.size(), _bones.size()])

func set_skeleton(sk: Skeleton3D) -> void:
	_target_skeleton = sk

func get_clips() -> Array[Dictionary]:
	return _clips

func get_categories() -> Array[String]:
	var out: Array[String] = []
	var seen := {}
	for c in _clips:
		var cat: String = c.get("category", "Other")
		if not seen.has(cat):
			seen[cat] = true
			out.append(cat)
	out.sort()
	return out

func get_clip(name: String) -> Dictionary:
	return _by_name.get(name, {})

func get_animation(name: String) -> Animation:
	if _cache.has(name):
		return _cache[name]
	var clip: Dictionary = _by_name.get(name, {})
	if clip.is_empty():
		return null
	var path := ROOT + String(clip["file"])
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("Cannot open tracks: " + path)
		return null
	var raw := f.get_buffer(f.get_length())
	f.close()
	if raw.size() % FRAME_BYTES != 0:
		push_error("Bad tracks size: " + path)
		return null
	var frames := raw.size() / (BONE_COUNT * FRAME_BYTES)
	if int(frames) != frames or frames == 0:
		push_error("Bad frame count: %s got %f" % [path, frames])
		return null
	var fps := float(clip.get("fps", 30.0))
	if fps <= 0.0:
		fps = 30.0
	var anim := Animation.new()
	anim.resource_name = name
	anim.length = maxf(0.033, float(frames - 1) / fps)
	# 循环类动画（待机/走/跑/瞄准/蹲/滑翔等持续动作）必须显式开 LOOP_LINEAR。
	# Godot Animation 默认 LOOP_NONE，播完停在末帧 —— 表现为"触发一次就定格"。
	# 一次性动作（翻滚/换弹/掏枪/受击/跳跃/投掷等）保持默认 LOOP_NONE，由 OneShot 节点控制。
	if _is_loop_clip(name):
		anim.loop_mode = Animation.LOOP_LINEAR
	# step: 直接采样，避免关键帧插值把姿势平滑掉
	for b in range(BONE_COUNT):
		var bone_name := _bones[b]
		var base := b * int(frames) * FRAME_BYTES
		var t_track := -1
		var r_track := -1
		for fr in range(int(frames)):
			var off := base + fr * FRAME_BYTES
			# 10 floats: [0,1,2]=T(cm), [3,4,5,6]=Q, [7,8,9]=S
			var tx := raw.decode_float(off + 0) / 100.0
			var ty := raw.decode_float(off + 4) / 100.0
			var tz := raw.decode_float(off + 8) / 100.0
			# UE Z-up(cm) -> glTF Y-up(m): (x, z, y)
			var t := Vector3(tx, tz, ty)
			var qx := raw.decode_float(off + 12)
			var qy := raw.decode_float(off + 16)
			var qz := raw.decode_float(off + 20)
			var qw := raw.decode_float(off + 24)
			# 与 blender_player.py 一致的四元数重排
			var q := Quaternion(-qx, -qz, -qy, qw)
			var tpos := "Skeleton3D:" + bone_name
			if t_track < 0:
				t_track = anim.add_track(Animation.TYPE_POSITION_3D)
				anim.track_set_path(t_track, NodePath(tpos))
				anim.track_set_interpolation_type(t_track, Animation.INTERPOLATION_LINEAR)
			if r_track < 0:
				r_track = anim.add_track(Animation.TYPE_ROTATION_3D)
				anim.track_set_path(r_track, NodePath(tpos))
				anim.track_set_interpolation_type(r_track, Animation.INTERPOLATION_LINEAR)
			var tm := float(fr) / fps
			anim.track_insert_key(t_track, tm, t)
			anim.track_insert_key(r_track, tm, q)
	_cache[name] = anim
	print("ANIMBANK built %s frames=%d fps=%.2f tracks=%d loop=%s" % [
		name, int(frames), fps, anim.get_track_count(),
		"LINEAR" if anim.loop_mode == Animation.LOOP_LINEAR else "NONE"])
	return anim

## 下半身骨骼集合（收枪八方向混合用）：只含腿链，不含 pelvis。
## pelvis 是 spine 的父骨 —— 若用 lower(clip 持枪)的 pelvis 旋转，而 spine 用 upper(收枪)，
## 两套坐标系叠加会让整个上半身侧歪（实测画面里角色扭曲的原因）。
## 故 pelvis 及其以上全部用 upper，只把大腿及以下换成四向步伐。
const LOWER_BONES := [
	"thigh_l", "calf_l", "calf_twist_01_l", "foot_l", "ball_l", "thigh_twist_01_l",
	"thigh_r", "calf_r", "calf_twist_01_r", "foot_r", "ball_r", "thigh_twist_01_r",
]

## 生成混合动画：上半身取 upper_name（收枪空手），下半身取 lower_name（四向步伐）。
## 两段 clip 帧数/fps 可能不同 —— 以 lower 为时间轴，upper 按比例采样最近帧。
## 结果缓存为 hybrid_name，供 BlendSpace2D 的四个方向点使用。
## freeze_upper=true 时上半身固定在 clip 中间帧（双手握枪的稳定帧），不再随
## 时间采样 —— 静止待机用它保留移动 Aim 的握枪姿势，同时下身保持站立不摆臂。
func get_hybrid_animation(upper_name: String, lower_name: String, hybrid_name: String, freeze_upper: bool = false) -> Animation:
	if _cache.has(hybrid_name):
		return _cache[hybrid_name]
	var upper_clip: Dictionary = _by_name.get(upper_name, {})
	var lower_clip: Dictionary = _by_name.get(lower_name, {})
	if upper_clip.is_empty() or lower_clip.is_empty():
		push_error("Hybrid source missing: %s / %s" % [upper_name, lower_name])
		return null
	var upper_raw: PackedByteArray = _read_raw(upper_name, upper_clip)
	var lower_raw: PackedByteArray = _read_raw(lower_name, lower_clip)
	if upper_raw.is_empty() or lower_raw.is_empty():
		return null
	var uf: int = upper_raw.size() / (BONE_COUNT * FRAME_BYTES)
	var lf: int = lower_raw.size() / (BONE_COUNT * FRAME_BYTES)
	if uf == 0 or lf == 0:
		return null
	var fps := float(lower_clip.get("fps", 30.0))
	if fps <= 0.0:
		fps = 30.0
	var anim := Animation.new()
	anim.resource_name = hybrid_name
	anim.length = maxf(0.033, float(lf - 1) / fps)
	if _is_loop_clip(lower_name):
		anim.loop_mode = Animation.LOOP_LINEAR
	var lower_set := {}
	for b in LOWER_BONES:
		lower_set[b] = true
	for b in range(BONE_COUNT):
		var bone_name := _bones[b]
		var src := lower_raw if lower_set.has(bone_name) else upper_raw
		var src_frames := lf if lower_set.has(bone_name) else uf
		var t_track := -1
		var r_track := -1
		var frozen_frame: int = mini(int((uf - 1) / 2), uf - 1)
		for fr in range(lf):
			# lower 直接用；upper 默认按比例采样，freeze_upper 时锁在中间握枪帧
			var src_frame := fr if lower_set.has(bone_name) else (
				frozen_frame if freeze_upper else mini(int(float(fr) / maxf(1, lf - 1) * (uf - 1)), uf - 1))
			var base := b * src_frames * FRAME_BYTES
			var off := base + src_frame * FRAME_BYTES
			if off + FRAME_BYTES > src.size():
				continue
			var t := Vector3(
				src.decode_float(off + 0) / 100.0,
				src.decode_float(off + 8) / 100.0,
				src.decode_float(off + 4) / 100.0)
			var q := Quaternion(
				-src.decode_float(off + 12), -src.decode_float(off + 20),
				-src.decode_float(off + 16), src.decode_float(off + 24))
			var tpos := "Skeleton3D:" + bone_name
			if t_track < 0:
				t_track = anim.add_track(Animation.TYPE_POSITION_3D)
				anim.track_set_path(t_track, NodePath(tpos))
				anim.track_set_interpolation_type(t_track, Animation.INTERPOLATION_LINEAR)
				r_track = anim.add_track(Animation.TYPE_ROTATION_3D)
				anim.track_set_path(r_track, NodePath(tpos))
				anim.track_set_interpolation_type(r_track, Animation.INTERPOLATION_LINEAR)
			var tm := float(fr) / fps
			anim.track_insert_key(t_track, tm, t)
			anim.track_insert_key(r_track, tm, q)
	_cache[hybrid_name] = anim
	print("ANIMBANK hybrid %s = upper:%s + lower:%s frames=%d tracks=%d" % [
		hybrid_name, upper_name, lower_name, lf, anim.get_track_count()])
	return anim

func _read_raw(name: String, clip: Dictionary) -> PackedByteArray:
	var path := ROOT + String(clip["file"])
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("Cannot open tracks: " + path)
		return PackedByteArray()
	var raw := f.get_buffer(f.get_length())
	f.close()
	return raw

## 持续动作 → 循环；一次性动作 → 不循环。按 clip 名里的关键词判定。
## 注意顺序：先判一次性（更具体），命中即返回 false，避免 "JumpUpLoop" 被 Jump 误伤。
static func _is_loop_clip(name: String) -> bool:
	var one_shot_words := ["Dodge", "Roll", "Reload", "Draw", "Damage", "Attack",
		"Throw", "Pickup", "Use_", "JumpStart", "JumpEnd", "JumpSpot", "SleepIn",
		"SleepOut", "WakeUp", "Wakeup", "FireCharge", "SlidingEnd", "PalAppear",
		"PalReturn", "Caught", "Surprise", "Give", "Emote"]
	for w in one_shot_words:
		if name.contains(w):
			return false
	# 其余循环：Idle / Walk / Jog / Sprint / Aim / Crouch*Loop / 各种 Loop / Ride 等
	var loop_words := ["Idle", "Walk", "Jog", "Sprint", "Aim", "Loop", "Ride",
		"Crouch", "Crawl", "Swim", "Glide", "Sliding", "Climb", "Sit", "Sleep"]
	for w in loop_words:
		if name.contains(w):
			return true
	return false
