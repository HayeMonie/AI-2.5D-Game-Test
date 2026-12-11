extends Node
## AID.2 AI 世界：单位登记 + 16 m 空间哈希、每帧思考预算、全局光照等级、
## 警觉扩散（A-15）、状态录像（A-10）。挂在 main.tscn / aid_test.tscn 的 `AiWorld`。
##
## 取实例：`AiWorld.of()`（preload 本脚本后调静态方法）。没挂这个节点时敌人每帧自己思考、
## 光照按白天算、不扩散警觉 —— 单位在任何场景里都能独立跑。
##
## 思考预算：登记的单位轮转，每个物理帧最多 `think_budget` 个跑完整感知 + 决策
## （`ai_think(dt)`，dt = 距它上次思考的时间），移动 / 转向仍每帧走。100 个单位同屏时
## 每个单位约 4 帧想一次（≈ 7.5 Hz），反应时间 0.35~0.65 s 的量级里感觉不出来。

const CELL := 16.0
const DIFFICULTY := {"easy": 1.4, "normal": 1.0, "hard": 0.7}
## 录像：10 Hz、最多 60 s
const RECORD_HZ := 10.0
const RECORD_SECONDS := 60.0
## 警觉扩散半径（A-15）。原作是"同队听到同伴开火 / 发现"就跟进，这里按距离衰减 [待调]
const ALERT_RADIUS := 45.0

signal alert_raised(pos: Vector3, faction: String, strength: float)

@export var think_budget := 24
@export var difficulty := "normal"
## 调试画面（视锥 / 状态 / 路径 / 噪声）。命令行 `--aid-debug` 也能开
@export var debug_draw := false

static var _current: Node = null

var units: Array[Node3D] = []
var light_level := 1.0
## ≥ 0 时强制光照（GM / 测试用夜视分支）
var light_override := -1.0
var record_enabled := true

var _grid := {}
var _rr := 0
var _last_think := {}       # instance_id -> 上次思考的时刻
var _light_left := 0.0
var _alerts_this_frame := {}
var _rec: Array = []        # [{t, units: [[id, kind, state, cause, x, z, yaw, aware]]}]
var _rec_left := 0.0
var _transitions: Array = []   # 最近 64 条 {t, id, name, from, to, cause}
var _stats := {"thinks": 0, "think_us": 0, "frames": 0}


static func of() -> Node:
	if _current != null and is_instance_valid(_current) and _current.is_inside_tree():
		return _current
	return null


func _enter_tree() -> void:
	_current = self


func _exit_tree() -> void:
	if _current == self:
		_current = null


func _ready() -> void:
	var args := OS.get_cmdline_user_args() + OS.get_cmdline_args()
	if args.has("--aid-debug"):
		debug_draw = true
	for a in args:
		if a.begins_with("--aid-difficulty="):
			difficulty = a.substr(17)
		elif a.begins_with("--aid-light="):
			light_override = float(a.substr(12))


func difficulty_mult() -> float:
	return float(DIFFICULTY.get(difficulty, 1.0))


# ---------------------------------------------------------------- 登记 / 邻域

func register(u: Node3D) -> void:
	if not units.has(u):
		units.append(u)
		_last_think[u.get_instance_id()] = _now()


func unregister(u: Node3D) -> void:
	units.erase(u)
	_last_think.erase(u.get_instance_id())


## pos 周围 radius 米内的登记单位（含已死的过滤）。faction 非空时只要该阵营
func neighbors(pos: Vector3, radius: float, faction := "") -> Array[Node3D]:
	var out: Array[Node3D] = []
	var r := int(ceil(radius / CELL))
	var cx := int(floor(pos.x / CELL))
	var cz := int(floor(pos.z / CELL))
	var r2 := radius * radius
	for dz in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var key := Vector2i(cx + dx, cz + dz)
			if not _grid.has(key):
				continue
			for u in _grid[key] as Array:
				var n := u as Node3D
				if not is_instance_valid(n):
					continue
				if n.global_position.distance_squared_to(pos) > r2:
					continue
				if faction != "" and FactionDefs.faction_of(n) != faction:
					continue
				out.append(n)
	return out


func _rebuild_grid() -> void:
	_grid.clear()
	for u in units.duplicate():
		if not is_instance_valid(u):
			units.erase(u)
			continue
		var key := Vector2i(int(floor(u.global_position.x / CELL)), int(floor(u.global_position.z / CELL)))
		if not _grid.has(key):
			_grid[key] = []
		(_grid[key] as Array).append(u)


# ---------------------------------------------------------------- 每帧

func _physics_process(delta: float) -> void:
	_stats["frames"] = int(_stats["frames"]) + 1
	_alerts_this_frame.clear()
	_rebuild_grid()
	_light_left -= delta
	if _light_left <= 0.0:
		_light_left = 1.0
		light_level = _sample_light()
	_think_round()
	if record_enabled:
		_rec_left -= delta
		if _rec_left <= 0.0:
			_rec_left = 1.0 / RECORD_HZ
			_record_frame()


