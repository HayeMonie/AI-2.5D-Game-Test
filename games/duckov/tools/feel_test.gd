extends Node3D
## FEEL 手感校准回归测试（F-01 ~ F-32）。
## 跑真实 main 场景，逐条断言 `FeelTuning`（data/tuning/feel.tres）里已经落地的数值，
## 以及玩家 / 相机 / 武器 / 伤害结算真正跑出来的行为。
## 只在自动化能给出客观判据的条目上断言；必须靠人眼/人耳判断的标"人工"。
## 用法: godot --headless --fixed-fps 60 --path <proj> res://games/duckov/tools/feel_test.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const DT := 1.0 / 60.0
const SOLDIER := preload("res://games/duckov/scripts/ai/ai_soldier.gd")

# ---------------------------------------------------------------- 状态机
const S_COLLECT := 0
const S_SETTLE := 1
const S_WALK := 2
const S_SPRINT := 3
const S_DODGE := 4
const S_TURN := 5
const S_TURN_ADS := 6
const S_NOISE_WALK := 7
const S_NOISE_SPRINT := 8
const S_AIM := 9
const S_CAM := 10
const S_FRACTURE := 11
const S_GROUND := 12
const S_DONE := 13

const FRAMES_SETTLE := 150
const FRAMES_WALK := 70
const FRAMES_SPRINT := 80
const FRAMES_DODGE := 120
const FRAMES_TURN := 130
const FRAMES_TURN_ADS := 70
const FRAMES_NOISE := 110
const FRAMES_AIM := 16
const FRAMES_CAM := 110
const FRAMES_FRACTURE := 80
const FRAMES_GROUND := 46

var _frames := 0
var _main: Node = null
var _player: Player = null
var _camera: TopDownCamera = null
var _weapon: Weapon = null
var _hud: ShootingHud = null
var _target: Shootable = null
var _attrs: AttributesComponent = null
## 运动相共同的起跑点。出生点在实测里离建筑只有 ~11 m：几相连着跑，位移会一路
## 累积到墙根，贴墙后 move_and_slide 把水平速度清成 0，翻滚峰值与脚步就全成 0 了。
## 所以每个运动相都从这个落地点重新起步，而不是接着上一相停下的位置。
var _runway := Vector3.ZERO
var _runway_ok := false
var _ground_i := 0
var _ground_body: StaticBody3D = null
# F-23 实体检查用的士兵：生成后停掉它的物理 tick，空中静置当靶子
var _f23_soldier = null

var _results: Array = []
var _fails := 0
var _collected := false
var _state := S_COLLECT
var _state_frame := 0

# 移动采样
var _p0 := Vector3.ZERO
var _vmax := 0.0
var _v1 := 0.0
var _ramp := -1
var _dist := 0.0
var _speeds: Array[float] = []
# 翻滚采样
var _dodge_frames := 0
var _dodge_max_speed := 0.0
var _dodge_invuln_frames := 0
var _dodge_cooldown_frames := -1
var _dodge_cooldown_at_end := 0.0
# 转向采样
var _yaw_prev := 0.0
var _turn_step := 0.0
var _turn_total := 0.0
var _turn_want := 0.0
# 噪音采样
var _noise_last := 0
var _noise_gaps: Array = []
var _noise_behavior := ""
# 瞄准
var _aim_y := 0.0
var _aim_want_y := 0.0
var _aim_ok := false


func _ready() -> void:
	var packed := load(MAIN) as PackedScene
	_main = packed.instantiate()
	add_child(_main)
	_player = _main.get_node("Player") as Player
	_camera = _main.get_node("Camera3D") as Camera3D
	_weapon = _player.get_weapon()
	_attrs = _player.get_attributes()
	print("[feel] boot: player=%s weapon=%s camera=%s" % [
		str(_player != null), str(_weapon != null), str(_camera != null)])
	print("[feel] feel_table=%s booted=%s" % [
		str(FeelTuning.feel_table() != null), str(FeelTuning.WALK_ACC)])


## HUD 是 main 在 idle 帧挂上去的，这里轮询等它出现。
func _collect() -> void:
	_collected = true
	_main.set_process(false)
	_hud = _main.get_node_or_null("ShootingHud/Panel") as ShootingHud
	for c in _main.get_children():
		if c is Shootable:
			_target = c as Shootable
			break
	_checks_static()
	_go(S_SETTLE)


func _physics_process(_delta: float) -> void:
	_frames += 1
	if not _collected:
		if _frames < 6:
			return
		var found := false
		for c in _main.get_children():
			if c is Shootable:
				found = true
				break
		if not found and _frames < 240:
			return
		_collect()
		return
	if _frames > 4000:
		print("[feel] timeout at state=%d" % _state)
		_finish()
		return
	_state_frame += 1
	match _state:
		S_SETTLE:
			_tick_settle()
		S_WALK:
			_tick_walk()
		S_SPRINT:
			_tick_sprint()
		S_DODGE:
			_tick_dodge()
		S_TURN:
			_tick_turn(false)
		S_TURN_ADS:
			_tick_turn(true)
		S_NOISE_WALK:
			_tick_noise(false)
		S_NOISE_SPRINT:
			_tick_noise(true)
		S_AIM:
			_tick_aim()
		S_CAM:
			_tick_cam()
		S_FRACTURE:
			_tick_fracture()
		S_GROUND:
			_tick_ground()
		S_DONE:
			_finish()
		_:
			_finish()


func _go(s: int) -> void:
	_state = s
	_state_frame = 0


## 回到起跑点重新起步。见 `_runway` 的注释：不清位置的话，几个运动相会串成一条
## 越走越远的路线，最后贴在被挡住的那一面上，量出来的速度恒为 0。
func _to_runway() -> void:
	if not _runway_ok:
		return
	_player.global_position = _runway
	_player.velocity = Vector3.ZERO


func _held() -> int:
	return _state_frame


# ================================================================ 静态 / 纯函数断言

func _checks_static() -> void:
	_f05_fall()
	_f06_weight()
	_f07_stamina()
	_f08_temperature()
	_f09_ground()
	_f11_camera_fields()
	_f12_ads()
	_f14_fan_constants()
	_f15_shake()
	_f16_collide()
	_f17_mount()
	_f18_fire_rate()
	_f19_spread()
	_f20_recovery()
	_f21_falloff()
	_f22_pierce()
	_f23_parts()
	_f23_boxes_spawn()
	_f24_armor()
	_f25_element()
	_f26_switch()
	_f27_swing()
	_f28_silenced()
	_f29_flash_and_casing()
	_f30_damage_number()
	_f03_curve()
	_f04_turn_constants()
	_f31_manual()
	_f32_gate()


## 相对误差比较（0 期望时退化为绝对误差）。
func _near(got: float, want: float, tol := 0.03) -> bool:
	var base := maxf(absf(want), 0.0001)
	return absf(got - want) <= base * tol


func _check(id: String, title: String, ok: bool, detail: String) -> void:
	_results.append(ok)
	if not ok:
		_fails += 1
	print("[feel] %-4s %-30s %s  %s" % [id, title, "PASS" if ok else "FAIL", detail])


func _note(id: String, title: String, detail: String) -> void:
	print("[feel] %-4s %-30s %s  %s" % [id, title, "人工", detail])


func _f05_fall() -> void:
	_check("F-05", "台阶/跌落常量",
		_near(FeelTuning.STEP_HEIGHT, 0.7) and _near(FeelTuning.STEP_REACH, 0.75)
		and _near(FeelTuning.STEP_EPS, 0.02) and _near(FeelTuning.SLOPE_LIMIT, 50.0)
		and _near(FeelTuning.FALL_SAFE_HEIGHT, 3.0) and _near(FeelTuning.FALL_STUN_HEIGHT, 5.0)
		and _near(FeelTuning.FALL_STUN_TIME, 0.4) and _near(FeelTuning.FALL_DAMAGE_HEIGHT, 6.0)
		and _near(FeelTuning.FALL_DAMAGE_PER_M, 3.0) and _near(FeelTuning.FALL_MAX_DAMAGE, 40.0),
		"step=%.2f/%.2f/%.2f slope=%.0f fall=%.0f/%.0f/%.2f/%.0f/%.0f/%.0f" % [
			FeelTuning.STEP_HEIGHT, FeelTuning.STEP_REACH, FeelTuning.STEP_EPS,
			FeelTuning.SLOPE_LIMIT, FeelTuning.FALL_SAFE_HEIGHT, FeelTuning.FALL_STUN_HEIGHT,
			FeelTuning.FALL_STUN_TIME, FeelTuning.FALL_DAMAGE_HEIGHT,
			FeelTuning.FALL_DAMAGE_PER_M, FeelTuning.FALL_MAX_DAMAGE])
	# 三档阈值真的分档：直接调 _apply_fall 读回归字段
	var hp_before := -1.0
	if _attrs != null and _attrs.health != null:
		hp_before = _attrs.health.current_health
	var rows: Array = []
	var ok := true
	for drop in [2.0, 3.0, 4.0, 5.0, 6.0, 8.0, 20.0]:
		_player._apply_fall(drop)
		var dmg := _player._last_fall_damage
		var stun := _player._last_fall_stun
		var want_dmg := 0.0
		if drop >= FeelTuning.FALL_DAMAGE_HEIGHT:
			want_dmg = minf((drop - FeelTuning.FALL_DAMAGE_HEIGHT)
				* FeelTuning.FALL_DAMAGE_PER_M, FeelTuning.FALL_MAX_DAMAGE)
		var want_stun := FeelTuning.FALL_STUN_TIME if drop >= FeelTuning.FALL_STUN_HEIGHT else 0.0
		if not _near(dmg, want_dmg, 0.001) or not _near(stun, want_stun, 0.001):
			ok = false
		rows.append("%.0fm:%.1f/%.2f" % [drop, dmg, stun])
	_check("F-05", "跌落分档 3/5/6 m + 上限 40", ok, "  ".join(rows))
	if _attrs != null and _attrs.health != null and hp_before > 0.0:
		_attrs.health.current_health = hp_before


