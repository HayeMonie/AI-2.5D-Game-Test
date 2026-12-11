extends Node3D
## F-33 玩家分部位受击回归：命中盒结构、射线区域映射、部位倍率、头盔护甲路由、移动与倒地姿态跟随。
## 纯 headless，不依赖大地图；进默认 CI。
##
## 运行：godot --headless --path <proj> res://games/duckov/tools/f33_player_hitbox_test.tscn

const PLAYER_SCENE := preload("res://games/duckov/scenes/player.tscn")
## 放到远离安全区圆心的地方，避免 RaidZone 把伤害判成区内免疫。
const SPAWN := Vector3(5000.0, 0.0, 5000.0)

var _checks := 0
var _fails := 0
var _p: Player = null


func _ready() -> void:
	_p = PLAYER_SCENE.instantiate() as Player
	add_child(_p)
	_p.global_position = SPAWN
	# 让引擎把五块 StaticBody3D 注册进物理空间，射线才查得到。
	_p.set_physics_process(false)
	await get_tree().physics_frame
	_structure()
	_ray_parts()
	_part_multiplier()
	_player_armor_routing()
	await _follow_move()
	await _follow_downed_pose()
	print("[f33] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _check(name: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[f33] %s %s %s" % ["PASS" if ok else "FAIL", name, detail])


## ---------------------------------------------------------------- 结构

func _structure() -> void:
	_check("胶囊退出命中层、保留移动层",
		(_p.collision_layer & 8) == 0 and (_p.collision_layer & 2) != 0,
		"layer=%d" % _p.collision_layer)
	var root := _p.get_node_or_null("HitBoxRoot") as Node3D
	_check("命中盒挂点存在", root != null)
	if root == null:
		return
	var want := {
		"HitBox_Head": "head", "HitBox_Chest": "chest",
		"HitBox_Abdomen": "abdomen", "HitBox_Wing_L": "wing",
		"HitBox_Wing_R": "wing",
	}
	var ok := root.get_child_count() == want.size()
	for id in want:
		var b := root.get_node_or_null(id) as StaticBody3D
		if b == null or b.collision_layer != 8 or b.collision_mask != 0 \
				or String(b.get_meta(&"part", "")) != want[id]:
			ok = false
	_check("五部位盒 layer8 + meta 正确", ok,
		"count=%d" % root.get_child_count())
	_check("hit_box_rids 返回 5 个 RID", _p.hit_box_rids().size() == 5,
		"size=%d" % _p.hit_box_rids().size())


## ---------------------------------------------------------------- 射线区域

func _cast(from: Vector3, to: Vector3) -> int:
	var space := _p.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(from, to, 8)
	q.collide_with_bodies = true
	q.collide_with_areas = true
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return -1
	return DamageInfo.part_of(hit["collider"] as Node)


func _ray_parts() -> void:
	var p: Vector3 = SPAWN
	var rays := [
		[Vector3(-3.0, 1.25, 0.0), Vector3(3.0, 1.25, 0.0), DamageInfo.HitPart.HEAD],
		[Vector3(0.0, 0.77, -3.0), Vector3(0.0, 0.77, 3.0), DamageInfo.HitPart.CHEST],
		[Vector3(-3.0, 0.30, 0.0), Vector3(3.0, 0.30, 0.0), DamageInfo.HitPart.ABDOMEN],
		[Vector3(-3.0, 0.77, 0.0), Vector3(3.0, 0.77, 0.0), DamageInfo.HitPart.WING],
		[Vector3(3.0, 0.77, 0.0), Vector3(-3.0, 0.77, 0.0), DamageInfo.HitPart.WING],
	]
	var rows: Array = []
	var ok := true
	for r in rays:
		var got := _cast(p + (r[0] as Vector3), p + (r[1] as Vector3))
		if got != int(r[2]):
			ok = false
		rows.append("%d->%d" % [int(r[2]), got])
	_check("四方向射线读到正确部位", ok, " ".join(rows))


## ---------------------------------------------------------------- 伤害结算

