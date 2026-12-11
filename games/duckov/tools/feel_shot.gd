extends Node3D
## FEEL 手感实机截屏：把 main.tscn 挂进**真实窗口视口**（不是离屏 SubViewport），
## 这样 HUD、准星、伤害数字、枪口焰都在同一张图里。按时间轴抓 7 个瞬间：
## 待机 / 步行 / 冲刺 / 翻滚 / 开火 / 命中反馈 / 开镜。
## 用法: godot --path <proj> --resolution 1280x720 --fixed-fps 60 res://games/duckov/tools/feel_shot.tscn
##
## 说明：靶子用 main.gd 自己摆的 7 个射击靶（它们的 damaged 信号已接到 HUD，
## 所以命中会在 HUD 上蹦伤害数字）；瞄准用 warp_mouse + MouseMotion，
## 跟 feel_test.gd 验证过的路径一致（main.gd 每帧拿 vp.get_mouse_position() 反投影）。
##
## 2026-10 修订：真窗口下 `vp.get_mouse_position()` 取的是**操作系统光标**，
## 进程没碰过光标时它是垃圾值（实测 (-2443, 1301)），warp_mouse 又是空操作，
## 于是 main.gd 反投影出来的瞄准点完全不在靶子上、准星还被画到屏幕外。
## 正确做法是 `ReplayLock.active = true`（replay_lock.gd 就是为这件事写的）：
## main.gd 不再用光标改写瞄准点，改由本脚本每帧 set_aim_point()，
## 准星也顺手钉到靶子的屏幕投影上，7 张图才都有内容。

const MAIN := "res://games/duckov/scenes/main.tscn"
const TARGET := "res://games/duckov/scenes/target.tscn"
const OUT_DIR := "res://docs/feel"

var _frames := 0
var _game: Node = null
var _player: Player = null
var _cam: Camera3D = null
var _hud: Node = null
var _targets: Array = []
var _target: Shootable = null
var _done := false
var _shots_fired := 0
var _out_abs := ""
var _hits := 0
var _hit_frame := -1
var _shot_hit := false
var _fire_frame := -1
var _release_at := -1
var _num_pos := Vector2.ZERO
var _num_ok := false


func _ready() -> void:
	# 锁回放：main.gd 不再拿 OS 光标算瞄准点（真窗口下那是垃圾值），瞄准全交给本脚本
	ReplayLock.active = true
	# res:// 在从源码目录跑的时候可写；globalize 一下再建目录，避免 res:// 前缀解析差异
	_out_abs = ProjectSettings.globalize_path(OUT_DIR)
	var derr := DirAccess.make_dir_recursive_absolute(_out_abs)
	print("[feel-shot] outdir=%s exists=%s mkdir_err=%d" % [
		_out_abs, str(DirAccess.dir_exists_absolute(_out_abs)), derr])
	var packed := load(MAIN) as PackedScene
	_game = packed.instantiate()
	add_child(_game)
	_player = _game.get_node_or_null("Player") as Player
	_cam = _game.get_node_or_null("Camera3D") as Camera3D
	print("[feel-shot] boot player=%s camera=%s" % [
		str(_player != null), str(_cam != null)])


