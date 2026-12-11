extends Node3D
## 敌人分区归属烟雾测试（v4 §3 · `docs/01_策划设计/锈潮_三分区与敌人分区归属_设计文档_v4.md`）。
##
## v4 把外围作废之后，敌人只认三层（资源区 / 能源区 / 主城），三层之外是野外 WILD。
## 要回答的四件事：
##   刷新   所有敌人都刷在三层里，出生落点就在自己那一层（没有一只落在野外）
##   无仇恨 没仇恨时没人越界 —— 巡逻再久也待在自己那一圈里
##   拉出去 被仇恨（POI）拉着可以出界，出界不等于放弃（继续追）
##   回巢   仇恨断了走 RETURN 回自己那一圈，不在野外就地巡逻
##
## ①② 跑**真实主场景**（真 RustField / 真刷新器）；③④ 自己摆一只屠夫，
## 用 NoiseBus 发爆炸声当仇恨，避免把 20 分钟的追击跑进 CI。
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         res://games/duckov/tools/s9_zone_home_smoke.tscn

const MAIN_SCENE := "res://games/duckov/scenes/main.tscn"
const BUTCHER_SCENE := "res://games/duckov/scenes/rust_butcher.tscn"
## 敌人只在这三层里刷新（v4：外围作废，三层之外 = 野外 WILD）
const ZONE_IDS := ["resource", "energy", "city"]
## 玩家停靠点：资源区里、离 ③④ 那只屠夫 80 m（LOD 160 m 以内）。
## 必须留在这个距离内 —— `rust_unit._tick_lod()` 离玩家 160 m 外就休眠，
## 睡着的单位不动，③④ 就永远测不出来。站着不动的玩家不发声（player.gd 只在
## 走 / 跑时 emit），所以不会给场上的单位平白送一个 POI。
## 另外别把点挑在房子 / 路障边上：屠夫没有寻路、只会直线走，撞上静态体就卡死。
const PLAYER_PARK := Vector2(900.0, -790.0)
## 拉怪用的野外点 (980, -846)：在资源区椭圆正南，归一化距离 **1.10 > 1**（野外），
## 但离圆心只有 446 m < 资源区半长轴 702.09 —— 过得了 `zone_bound` 的分区过滤。
## 两点缺一不可：光在野外会被过滤掉（测不到"被拉出去"），光在圈内又拉不出去。
## 这条正南射线（1.10 → 0.90 一段）是拿 `intersect_shape` 扫过的开阔地；西南那一片
## 商铺 + 路障会把回巢的屠夫卡在墙角，那样测的是地图、不是回巢逻辑。
const LURE := Vector2(980.0, -846.0)
## 无仇恨观察时长（秒）
const CALM_SEC := 6.0

var _asserts := 0
var _fails := 0
var _main: Node = null
var _player: Player = null
var _butcher: Butcher = null


