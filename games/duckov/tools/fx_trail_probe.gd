extends Node3D
## 曳光"跑到角色身后"的回归探针（headless，可进 CI）。
##
## 复现场景：一边扫射一边转枪口（连续 3 秒、每 0.083 s 一发、方向从 -60° 扫到 +60°），
## 每帧检查每一颗在飞的子弹：
##   1. 实际拖尾长度 ≤ 这发子弹已经飞过的距离（尾巴绝不能退到枪口后面）
##   2. 实际拖尾长度 ≤ 该弹种的满长（不许越算越长）
##   3. 尾巴的世界位置必须落在枪口前方的半空间里
##
## 用法：godot --headless --fixed-fps 60 --path <proj> \
##         res://games/duckov/tools/fx_trail_probe.tscn
## 关键行：`[fx-trail] 断言=N 失败=0`

const BULLET_SCENE := "res://games/duckov/scenes/bullet.tscn"
const FIRE_INTERVAL := 0.083
const FIRE_SECONDS := 3.0
const SWEEP_DEGREES := 60.0
const EPS := 0.002

var _build: GunBuild = null
var _acc := 0.0
var _elapsed := 0.0
var _spawned := 0
var _frames_checked := 0
var _worst_overhang := 0.0
var _violations := 0
var _stats: WeaponStats = null
var _range := 0.0
var _beam_full := 0.0
var _max_travel := 0.0
var _max_trail := 0.0
var _long_beam_seen := false
var _fade_checks := 0
var _fade_violations := 0
var _outside_wall: StaticBody3D = null
var _quiet := 0.0
var _done := false


func _ready() -> void:
	WeaponRegistry.ensure_loaded()
	_build = WeaponRegistry.build_weapon(WeaponRegistry.weapon_by_id("m4"))
	_stats = _build.resolve()
	_range = _stats.bullet_distance
	_beam_full = clampf(_range, 4.0, 80.0) * clampf(FeelTuning.FX_TRACER_LENGTH, 0.0, 1.0)
	var wall := StaticBody3D.new()
	wall.position = Vector3(0.0, 3.0, 120.0)
	wall.set_meta(&"material", "metal")
	add_child(wall)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(80.0, 6.0, 0.5)
	shape.shape = box
	wall.add_child(shape)
	# 射程外 5m 再放一面墙：射程截止一旦失效，扫射里 0° 那一发会在这里打出弹孔。
	_outside_wall = StaticBody3D.new()
	_outside_wall.position = Vector3(0.0, 3.0, _range + 5.0)
	_outside_wall.set_meta(&"material", "metal")
	add_child(_outside_wall)
	var outside_shape := CollisionShape3D.new()
	var outside_box := BoxShape3D.new()
	outside_box.size = Vector3(6.0, 6.0, 0.5)
	outside_shape.shape = outside_box
	_outside_wall.add_child(outside_shape)
	print("[fx-trail] 起测：扫射 3 s，方向 -%.0f° → +%.0f°" % [SWEEP_DEGREES, SWEEP_DEGREES])


func _process(delta: float) -> void:
	if _build == null or _done:
		return
	if _elapsed < FIRE_SECONDS:
		_elapsed += delta
		_acc += delta
		while _acc >= FIRE_INTERVAL:
			_acc -= FIRE_INTERVAL
			_spawn_one()
	_check_flying()
	if _elapsed >= FIRE_SECONDS:
		_quiet += delta
		if _quiet >= 2.0:
			_judge()


## 枪口在原点，方向随扫射角变化；子弹照常往远处飞。
func _spawn_one() -> void:
	var t := clampf(_elapsed / FIRE_SECONDS, 0.0, 1.0)
	var deg := lerpf(-SWEEP_DEGREES, SWEEP_DEGREES, t)
	var dir := Vector3(sin(deg_to_rad(deg)), 0.0, cos(deg_to_rad(deg))).normalized()
	var b := (load(BULLET_SCENE) as PackedScene).instantiate() as Bullet
	add_child(b)
	b.global_position = Vector3.ZERO
	b.launch(dir, _build, null)
	_spawned += 1