func _process(_delta: float) -> void:
	_frames += 1
	if _done or _player == null:
		return
	match _frames:
		90:
			_pick_target()
		232:
			# 走位之后自己摆一个"通视 + 在画面中间"的靶子：
			# 出生点是停车场，扇形吸附会先咬到旁边的皮卡，子弹根本到不了靶子
			_spawn_clear_target()
		234:
			_faction_diag()
		96:
			_hud = _game.get_node_or_null("ShootingHud/Panel")
			print("[feel-shot] hud=%s 靶子候选=%d 选中距离=%.1fm" % [
				str(_hud != null), _targets.size(),
				_target.global_position.distance_to(_player.global_position) if _target != null else -1.0])
	# 96 帧起每帧自己写瞄准点：角色按 F-04 的转身速率转过去，镜头跟着走也不会脱靶
	if _frames >= 96 and _target != null:
		_aim_at_target()
	# 首发命中后立刻松手：rpm 700 一秒能出 11 发，飘字会叠成一团看不清
	if _release_at > 0 and _frames >= _release_at:
		_mb(MOUSE_BUTTON_LEFT, false)
		_release_at = -1
	# 伤害数字只活 0.75 s，中弹那一帧之后立刻抓，不等固定时间点
	if not _shot_hit and _fire_frame > 0 and _frames > _fire_frame:
		if _hit_frame > 0 and _frames >= _hit_frame + 1:
			# 飘字生成在命中点上，会被鸭子自己挡住；等它按 F-30 的速度浮上来再抓
			if _frames < _hit_frame + 18:
				return
			_fx_where()
			_shot("06_hit", "命中反馈 命中次数=%d 靶子掉血=%.1f" % [_hits, _target_damage()])
			# 相机在 19 m 外，飘字只有 0.288 世界单位高，全屏图里约 9 px 读不出来。
			# 同一张 viewport 纹理裁出飘字周围放大 5 倍，纯粹放大，不重画。
			_shot_crop("06_hit_zoom", "命中飘字放大5倍 中心=(%d,%d)" % [
				int(_num_pos.x), int(_num_pos.y)])
			_shot_hit = true
		elif _frames >= _fire_frame + 54:
			_shot("06_hit", "命中反馈(未命中) 命中次数=%d 靶子掉血=%.1f" % [_hits, _target_damage()])
			_shot_hit = true
	match _frames:
		120:
			_shot("01_idle", "待机 speed=%.2f 耐力=%.1f" % [_player.get_speed(), _stam()])
		124:
			_key(KEY_W, true)
		150:
			_shot("02_walk", "步行 speed=%.2f(期望4.0) 耐力=%.1f" % [
				_player.get_speed(), _stam()])
		154:
			_key(KEY_SHIFT, true)
		186:
			_shot("03_sprint", "冲刺 speed=%.2f(期望6.0) running=%s 耐力=%.1f" % [
				_player.get_speed(), str(_player.is_running()), _stam()])
		190:
			_key(KEY_W, false)
			_key(KEY_SHIFT, false)
		200:
			_key(KEY_SPACE, true)
		206:
			_shot("04_dodge", "翻滚 speed=%.2f 剩余=%.3fs" % [
				_player.get_speed(), _player._dodge_time])
		208:
			_key(KEY_SPACE, false)
		256:
			# 232 才摆靶，留 24 帧给 F-04 的转身速率（腰射 200°/s = 3.33°/帧，够转 80°）
			_mb(MOUSE_BUTTON_LEFT, true)
			_fire_frame = _frames
		258:
			_shot("05_fire", "开火 shots=%d 散布=%.3f" % [_shots(), _spread()])
		278:
			_mb(MOUSE_BUTTON_LEFT, false)
		296:
			_mb(MOUSE_BUTTON_RIGHT, true)
		322:
			_shot("07_ads", "开镜ADS fov=%.1f 散布=%.3f" % [_fov(), _spread()])
		326:
			_mb(MOUSE_BUTTON_RIGHT, false)
			_dump()
			_done = true
			get_tree().quit(0)


func _stam() -> float:
	var a := _player.get_attributes()
	return a.stamina.current if a != null and a.stamina != null else -1.0


func _shots() -> int:
	var w := _player.get_weapon()
	if w == null:
		return -1
	for n in ["get_shot_count", "get_shots_fired"]:
		if w.has_method(n):
			return int(w.call(n))
	for p in ["shot_count", "shots_fired"]:
		if p in w:
			return int(w.get(p))
	return -1


func _spread() -> float:
	var w := _player.get_weapon()
	if w == null or not "_stats" in w:
		return -1.0
	var st = w.get("_stats")
	if st == null or not "scatter_hip" in st:
		return -1.0
	return float(st.get("scatter_hip"))


func _fov() -> float:
	return _cam.fov if _cam != null else -1.0


func _target_damage() -> float:
	var d := 0.0
	for t in _targets:
		var s := t as Shootable
		if s != null:
			d += s.max_health - s.health
	return d