func _f06_weight() -> void:
	if _attrs == null:
		_check("F-06", "负重换档", false, "attributes 为空")
		return
	var st := _attrs.stats
	var base_walk := float(CharacterStats.BASE_VALUES[CharacterStats.K_WALK_SPEED])
	var base_dash := float(CharacterStats.BASE_VALUES[CharacterStats.K_DASH_SPEED])
	_attrs.weight_effects_enabled = true
	var mw := maxf(_attrs.max_weight(), 1.0)
	var rows: Array = []
	var ok := true
	# ratio -> 期望 (walk, dash)：四档 buff 分别给 WalkSpeed / DashSpeed 一个百分比
	var cases := [
		[0.10, base_walk * 1.15, base_dash * 1.10, "轻装"],
		[0.50, base_walk, base_dash, "正常"],
		[0.90, base_walk * 0.60, base_dash * 0.65, "超重"],
		[1.50, 0.0, 0.0, "超载"],
	]
	for c in cases:
		var ratio: float = c[0]
		# max_weight() 读的是**修饰后**的上限，直接拿它当 set_load 的基数会把上限
		# 再乘一遍修饰（实测 1.33x），比例就缩水成 0.75 倍。先设一次读回有效上限再配重。
		_attrs.set_load(ratio * mw, mw)
		_attrs.set_load(ratio * _attrs.max_weight(), mw)
		_attrs._update_weight()
		var w := _attrs.walk_speed()
		var d := st.dash_speed()
		var good := _near(w, c[1], 0.05) and _near(d, c[2], 0.05)
		if not good:
			ok = false
		rows.append("%s r=%.2f(%s,实%.2f) walk=%.2f/%.2f dash=%.2f/%.2f" % [
			c[3], ratio, _attrs.weight_tier_name(), _attrs.weight_ratio(),
			w, c[1], d, c[2]])
	_check("F-06", "负重四档速度（误差≤5%）", ok, " | ".join(rows))
	# 超载时 dash 归零 -> 翻滚起不来
	_attrs.set_load(1.5 * mw, mw)
	_attrs.set_load(1.5 * _attrs.max_weight(), mw)
	_attrs._update_weight()
	_check("F-06", "超载时翻滚被禁用",
		st.dash_speed() <= 0.001 and not _player._can_dodge(),
		"dash=%.2f can_dodge=%s" % [st.dash_speed(), str(_player._can_dodge())])
	# 复原到"正常"这一档：后面测移动手感的相位要在**基础**速度上跑，
	# 不然会挂着"轻盈"的 +15% 把 F-01 / F-02 / F-03 全部带偏。
	_attrs.set_load(0.5 * mw, mw)
	_attrs.set_load(0.5 * _attrs.max_weight(), mw)
	_attrs._update_weight()


func _f07_stamina() -> void:
	if _attrs == null or _attrs.stamina == null or _attrs.vitals == null:
		_check("F-07", "耐力", false, "stamina/vitals 为空")
		return
	var st := _attrs.stamina
	var vt := _attrs.vitals
	var ok_rate := _near(st.drain_rate(), 7.0) and _near(st.recover_rate(), 20.0) \
		and _near(st.recover_time(), 1.5)
	_check("F-07", "耐力速率 7/20/1.5s", ok_rate,
		"drain=%.1f recover=%.1f delay=%.2f max=%.0f" % [
			st.drain_rate(), st.recover_rate(), st.recover_time(), st.max_stamina()])
	vt.energy = vt.max_energy
	vt.water = vt.max_water
	var m_full := _attrs.stamina_recover_multiplier()
	vt.energy = vt.max_energy * 0.20
	var m_low := _attrs.stamina_recover_multiplier()
	vt.energy = 0.0
	var m_out := _attrs.stamina_recover_multiplier()
	vt.energy = vt.max_energy
	vt.water = 0.0
	var m_thirst := _attrs.stamina_recover_multiplier()
	vt.water = vt.max_water
	var ok_mult := _near(m_full, 1.0) and _near(m_low, 0.7) \
		and _near(m_out, 0.4) and _near(m_thirst, 0.4)
	_check("F-07", "恢复倍率 1.0/0.7/0.4", ok_mult,
		"满=%.2f 低=%.2f 能量见底=%.2f 缺水=%.2f" % [m_full, m_low, m_out, m_thirst])
	# 消耗与恢复真的按倍率走
	st.recover_multiplier = 1.0
	st.current = 50.0
	st._recover_timer = 0.0
	st.update(1.0, true)
	var after_drain := st.current
	st.update(1.4, false)   # 还没到 recover_time，不回
	var idle := st.current
	st.update(0.2, false)   # 越过 1.5s 后按 20/s 回
	var after_recover := st.current
	st.recover_multiplier = 0.7
	st.current = 50.0
	st._recover_timer = 0.0
	st.update(1.4, false)
	st.update(0.1, false)
	var after_scaled := st.current
	st.recover_multiplier = 1.0
	var ok_flow := _near(after_drain, 43.0, 0.01) and _near(idle, 43.0, 0.01) \
		and _near(after_recover, 47.0, 0.01) and _near(after_scaled, 51.4, 0.01)
	_check("F-07", "消耗/延迟/恢复链路", ok_flow,
		"跑1s=%.2f 静默1.4s=%.2f 再0.2s=%.2f 倍率0.7=%.2f" % [
			after_drain, idle, after_recover, after_scaled])
	st.refill()


func _f08_temperature() -> void:
	if _attrs == null or _attrs.vitals == null:
		_check("F-08", "体温", false, "vitals 为空")
		return
	var vt := _attrs.vitals
	var ok_c := _near(FeelTuning.TEMP_COLD_THRESHOLD, 36.0) \
		and _near(FeelTuning.TEMP_HEAT_THRESHOLD, 38.5) \
		and _near(FeelTuning.TEMP_COLD_STAMINA_MULT, 0.8) \
		and _near(FeelTuning.TEMP_HEAT_WATER_COST, 0.25) \
		and _near(FeelTuning.TEMP_DRIFT_RATE, 0.35) \
		and _near(FeelTuning.TEMP_NORMAL, 37.0)
	_check("F-08", "体温常量 36/38.5/0.8/0.25/0.35", ok_c,
		"cold=%.1f heat=%.1f mult=%.2f water=%.2f drift=%.2f normal=%.1f" % [
			FeelTuning.TEMP_COLD_THRESHOLD, FeelTuning.TEMP_HEAT_THRESHOLD,
			FeelTuning.TEMP_COLD_STAMINA_MULT, FeelTuning.TEMP_HEAT_WATER_COST,
			FeelTuning.TEMP_DRIFT_RATE, FeelTuning.TEMP_NORMAL])
	# 三档判定
	vt.energy = vt.max_energy
	vt.water = vt.max_water
	vt.body_temp = 37.0
	var s_norm := vt.temp_status()
	vt.body_temp = 35.5
	var s_cold := vt.temp_status()
	vt.body_temp = 39.0
	var s_heat := vt.temp_status()
	var ok_s := s_norm == Vitals.TempStatus.NORMAL and s_cold == Vitals.TempStatus.COLD \
		and s_heat == Vitals.TempStatus.HEAT
	_check("F-08", "体温三档判定", ok_s, "37=正常 35.5=%s 39=%s" % [
		vt.temp_status_name() if false else str(s_cold), str(s_heat)])
	# 失温叠加到耐力恢复倍率
	vt.body_temp = 35.5
	var m_cold := _attrs.stamina_recover_multiplier()
	vt.body_temp = 37.0
	_check("F-08", "失温再压耐力恢复 ×0.8", _near(m_cold, 0.8),
		"cold_mult=%.2f" % m_cold)
	# 漂移速率：能量/水分见底时只能跟着环境走，每 0.1s 漂 0.035
	vt.energy = 0.0
	vt.ambient_temp = 20.0
	vt.body_temp = 37.0
	vt.tick_temperature(1.0)
	var drifted := vt.body_temp
	vt.energy = vt.max_energy
	vt.water = vt.max_water
	vt.body_temp = 37.0
	_check("F-08", "体温漂移 0.35°C/s", _near(drifted, 36.65, 0.01),
		"1s 后=%.3f (want 36.650)" % drifted)
	# 骨折：压速度 + 禁跑
	_check("F-08", "骨折速度系数 0.65 + 禁跑",
		_near(FeelTuning.FRACTURE_SPEED_MULT, 0.65) and FeelTuning.FRACTURE_NO_SPRINT,
		"mult=%.2f no_sprint=%s" % [
			FeelTuning.FRACTURE_SPEED_MULT, str(FeelTuning.FRACTURE_NO_SPRINT)])


func _f09_ground() -> void:
	var ok := true
	var rows: Array = []
	var want_sp := {"default": 1.0, "water": 0.6, "mud": 0.75, "snow": 0.85}
	var want_ac := {"default": 1.0, "water": 0.75, "mud": 0.8, "snow": 0.9}
	for k in want_sp:
		var gs := FeelTuning.ground_speed_mult(k)
		var ga := FeelTuning.ground_acc_mult(k)
		if not _near(gs, want_sp[k]) or not _near(ga, want_ac[k]):
			ok = false
		rows.append("%s %.2f/%.2f" % [k, gs, ga])
	_check("F-09", "地面速度/加速系数表", ok, " ".join(rows))


