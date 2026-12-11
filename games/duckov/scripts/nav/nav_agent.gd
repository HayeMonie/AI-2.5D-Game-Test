extends RefCounted
## AID.1 / A-03 寻路跟随器：每个单位持有一个，不进场景树。
##
## 只负责"下一步往哪走"（水平单位向量），加速度、转向、重力仍由宿主自己做，
## 与 player.gd / rust_unit.gd 的手感保持一致。
##
## 路径质量（A-03）：
##   - 拐角：NavigationServer 的漏斗拉直已经贴着障碍切角；单位被挤偏后，再做一次
##     "能直接走到下下个点吗"的沿线贴网检查（每 1 m 采样，偏差 < 0.15 m 才跳点）。
##   - 不抖：重规划节流 0.6 s + 随机 0~0.4 s 错峰，目标挪动 ≥ 2 m 才提前重算；
##     到点判定用水平距离 + 半径，楼梯 / 坡上不会因为 y 差反复"没到"。
##   - 不卡门 / 楼梯：1.2 s 内位移 < 0.1 m 判卡住 → 强制重算；连续 3 次 → 报 stuck，
##     这个目标拉黑 5 s，由行为层换目标。
##   - 没网（块没挂载 / 没烘 / 测试场景没挂 NavService）→ status = "fallback"，退回直线。

const NavDefs := preload("res://games/duckov/scripts/nav/nav_defs.gd")

const REPLAN_BASE := 0.6
const REPLAN_JITTER := 0.4
const RETARGET_DIST := 2.0
const WAYPOINT_RADIUS := 0.5
const STUCK_WINDOW := 1.2
const STUCK_MOVE := 0.1
const STUCK_MAX := 3
const BLACKLIST_TIME := 5.0
const SKIP_STEP := 1.0
const SKIP_DEV := 0.15
## 跳点检查多久做一次（每次是若干次贴网查询，100 个单位每帧都做太贵）
const SKIP_INTERVAL := 0.25
const SKIP_MAX_SAMPLES := 6
## "脚下有没有网"的判定缓存：0.5 s 或走出 4 m 才重查
const COVER_CACHE := 0.5

var size := "duck"
var arrive_radius := 0.6
## "idle" / "ok" / "arrived" / "partial" / "fallback" / "no_path" / "stuck"
var status := "idle"
var path := PackedVector3Array()
var index := 0
var target := Vector3.INF
var replans := 0

var _planned_for := Vector3.INF
var _replan_left := 0.0
var _stuck_t := 0.0
var _stuck_from := Vector3.INF
var _stuck_hits := 0
var _black_until := 0.0
var _black_target := Vector3.INF
var _skip_left := 0.0
var _cover_ok := false
var _cover_left := 0.0
var _cover_at := Vector3.INF


func _init(p_size := "duck", p_arrive := 0.6) -> void:
	size = p_size
	arrive_radius = p_arrive
	_replan_left = randf() * REPLAN_JITTER


func set_target(p: Vector3) -> void:
	target = p


func clear() -> void:
	path = PackedVector3Array()
	index = 0
	target = Vector3.INF
	status = "idle"


func is_blacklisted(p: Vector3) -> bool:
	return _now() < _black_until and _flat(p - _black_target) < 3.0