func _ready() -> void:
	_main = (load(MAIN_SCENE) as PackedScene).instantiate()
	add_child(_main)
	await _sec(3.0)
	_player = get_tree().get_first_node_in_group("player") as Player
	if _player == null:
		print("[s9-zone-home-smoke] 主场景没跑起来，测不了")
		get_tree().quit(1)
		return
	GmPanel.teleport_to(_player, PLAYER_PARK)
	await _sec(0.6)
	await _phase_spawn()
	await _phase_calm()
	await _phase_lure()
	await _phase_return()
	print("[s9-zone-home-smoke] 断言=%d 失败=%d" % [_asserts, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


# ---------------------------------------------------------------- ① 刷新只在三层

func _phase_spawn() -> void:
	print("[s9-zone-home-smoke] --- ① 刷新归属：敌人只刷在三层里 ---")
	var us := _enemies()
	_check("场上有锈潮敌人（蜂群 / 啃食者 / 屠夫 / 锈行者）", us.size() > 0,
		"%d 个" % us.size())
	var bad_id := 0
	var bad_place := 0
	var wild := 0
	var safe_bad := 0
	var by_zone := {}
	for u in us:
		by_zone[u.zone_id] = int(by_zone.get(u.zone_id, 0)) + 1
		if not ZONE_IDS.has(u.zone_id):
			bad_id += 1
		var zid := str(ZoneMap.zone_at(u.global_position).get("id", ""))
		if zid != u.zone_id:
			bad_place += 1
		if zid == "":
			wild += 1
		if RaidZone.safe_owner_at(u.global_position) != "":
			safe_bad += 1
	_check("每个敌人都绑着三层里的一个分区（没有野外的、也没有空 id）",
		bad_id == 0, "越界 id %d 个 ｜ %s" % [bad_id, _fmt(by_zone)])
	_check("出生落点就在自己那一层里（zone_at(pos).id == zone_id）",
		bad_place == 0, "落错层 %d 个" % bad_place)
	_check("没有一个敌人出生在野外（v4 §3：三层之外不刷怪）", wild == 0,
		"野外 %d 个" % wild)
	_check("没有一个敌人出生在安全区里（S-37 硬禁区）", safe_bad == 0,
		"安全区 %d 个" % safe_bad)
	_check("三层里至少资源区有敌人（最外层是主力场）",
		int(by_zone.get("resource", 0)) > 0, _fmt(by_zone))
	var wreck_total := 0
	var wreck_safe := 0
	for n in _descendants(_main):
		if not (n is RustWreck):
			continue
		wreck_total += 1
		if RaidZone.safe_owner_at((n as Node3D).global_position) != "":
			wreck_safe += 1
	_check("开局残骸不在安全区里（啃食者不会为拆货越界）",
		wreck_total > 0 and wreck_safe == 0,
		"残骸 %d 个 ｜ 区内 %d 个" % [wreck_total, wreck_safe])


# ---------------------------------------------------------------- ② 无仇恨不越界

func _phase_calm() -> void:
	print("[s9-zone-home-smoke] --- ② 无仇恨：巡逻 %.0f s 没人越界 ---" % CALM_SEC)
	var before := _enemies().size()
	await _sec(CALM_SEC)
	var us := _enemies()
	var out := 0
	var wild := 0
	var safe_bad := 0
	var worst := {}
	for u in us:
		var zid := str(ZoneMap.zone_at(u.global_position).get("id", ""))
		if zid != u.zone_id:
			out += 1
			worst[zid] = int(worst.get(zid, 0)) + 1
		if zid == "":
			wild += 1
		if RaidZone.safe_owner_at(u.global_position) != "":
			safe_bad += 1
	_check("没仇恨时全部还在自己那一层（%d 个）" % us.size(), out == 0,
		"越界 %d 个 ｜ %s" % [out, _fmt(worst)])
	_check("没人逛到野外（敌人不会自己跑到家门口）", wild == 0, "野外 %d 个" % wild)
	_check("无仇恨阶段没人进入安全区", safe_bad == 0, "安全区 %d 个" % safe_bad)
	_check("这段时间里没被清场（观察对象还在）", us.size() >= before,
		"%d → %d" % [before, us.size()])


# ---------------------------------------------------------------- ③ 仇恨能拉出资源区

func _phase_lure() -> void:
	print("[s9-zone-home-smoke] --- ③ 被仇恨拉着可以出界（出界 ≠ 放弃） ---")
	NoiseBus.clear()
	_butcher = _spawn_butcher(_on_ray(0.98))
	await _sec(0.5)
	_check("新屠夫绑在资源区、出生就落在资源区里",
		_butcher.zone_id == "resource" and not _butcher.out_of_zone()
		and str(ZoneMap.zone_at(_butcher.global_position).get("id", "")) == "resource",
		"zone=%s 归一化距离=%.3f" % [_butcher.zone_id, _norm(_butcher.global_position)])
	var out := false
	for _i in 60:
		NoiseBus.emit("explosion", Vector3(LURE.x, 0.0, LURE.y), "s9_home_lure")
		await _sec(0.5)
		if _butcher.out_of_zone():
			out = true
			break
	_check("爆炸声把它拉出了资源区（野外点离圆心 446 m，过得了分区过滤）",
		out, "状态=%s 归一化距离=%.3f" % [_butcher.state_name(),
			_norm(_butcher.global_position)])
	_check("出界之后仍在追击，不是掉头放弃（v4 §3-1）",
		_butcher.state == Butcher.St.CHASE, _butcher.state_name())


# ---------------------------------------------------------------- ④ 仇恨断了回巢

func _phase_return() -> void:
	print("[s9-zone-home-smoke] --- ④ 仇恨断了：走 RETURN 回自己那一圈 ---")
	if _butcher == null or not is_instance_valid(_butcher):
		_check("④ 的前置单位还在", false, "屠夫没了")
		return
	# 回巢路程按米算要跑 60 多米，CI 里等不起；先把它摆到"刚出界一点"的位置，
	# 测的是"会不会往回走"，不是"走多快"（速度另有手感校准）。
	_butcher.place_at(_on_ray(1.06))
	var saw_return := false
	var back := false
	for _i in 200:
		NoiseBus.clear()   # 场上产线 / 炮塔的动静别再把它勾回去
		await _sec(0.5)
		if _butcher.state == Butcher.St.RETURN:
			saw_return = true
		if not _butcher.out_of_zone():
			back = true
			break
	_check("仇恨断了会走 RETURN 回巢（不在野外就地巡逻，v4 §3-2）", saw_return,
		"最终状态=%s" % _butcher.state_name())
	_check("回到资源区里（脚下这一层又是自己的分区了）",
		back and str(ZoneMap.zone_at(_butcher.global_position).get("id", "")) == "resource",
		"归一化距离=%.3f" % _norm(_butcher.global_position))
	_butcher.queue_free()


# ---------------------------------------------------------------- 小工具

## 场上的"敌人"（蜂群 / 啃食者 / 屠夫 / 锈行者）。产线、输电塔、炮塔不算 ——
## 它们也带 zone_id，但不是敌人，也从不移动。
func _enemies() -> Array[RustUnit]:
	var out: Array[RustUnit] = []
	for n in _descendants(_main):
		if not (n is Swarm or n is Gnawer or n is Husk or n is Butcher):
			continue
		var u := n as RustUnit
		if u != null and u.alive:
			out.append(u)
	return out


func _descendants(n: Node) -> Array[Node]:
	var out: Array[Node] = []
	if n == null:
		return out
	for c in n.get_children():
		out.append(c)
		out.append_array(_descendants(c))
	return out


## 资源区椭圆上、朝着 LURE 那个方向、归一化半径 t 处的一点（t=1 正在边界上）
func _on_ray(t: float) -> Vector3:
	var c := ZoneMap.center_of("resource")
	var a := ZoneMap.axes_of("resource")
	var ang := atan2((LURE.y - c.z) / maxf(a.y, 0.001), (LURE.x - c.x) / maxf(a.x, 0.001))
	var p := ZoneMap.sample_at("resource", ang, t)
	p.y = _ground_y(p.x, p.z)
	return p


## 对资源区椭圆的归一化距离（<= 1 在椭圆内）
func _norm(pos: Vector3) -> float:
	return ZoneMap.norm_dist(ZoneMap.zone_of("resource"), pos)


## 脚下地面高度；没打到地就悬在 5 m（掉下去也不影响分区判定，判定只认 XZ）
func _ground_y(x: float, z: float) -> float:
	var sp := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(Vector3(x, 260.0, z), Vector3(x, -80.0, z))
	var hit := sp.intersect_ray(q)
	if hit.is_empty():
		return 5.0
	return (hit.get("position", Vector3.ZERO) as Vector3).y + 0.05


func _spawn_butcher(pos: Vector3) -> Butcher:
	var b := (load(BUTCHER_SCENE) as PackedScene).instantiate() as Butcher
	# zone_id 要在 add_child 之前写：`_ready()` 里就按它取分区（wander_point 会查表）
	b.zone_id = "resource"
	add_child(b)
	b.place_at(pos)
	return b


func _fmt(d: Dictionary) -> String:
	var s := ""
	for k in d:
		s += "%s×%d " % [k, int(d[k])]
	return s


func _check(title: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	print("  %-56s %s  %s" % [title, "OK" if ok else "BAD", detail])


func _sec(t: float) -> void:
	var end := Time.get_ticks_msec() + int(t * 1000.0)
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame
