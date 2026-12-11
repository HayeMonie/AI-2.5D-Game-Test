extends Node3D
## 端到端探针：在真实 main 场景里对着贴地的虫开一枪，验证对齐鸭科夫之后
##   1) 枪线带俯仰，不再水平飞过 0.42 m 高的命中盒；
##   2) weapon._snap_aim_point 的竖直扇形扫描把子弹送进命中盒。
## 用法: godot --headless --path <proj> res://games/duckov/tools/aim_pitch_probe.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const SWARM := "res://games/duckov/scenes/rust_swarm.tscn"

var _main: Node3D = null
var _player: Player = null
var _weapon: Weapon = null
var _bad := 0


func _ready() -> void:
	_main = (load(MAIN) as PackedScene).instantiate()
	add_child(_main)
	_player = _main.get_node("Player") as Player
	_weapon = _player.get_weapon()
	await _wait(40)
	# 瞄准点由 main._process 每帧从鼠标算出来，这里要自己喂，先把它停掉
	_main.set_process(false)
	# main 在出生点周围摆了靶子 / 战利品 / 车，会挡在枪口和虫之间把子弹吃掉，
	# 这一项只关心"人 → 虫"这一条线，先把它们清掉
	for c in _main.get_children():
		if c is CharacterBody3D and c != _player:
			c.queue_free()
	await _wait(3)
	for d in [3.0, 6.0, 14.0]:
		await _shoot_at(d)
	print("[pitch] %s  失败项=%d" % ["全部通过" if _bad == 0 else "有失败项", _bad])
	get_tree().quit(0 if _bad == 0 else 1)


## 在虫前方 dist 米处摆好玩家，把准星压在虫身上开一枪，看它掉不掉血。
func _shoot_at(dist: float) -> void:
	var s := (load(SWARM) as PackedScene).instantiate() as Swarm
	_main.add_child(s)
	s.place_at(_player.global_position + Vector3(0.0, 0.0, -dist))
	s.home_zone_radius = 200.0
	await _wait(10)
	var units := s.units()
	if units.is_empty():
		_check("%.0f m 处放下一簇虫" % dist, false, "units=0")
		return
	var u := units[0] as SwarmUnit
	await _wait(40)
	# 先冻住虫子（这一项量的是"准星压在虫身上打不打得中"，不是移动靶），
	# 再按固定距离摆人 —— 反过来摆的话虫会在等待的几十帧里扑上来，距离失控
	s.set_physics_process(false)
	var live: Array[SwarmUnit] = []
	for n in s.units():
		if is_instance_valid(n):
			live.append(n as SwarmUnit)
			(n as Node3D).set_physics_process(false)
	if live.is_empty():
		_check("%.0f m 处放下一簇虫" % dist, false, "units=0")
		return
	u = live[0]
	_player.global_position = u.global_position + Vector3(0.0, 0.0, dist)
	await _wait(40)
	var hp0 := _swarm_hp(s)
	# 准星压在虫身上：main 把鼠标射线投到 y = 脚下 + 0.5 的水平面上，
	# 这里给的正是那一点 —— 它本身没有虫的高度信息，靠枪口扇形扫描补。
	var aim := Vector3(u.global_position.x,
		_player.global_position.y + 0.5, u.global_position.z)
	_player.set_aim_point(aim)
	_weapon.set_aim_point(aim)
	await _wait(4)
	_zero_scatter()
	var before := _bullets_now()
	_weapon._fire_timer = 0.0
	_weapon._cycle_timer = 0.0
	_weapon._reloading = false
	_weapon._fire()
	var pitch := 0.0
	var shot: Bullet = null
	for node in _bullets_now():
		if before.has(node):
			continue
		var b := node as Bullet
		if b != null:
			shot = b
			pitch = rad_to_deg(asin(clampf(-b.get_direction().y, -1.0, 1.0)))
	await _wait(60)
	var dealt := hp0 - _swarm_hp(s)
	# 注意：这一枪可能把 u 打死并 free 掉，所以这里不再读 u
	print("[pitch] dist=%.0f muzzle=%s aim=%s 吸附到=%s" % [
		dist, str(_weapon._muzzle.global_position), str(aim),
		str(_weapon._snap_aim_point(_weapon._muzzle.global_position))])
	_check("%.0f m 处贴地的虫吃得到子弹" % dist, dealt > 0.0,
		"掉血 %.1f / 俯角 %.1f°" % [dealt, pitch])
	_check("%.0f m 处枪线带俯仰（不是水平飞过头顶）" % dist, pitch > 0.5,
		"俯角 %.1f°" % pitch)
	await _wait(20)


func _swarm_hp(s: Swarm) -> float:
	var total := 0.0
	for n in s.units():
		if is_instance_valid(n):
			total += (n as SwarmUnit).hp
	return total


func _bullets_now() -> Array:
	return get_tree().get_nodes_in_group("bullets")


## 关掉散布和后坐，这一项看的是"打不打得中"，不是"散得开不开"
func _zero_scatter() -> void:
	var st := _weapon.get_stats()
	st.scatter_hip = 0.0
	st.scatter_ads = 0.0
	st.scatter_factor = 0.0
	st.scatter_factor_ads = 0.0
	st.move_scatter = 0.0
	st.recoil_h = 0.0
	st.recoil_v = 0.0


func _wait(frames: int) -> void:
	for _i in frames:
		await get_tree().physics_frame


func _check(what: String, ok: bool, detail := "") -> void:
	if not ok:
		_bad += 1
	print("  %-42s %s  %s" % [what, "OK " if ok else "BAD", detail])