func _check_flying() -> void:
	for node in get_tree().get_nodes_in_group("bullets"):
		var b := node as Bullet
		if b == null:
			continue
		var tracer := b.get("_tracer") as MeshInstance3D
		if tracer == null:
			continue
		var travel := float(b.get("_travel"))
		var length := float(b.get("_tracer_len"))
		var desired := float(b.get("_tracer_len_desired"))
		_frames_checked += 1
		_max_travel = maxf(_max_travel, travel)
		_max_trail = maxf(_max_trail, length)
		if length >= 10.0:
			_long_beam_seen = true
		# 1) 尾巴不许退到枪口后面
		var overhang := length - travel
		_worst_overhang = maxf(_worst_overhang, overhang)
		if overhang > EPS:
			_violations += 1
			if _violations <= 3:
				print("[fx-trail] FAIL 拖尾 %.3f m 超过已飞距离 %.3f m" % [length, travel])
		# 2) 不许超过该弹种满长
		if length > desired + EPS:
			_violations += 1
			if _violations <= 3:
				print("[fx-trail] FAIL 拖尾 %.3f m 超过满长 %.3f m" % [length, desired])
		# 3) 长光带必须一直铺到弹头：实际长度 = min(满长, 已飞距离)
		var expected_len := minf(desired, travel)
		if absf(length - expected_len) > 0.05:
			_violations += 1
			if _violations <= 3:
				print("[fx-trail] FAIL 光带 %.3f m 没有跟到弹头 %.3f m（期望 %.3f）" % [
					length, travel, expected_len])
		# 4) 枪弹满长取武器射程，不再被初速压成 2m 短横线
		if absf(desired - _beam_full) > 0.1:
			_violations += 1
			if _violations <= 3:
				print("[fx-trail] FAIL 枪弹满长 %.3f m ≠ 射程×倍率 %.3f m" % [desired, _beam_full])
		# 5) 透明度必须和伤害衰减曲线同步
		var alpha := 1.0 - float(tracer.transparency)
		var expected_alpha := Bullet.visual_fade(travel, _stats)
		_fade_checks += 1
		if absf(alpha - expected_alpha) > 0.02:
			_fade_violations += 1
			_violations += 1
			if _fade_violations <= 3:
				print("[fx-trail] FAIL 透明度 %.3f ≠ 衰减曲线 %.3f（travel %.3f）" % [
					alpha, expected_alpha, travel])
		# 6) 尾巴的世界位置必须在枪口前方
		var dir := b.get_direction().normalized()
		var tail := b.global_position - dir * length
		if tail.dot(dir) < -EPS:
			_violations += 1
			if _violations <= 3:
				print("[fx-trail] FAIL 尾巴落在枪口后方 %.3f m" % tail.dot(dir))


func _judge() -> void:
	_done = true
	var checks := 7
	var fails := 0
	var decals := int(FxLib.decal_stats()["count"])
	if decals > 0:
		fails += 1
		print("[fx-trail] FAIL 射程外墙体出现 %d 个弹孔" % decals)
	if _max_travel > _range + 0.5:
		fails += 1
		print("[fx-trail] FAIL 子弹飞到 %.3f m，超过射程 %.3f m" % [_max_travel, _range])
	# 90 m/s / 60fps = 1.5m 一帧；子弹走到 45m 那一帧会直接销毁，
	# 探针只能在上一个采样帧看到 43.5m，所以留两米容差。
	if _max_travel < _range - 2.0:
		fails += 1
		print("[fx-trail] FAIL 子弹只飞到 %.3f m，没有走到射程 %.3f m" % [_max_travel, _range])
	if not _long_beam_seen or _max_trail < minf(10.0, _beam_full):
		fails += 1
		print("[fx-trail] FAIL 没有出现 ≥10m 的长光带（最大 %.3f m）" % _max_trail)
	if _violations > 0:
		fails += 1
	print("[fx-trail] 子弹=%d 抽样帧=%d 最大越界=%.3f m 最大行程=%.3f m 最长光带=%.3f m 淡出抽样=%d 射程外弹孔=%d" % [
		_spawned, _frames_checked, _worst_overhang, _max_travel, _max_trail, _fade_checks, decals])
	print("[fx-trail] 断言=%d 失败=%d" % [checks, fails])
	get_tree().quit(0 if fails == 0 else 1)
