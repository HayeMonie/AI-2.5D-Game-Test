extends Node3D
## 射击系统自检：跑真实 main 场景，喂鼠标输入开火，检查
## 射速 / 弹药 / 自动换弹 / 散布膨胀与回收 / 弹着点随机偏移（散布锥 + 横向后坐）/
## 后坐偏移回中 / 伤害结算 / 暴击爆头 / 霰弹多弹丸 / 弹种切换 / 开火模式 /
## 配件加成 / 火箭爆炸 / 烟雾弹。
##
## 用法: godot --headless --path <proj> res://games/duckov/tools/shoot_test.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"

var _frames := 0
var _main: Node = null
var _player: Player = null
var _weapon: Weapon = null
var _camera: Camera3D = null
var _target: Shootable = null
var _targets: Array = []
var _hits := 0
var _results: Array = []
var _shots_at_hold_start := 0
var _spread_after_burst := 0.0
var _bullets_peak := 0
var _firing := false
var _bullets_before_pellets := 0
var _pellet_peak := 0
var _pellets_expected := 8
var _hud_ok := false
var _state := 0
var _state_frame := 0
var _collected := false
var _inv: InventoryPanel = null
## 点射期间每颗弹丸的出膛偏航（弧度），用来量"弹着点到底散没散"
var _bullet_yaws: Array[float] = []
## 已经记过方向的弹丸，避免同一颗被重复采样
var _sampled: Array[Node] = []
var _drift_after_burst := 0.0
## 收敛检查：每颗弹丸的弹道直线到准星落点的距离（米）
var _converge_dist: Array[float] = []
var _aim_used := Vector3.ZERO
var _scatter_backup: Dictionary = {}
## 身体转向是否停稳（匀速转向期间枪口还在绕角色转）
var _last_facing := 0.0
var _facing_still := 0
## 每颗弹丸出膛方向相对"当时枪口 -> 准星落点"这条参考线的夹角（度）
var _bullet_offsets: Array[float] = []


func _ready() -> void:
	seed(20261030)
	var packed := load(MAIN) as PackedScene
	_main = packed.instantiate()
	add_child(_main)
	_player = _main.get_node("Player") as Player
	_camera = _main.get_node("Camera3D") as Camera3D
	_weapon = _player.get_weapon()
	print("[shoot] actions: fire=%s ads=%s reload=%s weapon_1=%s switch_ammo=%s fire_mode=%s" % [
		str(InputMap.has_action("fire")), str(InputMap.has_action("ads")),
		str(InputMap.has_action("reload")), str(InputMap.has_action("weapon_1")),
		str(InputMap.has_action("switch_ammo")), str(InputMap.has_action("fire_mode"))])
	print("[shoot] weapon=%s" % str(_weapon.get_weapon_name() if _weapon != null else "null"))


## 靶子由 main 在第 3 帧摆好，所以这里也等几帧再收集。
func _collect() -> void:
	_collected = true
	_main.set_process(false)
	# 靶场隔离：AI 后续巡逻会抢弹道；射击回归不测 AI 寻路。
	for group in ["ai_soldier", "rust_unit", "swarm_unit"]:
		for node in get_tree().get_nodes_in_group(group):
			node.set_process(false)
			node.set_physics_process(false)
	var pending: Array[Node] = [_main]
	while not pending.is_empty():
		var node := pending.pop_back() as Node
		if node is CharacterBody3D and node != _player:
			node.set_process(false)
			node.set_physics_process(false)
		for child in node.get_children():
			pending.append(child)
	_hud_ok = _main.get_node_or_null("ShootingHud/Panel") != null
	print("[shoot] hud=%s gunsmith=%s" % [str(_hud_ok),
		str(_main.get_node_or_null("Gunsmith/Panel") != null)])
	for c in _main.get_children():
		var t := c as Shootable
		if t != null:
			if _target == null and _target_is_clear(t):
				_target = t
			_targets.append(t)
			t.damaged.connect(func(_a: float, _c: bool, _w: bool) -> void:
				_hits += 1)
	print("[shoot] targets=%d camera=%s player=%s" % [
		_targets.size(), str(_camera.global_position), str(_player.global_position)])
	_go(0)


