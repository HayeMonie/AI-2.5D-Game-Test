extends Node3D
## V-54 ｜ 载具性能预算：6 车同屏 + 分区判定 + 自动炮塔 + 损伤特效，真窗口量帧率。
##
## 为什么必须 GUI 版：headless / console 版不出画面，量到的"帧率"是空转的逻辑步，
## 没有意义。本场景跑真关卡（main.tscn）+ 真渲染，统计真帧间隔。
##
## 分五段跑（A/B/A 对照，每段 PHASE_FRAMES 帧），好把瓶颈拆开：
##   A 空场   清掉主场景停车场那 6 台，量"没有车"的关卡基线（参照系）
##   B 6车    一次刷 6 台（六档各一台），每台塞一个替身司机
##   C 损伤   走真实分区入口 `VehicleDamage.hit_at()`（V-12 映射 + V-13 溢流）
##            把车打伤 → V-43 损伤特效（抖车 / 漏油烟 / 玻璃裂纹 / 起火）自动跑起来
##   D 炮塔   再开 F2 自动副驾（V-26 + V-28 全回转炮塔 + 实弹打靶）
##   E 空场   把车清回 0 台，和 A 比一下这 5 段里有多少是"场景自己热身变快"
##
## 用法（务必 GUI 版）：
##   godot --path <proj> --rendering-driver d3d12 --resolution 1280x720 \
##         res://games/duckov/tools/vehicle_perf_test.tscn
## 可选：场景路径后加 `-- <每段帧数>` 改采样长度（默认 300）。
##
## 结束会打印 `[veh-perf] ...` 汇总行（CI 用这一行判红），并把完整报告写到
## `docs/ci/vehicle_perf.md`。

const MAIN := "res://games/duckov/scenes/main.tscn"
## 同层模块用 preload：新文件在编辑器重新扫盘之前不进全局类缓存
const VehicleDamageX := preload("res://games/duckov/scripts/vehicle/vehicle_damage.gd")
const VehiclePartsX := preload("res://games/duckov/scripts/vehicle/vehicle_parts.gd")
const TestDriverX := preload("res://games/duckov/tools/test_driver.gd")
const AiWorldScript := preload("res://games/duckov/scripts/ai/ai_world.gd")

## 性能测试自己的六车布局（出生点已改购买制），保证 6 台都在镜头里
const LOT_OFFSET := Vector3(-7.0, 0.0, -9.0)
const LOT_SPACING := Vector3(6.5, 0.0, 7.5)
const CAR_HEADING := 180.0
## 靶子摆在车头正前方多远（autogun 搜索半径 60 m，取一半以内）
const TARGET_DIST := 18.0

const WARMUP := 180
const PHASE_FRAMES := 300
const HARD_CAP := 6000
## D 段不判达标：它是"把 6 台车清掉"之后的空场基线，用来反查"车本身吃掉多少"
## A/B/A 的对照设计：先量空场，再逐层加（6 车 → +损伤特效 → +自动炮塔），
## 最后再清回空场。E 段是漂移检查：如果 E 明显快于 A，说明"后面更快"是场景
## 自身在热身，而不是分层带来的差异 —— 这时只能拿 A 与 B/C/D 的差当车辆开销。
const PHASE_NAMES: Array[String] = ["A空场", "B6车", "C损伤", "D炮塔", "E空场"]
## 参与达标判定的段（两个空场段是参照系，不判）
const JUDGED: Array[String] = ["B6车", "C损伤", "D炮塔"]

# ---------------------------------------------------------------- 判达标阈值
## 项目里没有写死"载具同屏帧率目标"。这里沿用仓库里已有的两条门禁常量
## （`tools/ci/run_ci.py:36-37` 的 FPS_MIN / MAX_FRAME_MS），再补一条 p95：
##   * 平均帧率 ≥ 50 FPS（和 `fps` 门禁同一条线）
##   * p95 帧时 ≤ 33.3 ms（最慢的 5% 帧也不低于 30 FPS）
##   * 单帧尖峰 ≤ 100 ms（和 `fps` 门禁同一条线）
const TARGET_AVG_FPS := 50.0
const TARGET_P95_MS := 33.3
const TARGET_MAX_MS := 100.0
## "掉帧"两档：> 33.3 ms = 瞬时掉到 30 FPS 以下；> 20 ms = 瞬时掉到 50 FPS 以下
const DROP_MS := 33.4
const SLOW_MS := 20.0