## 从 main.gd 摆好的射击靶里挑一个：必须在画面内（留 120 px 边距），
## 而且从胸口到靶心要通视 —— 出生点附近全是车，子弹很容易被皮卡吃掉。
func _pick_target() -> void:
	for c in _game.get_children():
		if c is Shootable and not _targets.has(c):
			_targets.append(c)
	var vp := get_viewport().get_visible_rect().size
	var best: Shootable = null
	var best_d := -1.0
	# 第一优先：画面内 + 通视，取最近的一个（近 = 截图里靶子够大）
	for t in _targets:
		var s := t as Shootable
		if _cam == null:
			break
		var sp := _cam.unproject_position(s.global_position + Vector3(0.0, 0.5, 0.0))
		if sp.x < 120.0 or sp.x > vp.x - 120.0 or sp.y < 120.0 or sp.y > vp.y - 120.0:
			continue
		if not _visible_to(s):
			continue
		var d := s.global_position.distance_to(_player.global_position)
		if best == null or d < best_d:
			best = s
			best_d = d
	if best == null:
		# 一条都不通视就退而求其次：画面里最近的一个，至少截图里看得见靶子
		for t in _targets:
			var s := t as Shootable
			var sp := _cam.unproject_position(s.global_position + Vector3(0.0, 0.5, 0.0))
			if sp.x < 120.0 or sp.x > vp.x - 120.0 or sp.y < 120.0 or sp.y > vp.y - 120.0:
				continue
			var d := s.global_position.distance_to(_player.global_position)
			if best == null or d < best_d:
				best = s
				best_d = d
	if best == null and _targets.size() > 0:
		best = _targets[0] as Shootable
		best_d = best.global_position.distance_to(_player.global_position)
	_target = best
	if _target != null and not _target.damaged.is_connected(_on_damaged):
		_target.damaged.connect(_on_damaged)
	print("[feel-shot] 靶子=%d 选中=%s 距离=%.1f" % [
		_targets.size(), str(_target.global_position) if _target != null else "none", best_d])


## 胸口 -> 靶心这条线上，第一个挡路的必须是靶子本身。
func _visible_to(s: Shootable) -> bool:
	if s == null:
		return false
	var space := get_world_3d().direct_space_state
	if space == null:
		return false
	var from := _player.global_position + Vector3(0.0, 0.75, 0.0)
	var to := s.global_position + Vector3(0.0, 0.5, 0.0)
	var q := PhysicsRayQueryParameters3D.create(from, to, 0xFFFFFFFF)
	q.collide_with_bodies = true
	q.collide_with_areas = true
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return false
	var col = hit["collider"]
	return col != null and (col == s or s.is_ancestor_of(col))