func _f11_camera_fields() -> void:
	var ok := _near(_camera.pitch_degrees, -62.0) and _near(_camera.yaw_degrees, 30.0) \
		and _near(_camera.distance, 19.0) and _near(_camera.fov_degrees, 35.0) \
		and _near(_camera.follow_damping, 6.0) and _near(_camera.aim_lead, 0.6) \
		and _near(FeelTuning.CAM_DISTANCE_DAMPING, 5.0) and _near(FeelTuning.CAM_MOUNT_DAMPING, 5.0) \
		and _near(FeelTuning.CAM_VEHICLE_DISTANCE, 25.0)
	_check("F-11", "相机手感字段", ok,
		"pitch=%.0f yaw=%.0f dist=%.0f fov=%.0f follow=%.0f lead=%.1f dist_damp=%.0f" % [
			_camera.pitch_degrees, _camera.yaw_degrees, _camera.distance,
			_camera.fov_degrees, _camera.follow_damping, _camera.aim_lead,
			FeelTuning.CAM_DISTANCE_DAMPING])
	_check("F-11", "镜头偏移长度 == distance",
		_near(_camera._offset.length(), _camera.distance, 0.001),
		"|offset|=%.4f distance=%.4f" % [_camera._offset.length(), _camera.distance])
	_check("F-11", "准星平滑常量 18 / 5 / 260 px",
		_near(FeelTuning.CROSSHAIR_SMOOTH, 18.0) and _near(FeelTuning.CROSSHAIR_MIN_PX, 5.0)
		and _near(FeelTuning.CROSSHAIR_MAX_PX, 260.0),
		"smooth=%.0f min=%.0f max=%.0f" % [
			FeelTuning.CROSSHAIR_SMOOTH, FeelTuning.CROSSHAIR_MIN_PX, FeelTuning.CROSSHAIR_MAX_PX])


func _f12_ads() -> void:
	if _weapon == null:
		_check("F-12", "开镜", false, "weapon 为空")
		return
	_weapon.set_ads(false)
	var hip := _weapon.ads_zoom()
	_weapon.set_ads(true)
	var ads := _weapon.ads_zoom()
	_weapon.set_ads(false)
	var ok_c := _near(FeelTuning.ADS_ZOOM_MIN, 0.5) and _near(FeelTuning.ADS_ZOOM_MAX, 4.0) \
		and _near(FeelTuning.ADS_TIME_BASE, 0.22) and _near(FeelTuning.ADS_RANGE_NEAR, 12.0) \
		and _near(FeelTuning.ADS_RANGE_FAR, 45.0)
	_check("F-12", "开镜缩放/时间常量", ok_c,
		"min=%.1f max=%.1f time=%.2f near=%.0f far=%.0f" % [
			FeelTuning.ADS_ZOOM_MIN, FeelTuning.ADS_ZOOM_MAX, FeelTuning.ADS_TIME_BASE,
			FeelTuning.ADS_RANGE_NEAR, FeelTuning.ADS_RANGE_FAR])
	var want_ads := clampf(_weapon._stats.ads_aim_distance, FeelTuning.ADS_ZOOM_MIN,
		FeelTuning.ADS_ZOOM_MAX)
	_check("F-12", "腰射=1.0 / ADS=瞄具倍率", _near(hip, 1.0) and _near(ads, want_ads),
		"hip=%.3f ads=%.3f (want %.3f)" % [hip, ads, want_ads])
	var c_near := ShootingHud.ads_range_color(8.0)
	var c_mid := ShootingHud.ads_range_color(30.0)
	var c_far := ShootingHud.ads_range_color(60.0)
	var ok_col := _near(c_near.r, 0.42, 0.01) and _near(c_mid.r, 1.0) and _near(c_mid.g, 1.0) \
		and _near(c_far.r, 1.0) and _near(c_far.g, 0.38, 0.01)
	_check("F-12", "准星距离配色 12/45 m", ok_col,
		"8m=%s 30m=%s 60m=%s" % [str(c_near), str(c_mid), str(c_far)])


func _f14_fan_constants() -> void:
	var ok := _near(FeelTuning.AIM_FAN_STEP, 2.0) and _near(FeelTuning.AIM_FAN_UP, 46.0) \
		and _near(FeelTuning.AIM_FAN_DOWN, 42.0) and _near(FeelTuning.AIM_SNAP_START, 1.5) \
		and _near(FeelTuning.CONVERGE_MIN, 1.2)
	_check("F-14", "扇扫常量 46/42/2/1.5/1.2", ok,
		"up=%.0f down=%.0f step=%.0f start=%.1f converge=%.1f" % [
			FeelTuning.AIM_FAN_UP, FeelTuning.AIM_FAN_DOWN, FeelTuning.AIM_FAN_STEP,
			FeelTuning.AIM_SNAP_START, FeelTuning.CONVERGE_MIN])
	if _weapon == null or _target == null:
		_note("F-14", "扇扫吸附实测", "没有靶子，跳过")
		return
	var origin := _player.global_position + Vector3(0.0, 0.9, 0.0)
	# 有靶：扇扫应该把瞄准点拉到靶子表面（不是原样退回）
	_weapon.set_aim_point(_target.global_position)
	var snapped := _weapon._snap_aim_point(origin)
	var d_snapped := origin.distance_to(snapped)
	var d_aim := origin.distance_to(_target.global_position)
	var hit_target := not snapped.is_equal_approx(_target.global_position) \
		and d_snapped > 0.05 and d_snapped <= maxf(_weapon._stats.bullet_distance, 30.0) + 0.01
	_check("F-14", "有靶时吸附到真实表面", hit_target,
		"snapped=%s d=%.2f (靶心距 %.2f)" % [str(snapped), d_snapped, d_aim])
	# 空处（朝天）：扇扫扫不到伤害盒，原样退回
	var sky := _player.global_position + Vector3(0.0, 60.0, 0.0)
	_weapon.set_aim_point(sky)
	var fell_back := _weapon._snap_aim_point(origin)
	_check("F-14", "扫不到则原样退回瞄准点",
		fell_back.is_equal_approx(sky), "got=%s want=%s" % [str(fell_back), str(sky)])


func _f15_shake() -> void:
	_camera._shake = 0.0
	_camera.add_shake(0.10, TopDownCamera.SHAKE_FIRE)
	var s_fire := _camera._shake
	_camera._shake = 0.0
	_camera.add_shake(0.10, TopDownCamera.SHAKE_HIT)
	var s_hit := _camera._shake
	_camera._shake = 0.0
	_camera.add_shake(0.10, TopDownCamera.SHAKE_EXPLODE)
	var s_boom := _camera._shake
	_camera._shake = 0.0
	_camera.add_shake(10.0)
	var s_cap := _camera._shake
	_camera._shake = 0.0
	var ok := _near(s_fire, 0.10) and _near(s_hit, 0.14) and _near(s_boom, 0.22) \
		and _near(s_cap, FeelTuning.SHAKE_MAX)
	_check("F-15", "抖动三源 1.0/1.4/2.2 + 封顶", ok,
		"fire=%.3f hit=%.3f boom=%.3f cap=%.3f (max=%.2f decay=%.1f)" % [
			s_fire, s_hit, s_boom, s_cap, FeelTuning.SHAKE_MAX, FeelTuning.SHAKE_DECAY])


func _f16_collide() -> void:
	var ok_c := bool(FeelTuning.CAM_COLLIDE) and _near(FeelTuning.CAM_COLLIDE_RADIUS, 0.35) \
		and _near(FeelTuning.CAM_MIN_DISTANCE, 4.0) and _near(FeelTuning.CAM_MIN_RATIO, 0.8)
	_check("F-16", "穿墙回避常量", ok_c,
		"enabled=%s radius=%.2f min=%.1f ratio=%.2f" % [
			str(FeelTuning.CAM_COLLIDE), FeelTuning.CAM_COLLIDE_RADIUS,
			FeelTuning.CAM_MIN_DISTANCE, FeelTuning.CAM_MIN_RATIO])
	var saved := _camera._smooth_target
	# 把焦点埋进地面以下，朝远处机位做回避：结果不能比 CAM_MIN_DISTANCE 更近
	_camera._smooth_target = _player.global_position - Vector3(0.0, 6.0, 0.0)
	var far := _camera._smooth_target + _camera._offset.normalized() * 60.0
	var fixed := _camera._avoid_clipping(far)
	var d := _camera._smooth_target.distance_to(fixed)
	_camera._smooth_target = saved
	_check("F-16", "回避后机位不小于最近距离", d >= FeelTuning.CAM_MIN_DISTANCE - 0.001,
		"回避后距离=%.3f (min=%.1f)" % [d, FeelTuning.CAM_MIN_DISTANCE])


func _f17_mount() -> void:
	var saved_dist := _camera.distance
	var saved_target := _camera._distance_target
	_camera.set_distance_target(FeelTuning.CAM_VEHICLE_DISTANCE, true)
	var mounted := bool(_camera._mounting)
	var want_target := _camera._distance_target
	# 手动推进阻尼直到收敛
	var frames := 0
	while _camera._mounting and frames < 600:
		_camera._step_distance(DT)
		frames += 1
	var converged := _camera.distance
	_check("F-17", "上下车过渡置位并收敛到 25",
		mounted and _near(want_target, 25.0) and _near(converged, 25.0, 0.001)
		and not bool(_camera._mounting),
		"mounting=%s target=%.1f 收敛到 %.3f 用时 %d 帧 (%.2fs)" % [
			str(mounted), want_target, converged, frames, frames * DT])
	_camera.set_distance(saved_dist)
	_camera._distance_target = saved_target
	_camera._mounting = false
	_note("F-17", "过渡快慢", "CAM_MOUNT_DAMPING 与 CAM_DISTANCE_DAMPING 同为 5.0，"
		+ "上下车与开镜阻尼数值相同，无法用\"更快\"做判据，只验置位/复位与收敛值")


