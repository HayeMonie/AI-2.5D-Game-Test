extends Node
## 主场景自动吸附射击回归：出生点前方不能有停车区挡住枪线。
## 复现口径：玩家站在出生点，M4 自动吸附到 10m 外的锈潮单位 / 炮塔；
## 修复前子弹先打中出生点旁的车辆，目标血量不动。

const MAIN := preload("res://games/duckov/scenes/main.tscn")
const GNAWER_SCENE := preload("res://games/duckov/scenes/rust_gnawer.tscn")
const TURRET_SCENE := preload("res://games/duckov/scenes/rust_defense.tscn")

var _game: Node3D = null
var _player: Player = null
var _weapon: Weapon = null
var _target: Node = null
var _frames := 0
var _phase_frames := 0
var _phase := 0
var _shots_left := 0
var _hp0 := 0.0
var _checks := 0
var _bad := 0


func _ready() -> void:
	_game = MAIN.instantiate() as Node3D
	add_child(_game)


func _physics_process(_delta: float) -> void:
	_frames += 1
	_phase_frames += 1
	if _frames == 90:
		_player = _game.get_node_or_null("Player") as Player
		_weapon = _player.get_weapon() if _player != null else null
		_check("主场景玩家与武器可用", _player != null and _weapon != null)
		_check("主场景玩家阵营=ally",
			_player != null and FactionDefs.faction_of(_player) == FactionDefs.ALLY)
		if _player == null or _weapon == null:
			_finish()
			return
		_spawn_gnawer()
		return
	if _phase == 1:
		_tick_gnawer()
	elif _phase == 2:
		_tick_turret()
	elif _phase == 3:
		_finish()


func _spawn_gnawer() -> void:
	var unit := GNAWER_SCENE.instantiate() as RustUnit
	unit.zone_id = ""
	_game.add_child(unit)
	unit.global_position = _player.global_position + Vector3(0.0, 0.0, -10.0)
	unit.set_physics_process(false)
	FactionDefs.assign(unit, FactionDefs.RUST)
	_target = unit
	_hp0 = unit.hp
	_phase = 1
	_phase_frames = 0
	_shots_left = 5


func _tick_gnawer() -> void:
	if _phase_frames >= 20 and _shots_left > 0 and _phase_frames % 10 == 0:
		_fire_at(_target)
	if _shots_left == 0 and _phase_frames >= 120:
		var hp := float(_target.get("hp"))
		_check("自动吸附命中敌人造成伤害", hp < _hp0, "%.1f -> %.1f" % [_hp0, hp])
		_target.queue_free()
		_target = null
		_spawn_turret()


func _spawn_turret() -> void:
	var turret := TURRET_SCENE.instantiate() as RustDefense
	turret.kind = "turret"
	_game.add_child(turret)
	turret.global_position = _player.global_position + Vector3(10.0, 0.0, 0.0)
	FactionDefs.assign(turret, FactionDefs.RUST)
	_target = turret
	_hp0 = turret.hp
	_phase = 2
	_phase_frames = 0
	_shots_left = 5


func _tick_turret() -> void:
	if _phase_frames >= 20 and _shots_left > 0 and _phase_frames % 10 == 0:
		_fire_at(_target)
	if _shots_left == 0 and _phase_frames >= 140:
		var hp := float(_target.get("hp"))
		_check("自动吸附命中建筑造成伤害", hp < _hp0, "%.1f -> %.1f" % [_hp0, hp])
		_phase = 3


func _fire_at(target: Node) -> void:
	var body := target as Node3D
	if body == null:
		return
	var aim := body.global_position + Vector3(0.0, 1.0, 0.0)
	_player.set_aim_point(aim)
	_weapon.set_aim_point(aim)
	_weapon.set_aim_direction(aim - _player.global_position)
	_weapon.call("_fire")
	_shots_left -= 1


func _check(what: String, ok: bool, extra := "") -> void:
	_checks += 1
	if not ok:
		_bad += 1
	print("[autohit] %s %s %s" % [what, "PASS" if ok else "FAIL", extra])


func _finish() -> void:
	print("[autohit] result: %d/%d passed" % [_checks - _bad, _checks])
	get_tree().quit(0 if _bad == 0 else 1)
