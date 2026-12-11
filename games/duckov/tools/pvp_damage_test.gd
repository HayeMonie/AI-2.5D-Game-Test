extends Node
## 联机 PvP 伤害回归：F-33 后玩家胶囊只占第 2 层（移动），命中交给五块 layer 8 部位盒。
## 子弹只扫 1|8；没有部位盒时敌我双方互相"穿人"，血量不变。

const MAIN := preload("res://games/duckov/scenes/main.tscn")
const PLAYER_SCENE := preload("res://games/duckov/scenes/player.tscn")

var _game: Node3D = null
var _player: Player = null
var _weapon: Weapon = null
var _target: Player = null
var _hp0 := 0.0
var _frames := 0
var _phase := 0
var _phase_frames := 0
var _shots_left := 0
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
		if _player == null or _weapon == null:
			_finish()
			return
		_spawn_enemy()
		return
	if _phase == 1:
		_tick_enemy()
	elif _phase == 2:
		_tick_ally()
	elif _phase == 3:
		_finish()


func _spawn_enemy() -> void:
	_target = _spawn_avatar(FactionDefs.ENEMY, Vector3(0.0, 0.0, -8.0), "EnemyAvatar")
	_check("敌人玩家有五块部位盒", _part_boxes(_target) == 5,
		"boxes=%d" % _part_boxes(_target))
	_check("敌人胶囊退出命中层", (_target.collision_layer & 8) == 0,
		"layer=%d" % _target.collision_layer)
	_check("打头伤害高于打胸", _head_beats_chest(_target))
	# 上面把血量动过，重新记基线给后面的"挨枪掉血"用。
	_hp0 = _target.get_attributes().health.current_health
	_phase = 1
	_phase_frames = 0
	_shots_left = 5
	_check("敌人玩家阵营=enemy",
		FactionDefs.faction_of(_target) == FactionDefs.ENEMY)


func _tick_enemy() -> void:
	if _phase_frames >= 30 and _shots_left > 0 and _phase_frames % 10 == 0:
		_fire_at(_target)
	if _shots_left == 0 and _phase_frames >= 130:
		var hp := _target.get_attributes().health.current_health
		_check("敌人被子弹命中并掉血", hp < _hp0, "%.1f -> %.1f" % [_hp0, hp])
		_target.queue_free()
		_target = null
		_spawn_ally()


func _spawn_ally() -> void:
	_target = _spawn_avatar(FactionDefs.ALLY, Vector3(8.0, 0.0, 0.0), "AllyAvatar")
	_hp0 = _target.get_attributes().health.current_health
	_phase = 2
	_phase_frames = 0
	_shots_left = 5
	_check("队友玩家有五块部位盒", _part_boxes(_target) == 5,
		"boxes=%d" % _part_boxes(_target))
	_check("队友玩家阵营=ally",
		FactionDefs.faction_of(_target) == FactionDefs.ALLY)


func _part_boxes(p: Player) -> int:
	var root := p.get_node_or_null("HitBoxRoot") as Node3D
	if root == null:
		return 0
	var n := 0
	for c in root.get_children():
		if c is StaticBody3D and (c as StaticBody3D).collision_layer == 8:
			n += 1
	return n


## 直接打这个替身的 HealthComponent：把血量拉满，一发头 / 一发胸比大小。
func _head_beats_chest(p: Player) -> bool:
	var h := p.get_attributes().health
	if h == null:
		return false
	var head := _one_hit(h, DamageInfo.HitPart.HEAD)
	var chest := _one_hit(h, DamageInfo.HitPart.CHEST)
	h.current_health = h.max_health()
	h.is_dead = false
	return head > chest


func _one_hit(h: HealthComponent, part: int) -> float:
	h.current_health = 100000.0
	h.is_dead = false
	var info := DamageInfo.new()
	info.damage_value = 100.0
	info.hit_part = part
	h.hurt(info)
	return info.final_damage


func _tick_ally() -> void:
	if _phase_frames >= 30 and _shots_left > 0 and _phase_frames % 10 == 0:
		_fire_at(_target)
	if _shots_left == 0 and _phase_frames >= 130:
		var hp := _target.get_attributes().health.current_health
		_check("同队玩家不吃友伤", is_equal_approx(hp, _hp0), "%.1f -> %.1f" % [_hp0, hp])
		_phase = 3


func _spawn_avatar(faction: String, offset: Vector3, label: String) -> Player:
	var p := PLAYER_SCENE.instantiate() as Player
	p.name = label
	_game.add_child(p)
	p.global_position = _player.global_position + offset
	p.set_physics_process(false)
	p.set_process(false)
	FactionDefs.assign(p, faction)
	return p


func _fire_at(target: Node) -> void:
	var body := target as Node3D
	if body == null:
		return
	var aim := body.global_position + Vector3(0.0, 0.9, 0.0)
	_player.set_aim_point(aim)
	_weapon.set_aim_point(aim)
	_weapon.set_aim_direction(aim - _player.global_position)
	_weapon.call("_fire")
	_shots_left -= 1


func _check(what: String, ok: bool, extra := "") -> void:
	_checks += 1
	if not ok:
		_bad += 1
	print("[pvp] %s %s %s" % [what, "PASS" if ok else "FAIL", extra])


func _finish() -> void:
	print("[pvp] result: %d/%d passed" % [_checks - _bad, _checks])
	get_tree().quit(0 if _bad == 0 else 1)