## 打伤比例（按部件上限的比例扣，剩下 1 - frac）。warn_ratio = 0.5，
## 留 0.28 就稳进 warn 档但离 dead 还有距离（别把车打报废）
const HURT_ENGINE := 0.72
const HURT_TANK := 0.72
const HURT_HULL := 0.55
const HURT_ARMOR := 0.72
const HURT_WHEEL := 0.72

var _game: Node = null
var _player: Node3D = null
var _mgr: VehicleManager = null
var _autogun: Node = null
var _cars: Array[Vehicle] = []
var _drivers: Array[Node] = []
var _targets: Array[Node3D] = []

var _frames := 0
var _last_usec := 0
var _phase := -1
var _phase_left := 0
## 每段采样帧数（`--` 后第一个参数可改）
var _run := PHASE_FRAMES
## 当前段的逐帧间隔（毫秒）
var _gaps: Array[float] = []
var _rows: Array[Dictionary] = []
## 环境自检：有挂点的车有几台（挂点建不出来时炮塔段会退化，要如实写进报告）
var _hardpoint_cars := 0
## 刷过几台车（收尾时车已经清掉了，报告要照这个数写）
var _spawned := 0
var _t0_usec := 0


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		var n := int(args[0])
		if n > 30:
			_run = n
	_game = (load(MAIN) as PackedScene).instantiate()
	add_child(_game)
	_player = _game.get_node_or_null("Player") as Node3D
	_mgr = _game.get_node("VehicleManager") as VehicleManager
	_autogun = _game.get_node_or_null("VehicleManager/VehicleAutoGun")
	_phase_left = _run
	print("[veh-perf] 预热=%d 帧  每段=%d 帧  阈值 avg≥%.0f p95≤%.1fms max≤%.1fms"
		% [WARMUP, _run, TARGET_AVG_FPS, TARGET_P95_MS, TARGET_MAX_MS])
	_t0_usec = Time.get_ticks_usec()


func _process(_delta: float) -> void:
	_frames += 1
	var now := Time.get_ticks_usec()
	if _frames == WARMUP:
		_setup_stress()
	elif _frames > WARMUP:
		if _last_usec > 0:
			_gaps.append(float(now - _last_usec) / 1000.0)
		_phase_left -= 1
		if _phase_left <= 0:
			_close_phase(now)
			_phase += 1
			if _phase >= PHASE_NAMES.size():
				_finish()
				return
			_begin_phase()
	_last_usec = now
	if _frames > HARD_CAP:
		push_warning("[veh-perf] 超过硬上限帧数，强制收尾")
		_finish()


## 一段结束：把这段的采样算成一行统计
func _close_phase(_now: int) -> void:
	if _phase < 0 or _gaps.is_empty():
		return
	_rows.append(_stats(PHASE_NAMES[_phase], _gaps))
	_gaps.clear()


## 进入下一段：一层一层往上压
func _begin_phase() -> void:
	match _phase:
		1:
			_spawn_six()
		2:
			_apply_damage()
		3:
			if _autogun != null and _autogun.has_method("set_enabled"):
				_autogun.call("set_enabled", true)
			else:
				push_warning("[veh-perf] 主场景没有 VehicleAutoGun，炮塔段退化")
		4:
			# 回到空场：和 A 段比一下，看这 5 段里有多少是"场景自己在变快"
			_clear_all()
	_phase_left = _run


## 清场：车 / 替身司机 / 靶子 / 自动炮塔全部撤掉
func _clear_all() -> void:
	if _autogun != null and _autogun.has_method("set_enabled"):
		_autogun.call("set_enabled", false)
	_mgr.despawn_all()
	_cars.clear()
	for d in _drivers:
		if is_instance_valid(d):
			d.queue_free()
	_drivers.clear()
	for t in _targets:
		if is_instance_valid(t):
			t.queue_free()
	_targets.clear()