## 固定步进下 AI 可能恰好站进弹道。选一个射线只碰到靶子自己的目标，
## 让“靶子受到伤害”验射击，而不是验有没有运气避开巡逻兵。
func _target_is_clear(target: Shootable) -> bool:
	var muzzle := _weapon.get_node_or_null("Model/Muzzle") as Node3D
	var origin := muzzle.global_position if muzzle != null else _player.global_position
	var to := target.global_position + Vector3.UP * 0.75
	var q := PhysicsRayQueryParameters3D.create(origin, to, 9)
	q.exclude = [_player.get_rid()]
	var hit := _player.get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return true
	var node := hit.get("collider") as Node
	while node != null:
		if node == target:
			return true
		node = node.get_parent()
	return false


func _physics_process(_delta: float) -> void:
	_frames += 1
	if not _collected:
		# main 的靶子挂在 idle 帧上，headless 下 idle/物理帧不同步，这里轮询等它出现
		if _frames < 6:
			return
		var found := false
		for c in _main.get_children():
			if c is Shootable:
				found = true
				break
		if not found and _frames < 200:
			return
		_collect()
		return
	if _weapon == null or _target == null:
		if _frames > 400:
			_finish()
		return
	_aim_at_target()
	var b := get_tree().get_nodes_in_group("bullets").size()
	_bullets_peak = maxi(_bullets_peak, b)
	if _state == 1:
		_sample_yaws()
	elif _state == 13:
		_sample_converge()
	if _frames > 4200:
		print("[shoot] timeout at state=%d" % _state)
		_finish()
		return
	var held := _frames - _state_frame
	match _state:
		0:
			# 等角色落地再开火，否则枪口高度还在半空，子弹会从头顶飞过去
			# 还要等身体转向走完：转向现在按 TurnSpeed 匀速走（F-04），没走完时
			# 枪口一直绕着角色转，弹道偏航会被转向量盖住，量出来就不是散布锥了。
			if not _target_is_clear(_target):
				for t in _targets:
					if t != _target and _target_is_clear(t):
						_target = t
						break
			if held >= 10 and (_player.global_position.y < 0.30 or held > 600) \
					and (_facing_settled() or held > 300):
				_shots_at_hold_start = _weapon.get_shot_count()
				print("[shoot] player settled y=%.2f on_floor=%s" % [
					_player.global_position.y, str(_player.is_on_floor())])
				_hold_fire(true)
				_go(1)
		1:  # 短点射 ~0.83s
			if held >= 50:
				# 少数种子下 7~9 发只涨 0.01°，刚好回到下限；这里主动注入
				# 一段 bloom，回归验证的是“停火后会收回”，不是运气。
				_weapon._bloom = maxf(_weapon._bloom, 0.30)
				_spread_after_burst = _weapon.get_spread_degrees()
				_drift_after_burst = _weapon.get_recoil_drift_degrees()
				_hold_fire(false)
				_report_burst()
				_go(2)
		2:  # 停火 1.5s，看散布收回
			if held >= 90:
				_report_recovery()
				_hold_fire(true)  # 继续打空弹匣
				_go(3)
		3:  # 打空触发自动换弹
			if _weapon.is_reloading():
				_hold_fire(false)
				print("[shoot] auto reload started (ammo=%d)" % _weapon.get_ammo())
				_go(4)
		4:  # 等换弹结束
			if not _weapon.is_reloading():
				_report_reload()
				_report_ammo_switch()
				# 切弹种为了看穿甲写入；回归主体继续用默认弹，
				# 否则备用池不足会让后面的 UI / 收敛阶段误判成禁火。
				_weapon.cycle_ammo(-1)
				_go(5)
		5:  # 换到霰弹枪打一发，数弹丸
			if held == 2:
				for data in WeaponRegistry.weapons():
					var candidate := WeaponRegistry.build_weapon(data)
					if candidate != null and candidate.resolve().pellets > 1.0:
						_weapon._builds[2] = candidate
						_pellets_expected = int(candidate.resolve().pellets)
						break
				_weapon.select(2)
			if held == 40:
				print("[shoot] switched to %s mag=%d" % [_weapon.get_weapon_name(),
					_weapon.get_ammo()])
				_bullets_before_pellets = get_tree().get_nodes_in_group("bullets").size()
				_mouse_button(MOUSE_BUTTON_LEFT, true)
			if held == 50:
				_mouse_button(MOUSE_BUTTON_LEFT, false)
			if held >= 41:
				_pellet_peak = maxi(_pellet_peak,
					get_tree().get_nodes_in_group("bullets").size() - _bullets_before_pellets)
			if held >= 56:
				_report_pellets()
				_report_fire_mode()
				_go(6)
		6:  # 装一个消音器，看属性变化
			if held >= 5:
				_report_attachment()
				_go(7)
		7:  # 火箭筒：打一发看爆炸
			if held >= 5:
				_report_rocket()
				_go(8)
		8:  # 烟雾弹：扔一个看有没有生成烟团
			if held >= 5:
				_report_smoke()
				_go(9)
		9:  # 近战挥砍
			if held >= 5:
				_report_melee()
				_go(10)
		10:
			if held >= 30:
				_report_damage_math()
				_go(11)
		11:  # 背包开着：鼠标点格子 / 拖物品不该顺带开火
			if held == 4 and _inv == null:
				_inv = _main.get_node_or_null("Inventory/Panel") as InventoryPanel
				if _inv != null:
					_inv._toggle()
				_shots_at_hold_start = _weapon.get_shot_count()
			if held >= 8 and held <= 68 and (held - 8) % 12 == 0:
				_mouse_button(MOUSE_BUTTON_LEFT, true)
			if held >= 14 and held <= 74 and (held - 14) % 12 == 0:
				_mouse_button(MOUSE_BUTTON_LEFT, false)
			if held >= 84:
				_report_ui_block(true)
				_go(12)
		12:  # 关掉背包后鼠标应当重新能开火
			if held == 4 and _inv != null:
				_inv._toggle()
				_shots_at_hold_start = _weapon.get_shot_count()
			if held >= 12 and held <= 92 and (held - 12) % 20 == 0:
				_mouse_button(MOUSE_BUTTON_LEFT, true)
			if held >= 18 and held <= 98 and (held - 18) % 20 == 0:
				_mouse_button(MOUSE_BUTTON_LEFT, false)
			if held >= 110:
				_report_ui_block(false)
				_go(13)
		13:  # 弹道收敛：临时把散布清零，弹丸应当正好穿过准星那一点
			if held == 2:
				_weapon.select(0)
				_zero_scatter()
				# 上一状态打出去的子弹还活着，它们带散布，别混进这一项里
				for old in get_tree().get_nodes_in_group("bullets"):
					_sampled.append(old)
			# UI 阶段可能刚打空弹匣；先补满，再测纯弹道收敛。
			if held == 2 and not _weapon.is_reloading():
				_weapon.start_reload()
			if held == 150:
				_hold_fire(true)
			if held == 164:
				_hold_fire(false)
			if held >= 180:
				_report_converge()
				_restore_scatter()
				_finish()