## 摆一个"打得到"的靶子：绕自己扫一圈，找屏幕中间、前方最空旷的方向，
## 在 7 m 处贴地放一只鸭子，并把它的 damaged 接到 HUD（伤害数字才蹦得出来）。
func _spawn_clear_target() -> void:
	var space := get_world_3d().direct_space_state
	var vp := get_viewport().get_visible_rect().size
	# 自己身上的碰撞体要排除，否则每条射线都在 0.5 m 处打到自己
	var excl: Array[RID] = []
	for n in _player.find_children("*", "CollisionObject3D", true, false):
		excl.append((n as CollisionObject3D).get_rid())
	# 在屏幕上撒格子：相机射线打到地面得到候选点，过了"胸口通视"才留下
	var best_at := Vector3.ZERO
	var best_sp := Vector2.ZERO
	var best_d := -1.0
	var best_clear := 0.0
	var best_score := -1e9
	# 摆靶时优先放在角色正前方：转身速率只有 200°/s，靶子放背后 24 帧转不过来
	var facing := -_player.global_transform.basis.z
	facing.y = 0.0
	if facing.length_squared() < 0.0001:
		facing = Vector3(0.0, 0.0, -1.0)
	facing = facing.normalized()
	for gx in range(3, 10):
		for gy in range(3, 10):
			var sp := Vector2(vp.x * float(gx) / 12.0, vp.y * float(gy) / 12.0)
			var from := _cam.project_ray_origin(sp)
			var dir := _cam.project_ray_normal(sp)
			var gq := PhysicsRayQueryParameters3D.create(from, from + dir * 140.0, 1)
			gq.collide_with_bodies = true
			var gh := space.intersect_ray(gq)
			if gh.is_empty():
				continue
			if (gh["normal"] as Vector3).y < 0.7:
				continue
			var at := gh["position"] as Vector3
			var d := at.distance_to(_player.global_position)
			if d < 4.0 or d > 14.0:
				continue
			var chest := _player.global_position + Vector3(0.0, 0.75, 0.0)
			var to := at + Vector3(0.0, 0.5, 0.0)
			var full := chest.distance_to(to)
			var lq := PhysicsRayQueryParameters3D.create(chest, to, 0xFFFFFFFF)
			lq.collide_with_bodies = true
			lq.collide_with_areas = true
			lq.exclude = excl
			var lh := space.intersect_ray(lq)
			var clear := full
			if not lh.is_empty():
				clear = chest.distance_to(lh["position"] as Vector3)
			if clear < full - 0.6:
				continue
			var to_t := Vector3(at.x - _player.global_position.x, 0.0, at.z - _player.global_position.z)
			var fdot := (to_t.normalized().dot(facing) if to_t.length_squared() > 0.0001 else -1.0)
			if fdot < -0.2:
				continue
			# 正前方(>=0.6) > 侧前方(>=0.2) > 侧后方；同档取最远的，截图里靶子才看得清
			var tier := 100.0 if fdot >= 0.6 else (0.0 if fdot >= 0.2 else -100.0)
			var score := tier + d
			if score > best_score:
				best_score = score
				best_d = d
				best_at = at
				best_sp = sp
				best_clear = clear
	if best_d < 0.0:
		print("[feel-shot] 屏幕上找不到通视落点，沿用原靶 通视=%s" % [str(_visible_to(_target))])
		return
	var t := (load(TARGET) as PackedScene).instantiate() as Shootable
	_game.add_child(t)
	t.global_position = best_at
	t.rotation.y = atan2(_player.global_position.x - best_at.x,
		_player.global_position.z - best_at.z)
	# 出生点在己方安全区里：S-37 的"区内不可攻击"会把**无阵营**目标整条拦掉
	# （HealthComponent.hurt 直接 return false，靶子一滴血都不掉）。
	# 靶子标成敌对阵营就能打 —— 敌对单位闯进己方安全区不在豁免范围内。
	# 另一半前提是 weapon.gd 得把开枪人报成 Player（空阵营的挂点会被拦），
	# 见 `_faction_diag()` 那条打印。
	FactionDefs.assign(t, FactionDefs.ENEMY)
	t.damaged.connect(_on_damaged)
	if _hud != null and _hud.has_method("on_hit_landed"):
		t.damaged.connect(_hud.on_hit_landed)
	_targets.append(t)
	_target = t
	print("[feel-shot] 新靶 %s 距离=%.1f 屏幕点=%s 净空=%.1f 通视=%s" % [
		str(best_at), best_d, str(best_sp), best_clear, str(_visible_to(t))])



func _on_damaged(amount: float, _crit: bool, _head: bool) -> void:
	_hits += 1
	if _hit_frame < 0:
		_hit_frame = _frames
		_release_at = _frames + 2
		print("[feel-shot] 首次命中 frame=%d amount=%.1f" % [_frames, amount])


func _aim_at_target() -> void:
	if _target == null or _cam == null:
		return
	# 和 main.gd 完全同一套算法，只是不经过"光标"这个不可控的中间量：
	# 瞄准平面 = 玩家脚底 + AIM_PLANE_OFFSET（F-13 实测 aim.y 差 0.0000 即由此而来）
	var aim := Vector3(_target.global_position.x,
		_player.global_position.y + FeelTuning.AIM_PLANE_OFFSET,
		_target.global_position.z)
	_player.set_aim_point(aim)
	_cam.set_aim_point(aim)
	# HUD 的准星/散布圈也读 OS 光标（hud.gd:123），不钉住就会画到屏幕外。
	# _tick_crosshair 只在 _draw 里跑且会往 mouse 插值，所以在 _process 里直接写它的落点，
	# 本帧绘制时用的就是我们给的值（F-30 的准星收缩动画仍按真实节奏走）。
	if _hud != null and "_xhair_pos" in _hud:
		var sp := _cam.unproject_position(aim)
		var vps := get_viewport().get_visible_rect().size
		_hud._xhair_ready = true
		_hud._xhair_pos = Vector2(clampf(sp.x, 8.0, vps.x - 8.0), clampf(sp.y, 8.0, vps.y - 8.0))