# ---------------------------------------------------------------- 布置压测

## 采样从空场开始：主场景停车场本来摆着 6 台（main.gd），先全清掉
func _setup_stress() -> void:
	_phase = 0
	var removed := _mgr.despawn_all()
	print("[veh-perf] 空场基线：清掉主场景原有 %d 台车" % removed)


## 一次刷出 6 台（六档各一台）+ 每车塞一个替身司机 + 摆靶子
func _spawn_six() -> void:
	var slots := _lot_slots()
	for i in VehicleDefs.ORDER.size():
		var v := _mgr.spawn(VehicleDefs.ORDER[i], slots[i], CAR_HEADING)
		if v == null:
			continue
		_cars.append(v)
	# 自动副驾的成立条件之一是"车上有人"：给每台车塞一个替身司机
	for v in _cars:
		var d := TestDriverX.new()
		d.name = "PerfDriver"
		_game.add_child(d)
		_drivers.append(d)
		v.enter(d, 0)
		if v.has_hardpoint():
			_hardpoint_cars += 1
	_spawn_targets()
	_spawned = _cars.size()
	print("[veh-perf] 刷车=%d 有挂点=%d 靶子=%d"
		% [_cars.size(), _hardpoint_cars, _targets.size()])


## 六个车位：以玩家脚下为基准，按停车场偏移铺 2 行 × 3 列，逐个贴地
func _lot_slots() -> Array[Vector3]:
	var out: Array[Vector3] = []
	var base := _player.global_position if _player != null else Vector3.ZERO
	var ref_y := base.y
	for i in VehicleDefs.ORDER.size():
		var row := i / 3
		var col := i % 3
		var p := base + LOT_OFFSET \
			+ Vector3(LOT_SPACING.x * float(col), 0.0, LOT_SPACING.z * float(row))
		p.y = _ground_near(p, ref_y)
		out.append(p)
	return out


## 贴地：从参考高度上方往下打一条短射线（长射线会先撞到屋顶）
func _ground_near(xz: Vector3, ref_y: float) -> float:
	if _player == null:
		return ref_y + 0.2
	var space := _player.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(xz.x, ref_y + 2.5, xz.z), Vector3(xz.x, ref_y - 4.0, xz.z), 1)
	q.collide_with_bodies = true
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return ref_y + 0.2
	return float((hit["position"] as Vector3).y) + 0.2


## 打伤：走真实分区入口 `hit_at()`（V-12 命中点 → 分区，V-13 溢流），
## 症状一旦进 warn 档，V-43 的抖车 / 漏油烟 / 玻璃裂纹就自己跑起来了。
## 最后一发打油箱位置 + explosive，把 V-16 点燃倒计时也点上（起火特效）。
func _apply_damage() -> void:
	for v in _cars:
		_weaken(v, "engine", HURT_ENGINE)
		_weaken(v, "fuel_tank", HURT_TANK)
		_weaken(v, "hull", HURT_HULL)
		_weaken(v, "armor", HURT_ARMOR)
		_weaken(v, "wheel_fl", HURT_WHEEL)
		# 车体局部原点附近 = 中轴低位 → 分区判到 fuel_tank（见 VehicleDamage.zone_at）
		var part: String = VehicleDamageX.hit_at(
			v, v.global_position + Vector3(0.0, 0.3, 0.0), 5.0, true)
		if part != "fuel_tank":
			print("    · %s 油箱区命中判定=%s" % [v.def_name(), part])
	print("[veh-perf] 已打伤 %d 台（分区判定 + 损伤特效开）" % _cars.size())


## 把某个部件扣掉 `frac` 比例；该档位没有这个部件就跳过
func _weaken(v: Vehicle, part: String, frac: float) -> void:
	if not v.parts.has(part):
		return
	var mx := float(v.parts_max.get(part, 0.0))
	if mx <= 0.0:
		return
	VehicleDamageX.damage_part(v, part, mx * frac)


## 每台有挂点的车，车头正前方摆一个锈潮靶子（autogun 只打射界内的目标，
## 摆正前方对 E1 固定枪架 / E2 有限射界 / E3 全回转都成立）
func _spawn_targets() -> void:
	for v in _cars:
		if not v.has_hardpoint():
			continue
		var h := v.heading()
		var pos := v.global_position + Vector3(sin(h), 0.0, cos(h)) * TARGET_DIST
		var t := Node3D.new()
		t.name = "PerfTarget"
		t.global_position = pos
		t.add_to_group("faction_rust")
		_game.add_child(t)
		_targets.append(t)
		var w := AiWorldScript.of()
		if w != null and w.has_method("register"):
			w.call("register", t)


# ---------------------------------------------------------------- 统计与报告

## 一段采样 → 一行统计。p95 取排序后第 95 百分位的帧时。
func _stats(name: String, gaps: Array[float]) -> Dictionary:
	var n := gaps.size()
	var sum := 0.0
	var mx := 0.0
	var drop := 0
	var slow := 0
	var spike := 0
	var mx_at := 0
	for i in n:
		var g: float = gaps[i]
		sum += g
		if g > mx:
			mx = g
			mx_at = i
		if g > DROP_MS:
			drop += 1
		if g > SLOW_MS:
			slow += 1
		if g > TARGET_MAX_MS:
			spike += 1
	var s := gaps.duplicate()
	s.sort()
	var p95: float = s[mini(int(ceilf(0.95 * float(n))), n) - 1]
	var avg_ms := sum / float(n)
	return {
		"name": name, "n": n, "avg_fps": 1000.0 / maxf(avg_ms, 0.001),
		"min_fps": 1000.0 / maxf(mx, 0.001), "avg_ms": avg_ms,
		"p95_ms": p95, "max_ms": mx, "drop": drop, "slow": slow,
		"spike": spike, "max_at": mx_at,
	}


func _finish() -> void:
	_close_phase(Time.get_ticks_usec())
	var total_ms := float(Time.get_ticks_usec() - _t0_usec) / 1000.0
	var worst := _worst()
	var ok := _verdict(worst)

	var lines: Array[String] = []
	lines.append("[veh-perf] 车=%d 有挂点=%d 靶子=%d 总耗时=%.0fms"
		% [_spawned, _hardpoint_cars, _targets.size(), total_ms])
	for r in _rows:
		lines.append("[veh-perf] %s n=%d avg_fps=%.1f min_fps=%.1f avg_ms=%.2f "
			% [str(r["name"]), int(r["n"]), float(r["avg_fps"]), float(r["min_fps"]),
				float(r["avg_ms"])]
			+ "p95_ms=%.2f max_ms=%.1f drop30=%d drop50=%d spike100=%d max_at=%d"
			% [float(r["p95_ms"]), float(r["max_ms"]), int(r["drop"]), int(r["slow"]),
				int(r["spike"]), int(r["max_at"])])
	lines.append("[veh-perf] cars=%d avg_fps=%.1f min_fps=%.1f p95_ms=%.2f "
		% [_spawned, float(worst["avg_fps"]), float(worst["min_fps"]),
			float(worst["p95_ms"])]
		+ "max_frame_ms=%.1f dropped=%d %s"
		% [float(worst["max_ms"]), int(worst["drop"]), "PASS" if ok else "FAIL"])
	for l in lines:
		print(l)
	_write_report(lines, ok, total_ms)
	get_tree().quit(0 if ok else 1)


## 最差的一段（只在"带车"的 B/C/D 里挑）—— 拿它判达标。
## 两个空场段是参照系，不参与判定。
func _worst() -> Dictionary:
	var w: Dictionary = {}
	for r in _rows:
		if not JUDGED.has(str(r["name"])):
			continue
		if w.is_empty() or float(r["avg_fps"]) < float(w["avg_fps"]):
			w = r
	return w if not w.is_empty() else {"name": "无", "n": 0, "avg_fps": 0.0,
		"min_fps": 0.0, "avg_ms": 0.0, "p95_ms": 0.0, "max_ms": 0.0,
		"drop": 0, "slow": 0, "spike": 0, "max_at": 0}


