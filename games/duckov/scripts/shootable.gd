extends Node3D
class_name Shootable
## 可击目标：扣血、闪白、倒下、复活。
##
## 血量 / 护甲 / 元素抗性全部交给 HealthComponent（对应本体 `Health.cs`），
## 这样靶子和玩家走的是同一条结算链：暴击 -> 护甲系数 -> 元素分段 -> 保底 1 点。
## 靶子没有自带的 StatCollection，这里在 _ready 里用导出量现搭一个
## CharacterStats，所以想让靶子吃减伤，直接在场景里改 base_body_armor 就行。

signal damaged(amount: float, crit: bool, head: bool)
## 受伤时顺带告诉外界这一下是什么元素（火焰 / 毒性 / 电流 …），UI 和抗性系统要用。
signal damaged_element(element: int)
signal killed()

const TARGET_LAYER := 8  # 碰撞层 4

@export var max_health := 100.0
## 护甲值。0 = 不减伤；2 = 减半；8 = 只吃 20%；18 = 只吃 10%（本体同一条曲线）。
@export var base_body_armor := 0.0
@export var base_head_armor := 0.0
## 元素抗性，按 `WeaponDefs.Element` 的数字下标索引：0.5 = 抗一半，2.0 = 双倍伤害。
## 不填就是原样吃伤害（StatCollection 里所有 ElementFactor_* 默认 1）。
@export var element_resist: Dictionary = {}
@export var auto_respawn := true
@export var respawn_delay := 2.5
@export var feather_color := Color(1.0, 0.85, 0.32)
@export var body_color := Color(0.98, 0.82, 0.18)

## 当前血量的只读镜像：shoot_test / shot_fire 这类探针在直接读它。
var health := 100.0
var _dead := false
var _stats: CharacterStats = null
var _health: HealthComponent = null
var _spawn_position := Vector3.ZERO
var _spawn_basis := Basis()
var _flash_amount := 0.0

@onready var _mesh: MeshInstance3D = $Duck
@onready var _body: CollisionObject3D = $Body
@onready var _head: CollisionObject3D = $Head


func _ready() -> void:
	_spawn_position = position
	_spawn_basis = transform.basis
	_stats = CharacterStats.new()
	_stats.set_base(CharacterStats.K_MAX_HEALTH, max_health)
	_stats.set_base(CharacterStats.K_BODY_ARMOR, base_body_armor)
	_stats.set_base(CharacterStats.K_HEAD_ARMOR, base_head_armor)
	for e in element_resist:
		_stats.set_base(CharacterStats.ELEMENT_KEYS.get(int(e), CharacterStats.K_ELEMENT_PHYSICS),
			float(element_resist[e]))
	_health = HealthComponent.new()
	_health.name = "Health"
	_health.stats = _stats
	add_child(_health)
	_health.died.connect(_on_died)
	health = _health.current_health
	var mat := StandardMaterial3D.new()
	mat.albedo_color = body_color
	mat.roughness = 0.65
	_mesh.material_override = mat


## 受伤。护甲 / 暴击 / 元素抗性都在 `HealthComponent.hurt()` 里算完，
## 这里只负责表现：飘血数字、闪白、倒下。返回 true 表示真的吃到了伤害。
func hurt(info: DamageInfo) -> bool:
	if _dead or _health == null or info == null:
		return false
	if not _health.hurt(info):
		return false
	health = _health.current_health
	damaged.emit(info.final_damage, info.crit > 0, info.hit_head)
	var el := _dominant_element(info)
	if el != WeaponDefs.Element.NONE:
		damaged_element.emit(el)
	_flash()
	Sfx.play_impact()
	return true


## 老接口：shoot_test 这类探针还在直接调。这里打包成 DamageInfo 再走同一条结算，
## 所以护甲和元素抗性对老调用一样生效。
func take_damage(amount: float, _point: Vector3, _normal: Vector3, crit: bool, head: bool,
		element: int = WeaponDefs.Element.NONE) -> void:
	var info := DamageInfo.new()
	info.damage_value = amount
	info.crit_rate = 1.0 if crit else 0.0
	info.hit_head = head
	if element != WeaponDefs.Element.NONE:
		info.add_element(element, 1.0)
	hurt(info)


## 飘血数字按元素分色时用：挑打出去最多的那一段。
func _dominant_element(info: DamageInfo) -> int:
	var best := WeaponDefs.Element.NONE
	var best_dmg := 0.0
	for d in info.element_damage:
		var entry := d as Dictionary
		var dmg := float(entry.get("damage", 0.0))
		if dmg > best_dmg:
			best_dmg = dmg
			best = int(entry.get("element", WeaponDefs.Element.NONE))
	return best


func is_dead() -> bool:
	return _dead


## 直接把血补回去（复活 / 调试用），走 HealGain 加成。
func add_health(amount: float) -> float:
	if _health == null:
		return 0.0
	var got := _health.add_health(amount)
	health = _health.current_health
	return got


func get_health_component() -> HealthComponent:
	return _health


## GM / 调试：立刻站回原位满血（不等自动复活）。
func gm_reset() -> void:
	_respawn()


func _flash() -> void:
	var tw := create_tween()
	tw.tween_method(func(v: float) -> void:
		_flash_amount = v
		_apply_tint()
	, 1.0, 0.0, 0.13)


func _apply_tint() -> void:
	var m := _mesh.material_override as StandardMaterial3D
	if m == null:
		return
	m.albedo_color = body_color.lerp(Color(1.0, 1.0, 1.0), _flash_amount)


func _on_died(_info: DamageInfo) -> void:
	health = 0.0
	_die()


func _die() -> void:
	if _dead:
		return
	_dead = true
	killed.emit()
	_body.collision_layer = 0
	_head.collision_layer = 0
	CombatFX.feathers(global_position + Vector3(0.0, 0.7, 0.0), Vector3.UP, feather_color, 14)
	var tw := create_tween()
	tw.tween_property(self, "rotation:z", deg_to_rad(98.0), 0.45).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.parallel().tween_property(self, "position:y", _spawn_position.y - 0.08, 0.45)
	if auto_respawn:
		await get_tree().create_timer(respawn_delay).timeout
		_respawn()
	else:
		await get_tree().create_timer(2.0).timeout
		queue_free()


func _respawn() -> void:
	if not is_instance_valid(self):
		return
	_dead = false
	if _health != null:
		_health.revive(1.0)
		health = _health.current_health
	else:
		health = max_health
	transform.basis = _spawn_basis
	position = _spawn_position
	_body.collision_layer = TARGET_LAYER
	_head.collision_layer = TARGET_LAYER
	_flash_amount = 0.0
	_apply_tint()