func _f18_fire_rate() -> void:
	if _weapon == null:
		_check("F-18", "射速", false, "weapon 为空")
		return
	var rpm := _weapon._stats.rpm
	var want := 60.0 / maxf(rpm, 1.0)
	var got := _weapon.fire_interval()
	var delay := _weapon.first_shot_delay_left()
	_check("F-18", "射击间隔 == 60/RPM", _near(got, want, 0.001),
		"rpm=%.0f interval=%.4f (want %.4f) 首发延迟=%.3f (表 %.1f)" % [
			rpm, got, want, delay, FeelTuning.FIRST_SHOT_DELAY])
	_check("F-18", "首发延迟与 RPM 抖动常量",
		_near(FeelTuning.FIRST_SHOT_DELAY, 0.0) and _near(FeelTuning.RPM_JITTER, 0.0),
		"delay=%.3f jitter=%.3f" % [FeelTuning.FIRST_SHOT_DELAY, FeelTuning.RPM_JITTER])


func _f19_spread() -> void:
	if _weapon == null:
		_check("F-19", "散布", false, "weapon 为空")
		return
	var s := _weapon._stats
	_weapon.set_ads(false)
	_weapon._bloom = 0.37
	_weapon.set_move_ratio(0.0)
	var want_hip := (s.scatter_hip + _weapon._bloom) * s.scatter_factor + s.move_scatter * 0.0
	var got_hip := _weapon.get_spread_degrees()
	_weapon.set_move_ratio(1.0)
	var want_move := (s.scatter_hip + _weapon._bloom) * s.scatter_factor + s.move_scatter * 1.0
	var got_move := _weapon.get_spread_degrees()
	_weapon.set_ads(true)
	var want_ads := (s.scatter_ads + _weapon._bloom) * s.scatter_factor_ads + s.move_scatter * 1.0
	var got_ads := _weapon.get_spread_degrees()
	_weapon.set_ads(false)
	_weapon.set_move_ratio(0.0)
	_weapon._bloom = 0.0
	var ok := _near(got_hip, want_hip, 0.01) and _near(got_move, want_move, 0.01) \
		and _near(got_ads, want_ads, 0.01)
	_check("F-19", "散布公式（误差≤1%）", ok,
		"腰射 %.4f/%.4f 移动 %.4f/%.4f ADS %.4f/%.4f (base %.3f/%.3f, move %.2f)" % [
			got_hip, want_hip, got_move, want_move, got_ads, want_ads,
			s.scatter_hip, s.scatter_ads, s.move_scatter])


func _f20_recovery() -> void:
	if _weapon == null:
		_check("F-20", "恢复", false, "weapon 为空")
		return
	var s := _weapon._stats
	var ok_c := _near(s.scatter_recover_delay, 0.12) and _near(s.recoil_recover_time, 0.06) \
		and _near(s.recoil_time, 0.09)
	_check("F-20", "恢复门槛 0.12/0.06/0.09 s", ok_c,
		"bloom_delay=%.3f drift_delay=%.3f kick_delay=%.3f" % [
			s.scatter_recover_delay, s.recoil_recover_time, s.recoil_time])
	# 散布回收：延后之内不收，之后按 scatter_hip_recover 度/秒收
	_weapon.set_ads(false)
	_weapon._bloom = 1.0
	_weapon._since_shot = s.scatter_recover_delay - 0.01
	_weapon._update_recovery(0.1)
	var bloom_held := _weapon._bloom
	_weapon._since_shot = s.scatter_recover_delay + 0.01
	_weapon._update_recovery(0.1)
	var bloom_after := _weapon._bloom
	var want_bloom := 1.0 - s.scatter_hip_recover * 0.1
	var ok_b := _near(bloom_held, 1.0, 0.001) and _near(bloom_after, want_bloom, 0.01)
	_check("F-20", "散布回收 = scatter_hip_recover", ok_b,
		"门槛内=%.4f 门槛后=%.4f (want %.4f, rate=%.3f 度/秒)" % [
			bloom_held, bloom_after, want_bloom, s.scatter_hip_recover])
	# 后坐恢复：drift 度/秒，kick 走弧度
	_weapon._recoil_drift = 2.0
	_weapon._kick_pitch = 0.5
	_weapon._since_shot = s.recoil_time + 0.01
	_weapon._update_recoil(0.1)
	var drift_after := _weapon._recoil_drift
	var kick_after := _weapon._kick_pitch
	var want_drift := 2.0 - s.recoil_recover * 0.1
	var want_kick := 0.5 - deg_to_rad(s.recoil_recover) * 0.1
	var ok_r := _near(drift_after, want_drift, 0.01) and _near(kick_after, want_kick, 0.01)
	_weapon._recoil_drift = 0.0
	_weapon._kick_pitch = 0.0
	_check("F-20", "后坐恢复 = recoil_recover", ok_r,
		"drift %.4f/%.4f  kick %.5f/%.5f (rate=%.4f)" % [
			drift_after, want_drift, kick_after, want_kick, s.recoil_recover])


func _f21_falloff() -> void:
	if _weapon == null:
		_check("F-21", "距离衰减", false, "weapon 为空")
		return
	var s := _weapon._stats
	var start := s.bullet_distance * 0.7
	var end_d := maxf(s.bullet_distance, start + 0.001)
	var rows: Array = []
	var ok := true
	for travel in [10.0, start, (start + end_d) * 0.5, end_d, end_d + 20.0]:
		var want := 1.0
		if travel >= end_d:
			want = s.dmg_over_distance
		elif travel > start:
			want = lerpf(1.0, s.dmg_over_distance, (travel - start) / (end_d - start))
		var got := Bullet.falloff_multiplier(travel, s)
		if not _near(got, want, 0.01):
			ok = false
		rows.append("%.0fm=%.3f" % [travel, got])
	_check("F-21", "衰减曲线（误差≤1%）", ok,
		"%s  (射程%.0f 起衰%.1f 底%.2f)" % [" ".join(rows), s.bullet_distance, start,
			s.dmg_over_distance])


func _f22_pierce() -> void:
	var rows: Array = []
	var ok := true
	var want := {"default": 1.0, "flesh": 1.0, "wood": 0.9, "metal": 0.7, "stone": 0.55,
		"armor": 0.5}
	for k in want:
		var n := Node.new()
		n.set_meta(&"material", k)
		var got := Bullet.pierce_material_mult(n)
		var want_v := clampf(FeelTuning.PIERCE_DAMAGE_MULT
			* FeelTuning.pierce_material_mult(k), 0.05, 1.0)
		if not _near(got, want_v, 0.001):
			ok = false
		rows.append("%s=%.4f" % [k, got])
		n.free()
	var bare := Node.new()
	var got_bare := Bullet.pierce_material_mult(bare)
	bare.free()
	_check("F-22", "穿透材质衰减（0.75 基准）", ok and _near(got_bare, 0.75, 0.001),
		"%s 无meta=%.4f" % [" ".join(rows), got_bare])


func _f23_parts() -> void:
	var ok := true
	var rows: Array = []
	var want := {
		DamageInfo.HitPart.BODY: 1.0, DamageInfo.HitPart.HEAD: 2.4,
		DamageInfo.HitPart.CHEST: 1.25, DamageInfo.HitPart.ABDOMEN: 1.0,
		DamageInfo.HitPart.WING: 0.6,
	}
	for p in want:
		var got := DamageInfo.part_multiplier(p)
		if not _near(got, want[p], 0.0):
			ok = false
		rows.append("%d=%.2f" % [p, got])
	_check("F-23", "部位倍率（0 偏差）", ok, " ".join(rows))
	var n := Node.new()
	n.set_meta(&"part", "head")
	var p_head := DamageInfo.part_of(n)
	n.set_meta(&"part", "wing")
	var p_wing := DamageInfo.part_of(n)
	n.free()
	var n2 := Node.new()
	n2.add_to_group("weak_point")
	var p_weak := DamageInfo.part_of(n2)
	n2.free()
	var n3 := Node.new()
	var p_body := DamageInfo.part_of(n3)
	n3.free()
	_check("F-23", "部位识别 meta/weak_point",
		p_head == DamageInfo.HitPart.HEAD and p_wing == DamageInfo.HitPart.WING
		and p_weak == DamageInfo.HitPart.HEAD and p_body == DamageInfo.HitPart.BODY,
		"head=%d wing=%d weak=%d 默认=%d" % [p_head, p_wing, p_weak, p_body])


## F-23 实体检查第一步：把士兵放到远离一切 layer-8 体的空中，
## 停掉它的物理 tick（不掉落、不走动），下一帧再做射线与结算断言。
func _f23_boxes_spawn() -> void:
	var s = SOLDIER.new()
	s.position = Vector3(500.0, 50.0, 500.0)
	add_child(s)
	s.set_physics_process(false)
	_f23_soldier = s