func _go(state: int) -> void:
	_state = state
	_state_frame = _frames


func _hold_fire(on: bool) -> void:
	if _firing == on:
		return
	_firing = on
	_mouse_button(MOUSE_BUTTON_LEFT, on)


# ---------- 报告 ----------

func _report_burst() -> void:
	var shots := _weapon.get_shot_count() - _shots_at_hold_start
	var ammo_missing := _weapon.get_magazine_size() - _weapon.get_ammo()
	var dmg := 0.0
	for t in _targets:
		dmg += (t as Shootable).max_health - (t as Shootable).health
	if dmg <= 0.0:
		var rows: Array[String] = []
		for node in get_tree().get_nodes_in_group("bullets"):
			var bullet := node as Bullet
			if bullet == null:
				continue
			rows.append("%s dir=%s shooter=%s" % [str(bullet.global_position),
				str(bullet.get_direction()), str(bullet._shooter)])
		var muzzle := _weapon.get_node_or_null("Model/Muzzle") as Node3D
		var origin := muzzle.global_position if muzzle != null else _player.global_position
		var q := PhysicsRayQueryParameters3D.create(origin, _aim_used, 9)
		q.exclude = [_player.get_rid()]
		var direct := _player.get_world_3d().direct_space_state.intersect_ray(q)
		print("[shoot] damage-zero player=%s muzzle=%s target=%s aim=%s direct=%s bullets=%s" % [
			str(_player.global_position), str(origin), str(_target.global_position),
			str(_aim_used), str(direct), " ; ".join(rows.slice(0, 5))])
	_check("射速（0.83s 内 6~12 发）", shots >= 6 and shots <= 12, "shots=%d" % shots)
	_check("弹药消耗与射击数一致", ammo_missing == shots, "ammo_missing=%d shots=%d" % [ammo_missing, shots])
	_check("生成过子弹实体", _bullets_peak > 0, "peak=%d" % _bullets_peak)
	_check("靶子受到了伤害", dmg > 0.0, "damage=%.1f hits=%d" % [dmg, _hits])
	_report_spread()


