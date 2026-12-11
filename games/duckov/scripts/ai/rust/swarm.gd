class_name Swarm
extends RustUnit
## 蜂群簇（文档 §3 / §11.1）：一簇 = 1 个决策脑 + 8~12 个廉价个体。
##
## 脑就是本节点（CharacterBody3D，贴地移动），个体是独立的 SwarmUnit（挂在脑的
## 父节点下，不跟着脑的变换转），只做三件事：跟随槽位、近身撕咬、死亡。
## 所以预算是"1 个脑在想"，不是"十几只虫在想"。
##
## 状态机：巡逻 → 警戒 → 汇聚 →（扑空）搜索 →（接触）缠斗 →（超时）失去 → 巡逻。
## 全部输入只有一个：NoiseBus 派回来的 POI。没有视野、没有仇恨表（约束 C）。

## 分组名。所有数值都从 `RustDefs.num(GROUP, ...)` 读（基线 + rust.tres 覆盖层）
const GROUP := "swarm"

enum St { PATROL, ALERT, CONVERGE, SEARCH, ENGAGE, LOST }

const STATE_NAME := {
	St.PATROL: "巡逻", St.ALERT: "警戒", St.CONVERGE: "汇聚",
	St.SEARCH: "搜索", St.ENGAGE: "缠斗", St.LOST: "失去",
}

## 0 = 按配表随 8~12 只
@export var cluster_size := 0
## 缠斗时"离玩家多近还算在打"（比个体的撕咬距离宽一点，免得一步跨出去就掉状态）
const ENGAGE_SLACK := 3.0

var state: int = St.PATROL
var _units: Array[SwarmUnit] = []
var _slots: Array[Vector3] = []
## 上次给个体取名时用的前缀。脑被外部改名（测试图会在 add_child 之后叫它 Swarm0）
## 时个体要跟着改，否则列表里会是一串 `@CharacterBody3D@51`。
var _name_prefix := ""
var _goal := Vector3.ZERO
var _brain := 0.0
var _search_left := 0.0
## 一簇 8~12 只个体各自按 bite_interval 结算，会在同一帧叠出 8~12 笔 2.114
## 直伤（实测 12 笔 / 200→174.6）。设计意图是「伤害很小，痛点在钱包不在血条」，
## 所以在簇级合并：一个 bite_interval 窗口内只结算一次直伤，锈蚀仍按个体累加。
var _last_bite_msec := -99999


func _ready() -> void:
	weights = RustDefs.weights_of("swarm")
	# 脑本身不可被击杀：打光个体才算清掉一簇（§3.3）
	max_hp = 99999.0
	super._ready()
	# BUG-248R：影子个体只按权威快照创建，不在客户端随机生成另一份队形/数量。
	if not net_puppet:
		_spawn_units()
	_goal = roam_point()


## 脑不参与命中判定：命中只发生在个体身上（个体自带 layer 8 的 HitBox）
func _build_hit_box() -> void:
	return


## 簇脑没有实体也不掉血，头顶不挂血条（血条在每只个体身上）
func _build_bar() -> void:
	return


func hit_radius() -> float:
	return 0.25


func hit_height() -> float:
	return 0.90


# ---------------------------------------------------------------- 簇的个体

func _spawn_units() -> void:
	var n := cluster_size if cluster_size > 0 \
		else randi_range(RustDefs.int_num(GROUP, "cluster_min", 8),
			RustDefs.int_num(GROUP, "cluster_max", 12))
	_units.clear()
	_slots.clear()
	# 个体挂到脑的父节点下：它们是独立单位，不该被脑的位移/旋转带着走
	var host := get_parent()
	for i in n:
		var u := SwarmUnit.new()
		u.name = "%s_U%d" % [name, i]
		if host != null:
			host.add_child(u)
		else:
			add_child(u)
		var slot := _slot_for(i, n)
		_slots.append(slot)
		u.setup(self, slot)
		# 出生就落在槽位上：别从世界原点一路爬过来
		u.global_position = slot_global(slot)
		u.hp = RustDefs.num(GROUP, "unit_hp")
		u.max_hp = u.hp
		u.bite_damage = RustDefs.num(GROUP, "bite_damage")
		u.bite_interval = RustDefs.num(GROUP, "bite_interval")
		u.bite_rust = RustDefs.num(GROUP, "bite_rust")
		u.contact = RustDefs.num(GROUP, "contact")
		_units.append(u)