## F-23 实体检查：部位盒结构 / 射线区域映射 / 士兵部位结算 / 穿透去重。
func _f23_boxes_check() -> void:
	var s = _f23_soldier
	_f23_soldier = null
	if s == null:
		_check("F-23", "士兵部位命中盒", false, "spawn 失败")
		return
	# 结构：五个部位盒、layer 8、meta 正确
	var want_meta := {
		"HitBox_Head": "head", "HitBox_Chest": "chest", "HitBox_Abdomen": "abdomen",
		"HitBox_Wing_L": "wing", "HitBox_Wing_R": "wing",
	}
	var ok := true
	var boxes: Dictionary = {}
	for id in want_meta:
		var b := s.get_node_or_null(id) as StaticBody3D
		boxes[id] = b
		if b == null or b.collision_layer != 8 \
				or String(b.get_meta(&"part")) != want_meta[id]:
			ok = false
	_check("F-23", "士兵部位命中盒", ok,
		"head/chest/abdomen/wing_L/wing_R layer8+meta")
	# 区域映射：mask 8 只认部位盒，从不同方向打射线读回部位
	var p: Vector3 = s.global_position
	var rays := [
		[Vector3(-3.0, 1.25, 0.0), Vector3(3.0, 1.25, 0.0), DamageInfo.HitPart.HEAD],
		[Vector3(0.0, 0.77, -3.0), Vector3(0.0, 0.77, 3.0), DamageInfo.HitPart.CHEST],
		[Vector3(-3.0, 0.30, 0.0), Vector3(3.0, 0.30, 0.0), DamageInfo.HitPart.ABDOMEN],
		[Vector3(-3.0, 0.77, 0.0), Vector3(3.0, 0.77, 0.0), DamageInfo.HitPart.WING],
		[Vector3(3.0, 0.77, 0.0), Vector3(-3.0, 0.77, 0.0), DamageInfo.HitPart.WING],
	]
	var space: PhysicsDirectSpaceState3D = s.get_world_3d().direct_space_state
	ok = true
	var rows: Array = []
	for r in rays:
		var q := PhysicsRayQueryParameters3D.create(
			p + (r[0] as Vector3), p + (r[1] as Vector3), 8)
		q.collide_with_areas = true
		var hit: Dictionary = space.intersect_ray(q)
		var got := DamageInfo.part_of(hit["collider"] as Node) if not hit.is_empty() \
			else -1
		if got != int(r[2]):
			ok = false
		rows.append("%d->%d" % [int(r[2]), got])
	_check("F-23", "部位区域映射", ok, " ".join(rows))
	# 部位结算：士兵 hurt() 自管 HP，倍率与暴伤取大（非暴击即纯部位倍率）
	var cases := [
		[DamageInfo.HitPart.HEAD, 24.0], [DamageInfo.HitPart.CHEST, 12.5],
		[DamageInfo.HitPart.ABDOMEN, 10.0], [DamageInfo.HitPart.BODY, 10.0],
		[DamageInfo.HitPart.WING, 6.0],
	]
	ok = true
	rows.clear()
	for c in cases:
		s.hp = 45.0
		var info := DamageInfo.new()
		info.damage_value = 10.0
		info.crit_rate = 0.0
		info.hit_part = int(c[0])
		s.hurt(info)
		var dealt: float = 45.0 - float(s.hp)
		if not _near(dealt, c[1], 0.0):
			ok = false
		rows.append("%d=%.1f" % [int(c[0]), dealt])
	_check("F-23", "士兵部位结算", ok, " ".join(rows))
	# 穿透去重：一发弹先穿胸再碰到腹，只结算一次、只消耗一层
	s.hp = 45.0
	var b := Bullet.new()
	add_child(b)
	b.set_physics_process(false)
	b._stats = WeaponStats.new()
	b._stats.damage = 10.0
	b._stats.crit_rate = 0.0
	b._pierce_left = 2
	var chest := boxes["HitBox_Chest"] as StaticBody3D
	var abd := boxes["HitBox_Abdomen"] as StaticBody3D
	var hp0: float = float(s.hp)
	b._impact({"position": chest.global_position, "normal": Vector3(-1.0, 0.0, 0.0),
		"collider": chest})
	var dealt1: float = hp0 - float(s.hp)
	var pierce_mid := int(b._pierce_left)
	b._impact({"position": abd.global_position, "normal": Vector3(-1.0, 0.0, 0.0),
		"collider": abd})
	var dealt2: float = hp0 - float(s.hp) - dealt1
	_check("F-23", "穿透部位去重",
		_near(dealt1, 12.5, 0.0) and _near(dealt2, 0.0, 0.0)
		and pierce_mid == 1 and int(b._pierce_left) == 1 and b._excluded.size() == 2,
		"首击%.2f 二击%.2f 穿透=%d 排除=%d" % [dealt1, dealt2, pierce_mid, b._excluded.size()])
	b.free()
	s.free()


func _f24_armor() -> void:
	var hc := HealthComponent.new()
	add_child(hc)
	hc.stats = CharacterStats.new()
	var rows: Array = []
	var ok := true
	for cse in [[0.0, 0.0], [10.0, 0.0], [20.0, 5.0], [60.0, 0.0]]:
		var armor: float = cse[0]
		var ap: float = cse[1]
		hc.stats.set_base(CharacterStats.K_BODY_ARMOR, armor)
		hc.current_health = 1000.0
		var info := DamageInfo.new()
		info.damage_value = 100.0
		info.damage_type = DamageInfo.DamageType.NORMAL
		info.armor_piercing = ap
		info.hit_part = DamageInfo.HitPart.BODY
		hc.hurt(info)
		var dealt := 1000.0 - hc.current_health
		var factor := 2.0 / (clampf(armor - ap, 0.0, 999.0) + 2.0)
		var want := 100.0 * factor
		if not _near(dealt, want, 0.01):
			ok = false
		rows.append("甲%.0f/穿%.0f:%.2f" % [armor, ap, dealt])
	_check("F-24", "护甲减伤 2/(护甲-穿甲+2)", ok, " ".join(rows))
	# 真实伤害不吃护甲
	hc.stats.set_base(CharacterStats.K_BODY_ARMOR, 60.0)
	hc.current_health = 1000.0
	var real := DamageInfo.new()
	real.damage_value = 30.0
	real.damage_type = DamageInfo.DamageType.REAL
	real.ignore_armor = true
	real.hit_part = DamageInfo.HitPart.BODY
	hc.hurt(real)
	var dealt_real := 1000.0 - hc.current_health
	_check("F-24", "真实伤害忽略护甲", _near(dealt_real, 30.0, 0.01),
		"60 甲下仍扣 %.2f" % dealt_real)
	remove_child(hc)
	hc.free()


func _f25_element() -> void:
	var hc := HealthComponent.new()
	add_child(hc)
	hc.stats = CharacterStats.new()
	hc.stats.set_base(CharacterStats.K_BODY_ARMOR, 0.0)
	hc.current_health = 1000.0
	var info := DamageInfo.new()
	info.damage_value = 100.0
	info.damage_type = DamageInfo.DamageType.NORMAL
	info.hit_part = DamageInfo.HitPart.BODY
	info.add_element(WeaponDefs.Element.PHYSICS, 0.6)
	info.add_element(WeaponDefs.Element.FIRE, 0.4)
	hc.hurt(info)
	var dealt := 1000.0 - hc.current_health
	var segs := info.element_damage.size()
	_check("F-25", "元素拆段求和", _near(dealt, 100.0, 0.01) and segs == 2,
		"总伤=%.2f 段数=%d 明细=%s" % [dealt, segs, str(info.element_damage)])
	# 保底 1：单段不足 1 点也至少给 1
	hc.current_health = 1000.0
	var tiny := DamageInfo.new()
	tiny.damage_value = 1.0
	tiny.damage_type = DamageInfo.DamageType.NORMAL
	tiny.hit_part = DamageInfo.HitPart.BODY
	tiny.add_element(WeaponDefs.Element.FIRE, 0.02)
	hc.hurt(tiny)
	var dealt_tiny := 1000.0 - hc.current_health
	_check("F-25", "单段不足 1 点保底为 1", _near(dealt_tiny, 1.0, 0.01),
		"0.02 段实扣 %.4f" % dealt_tiny)
	remove_child(hc)
	hc.free()


func _f26_switch() -> void:
	if _weapon == null:
		_check("F-26", "切枪", false, "weapon 为空")
		return
	_check("F-26", "切枪硬直常量 0.28", _near(FeelTuning.SWITCH_TIME, 0.28),
		"switch=%.3f" % FeelTuning.SWITCH_TIME)
	# 真的走一次 select 的赋值路径（把 _index 顶掉，强制重新 apply）
	var name_before := _weapon.get_weapon_name()
	var saved_index: int = _weapon._index
	_weapon._index = -1
	_weapon.select(0)
	var timer := _weapon._switch_timer
	_check("F-26", "select 后 _switch_timer=0.28", _near(timer, FeelTuning.SWITCH_TIME, 0.001),
		"timer=%.4f 枪=%s→%s" % [timer, name_before, _weapon.get_weapon_name()])
	_weapon._index = saved_index
	_weapon._switch_timer = 0.0


func _f27_swing() -> void:
	if _weapon == null:
		_check("F-27", "近战", false, "weapon 为空")
		return
	var s := _weapon._stats
	var saved_kick := _weapon._kick_pitch
	_weapon._swing()
	var t := _weapon._swing_timer
	var kick := _weapon._kick_pitch - saved_kick
	var want_half := deg_to_rad(s.swing_arc_degrees) * 0.5
	var ok := _near(t, FeelTuning.SWING_TIME, 0.001) and _near(FeelTuning.SWING_TIME, 0.22) \
		and _near(kick, deg_to_rad(s.recoil_pitch_degrees), 0.01)
	_check("F-27", "挥砍硬直 0.22 + 抬枪角", ok,
		"timer=%.3f kick=%.4f rad (%.1f°) 半弧=%.3f rad (弧%.0f°) 够到=%.1fm" % [
			t, kick, rad_to_deg(kick), want_half, s.swing_arc_degrees, s.attack_range])
	_weapon._swing_timer = 0.0
	_weapon._kick_pitch = saved_kick


func _f28_silenced() -> void:
	if _weapon == null:
		_check("F-28", "消音", false, "weapon 为空")
		return
	var bare := maxf(_weapon._data.get_base_stats().sound_range, 1.0)
	var thr := bare * FeelTuning.SILENCED_RATIO
	var saved: float = _weapon._stats.sound_range
	_weapon._stats.sound_range = thr
	var at := _weapon.is_silenced()
	_weapon._stats.sound_range = thr + 0.1
	var above := _weapon.is_silenced()
	_weapon._stats.sound_range = saved
	var nominal := _weapon.is_silenced()
	_check("F-28", "消音判定 = 枪声 ≤ %.1f%%", at and not above and not nominal,
		"裸枪=%.0f 阈值=%.1f 阈值内=%s 阈值外=%s 原值(%.0f)=%s" % [
			bare, thr, str(at), str(above), saved, str(nominal)])
	_check("F-28", "消音比例常量 0.6", _near(FeelTuning.SILENCED_RATIO, 0.6),
		"ratio=%.2f" % FeelTuning.SILENCED_RATIO)


func _fx_after(before: int) -> FxItem:
	for i in range(before, get_child_count()):
		var c := get_child(i)
		if c is FxItem:
			return c as FxItem
	# 兜底：从后往前找最后一个 FxItem
	for i in range(get_child_count() - 1, -1, -1):
		var c2 := get_child(i)
		if c2 is FxItem:
			return c2 as FxItem
	return null


func _f29_flash_and_casing() -> void:
	if _weapon == null:
		_check("F-29", "枪口焰/抛壳", false, "weapon 为空")
		return
	var fd := _weapon._flash_duration()
	_check("F-29", "枪口焰时长 0.05", _near(fd, FeelTuning.MUZZLE_FLASH_TIME) \
		and _near(fd, 0.05), "flash=%.4f (stats %.4f)" % [fd, _weapon._stats.muzzle_flash_time])
	var n0 := get_child_count()
	CombatFX.impact(_player.global_position, Vector3.UP, Color.WHITE)
	var fx_impact := _fx_after(n0)
	var n1 := get_child_count()
	CombatFX.casing(_player.global_position, Vector3.RIGHT, Color.YELLOW)
	var fx_casing := _fx_after(n1)
	var life_i := -1.0
	var life_c := -1.0
	if fx_impact != null:
		life_i = fx_impact._life
	if fx_casing != null:
		life_c = fx_casing._life
	var ok := fx_impact != null and fx_casing != null \
		and _near(life_i, FeelTuning.IMPACT_LIFE, 0.001) \
		and _near(life_c, FeelTuning.CASING_LIFE, 0.001)
	_check("F-29", "弹着 0.28 / 抛壳 1.1 存活", ok,
		"impact_life=%.3f casing_life=%.3f" % [life_i, life_c])
	for c in get_children():
		if c is FxItem:
			remove_child(c)
			c.free()


func _f30_damage_number() -> void:
	var n0 := get_child_count()
	CombatFX.damage_number(_player.global_position, 42.0, false, false)
	var fx := _fx_after(n0)
	var life := -1.0
	if fx != null:
		life = fx._life
	var rise := FeelTuning.DAMAGE_NUMBER_RISE / maxf(FeelTuning.DAMAGE_NUMBER_LIFE, 0.05)
	_check("F-30", "伤害数字 0.75s + 上浮 0.85m",
		fx != null and _near(life, FeelTuning.DAMAGE_NUMBER_LIFE, 0.001)
		and _near(FeelTuning.DAMAGE_NUMBER_LIFE, 0.75)
		and _near(FeelTuning.DAMAGE_NUMBER_RISE, 0.85),
		"life=%.3f rise=%.3f m/s" % [life, rise])
	for c in get_children():
		if c is FxItem:
			remove_child(c)
			c.free()
	var ok_expand := _near(FeelTuning.CROSSHAIR_HIT_EXPAND, 1.35) \
		and _near(FeelTuning.CROSSHAIR_HIT_DECAY, 9.0)
	_check("F-30", "命中扩散 1.35 / 衰减 9", ok_expand,
		"expand=%.2f decay=%.1f" % [FeelTuning.CROSSHAIR_HIT_EXPAND,
			FeelTuning.CROSSHAIR_HIT_DECAY])
	if _hud != null:
		_hud.on_hit_landed(42.0, false, false)
		var e0 := _hud._hit_expand
		# 收回是 `move_toward(值, 1.0, 9*dt)`：按 9/秒 往 1.0 夹，夹到 1.0 就停
		_hud._process(0.02)
		var e1 := _hud._hit_expand
		var want_e1 := FeelTuning.CROSSHAIR_HIT_EXPAND - FeelTuning.CROSSHAIR_HIT_DECAY * 0.02
		_hud._process(0.1)
		var e2 := _hud._hit_expand
		_hud._hit_expand = 1.0
		_check("F-30", "命中后准星撑开再收回",
			_near(e0, 1.35, 0.001) and _near(e1, want_e1, 0.01)
			and _near(e2, 1.0, 0.001),
			"撑开=%.3f 0.02s 后=%.3f (want %.3f) 再 0.1s=%.3f (回到 1.0)" % [
				e0, e1, want_e1, e2])
	else:
		_check("F-30", "命中后准星撑开再收回", false, "HUD 未找到")


func _f03_curve() -> void:
	var pts := [0.0, 0.35, 0.7, 0.9, 1.0]
	var want := [1.0, 1.05, 0.85, 0.5, 0.28]
	var rows: Array = []
	var ok := true
	for i in pts.size():
		var got := FeelTuning.dash_curve_at(pts[i])
		if not _near(got, want[i], 0.02):
			ok = false
		rows.append("t%.2f=%.3f" % [pts[i], got])
	_check("F-03", "翻滚速度曲线采样", ok and _near(FeelTuning.DASH_TIME, 0.35)
		and _near(FeelTuning.DASH_SPEED, 10.0) and _near(FeelTuning.DASH_COOLDOWN, 0.5)
		and _near(FeelTuning.DASH_INVULN_START, 0.06) and _near(FeelTuning.DASH_INVULN_END, 0.28),
		"%s  (时长%.2f 冷却%.2f 无敌%.2f~%.2f)" % [" ".join(rows), FeelTuning.DASH_TIME,
			FeelTuning.DASH_COOLDOWN, FeelTuning.DASH_INVULN_START, FeelTuning.DASH_INVULN_END])


func _f04_turn_constants() -> void:
	var ok := _near(FeelTuning.TURN_SPEED, 200.0) and _near(FeelTuning.AIM_TURN_SPEED, 1200.0) \
		and _near(FeelTuning.DODGE_TURN_SPEED, 1400.0)
	_check("F-04", "三档转向速率常量", ok,
		"腰射=%.0f 瞄准=%.0f 翻滚=%.0f 度/秒" % [
			FeelTuning.TURN_SPEED, FeelTuning.AIM_TURN_SPEED, FeelTuning.DODGE_TURN_SPEED])
	# rotate_toward_angle 是匀速：每帧步长 = 速率*dt，且不会冲过目标
	var step := FeelTuning.rotate_toward_angle(0.0, deg_to_rad(90.0), deg_to_rad(200.0) * DT)
	var step_cap := FeelTuning.rotate_toward_angle(0.0, deg_to_rad(0.5), deg_to_rad(200.0) * DT)
	_check("F-04", "匀速转向且不冲过目标",
		_near(rad_to_deg(step), 200.0 * DT, 0.001) and _near(rad_to_deg(step_cap), 0.5, 0.001),
		"每帧=%.4f°(want %.4f) 小角夹紧=%.4f°" % [
			rad_to_deg(step), 200.0 * DT, rad_to_deg(step_cap)])
	_note("F-04", "翻滚转向实测",
		"DODGE_TURN_SPEED 只在 DashCanControl 为真时生效，当前 DashCanControl=%s，"
		% str(_attrs.stats.dash_can_control() if _attrs != null else 0.0)
		+ "翻滚走 ForceTurnTo 瞬间对齐，只能验表值")


func _f31_manual() -> void:
	_note("F-31", "手感盲测",
		"需要真人盲测（打乱数值后让人分辨，正确率 ≤60% 才算校准到位），"
		+ "headless 无法替代，标为待人工盲测")


func _f32_gate() -> void:
	var probes := ["roll_measure.gd", "aim_probe.gd", "aim_pitch_probe.gd", "dodge_aim_probe.gd"]
	var missing: Array = []
	for p in probes:
		if not FileAccess.file_exists("res://games/duckov/tools/" + p):
			missing.append(p)
	_check("F-32", "开发期探针在位 + 本门禁已注册", missing.is_empty(),
		"探针 %s，缺 %s" % [str(probes), str(missing) if not missing.is_empty() else "无"])


func _ray_blocked(p: Vector3, dir: Vector3, dist: float) -> bool:
	var space := _player.get_world_3d().direct_space_state
	var eye := p + Vector3(0.0, 1.0, 0.0)
	var q := PhysicsRayQueryParameters3D.create(eye, eye + dir * dist)
	q.exclude = [_player.get_rid()]
	return not space.intersect_ray(q).is_empty()


## 位移相一路按住 W：
## 关卡里的一栋楼会把水平速度让 move_and_slide() 清零，读速度的断言就全读成 0。
## 所以起跑点要挑一段前方 34 m 无遮挡、脚下有地的直路。
func _pick_runway() -> Vector3:
	var yaw := _player._view_yaw
	var dir := Vector3(-sin(yaw), 0.0, -cos(yaw))
	var base := _player.global_position
	var space := _player.get_world_3d().direct_space_state
	var cands: Array[Vector3] = [base]
	for step in range(1, 12):
		for k in range(12):
			var ang := TAU * float(k) / 12.0
			cands.append(base + Vector3(cos(ang), 0.0, sin(ang)) * (float(step) * 10.0))
	for c in cands:
		var top := Vector3(c.x, c.y + 60.0, c.z)
		var down := PhysicsRayQueryParameters3D.create(top, top + Vector3(0.0, -200.0, 0.0))
		down.exclude = [_player.get_rid()]
		var hit := space.intersect_ray(down)
		if hit.is_empty():
			continue
		var p := (hit["position"] as Vector3) + Vector3(0.0, 0.05, 0.0)
		if _ray_blocked(p, dir, 34.0) or _ray_blocked(p, -dir, 6.0):
			continue
		return p
	return base