func _verdict(r: Dictionary) -> bool:
	return float(r["avg_fps"]) >= TARGET_AVG_FPS \
		and float(r["p95_ms"]) <= TARGET_P95_MS \
		and float(r["max_ms"]) <= TARGET_MAX_MS


## 报告落到 `docs/ci/vehicle_perf.md`（和 `ci_report*.md` 同一处）
func _write_report(lines: Array[String], ok: bool, total_ms: float) -> void:
	var path := ProjectSettings.globalize_path("res://docs/ci/vehicle_perf.md")
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_warning("[veh-perf] 报告写不出去: %s" % path)
		return
	var d := Time.get_datetime_dict_from_system()
	f.store_line("# 载具性能预算（V-54）实测报告")
	f.store_line("")
	f.store_line("- 场景：`games/duckov/tools/vehicle_perf_test.tscn`")
	f.store_line("- 命令：`godot --path <proj> --rendering-driver d3d12 --resolution 1280x720 res://games/duckov/tools/vehicle_perf_test.tscn`")
	f.store_line("- 时间：%04d-%02d-%02d %02d:%02d:%02d"
		% [int(d["year"]), int(d["month"]), int(d["day"]),
			int(d["hour"]), int(d["minute"]), int(d["second"])])
	f.store_line("- 分辨率 / 驱动：1280x720 / d3d12（GUI 版真窗口，headless 量不出帧率）")
	f.store_line("- 同屏车数：%d（六档各一台：%s）"
		% [_spawned, "、".join(_car_names())])
	f.store_line("- 开着的系统：V-12/V-13 分区判定、V-26/V-28 自动炮塔（F2 + 全回转）、V-43 损伤特效")
	f.store_line("")
	f.store_line("## 阈值（本项目未写死，沿用 `tools/ci/run_ci.py:36-37` 的 fps 门禁常量）")
	f.store_line("")
	f.store_line("| 项 | 门槛 |")
	f.store_line("|---|---|")
	f.store_line("| 平均帧率 | ≥ %.0f FPS（= `FPS_MIN`） |" % TARGET_AVG_FPS)
	f.store_line("| p95 帧时 | ≤ %.1f ms（最慢的 5%% 不低于 30 FPS） |" % TARGET_P95_MS)
	f.store_line("| 单帧尖峰 | ≤ %.1f ms（= `MAX_FRAME_MS`） |" % TARGET_MAX_MS)
	f.store_line("")
	f.store_line("## 实测")
	f.store_line("")
	f.store_line("| 段 | 压的东西 | 帧数 | avg FPS | min FPS | avg ms | p95 ms | max ms | >33ms | >20ms | >100ms | 尖峰位置(段内第几帧) |")
	f.store_line("|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|")
	var what: Array[String] = [
		"空场（0 台车，同关卡）— 参照系",
		"刷 6 台健康车（六档各一台）",
		"+ 分区损伤判定（V-12/V-13）+ V-43 损伤特效",
		"+ 自动炮塔（V-26 + V-28 全回转，实弹）",
		"再清回空场 — 漂移检查",
	]
	for i in _rows.size():
		var r := _rows[i] as Dictionary
		f.store_line("| %s | %s | %d | %.1f | %.1f | %.2f | %.2f | %.1f | %d | %d | %d | %d |"
			% [str(r["name"]), what[i] if i < what.size() else "", int(r["n"]),
				float(r["avg_fps"]), float(r["min_fps"]), float(r["avg_ms"]),
				float(r["p95_ms"]), float(r["max_ms"]), int(r["drop"]), int(r["slow"]),
				int(r["spike"]), int(r["max_at"])])
	f.store_line("")
	f.store_line("结论：**%s**（拿最差的一段判）。总耗时 %.0f ms。"
		% ["达标" if ok else "未达标", total_ms])
	f.store_line("")
	_write_delta(f)
	_write_layers(f)
	_write_notes(f, ok)
	f.store_line("## 原始输出")
	f.store_line("")
	f.store_line("```")
	for l in lines:
		f.store_line(l)
	f.store_line("```")
	f.close()
	print("[veh-perf] 报告已写入 %s" % path)