## 当前该走的方向（水平单位向量）；到了 / 走不了返回 ZERO 并写 status
func next_direction(svc: Node, pos: Vector3, delta: float) -> Vector3:
	if target == Vector3.INF:
		status = "idle"
		return Vector3.ZERO
	if _flat(target - pos) <= arrive_radius:
		status = "arrived"
		return Vector3.ZERO
	if svc == null or not _covered(svc, pos, delta):
		status = "fallback"
		path = PackedVector3Array()
		return _dir(pos, target)
	_replan_left -= delta
	var need := path.is_empty() or _replan_left <= 0.0 \
		or _planned_for == Vector3.INF or _flat(target - _planned_for) >= RETARGET_DIST
	if _tick_stuck(pos, delta):
		need = true
	if need:
		_replan(svc, pos)
	if path.is_empty():
		return _dir(pos, target) if status == "fallback" else Vector3.ZERO
	# 走过的点往前推
	while index < path.size() - 1 and _flat(path[index] - pos) <= WAYPOINT_RADIUS:
		index += 1
	# 被挤偏后直接奔下下个点（沿线贴网检查通过才跳），节流做
	_skip_left -= delta
	if _skip_left <= 0.0 and index < path.size() - 1:
		_skip_left = SKIP_INTERVAL
		if _segment_on_mesh(svc, pos, path[index + 1]):
			index += 1
	var last := path[path.size() - 1]
	if index >= path.size() - 1 and _flat(last - pos) <= arrive_radius:
		# 网上的终点到了，但离真实目标还远 = 目标在网外（屋顶 / 墙里 / 别的岛）
		status = "arrived" if _flat(target - last) <= arrive_radius + 0.6 else "partial"
		return Vector3.ZERO
	return _dir(pos, path[index])


func _replan(svc: Node, pos: Vector3) -> void:
	_replan_left = REPLAN_BASE + randf() * REPLAN_JITTER
	_planned_for = target
	replans += 1
	var from: Vector3 = svc.call("closest_point", pos, size)
	var p: PackedVector3Array = svc.call("path", from, target, size, true)
	if p.is_empty():
		path = PackedVector3Array()
		status = "no_path"
		return
	path = p
	index = 1 if p.size() > 1 else 0
	var last := p[p.size() - 1]
	status = "ok" if _flat(last - target) <= arrive_radius + 0.6 else "partial"


func _covered(svc: Node, pos: Vector3, delta: float) -> bool:
	_cover_left -= delta
	if _cover_left <= 0.0 or _cover_at == Vector3.INF or _flat(pos - _cover_at) > 4.0:
		_cover_left = COVER_CACHE
		_cover_at = pos
		_cover_ok = bool(svc.call("covers", pos, size))
	return _cover_ok


func _tick_stuck(pos: Vector3, delta: float) -> bool:
	if _stuck_from == Vector3.INF:
		_stuck_from = pos
	_stuck_t += delta
	if _stuck_t < STUCK_WINDOW:
		return false
	var moved := _flat(pos - _stuck_from)
	_stuck_t = 0.0
	_stuck_from = pos
	if moved >= STUCK_MOVE:
		_stuck_hits = 0
		return false
	_stuck_hits += 1
	if _stuck_hits >= STUCK_MAX:
		_stuck_hits = 0
		_black_until = _now() + BLACKLIST_TIME
		_black_target = target
		status = "stuck"
	return true


func _segment_on_mesh(svc: Node, a: Vector3, b: Vector3) -> bool:
	var len := _flat(b - a)
	if len < 0.01:
		return true
	var n := mini(int(ceil(len / SKIP_STEP)), SKIP_MAX_SAMPLES)
	for i in range(1, n):
		var p := a.lerp(b, float(i) / float(n))
		var q: Vector3 = svc.call("closest_point", p, size)
		if _flat(q - p) > SKIP_DEV or absf(q.y - p.y) > 1.0:
			return false
	return true


## 剩余路径（调试画线用）
func remaining(pos: Vector3) -> PackedVector3Array:
	var out := PackedVector3Array([pos])
	for i in range(index, path.size()):
		out.append(path[i])
	return out


static func _dir(from: Vector3, to: Vector3) -> Vector3:
	var f := Vector3(to.x - from.x, 0.0, to.z - from.z)
	return f.normalized() if f.length_squared() > 0.0004 else Vector3.ZERO


static func _flat(v: Vector3) -> float:
	return Vector2(v.x, v.z).length()


static func _now() -> float:
	return Time.get_ticks_msec() * 0.001