# ================================================================ 物理相位

func _tick_settle() -> void:
	# 士兵在上一帧进树，物理步进已把部位盒刷进 broadphase，这里做射线与结算断言
	if _held() == 1 and _f23_soldier != null:
		_f23_boxes_check()
	if _held() >= FRAMES_SETTLE:
		_runway = _pick_runway()
		_runway_ok = true
		_go(S_WALK)


func _tick_walk() -> void:
	if _held() == 1:
		_to_runway()
		_p0 = _player.global_position
		_vmax = 0.0
		_v1 = 0.0
		_ramp = -1
		_speeds.clear()
		_key(KEY_W, true)
		return
	if _held() > 1:
		var sp := _player.get_speed()
		_speeds.append(sp)
		if _held() == 2:
			_v1 = sp
		_vmax = maxf(_vmax, sp)
		if _ramp < 0 and sp >= 4.0 * 0.95:
			_ramp = _held() - 1
	if _held() == FRAMES_WALK:
		_key(KEY_W, false)
		_dist = Vector2(_player.global_position.x - _p0.x,
			_player.global_position.z - _p0.z).length()
		var secs := float(FRAMES_WALK - 1) * DT
		var want_speed := float(CharacterStats.BASE_VALUES[CharacterStats.K_WALK_SPEED])
		_check("F-01", "步行速度 4.0 m/s", _near(_vmax, want_speed, 0.03),
			"峰值=%.3f (want %.1f) %.2fs 位移=%.2fm" % [_vmax, want_speed, secs, _dist])
		# 加速度：本体是 `MoveTowards(vel, target, acc*dt)`，每帧加**固定** 0.833，
		# 不是 lerp。输入进来有一帧延迟，所以只比对"爬坡途中"的逐帧增量。
		var acc_step := FeelTuning.WALK_ACC * DT
		var steps: Array = []
		for i in range(1, _speeds.size()):
			var a: float = _speeds[i - 1]
			var b: float = _speeds[i]
			if a > 0.001 and b < want_speed - 0.001:
				steps.append(snappedf(b - a, 0.001))
		var ok_step := steps.size() >= 3
		for s in steps:
			if absf(float(s) - acc_step) > acc_step * 0.15:
				ok_step = false
		_check("F-01", "起步加速度 50 m/s²（逐帧线性 +0.833）",
			_near(FeelTuning.WALK_ACC, 50.0) and ok_step and _ramp >= 3 and _ramp <= 10,
			"逐帧增量=%s (want %.3f) 到 95%% 用 %d 帧" % [
				str(steps.slice(0, mini(steps.size(), 6))), acc_step, _ramp])
		_go(S_SPRINT)


func _tick_sprint() -> void:
	if _held() == 1:
		_to_runway()
		if _attrs != null and _attrs.stamina != null:
			_attrs.stamina.refill()
		_p0 = _player.global_position
		_vmax = 0.0
		_key(KEY_W, true)
		_key(KEY_SHIFT, true)
		return
	if _held() > 1:
		_vmax = maxf(_vmax, _player.get_speed())
	if _held() == FRAMES_SPRINT:
		_key(KEY_W, false)
		_key(KEY_SHIFT, false)
		var running := _player.is_running()
		var want := float(CharacterStats.BASE_VALUES[CharacterStats.K_RUN_SPEED])
		_check("F-02", "冲刺速度 6.0 m/s", _near(_vmax, want, 0.05) and running,
			"峰值=%.3f (want %.1f) is_running=%s 耐力=%.1f" % [
				_vmax, want, str(running),
				_attrs.stamina.current if _attrs != null and _attrs.stamina != null else -1.0])
		_check("F-02", "冲刺加速度 70 m/s²", _near(FeelTuning.RUN_ACC, 70.0),
			"run_acc=%.1f walk_acc=%.1f brake=%.1f" % [
				FeelTuning.RUN_ACC, FeelTuning.WALK_ACC, FeelTuning.BRAKE_ACC])
		_go(S_DODGE)


func _tick_dodge() -> void:
	if _held() == 1:
		_to_runway()
		if _attrs != null and _attrs.stamina != null:
			_attrs.stamina.refill()
		_dodge_frames = 0
		_dodge_max_speed = 0.0
		_dodge_invuln_frames = 0
		_dodge_cooldown_frames = -1
		_key(KEY_W, true)
		_key(KEY_SPACE, true)
		return
	if _held() == 2:
		_key(KEY_SPACE, false)
	if _player._dodge_time > 0.0:
		_dodge_frames += 1
		_dodge_max_speed = maxf(_dodge_max_speed, _player.get_speed())
		if _player.dodge_invulnerable():
			_dodge_invuln_frames += 1
	elif _dodge_frames > 0 and _dodge_cooldown_frames < 0:
		_dodge_cooldown_frames = 0
		_dodge_cooldown_at_end = _player._dodge_cooldown
	if _dodge_cooldown_frames >= 0 and _player._dodge_cooldown > 0.0:
		_dodge_cooldown_frames += 1
	if _held() == FRAMES_DODGE:
		_key(KEY_W, false)
		var want_frames := int(round(FeelTuning.DASH_TIME / DT))
		_check("F-03", "翻滚时长 0.35s（%d 帧@60）" % want_frames,
			absi(_dodge_frames - want_frames) <= 1,
			"实测 %d 帧 (%.3fs)" % [_dodge_frames, _dodge_frames * DT])
		var want_inv := int(round((FeelTuning.DASH_INVULN_END - FeelTuning.DASH_INVULN_START) / DT))
		_check("F-03", "无敌帧 0.06~0.28s", absi(_dodge_invuln_frames - want_inv) <= 2,
			"实测 %d 帧 (want ≈%d)" % [_dodge_invuln_frames, want_inv])
		_check("F-03", "翻滚峰值速度 10 m/s", _near(_dodge_max_speed, FeelTuning.DASH_SPEED, 0.08),
			"峰值=%.3f (want %.1f)" % [_dodge_max_speed, FeelTuning.DASH_SPEED])
		_check("F-03", "冷却 0.5s 且自动作结束起算",
			_near(_dodge_cooldown_at_end, FeelTuning.DASH_COOLDOWN, 0.001)
			and absi(_dodge_cooldown_frames - int(round(FeelTuning.DASH_COOLDOWN / DT))) <= 2,
			"结束时=%.3f 复原用 %d 帧 (%.3fs)" % [
				_dodge_cooldown_at_end, _dodge_cooldown_frames, _dodge_cooldown_frames * DT])
		_go(S_TURN)


func _tick_turn(ads: bool) -> void:
	if _held() == 1:
		# 武器瞄准状态由物理输入采样刷新；按住真实 ADS 键才能测到同一条路径。
		if ads:
			_mouse_button(MOUSE_BUTTON_RIGHT, true)
		_weapon.set_ads(ads)
		_yaw_prev = _player.get_facing_yaw()
		_turn_step = 0.0
		_turn_total = 0.0
		# 目标方向 = 当前朝向绕 Y 转 90°，需要整整扫过 90°
		var fwd := Vector2(sin(_yaw_prev), cos(_yaw_prev)).rotated(PI * 0.5)
		_turn_want = 90.0
		_player.set_aim_point(_player.global_position
			+ Vector3(fwd.x, 0.0, fwd.y) * 40.0)
		_camera.set_aim_point(_player.get_aim_point())
		return
	if _held() > 1:
		var y := _player.get_facing_yaw()
		var d := wrapf(y - _yaw_prev, -PI, PI)
		_turn_total += d
		_turn_step = maxf(_turn_step, absf(d))
		_yaw_prev = y
	var want_rate := FeelTuning.AIM_TURN_SPEED if ads else FeelTuning.TURN_SPEED
	var limit := FRAMES_TURN_ADS if ads else FRAMES_TURN
	if _held() == limit:
		var deg_step := rad_to_deg(_turn_step)
		var want_step := want_rate * DT
		_check("F-04", "%s转向 %.0f°/s 匀速" % ["瞄准" if ads else "腰射", want_rate],
			_near(deg_step, want_step, 0.02),
			"每帧 %.4f° (want %.4f)" % [deg_step, want_step])
		var swept := absf(rad_to_deg(_turn_total))
		_check("F-04", "%s转向扫过 %.0f°" % ["瞄准" if ads else "腰射", _turn_want],
			_near(swept, _turn_want, 0.01), "实测 %.2f°" % swept)
		if not ads:
			# 瞄准点 0.4m 时小于 AIM_FACE_MIN_DIST(0.6)，身体不该转
			var y0 := _player.get_facing_yaw()
			_player.set_aim_point(_player.global_position + Vector3(0.2, 0.0, 0.2))
			for _i in 10:
				_player._update_facing(DT)
			var still := _near(rad_to_deg(absf(wrapf(_player.get_facing_yaw() - y0, -PI, PI))),
				0.0, 0.0)
			_check("F-04", "瞄准点 <0.6m 不转身", still,
				"10 帧偏转 %.4f°" % rad_to_deg(absf(wrapf(_player.get_facing_yaw() - y0, -PI, PI))))
			_go(S_TURN_ADS)
		else:
			_mouse_button(MOUSE_BUTTON_RIGHT, false)
			_weapon.set_ads(false)
			_go(S_NOISE_WALK)