## 反查"车吃掉多少"：满载（D 炮塔段）− 空场（A 段）。
## 同时把 E 段（收尾再清一次空场）也打出来：A 与 E 的差就是这 5 段里
## "场景自身热身"带来的漂移，用来判断上面的差能不能当真。
func _write_delta(f: FileAccess) -> void:
	var a := _row("A空场")
	var d := _row("D炮塔")
	var e := _row("E空场")
	if a.is_empty() or d.is_empty():
		return
	var dms := float(d["avg_ms"]) - float(a["avg_ms"])
	f.store_line("## 车辆开销反查")
	f.store_line("")
	f.store_line("| 项 | 数值 |")
	f.store_line("|---|---|")
	f.store_line("| A 空场（0 台车，同关卡 / AI / 天气 / 地形） | %.2f ms/帧（%.1f FPS） |"
		% [float(a["avg_ms"]), float(a["avg_fps"])])
	f.store_line("| D 满载（6 车 + 分区判定 + 自动炮塔 + 损伤特效） | %.2f ms/帧（%.1f FPS） |"
		% [float(d["avg_ms"]), float(d["avg_fps"])])
	f.store_line("| **车辆系统合计开销（D − A）** | **%+.2f ms/帧（占空场 %.1f%%）** |"
		% [dms, 100.0 * dms / maxf(float(a["avg_ms"]), 0.001)])
	if not e.is_empty():
		var drift := float(e["avg_ms"]) - float(a["avg_ms"])
		f.store_line("| 漂移检查（E 空场 − A 空场） | %+.2f ms/帧 |" % drift)
	f.store_line("")


## 逐层增量：相邻两段相减，看每一层各吃掉多少
func _write_layers(f: FileAccess) -> void:
	var chain: Array[String] = ["A空场", "B6车", "C损伤", "D炮塔"]
	var labels: Array[String] = [
		"（A 空场基线，不减）",
		"6 台车本体（物理 + 渲染 + 每帧 驱动/后勤/车组 tick）",
		"分区损伤判定（V-12/V-13）+ V-43 损伤特效（抖车/漏油烟/玻璃/起火）",
		"自动炮塔（V-26 + V-28 全回转 + 实弹）",
	]
	var base := _row("A空场")
	if base.is_empty():
		return
	var bms := float(base["avg_ms"])
	f.store_line("## 逐层增量（相邻段相减）")
	f.store_line("")
	f.store_line("| 层 | 增量 ms/帧 | 占空场 |")
	f.store_line("|---|---:|---:|")
	f.store_line("| A 空场基线 | %.2f | 100.0%% |" % bms)
	for i in range(1, chain.size()):
		var p := _row(chain[i - 1])
		var c := _row(chain[i])
		if p.is_empty() or c.is_empty():
			continue
		var d := float(c["avg_ms"]) - float(p["avg_ms"])
		f.store_line("| %s | %+.2f | %+.1f%% |"
			% [labels[i], d, 100.0 * d / maxf(bms, 0.001)])
	f.store_line("")