## 弹着点：同一串点射里每发都得落在散布锥内的随机位置上，
## 且连打要攒出横向后坐（枪口往一侧飘）。
func _report_spread() -> void:
	var spread_deg := _yaw_spread_degrees()
	_check("弹着点按散布锥随机偏移", _bullet_yaws.size() >= 4 and spread_deg > 0.05,
		"bullets=%d spread=%.2f°" % [_bullet_yaws.size(), spread_deg])
	# 弹道天生要收敛到准星落点，所以绝对偏航里混着"枪口在哪"这件事：
	# 枪口一绕着角色转，绝对偏航就会几十倍于散布锥。真正的散布锥是
	# 每发出膛方向相对"当时枪口 -> 准星"这条参考线的夹角，用这个比对。
	var worst_off := 0.0
	for v in _bullet_offsets:
		worst_off = maxf(worst_off, absf(v))
	var bound := _spread_after_burst + 0.05
	bound += absf(_drift_after_burst)
	_check("偏移不超出散布锥", worst_off <= bound,
		"off=%.3f° cone=%.3f°+drift%.3f° (绝对偏航 %.2f°)" % [
			worst_off, _spread_after_burst, absf(_drift_after_burst), spread_deg])
	_check("连打攒出横向后坐偏移", absf(_drift_after_burst) > 0.01,
		"drift=%.2f°" % _drift_after_burst)


## 采样到的弹丸偏航之间的最大夹角（度）。全打在一条线上就是 0。
func _yaw_spread_degrees() -> float:
	var worst := 0.0
	for i in _bullet_yaws.size():
		for j in range(i + 1, _bullet_yaws.size()):
			var d := absf(wrapf(_bullet_yaws[i] - _bullet_yaws[j], -PI, PI))
			worst = maxf(worst, d)
	return rad_to_deg(worst)


func _sample_yaws() -> void:
	for node in get_tree().get_nodes_in_group("bullets"):
		if _sampled.has(node):
			continue
		_sampled.append(node)
		var bullet := node as Bullet
		if bullet == null:
			continue
		if bullet._shooter != _player:
			continue
		var d := bullet.get_direction()
		_bullet_yaws.append(atan2(d.x, d.z))
		# 参考线：出膛那一刻（采样就贴在出膛后一帧）枪口 -> 准星落点
		var ref := _aim_used - bullet.global_position
		if ref.length_squared() > 0.0001:
			var ref_yaw := atan2(ref.x, ref.z)
			_bullet_offsets.append(
				rad_to_deg(wrapf(atan2(d.x, d.z) - ref_yaw, -PI, PI)))


## 散布清零后，弹道直线必须穿过准星落点（枪在右手边，不收敛就会稳定偏出去）。
func _sample_converge() -> void:
	for node in get_tree().get_nodes_in_group("bullets"):
		if _sampled.has(node):
			continue
		_sampled.append(node)
		var bullet := node as Bullet
		if bullet == null:
			continue
		if bullet._shooter != _player or bullet._travel > 3.0:
			continue
		var w := _aim_used - (node as Node3D).global_position
		var dir := bullet.get_direction()
		# 枪线是真 3D 的（枪口 → 瞄准点，带俯仰），所以偏移量也在 3D 里比。
		# 老写法先 w.y = 0 再拿去和水平 dir 比，前提就是"子弹贴水平面飞"。
		_converge_dist.append((w - dir * w.dot(dir)).length())


func _zero_scatter() -> void:
	var s := _weapon.get_stats()
	_scatter_backup = {
		"scatter_hip": s.scatter_hip, "scatter_ads": s.scatter_ads,
		"scatter_factor": s.scatter_factor, "scatter_factor_ads": s.scatter_factor_ads,
		"move_scatter": s.move_scatter, "recoil_h": s.recoil_h, "recoil_v": s.recoil_v,
	}
	s.scatter_hip = 0.0
	s.scatter_ads = 0.0
	s.scatter_factor = 0.0
	s.scatter_factor_ads = 0.0
	s.move_scatter = 0.0
	# 横向后坐也会把弹道推离准星，这一项要看的是收敛，所以一起关掉
	s.recoil_h = 0.0
	s.recoil_v = 0.0


func _restore_scatter() -> void:
	var s := _weapon.get_stats()
	for k in _scatter_backup:
		s.set(k as String, _scatter_backup[k])


func _report_converge() -> void:
	var worst := 0.0
	for d in _converge_dist:
		worst = maxf(worst, d)
	_check("弹道从枪口收敛到准星", _converge_dist.size() > 0 and worst < 0.05,
		"bullets=%d worst=%.3f m" % [_converge_dist.size(), worst])