func _think_round() -> void:
	var n := units.size()
	if n == 0:
		return
	var budget := mini(think_budget, n)
	var now := _now()
	var t0 := Time.get_ticks_usec()
	for i in budget:
		_rr = (_rr + 1) % n
		var u := units[_rr]
		if not is_instance_valid(u) or not u.has_method("ai_think"):
			continue
		var id := u.get_instance_id()
		var dt := now - float(_last_think.get(id, now))
		_last_think[id] = now
		u.call("ai_think", dt)
		_stats["thinks"] = int(_stats["thinks"]) + 1
	_stats["think_us"] = int(_stats["think_us"]) + (Time.get_ticks_usec() - t0)


## 有 AiWorld 时单位不自己思考，由这里轮转调度
func schedules(_u: Node) -> bool:
	return true


func stats() -> Dictionary:
	var out := _stats.duplicate()
	out["units"] = units.size()
	out["avg_think_us"] = int(_stats["think_us"]) / maxi(int(_stats["thinks"]), 1)
	out["light"] = light_level
	return out


# ---------------------------------------------------------------- 光照

## 0 = 全黑，1 = 白天。线上固定白天，只让降水轻微压暗；没有天气服务时
## 退到太阳灯强度（基准 1.6）。
func _sample_light() -> float:
	if light_override >= 0.0:
		return clampf(light_override, 0.0, 1.0)
	var ws := WeatherService.of(get_tree())
	if ws != null and ws.is_enabled():
		return 1.0 - 0.25 * clampf(ws.precipitation(), 0.0, 1.0)
	var scene := get_tree().current_scene
	var sun := scene.get_node_or_null("Sun") as DirectionalLight3D if scene != null else null
	if sun != null:
		return clampf(sun.light_energy / 1.6, 0.0, 1.0)
	return 1.0


# ---------------------------------------------------------------- A-15 警觉扩散

## 一个单位发现目标 / 挨打 / 听到枪声时调：半径内同阵营的单位收到 `on_ally_alert`，
## 强度按距离线性衰减。同一帧同阵营 8 m 内的多次上报只算一次。
func raise_alert(pos: Vector3, from: Node3D, strength := 1.0, radius := ALERT_RADIUS) -> int:
	var fac := FactionDefs.faction_of(from)
	var key := "%s|%d|%d" % [fac, int(pos.x / 8.0), int(pos.z / 8.0)]
	if _alerts_this_frame.has(key):
		return 0
	_alerts_this_frame[key] = true
	var hit := 0
	for u in neighbors(pos, radius, fac):
		if u == from or not u.has_method("on_ally_alert"):
			continue
		var fall := 1.0 - u.global_position.distance_to(pos) / radius
		if fall <= 0.0:
			continue
		u.call("on_ally_alert", pos, strength * fall, from)
		hit += 1
	alert_raised.emit(pos, fac, strength)
	return hit


# ---------------------------------------------------------------- A-10 录像

func note_transition(u: Node, from: String, to: String, cause: String) -> void:
	_transitions.append({"t": _now(), "id": u.get_instance_id(), "name": str(u.name),
		"from": from, "to": to, "cause": cause})
	if _transitions.size() > 64:
		_transitions.pop_front()


func transitions() -> Array:
	return _transitions


func _record_frame() -> void:
	var rows: Array = []
	for u in units:
		if not is_instance_valid(u) or not u.has_method("debug_info"):
			continue
		var d: Dictionary = u.call("debug_info")
		var p := u.global_position
		rows.append([u.get_instance_id(), str(d.get("kind", "")), str(d.get("state", "")),
			str(d.get("cause", "")), snappedf(p.x, 0.01), snappedf(p.y, 0.01), snappedf(p.z, 0.01),
			snappedf(u.rotation.y, 0.01), snappedf(float(d.get("awareness", 0.0)), 0.01)])
	_rec.append({"t": snappedf(_now(), 0.01), "u": rows})
	while _rec.size() > int(RECORD_HZ * RECORD_SECONDS):
		_rec.pop_front()


func record_size() -> int:
	return _rec.size()


## 导出最近 60 s 的录像（可在 AiDebug 里回放）。返回写出的路径
func export_record(path := "") -> String:
	if path == "":
		path = "user://aid_record_%s.json" % Time.get_datetime_string_from_system().replace(":", "-")
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return ""
	f.store_string(JSON.stringify({
		"fields": ["id", "kind", "state", "cause", "x", "y", "z", "yaw", "awareness"],
		"hz": RECORD_HZ, "frames": _rec, "transitions": _transitions,
	}))
	f.close()
	return path


static func load_record(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var v: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return v as Dictionary if v is Dictionary else {}


func record_snapshot() -> Dictionary:
	return {"hz": RECORD_HZ, "frames": _rec.duplicate(), "transitions": _transitions.duplicate()}


static func _now() -> float:
	return Time.get_ticks_msec() * 0.001