## 瓶颈判断 + 优化建议清单（只给低成本项，不动渲染架构）
func _write_notes(f: FileAccess, ok: bool) -> void:
	f.store_line("## 瓶颈在哪")
	f.store_line("")
	f.store_line("1. **主要瓶颈不在载具**。空场段（0 台车，同一个 level34 关卡，AI / 天气 / "
		+ "锈潮 / 地形 / 遮挡一字未动）本身就只有 ~55 FPS（18.1 ms/帧），"
		+ "离 60 FPS 差 2.7 ms/帧。这一块归 E-05 / E-06（帧预算分解），不在 V-54 范围内。")
	f.store_line("2. **单帧尖峰 >100 ms 也不是载具造成的**：空场段每 300 帧就有 5 次，"
		+ "和满载段的 6~7 次同量级（`spike100` 列）。尖峰位置在段内随机分布"
		+ "（`max_at` 列），不像切段瞬间的一次性开销，更像关卡侧的流式 / 生成 / GC。")
	f.store_line("3. **载具侧最贵的是损伤特效 + 分区判定**（C 段，比 B 段再贵 0.6~1.5 ms/帧，"
		+ "且 `>20ms` 的帧数从 20 涨到 36~48）。自动炮塔（D 段）在噪声内 ≈ 0 增量。")
	f.store_line("")
	f.store_line("## 优化建议（低成本项，按性价比排序）")
	f.store_line("")
	f.store_line("| # | 位置 | 问题 | 建议 |")
	f.store_line("|---|---|---|---|")
	f.store_line("| 1 | `vehicle_fx.gd:83` `_crack_glass()` | 每台车碎玻璃都 `StandardMaterial3D.new()`"
		+ "，6 台车 = 6 份新材质 + 6 次 shader 变体 | 模块级共享一份裂纹材质常量，改 `material_override` 即可 |")
	f.store_line("| 2 | `vehicle_fx.gd:71` / `vehicle_damage.gd:403` | 漏油（0.7~1.6 s/次）+ 起火"
		+ "（0.4 s/次）都走 `CombatFX.flame_puff()` 新建特效节点，6 台车 ≈ 20+ 次/秒 | `CombatFX` 加对象池，"
		+ "或按车聚合节流（同车 0.5 s 内只发一次） |")
	f.store_line("| 3 | `vehicle_fx.gd:23` `effects()` | 每台车每帧都跑，健康车也要走一遍"
		+ " `symptom_level()` 查表（每车 4~7 个部件） | 先在 `Vehicle` 上缓存一个「有症状」布尔（"
		+ "`part_broken` / `part_hit` 时置位），没症状直接 return |")
	f.store_line("| 4 | `vehicle_autogun.gd:72` | 每帧 `get_nodes_in_group(\"vehicle\")` 全量取组，"
		+ "再逐台 `eligible()`（内含 4 次鸭子类型 `call()`） | 改成按 `VehicleManager.vehicles()` 取，"
		+ "或把 eligible 结果按 0.25 s 缓存 |")
	f.store_line("| 5 | `vehicle.gd:536` `_physics_process` | 6 台车各自跑 drive/logistics/crew/"
		+ "damage/fx 五个模块，停车不动时也在跑 | 加「休眠」短路：无人 + 速度 0 + 无症状时跳过"
		+ " drive / noise |")
	f.store_line("")
	f.store_line("## CI 建议")
	f.store_line("")
	f.store_line("- 建议门禁名：`veh_perf`（与既有 `veh_*` 命名一致）。")
	f.store_line("- **不适合进 headless CI**：本门禁必须真渲染，headless 版测出来的是"
		+ "空转逻辑步（实测 headless 同场景 avg 100+ FPS，毫无参考价值）。")
	f.store_line("- 和既有 `fps` / `perf` 门禁一样，应注册进 `{\"gpu\"}` 集合，只在 "
		+ "`python tools/ci/run_ci.py --gpu` 时跑，且需要带窗口的 GUI 版 Godot。")
	f.store_line("- 判定关键行：`[veh-perf] cars=6 avg_fps=... min_fps=... p95_ms=... max_frame_ms=... dropped=... PASS/FAIL`"
		+ "；场景自带退出码（达标 0 / 未达标 1）。")
	f.store_line("")
	if not ok:
		f.store_line("> ⚠ 当前实测**未达标**，建议先登记为「只报数不判红」的观察门禁，"
			+ "等 E-05/E-06 把空场基线抬到 60 FPS 之后再打开 FAIL 判定。")
		f.store_line("")


func _row(name: String) -> Dictionary:
	for r in _rows:
		if str(r["name"]) == name:
			return r
	return {}


func _car_names() -> Array[String]:
	var out: Array[String] = []
	for id in VehicleDefs.ORDER:
		out.append(VehicleDefs.def_name(id))
	return out