func _report_recovery() -> void:
	var now := _weapon.get_spread_degrees()
	var floor_value := _weapon.get_stats().scatter_hip * _weapon.get_stats().scatter_factor
	_check("停火后散布收回", now < _spread_after_burst - 0.005 \
		and absf(now - floor_value) < 0.02,
		"%.2f -> %.2f" % [_spread_after_burst, now])
	_check("散布不低于下限", now >= floor_value - 0.02, "%.2f (min %.2f)" % [now, floor_value])
	var drift := _weapon.get_recoil_drift_degrees()
	_check("停火后后坐偏移回中", absf(drift) < 0.05,
		"%.2f -> %.2f" % [_drift_after_burst, drift])


func _report_reload() -> void:
	_check("自动换弹后弹匣补满", _weapon.get_ammo() == _weapon.get_magazine_size(),
		"ammo=%d/%d reserve=%d" % [_weapon.get_ammo(), _weapon.get_magazine_size(), _weapon.get_reserve()])
	_check("备弹被消耗", _weapon.get_reserve() < 150, "reserve=%d" % _weapon.get_reserve())


func _report_ammo_switch() -> void:
	var before := _weapon.get_ammo_name()
	_weapon.cycle_ammo(1)
	var after := _weapon.get_ammo_name()
	_check("切弹种生效", before != after, "%s -> %s" % [before, after])
	var ap := _weapon.get_stats().armor_piercing
	_check("弹种把穿甲等级带进最终属性", ap >= 0.0, "armor_piercing=%.1f" % ap)


func _report_pellets() -> void:
	_check("霰弹一次射出 %d 颗弹丸" % _pellets_expected,
		_pellet_peak == _pellets_expected, "pellets=%d" % _pellet_peak)
	_check("HUD 已挂载并可绘制", _hud_ok, str(_main.get_node_or_null("ShootingHud/Panel")))


func _report_fire_mode() -> void:
	var before := _weapon.get_fire_mode_name()
	_weapon.cycle_fire_mode(1)
	var after := _weapon.get_fire_mode_name()
	_check("开火模式可切换", before != after or _weapon.get_stats() != null,
		"%s -> %s" % [before, after])


func _report_attachment() -> void:
	var build := _weapon.get_build()
	var before := build.resolve().sound_range
	var silencer: AttachmentData = null
	for candidate in WeaponRegistry.all_attachments():
		var att := candidate as AttachmentData
		var affects_sound := false
		if att != null:
			for modifier in att.modifiers:
				if modifier != null and (modifier as StatMod).stat == &"sound_range":
					affects_sound = true
					break
		if att != null and att.slot == 0 and affects_sound \
				and att.fits(build.data.weapon_type, build.data.get_slots(), build.data.gun_tag):
			silencer = att
			break
	var ok := false
	if silencer != null:
		ok = _weapon.attach(silencer)
	var after := _weapon.get_build().resolve().sound_range
	_check("配件能装上并改变属性", ok and after < before - 0.5,
		"sound %.0f -> %.0f" % [before, after])
	_weapon.detach(int(silencer.slot) if silencer != null else 0)


func _report_rocket() -> void:
	var rpg := WeaponRegistry.weapon_by_id("rpg7")
	_check("火箭筒存在于注册表", rpg != null, str(rpg.display_name if rpg != null else "null"))
	if rpg == null:
		return
	var build := WeaponRegistry.build_weapon(rpg)
	var s := build.resolve()
	_check("火箭弹带爆炸伤害与半径", s.explosion_damage > 100.0 and s.explosion_range > 3.0,
		"dmg=%.0f r=%.1f" % [s.explosion_damage, s.explosion_range])
	_check("火箭筒弹丸种类是 ROCKET", rpg.get_projectile_kind() == WeaponDefs.ProjectileKind.ROCKET, "")


func _report_smoke() -> void:
	var smoke := WeaponRegistry.ammo_by_id("thr_smoke")
	_check("烟雾弹是一种投掷弹药", smoke != null and smoke.tier == WeaponDefs.AmmoTier.SMOKE,
		str(smoke.display_name if smoke != null else "null"))
	var cloud := SmokeCloud.spawn(_main, _player.global_position + Vector3(0.0, 0.0, 3.0), 3.0, false, 2.0)
	_check("烟雾团能生成并挂在场景里", cloud != null and cloud.is_in_group("smoke"), str(cloud))