## BUG-248R：脑与个体分别落权威位姿，不再在客户端重算随机队形。
func net_apply(pos: Vector3, yaw: float, ratio: float) -> void:
	super.net_apply(pos, yaw, ratio)


## 完整个体快照：姓名/真实贴地位置/朝向/血量。空数组代表已打光，不是漏包。
func net_unit_rows() -> Array:
	var rows: Array = []
	for u in _units:
		if is_instance_valid(u) and u.alive and not u.is_queued_for_deletion():
			rows.append([str(u.name), u.global_position, u.rotation.y,
				u.hp / maxf(u.max_hp, 1.0)])
	return rows


func net_apply_units(rows: Array) -> void:
	if not net_puppet:
		return
	var seen := {}
	for row in rows:
		if not row is Array or row.size() < 4:
			continue
		var nm := str(row[0])
		seen[nm] = true
		var unit: SwarmUnit = null
		for u in _units:
			if is_instance_valid(u) and str(u.name) == nm:
				unit = u
				break
		if unit == null:
			unit = SwarmUnit.new()
			unit.name = nm
			unit.net_puppet = true
			get_parent().add_child(unit)
			unit.setup(self, Vector3.ZERO)
			unit.hp = RustDefs.num(GROUP, "unit_hp")
			unit.max_hp = unit.hp
			unit.global_position = row[1] as Vector3
			_units.append(unit)
		unit.net_apply(row[1] as Vector3, float(row[2]), float(row[3]))
	for i in range(_units.size() - 1, -1, -1):
		var u := _units[i]
		if not is_instance_valid(u) or not seen.has(str(u.name)):
			if is_instance_valid(u):
				u.queue_free()
			_units.remove_at(i)


## 重摆时连同个体一起落位：个体挂在脑的兄弟节点下，不会跟着脑的 transform 走。
func place_at(pos: Vector3) -> void:
	super.place_at(pos)
	for i in _units.size():
		var u := _units[i]
		if not is_instance_valid(u):
			continue
		var slot := _slots[i] if i < _slots.size() else _slot_for(i, _units.size())
		u.global_position = RaidZone.keep_out(slot_global(slot), SwarmUnit.UNIT_RADIUS)


## 槽位布局：内圈 6 只，往外每 6 只一圈、每圈半径 +0.75 m 且整体错开一点角度
## 半径和角度都带一点随机：整整齐齐的圆环看着像贴上去的，散一点才像一群虫。
func _slot_for(i: int, _n: int) -> Vector3:
	var ring := i / 6
	var idx := i % 6
	var r := 1.05 + float(ring) * 0.85 + randf_range(-0.12, 0.12)
	var a := float(idx) / 6.0 * TAU + float(ring) * 0.45 + randf_range(-0.22, 0.22)
	return Vector3(cos(a) * r, 0.0, sin(a) * r)


## 个体问"我的槽位现在在世界哪里"（槽位是脑的局部坐标，随脑一起移动/转向）
func slot_global(slot: Vector3) -> Vector3:
	return to_global(slot)


## 个体跟着脑叫：Swarm0_U0 / Swarm0_U1 …… 列表里一眼看出是哪一簇的
func _rename_units() -> void:
	for i in _units.size():
		if is_instance_valid(_units[i]):
			_units[i].name = "%s_U%d" % [name, i]


func unit_count() -> int:
	return _units.size()


func units() -> Array[SwarmUnit]:
	return _units


## 个体咬中：伤害很小，但附加锈蚀（§3.4）——痛点在钱包不在血条。
## 锈蚀目前只记数（AttributesComponent.add_rust），等经济侧接上就会变成"回去修枪"。
func on_bite(player: Node, dmg: float, rust: float) -> void:
	if not BattleTestRulesScript.player_damage_enabled:
		return
	# 簇级冷却：多只个体同帧咬到时只结算一笔直伤，避免「一簇 = 十几倍伤害」。
	var now := Time.get_ticks_msec()
	var window := RustDefs.num(GROUP, "bite_interval") * 1000.0
	if now - _last_bite_msec >= window:
		_last_bite_msec = now
		# 把真正被咬到的人传下去，不要再到权威替身列表里重选一个。
		_hit_player(dmg, 0.0, player)
	# 锈蚀（钱包痛点）仍按个体累加，保持原设计手感。
	if rust > 0.0 and player != null and is_instance_valid(player) \
			and player.has_method("add_rust"):
		player.call("add_rust", rust)