func _key(keycode: int, pressed: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = pressed
	Input.parse_input_event(ev)


## 开火前把"能不能造成伤害"这条链一次性打出来：伤害来源是枪的父节点还是
## Player、目标在不在安全区、HealthComponent 会不会拦。F-15/F-22 的截图
## 要看到真伤害数字，这条链必须先通。
func _faction_diag() -> void:
	var w := _player.get_weapon()
	var shooter := w.get_parent() if w != null else null
	var owner := RaidZone.safe_owner_at(_target.global_position) if _target != null else ""
	var hc := _target.get_health_component() if _target != null and _target.has_method("get_health_component") else null
	var info := DamageInfo.new()
	info.damage_value = 1.0
	info.from_character = _player
	var blocked := false
	if hc != null and hc.has_method("_raid_blocked"):
		blocked = bool(hc.call("_raid_blocked", info))
	print("[feel-shot] 伤害链 开枪人=%s(阵营=%s) 枪父=%s(阵营=%s) 目标阵营=%s 安全区主=%s 免疫=%s" % [
		_player.name, str(FactionDefs.faction_of(_player)),
		str(shooter.name) if shooter != null else "none",
		str(FactionDefs.faction_of(shooter)) if shooter != null else "none",
		str(FactionDefs.faction_of(_target)) if _target != null else "none",
		owner, str(blocked)])


## 飘字（CombatFX.damage_number）挂在哪、屏幕上看得见吗。它挂在
## `current_scene` 上，也就是本脚本这个节点底下，所以直接从子节点里找 Label3D。
func _fx_where() -> void:
	# 飘字是 Label3D，挂在 FxItem 底下，得递归找
	var labels := find_children("*", "Label3D", true, false)
	var tpos := Vector2.ZERO
	if _target != null and _cam != null:
		tpos = _cam.unproject_position(_target.global_position + Vector3(0.0, 0.6, 0.0))
	var desc := []
	var best_a := -1.0
	for l in labels:
		var l3 := l as Label3D
		var sp := _cam.unproject_position(l3.global_position) if _cam != null else Vector2.ZERO
		desc.append("%s@%s" % [l3.text, str(sp)])
		desc.append("[可见=%s aabb=%s scale=%.2f alpha=%.2f]" % [
			str(l3.is_visible_in_tree()), str(l3.get_aabb().size),
			float(l3.scale.x), float(l3.modulate.a)])
		# 最新的那个飘字字最大（F-30 的 scale 从 1.25 收到 0.85），拿它当放大中心
		if float(l3.modulate.a) > best_a:
			best_a = float(l3.modulate.a)
			_num_pos = sp
			_num_ok = true
	print("[feel-shot] 飘字 数量=%d 靶屏幕=%s 当前场景=%s %s" % [
		labels.size(), str(tpos), str(get_tree().current_scene.name), " ".join(desc)])


func _mb(index: int, pressed: bool) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = index
	ev.pressed = pressed
	if pressed:
		_shots_fired += 1
	Input.parse_input_event(ev)


func _shot(tag: String, note: String) -> void:
	var img := get_viewport().get_texture().get_image()
	var path := "%s/feel_%s.png" % [OUT_DIR, tag]
	var err := img.save_png(path)
	print("[feel-shot] %s  %s  size=%s err=%d" % [path, note, str(img.get_size()), err])


## 把同一帧的 viewport 纹理裁一块出来放大。只做 crop+resize，不重画任何像素：
## 飘字在 19 m 外只有 9 px，全屏图里确实看不清，放大图用来核对数字本身。
func _shot_crop(tag: String, note: String) -> void:
	if not _num_ok:
		print("[feel-shot] 没有飘字位置，跳过 %s" % tag)
		return
	var img := get_viewport().get_texture().get_image()
	var half := Vector2(110.0, 82.0)
	var x0 := int(clampf(_num_pos.x - half.x, 0.0, float(img.get_width() - 1)))
	var y0 := int(clampf(_num_pos.y - half.y, 0.0, float(img.get_height() - 1)))
	var w := int(minf(half.x * 2.0, float(img.get_width() - x0)))
	var h := int(minf(half.y * 2.0, float(img.get_height() - y0)))
	var sub := Image.create(w, h, false, img.get_format())
	sub.blit_rect(img, Rect2i(x0, y0, w, h), Vector2i.ZERO)
	sub.resize(int(w * 5), int(h * 5), Image.INTERPOLATE_NEAREST)
	var path := "%s/feel_%s.png" % [OUT_DIR, tag]
	var err := sub.save_png(path)
	print("[feel-shot] %s  %s  size=%s err=%d" % [path, note, str(sub.get_size()), err])


func _dump() -> void:
	print("[feel-shot] 结束：靶子总掉血=%.1f 射击数=%d 主场景子节点=%d" % [
		_target_damage(), _shots(), _game.get_child_count()])