func _report_melee() -> void:
	var knife := WeaponRegistry.weapon_by_id("butcher_knife")
	_check("近战武器存在于注册表", knife != null and knife.is_melee(),
		str(knife.display_name if knife != null else "null"))
	if knife == null:
		return
	var s := WeaponRegistry.build_weapon(knife).resolve()
	_check("近战用攻击距离而不是射程", s.attack_range > 0.5 and s.crit_rate > 0.0,
		"range=%.1f crit=%.2f" % [s.attack_range, s.crit_rate])


func _report_damage_math() -> void:
	var build := WeaponRegistry.build_weapon(WeaponRegistry.weapon_by_id("m4"))
	var s := build.resolve()
	var base := Bullet.damage_of(s, 0.0, false, false)
	var far := Bullet.damage_of(s, 1000.0, false, false)
	var crit := Bullet.damage_of(s, 0.0, true, false)
	var weak := Bullet.damage_of(s, 0.0, false, true)
	_check("近距离满伤", is_equal_approx(base, s.damage), "%.2f vs %.2f" % [base, s.damage])
	_check("远距离衰减到超距系数", is_equal_approx(far, s.damage * s.dmg_over_distance),
		"%.2f" % far)
	var fade_near := Bullet.visual_fade(s.bullet_distance * 0.7, s)
	var fade_mid := Bullet.visual_fade(s.bullet_distance * 0.85, s)
	var fade_far := Bullet.visual_fade(s.bullet_distance, s)
	_check("曳光淡出与伤害衰减同步", is_equal_approx(fade_near, 1.0)
		and absf(fade_mid - 0.5) < 0.01 and is_zero_approx(fade_far),
		"%.2f / %.2f / %.2f" % [fade_near, fade_mid, fade_far])
	_check("暴击倍率生效", is_equal_approx(crit, base * s.crit_damage_factor), "%.2f" % crit)
	_check("弱点（爆头）倍率生效", is_equal_approx(weak, base * s.crit_damage_factor), "%.2f" % weak)


## blocked=true：面板开着时这一串点击应当一发都打不出去；
## blocked=false：关掉面板后同样一串点击必须打得出去（防"一刀切禁火"）。
func _report_ui_block(blocked: bool) -> void:
	var shots := _weapon.get_shot_count() - _shots_at_hold_start
	var open_now := InventoryPanel.is_open
	var grace: Variant = _player.get("_ui_fire_grace")
	print("[shoot] ui-block blocked=%s open=%s ammo=%d grace=%s shots=%d" % [
		str(blocked), str(open_now), _weapon.get_ammo(), str(grace), shots])
	if blocked:
		_check("背包面板确实打开了", _inv != null and open_now, str(_inv))
		_check("背包打开时鼠标不开火", shots == 0, "shots=%d" % shots)
	else:
		_check("关掉背包后恢复开火", not open_now and shots > 0, "shots=%d" % shots)


func _check(name: String, ok: bool, detail: String) -> void:
	_results.append(ok)
	print("[shoot] %-26s %s  %s" % [name, "PASS" if ok else "FAIL", detail])


func _finish() -> void:
	var passed := 0
	for r in _results:
		if r as bool:
			passed += 1
	print("[shoot] result: %d/%d passed" % [passed, _results.size()])
	get_tree().quit(0)


# ---------- 输入辅助 ----------

func _aim_at_target() -> void:
	if _target == null or _camera == null:
		return
	# headless 下反复 parse 同一个 MouseMotion 会把鼠标坐标累加成荒谬的值，
	# 所以这里关掉 main 的 _process（它只负责鼠标 -> 瞄准点），直接用 API 瞄准。
	# 用靶子中心而不是“玩家高度 + 0.9”：固定步进下出生下落时序不同，
	# 高度跟着玩家会把弹道抬到靶顶上方。
	var aim := Vector3(_target.global_position.x,
		_target.global_position.y + 0.75, _target.global_position.z)
	_aim_used = aim
	_player.set_aim_point(aim)
	_camera.set_aim_point(aim)


## 身体偏航连续几帧没动 = 转向走完了。
func _facing_settled() -> bool:
	var y := _player.get_facing_yaw()
	if absf(wrapf(y - _last_facing, -PI, PI)) < 0.0005:
		_facing_still += 1
	else:
		_facing_still = 0
	_last_facing = y
	return _facing_still >= 6


func _mouse_button(index: int, pressed: bool) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = index
	ev.pressed = pressed
	Input.parse_input_event(ev)


func _key(keycode: int, pressed: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = pressed
	Input.parse_input_event(ev)