func on_unit_died(unit: SwarmUnit) -> void:
	var i := _units.find(unit)
	if i >= 0:
		_units.remove_at(i)
		_slots.remove_at(i)
	if _units.is_empty() and alive:
		# 打光一簇：资源区未断供时会被补（§3.3 / §14-9），这里只负责"这一簇没了"
		_die()


## 簇没了，个体也一起清掉：它们现在是脑的兄弟节点，不会再跟着脑一起出树
func _die() -> void:
	for u in _units:
		if is_instance_valid(u):
			u.queue_free()
	_units.clear()
	_slots.clear()
	super._die()


## 同上：被外部直接 queue_free（测试图"重摆"就是这么清场的）也要把个体带走，
## 否则会留一地不会动的虫。
func _exit_tree() -> void:
	for u in _units:
		if is_instance_valid(u):
			u.queue_free()
	_units.clear()
	_slots.clear()


# ---------------------------------------------------------------- 决策脑（2 Hz）

func _physics_process(delta: float) -> void:
	if not alive:
		return
	# §11.3 LOD：远处的簇不跑脑也不跑移动，个体在 SwarmUnit 里跟着一起停
	if _tick_lod(delta):
		return
	if _name_prefix != name:
		_name_prefix = name
		_rename_units()
	_brain -= delta
	if _brain <= 0.0:
		_brain = 1.0 / maxf(RustDefs.num(GROUP, "brain_hz", 2.0), 0.05)
		_think()
	_act(delta)


func _think() -> void:
	_sense()
	var sc := poi_score()
	if has_poi() and sc >= RustDefs.num(GROUP, "converge_score"):
		_goal = poi_position()
		state = St.CONVERGE
		return
	if has_poi() and sc >= RustDefs.num(GROUP, "alert_score"):
		if state != St.CONVERGE and state != St.ENGAGE:
			_goal = poi_position()
			state = St.ALERT
		return
	# 没有够格的 POI：扑空了
	match state:
		St.CONVERGE, St.ENGAGE:
			# 抵达但没人（或 POI 过期）：在更大范围里乱找，置信度越低找得越远（§2.3）
			state = St.SEARCH
			_search_left = RustDefs.num(GROUP, "search_time")
		St.SEARCH:
			_search_left -= 1.0 / maxf(RustDefs.num(GROUP, "brain_hz", 2.0), 0.05)
			if _search_left <= 0.0:
				state = St.LOST
				_goal = roam_point()
		St.ALERT, St.LOST:
			state = St.PATROL
		_:
			if flat_dist(_goal) < 2.5:
				_goal = roam_point()


func _act(delta: float) -> void:
	# 目标点落进安全区：这簇不再往边界上挤，换回自己的分区游走。
	if RaidZone.in_safe(_goal):
		state = St.PATROL
		_goal = roam_point()
	var p := _player()
	if p != null and (state == St.CONVERGE or state == St.ENGAGE):
		if flat_dist(p.global_position) <= RustDefs.num(GROUP, "contact") + ENGAGE_SLACK:
			state = St.ENGAGE
			_goal = p.global_position
	_move_to(_goal, _state_speed(), delta)
	if is_stuck():
		clear_stuck()
		if state == St.PATROL or state == St.LOST:
			_goal = roam_point()
		else:
			# 撞墙就绕一下：往侧面偏一个点再试
			var side := Vector3(-_flat_dir(_goal).z, 0.0, _flat_dir(_goal).x) * 6.0
			_goal = global_position + side


func _state_speed() -> float:
	match state:
		St.ALERT, St.SEARCH:
			return RustDefs.num(GROUP, "speed_alert")
		St.CONVERGE, St.ENGAGE:
			return RustDefs.num(GROUP, "speed_converge")
		_:
			return RustDefs.num(GROUP, "speed_patrol")


func state_name() -> String:
	return str(STATE_NAME.get(state, "巡逻"))


func debug_line() -> String:
	return "蜂群 簇%d只 %s poi=%.1f" % [unit_count(), state_name(), poi_score()]