## 用裸 HealthComponent 验 PART_MULT：基础 10，无甲无暴击。
func _part_multiplier() -> void:
	var h := HealthComponent.new()
	h.base_max_health = 100000.0
	get_tree().root.add_child(h)
	var cases := [
		[DamageInfo.HitPart.BODY, 10.0],
		[DamageInfo.HitPart.HEAD, 24.0],
		[DamageInfo.HitPart.CHEST, 12.5],
		[DamageInfo.HitPart.ABDOMEN, 10.0],
		[DamageInfo.HitPart.WING, 6.0],
	]
	var rows: Array = []
	var ok := true
	for c in cases:
		h.current_health = 100000.0
		h.is_dead = false
		var info := DamageInfo.new()
		info.damage_value = 10.0
		info.hit_part = int(c[0])
		h.hurt(info)
		if not is_equal_approx(info.final_damage, float(c[1])):
			ok = false
		rows.append("%d:%.1f/%.1f" % [int(c[0]), info.final_damage, float(c[1])])
	_check("部位倍率 1.0/2.4/1.25/1.0/0.6", ok, " ".join(rows))
	h.queue_free()


## 真实玩家 HealthComponent：打头切头盔护甲，打胸/躯干走身体护甲。
func _player_armor_routing() -> void:
	var h := _p.get_attributes().health
	var stats := _p.get_attributes().stats
	if h == null or stats == null:
		_check("玩家属性组件可用", false)
		return
	stats.set_base(CharacterStats.K_BODY_ARMOR, 2.0)
	stats.set_base(CharacterStats.K_HEAD_ARMOR, 10.0)
	var base := _boxed_damage(h, 100.0, DamageInfo.HitPart.BODY)
	var head := _boxed_damage(h, 100.0, DamageInfo.HitPart.HEAD)
	var chest := _boxed_damage(h, 100.0, DamageInfo.HitPart.CHEST)
	# 躯干 100 × 2/(2+2) = 50；头 100×2.4 × 2/(10+2) = 40；
	# 胸 100×1.25 × 2/(2+2) = 62.5。头若错用身体护甲会是 120。
	var ok := is_equal_approx(base, 50.0) and is_equal_approx(head, 40.0) \
		and is_equal_approx(chest, 62.5)
	_check("玩家打头走头盔、胸走身体护甲", ok,
		"躯干=%.2f 头=%.2f 胸=%.2f" % [base, head, chest])
	# 头盔和身体护甲持平时，头部倍率必须让打头明显更疼。
	stats.set_base(CharacterStats.K_HEAD_ARMOR, 2.0)
	var head_eq := _boxed_damage(h, 100.0, DamageInfo.HitPart.HEAD)
	var chest_eq := _boxed_damage(h, 100.0, DamageInfo.HitPart.CHEST)
	_check("同护甲时打头高于打胸", is_equal_approx(head_eq, 120.0)
		and is_equal_approx(chest_eq, 62.5) and head_eq > chest_eq,
		"头=%.2f 胸=%.2f" % [head_eq, chest_eq])


func _boxed_damage(h: HealthComponent, value: float, part: int) -> float:
	h.current_health = 100000.0
	h.is_dead = false
	var info := DamageInfo.new()
	info.damage_value = value
	info.hit_part = part
	h.hurt(info)
	return info.final_damage


## ---------------------------------------------------------------- 跟随

func _follow_move() -> void:
	var p0: Vector3 = SPAWN
	_p.global_position = p0 + Vector3(6.0, 0.0, 0.0)
	await get_tree().physics_frame
	var moved: Vector3 = _p.global_position
	var got_new := _cast(moved + Vector3(-3.0, 1.25, 0.0),
		moved + Vector3(3.0, 1.25, 0.0))
	var got_old := _cast(p0 + Vector3(-3.0, 1.25, 0.0),
		p0 + Vector3(3.0, 1.25, 0.0))
	_check("移动后部位盒跟随、旧位置不留盒",
		got_new == DamageInfo.HitPart.HEAD and got_old == -1,
		"new=%d old=%d" % [got_new, got_old])
	_p.global_position = p0
	await get_tree().physics_frame


func _follow_downed_pose() -> void:
	var head := _p.get_node_or_null(
		"HitBoxRoot/HitBox_Head") as StaticBody3D
	if head == null:
		_check("倒地姿态命中盒跟随", false)
		return
	var before: Vector3 = head.global_position
	_p._set_downed_pose(true)
	await get_tree().physics_frame
	var after: Vector3 = head.global_position
	_check("倒地姿态命中盒跟随模型", before.distance_to(after) > 0.2,
		"Δ=%.3f" % before.distance_to(after))
	_p._set_downed_pose(false)
	await get_tree().physics_frame