func _tick_noise(sprint: bool) -> void:
	if _held() == 1:
		_to_runway()
		NoiseBus.clear()
		_noise_last = NoiseBus.total_emitted()
		_noise_gaps.clear()
		_noise_behavior = ""
		_state_frame = 1
		if _attrs != null and _attrs.stamina != null:
			_attrs.stamina.refill()
		_p0 = _player.global_position
		_key(KEY_W, true)
		if sprint:
			_key(KEY_SHIFT, true)
		return
	if _held() > 1:
		var n := NoiseBus.total_emitted()
		if n != _noise_last:
			_noise_gaps.append(_held() - 1)
			_noise_last = n
			_noise_behavior = NoiseBus.last_behavior()
	if _held() == FRAMES_NOISE:
		_key(KEY_W, false)
		if sprint:
			_key(KEY_SHIFT, false)
		# 取前两次间隔的帧差：0.3s -> 18 帧，0.26s -> 16 帧
		var gaps: Array = []
		for i in range(1, mini(_noise_gaps.size(), 4)):
			gaps.append((_noise_gaps[i] as int) - (_noise_gaps[i - 1] as int))
		var want_interval := FeelTuning.NOISE_INTERVAL_SPRINT if sprint \
			else FeelTuning.NOISE_INTERVAL
		var ok := _noise_gaps.size() >= 3 and gaps.size() > 0
		for g in gaps:
			if absi((g as int) - int(round(want_interval / DT))) > 1:
				ok = false
		_check("F-10", "%s脚步间隔 %.2fs" % ["冲刺" if sprint else "步行", want_interval], ok,
			"间隔帧=%s (want %d) 共 %d 次 行为=%s" % [
				str(gaps), int(round(want_interval / DT)), _noise_gaps.size(), _noise_behavior])
		if not sprint:
			_check("F-10", "步行噪音按 walk 发且倍率 1.0",
				_noise_behavior == "walk" and _near(FeelTuning.NOISE_WALK_SCALE, 1.0),
				"behavior=%s walk_scale=%.1f run=%.1f dodge=%.1f" % [
					_noise_behavior, FeelTuning.NOISE_WALK_SCALE, FeelTuning.NOISE_RUN_SCALE,
					FeelTuning.NOISE_DODGE_SCALE])
			_go(S_NOISE_SPRINT)
		else:
			_check("F-10", "冲刺噪音按 run 发且倍率 2.0",
				_noise_behavior == "run" and _near(FeelTuning.NOISE_RUN_SCALE, 2.0),
				"behavior=%s run_scale=%.1f" % [_noise_behavior, FeelTuning.NOISE_RUN_SCALE])
			_go(S_AIM)


func _tick_aim() -> void:
	if _held() == 1:
		# 临时打开 main 的 _process（它负责鼠标 -> 瞄准点），喂一帧真实光标位置
		_main.set_process(true)
		var vp := get_viewport()
		var sz := Vector2(
			float(ProjectSettings.get_setting("display/window/size/viewport_width", 1152)),
			float(ProjectSettings.get_setting("display/window/size/viewport_height", 648)))
		var rect := vp.get_visible_rect().size
		if rect.x > 1.0 and rect.y > 1.0:
			sz = rect
		var half := sz * 0.5
		vp.warp_mouse(half)
		var mv := InputEventMouseMotion.new()
		mv.position = half
		mv.global_position = half
		mv.relative = half - Input.get_last_mouse_velocity()
		Input.parse_input_event(mv)
		_main._process(DT)
		_aim_y = _player.get_aim_point().y
		_aim_want_y = _player.global_position.y + FeelTuning.AIM_PLANE_OFFSET
		_aim_ok = is_finite(_aim_y) and absf(_aim_y - _aim_want_y) < 0.05
		_main.set_process(false)
		return
	if _held() == FRAMES_AIM:
		_check("F-13", "瞄准平面 = 角色 y + 0.5", _aim_ok,
			"aim.y=%.4f 期望=%.4f 差=%.4f" % [_aim_y, _aim_want_y, absf(_aim_y - _aim_want_y)])
		_check("F-13", "瞄准平面偏移常量 0.5", _near(FeelTuning.AIM_PLANE_OFFSET, 0.5),
			"offset=%.2f" % FeelTuning.AIM_PLANE_OFFSET)
		_go(S_CAM)


func _tick_cam() -> void:
	if _held() == 1:
		_camera.target = _player
		_camera.avoid_clipping = false
		_camera.set_distance(FeelTuning.CAM_DISTANCE)
		_camera.set_aim_point(_player.global_position)
		return
	if _held() > 1:
		_camera.set_aim_point(_player.global_position)
	if _held() == FRAMES_CAM:
		var d := _camera.global_position.distance_to(_player.global_position)
		_check("F-11", "机位到焦点 ≈19 m（关回避）", _near(d, FeelTuning.CAM_DISTANCE, 0.02),
			"实测=%.3f (want %.1f)" % [d, FeelTuning.CAM_DISTANCE])
		_camera.avoid_clipping = bool(FeelTuning.CAM_COLLIDE)
		_go(S_FRACTURE)


func _tick_fracture() -> void:
	if _held() == 1:
		_to_runway()
		if _attrs != null:
			_attrs.set_fracture(true)
		_vmax = 0.0
		_key(KEY_W, true)
		_key(KEY_SHIFT, true)
		return
	if _held() > 1:
		_vmax = maxf(_vmax, _player.get_speed())
	if _held() == FRAMES_FRACTURE:
		_key(KEY_W, false)
		_key(KEY_SHIFT, false)
		var want := float(CharacterStats.BASE_VALUES[CharacterStats.K_WALK_SPEED]) \
			* FeelTuning.FRACTURE_SPEED_MULT
		_check("F-08", "骨折后速度 ×0.65 且跑不起来",
			_near(_vmax, want, 0.05) and not _player.is_running(),
			"峰值=%.3f (want %.3f) is_running=%s" % [_vmax, want, str(_player.is_running())])
		if _attrs != null:
			_attrs.set_fracture(false)
		_go(S_GROUND)


## F-09 地面材质实测。三种体积块轮流铺在起跑点下面，各走一小段量峰值速度与起步加速度。
## 判定靠 `_probe_ground()`：它只对第 4 层（GROUND_MASK）打射线，所以体积块必须是
## `StaticBody3D`（`intersect_ray` 默认不打 Area3D），碰撞层给这一层、meta 给材质名。
## 三种都验完再收尾；跑不到的话 `_ground_kind` 那条断言会红在那儿，看得出是哪一步。
func _tick_ground() -> void:
	var kinds := ["water", "mud", "snow"]
	if _held() == 1:
		_to_runway()
		_player.velocity = Vector3.ZERO
		_ground_i = 0
		if _ground_body != null:
			_ground_body.queue_free()
		_ground_body = _lay_ground(kinds[_ground_i])
		_vmax = 0.0
		_speeds.clear()
		_key(KEY_W, true)
		return
	if _held() > 1:
		var sp := _player.get_speed()
		_speeds.append(sp)
		_vmax = maxf(_vmax, sp)
	if _held() == FRAMES_GROUND:
		_key(KEY_W, false)
		# 头几帧可能还没落到体积块上，所以只看后半段
		var start := 0
		for k in range(_speeds.size()):
			if (_speeds[k] as float) > 0.001:
				start = k
				break
		var tail := _speeds.slice(start)
		var peak := 0.0
		for v in tail:
			peak = maxf(peak, float(v))
		var kind: String = kinds[_ground_i]
		var gs := FeelTuning.ground_speed_mult(kind)
		var ga := FeelTuning.ground_acc_mult(kind)
		var want := float(CharacterStats.BASE_VALUES[CharacterStats.K_WALK_SPEED]) * gs
		_check("F-09", "%s 地面实测速度 ×%.2f" % [kind, gs],
			_player._ground_kind == kind and _near(peak, want, 0.05),
			"站在%s上 峰值=%.3f (want %.3f)" % [_player._ground_kind, peak, want])
		var acc_step := FeelTuning.WALK_ACC * ga * DT
		var steps: Array = []
		for i in range(1, tail.size()):
			var a: float = tail[i - 1]
			var b: float = tail[i]
			if a > 0.001 and b > a and b < want - 0.001:
				steps.append(snappedf(b - a, 0.001))
		var ok_step := steps.size() >= 2
		for s in steps:
			if absf(float(s) - acc_step) > acc_step * 0.2:
				ok_step = false
		_check("F-09", "%s 地面实测加速度 ×%.2f" % [kind, ga], ok_step,
			"逐帧增量=%s (want %.3f)" % [str(steps.slice(0, mini(steps.size(), 5))), acc_step])
		# 换下一种材质，或者收尾
		_ground_i += 1
		if _ground_i >= kinds.size():
			if _ground_body != null:
				_ground_body.queue_free()
				_ground_body = null
			_go(S_DONE)
			return
		if _ground_body != null:
			_ground_body.queue_free()
		_ground_body = _lay_ground(kinds[_ground_i])
		_to_runway()
		_player.velocity = Vector3.ZERO
		_vmax = 0.0
		_speeds.clear()
		_state_frame = 1
		_key(KEY_W, true)


## 在起跑点脚下铺一块地面材质：顶面贴着落脚高度，判定用的射线打得到。
func _lay_ground(kind: String) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "GroundProbe_" + kind
	body.collision_layer = FeelTuning.GROUND_MASK
	body.collision_mask = 0
	body.set_meta(&"ground", kind)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(12.0, 0.4, 12.0)
	shape.shape = box
	body.add_child(shape)
	add_child(body)
	body.global_position = _runway + Vector3(0.0, -0.2, 0.0)
	return body


# ================================================================ 收尾

func _finish() -> void:
	print("[feel] 断言=%d 失败=%d" % [_results.size(), _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _key(keycode: int, pressed: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = pressed
	Input.parse_input_event(ev)


func _mouse_button(index: int, pressed: bool) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = index
	ev.pressed = pressed
	Input.parse_input_event(ev)
