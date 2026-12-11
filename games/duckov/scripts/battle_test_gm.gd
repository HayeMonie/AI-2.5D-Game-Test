class_name BattleTestGm
extends CanvasLayer
## 战斗测试场专用 GM（F-23）。主 GM 面板里所有战斗相关的功能都在这儿：
## 生成 / 清场 / 攻击伤害，玩家生存（无敌 / 无限弹药 / 无限耐力 / 无视负重 /
## 关闭饥渴 / buff 注入 / 自杀与搜尸 / 死亡掉落口径），武器操作（换弹 / 补弹 /
## 修装备 / 换枪位 / 切弹种），敌人 AI（难度 / 扔雷 / 光照 / 统计），噪音，
## 以及场景辅助（时间缩放 / 传送 / 靶子 / 战利品掉落）。
## 面板本身不持有游戏状态：开关都是"改目标组件上的字段 / 调公开接口"，
## 关掉面板后依然生效。开关按钮开启时整颗变绿，与主 GM 面板同一套配色。

const RULES := preload("res://games/duckov/scripts/battle_test_rules.gd")
const TARGET_SCENE := preload("res://games/duckov/scenes/target.tscn")
const AiWorldScript := preload("res://games/duckov/scripts/ai/ai_world.gd")

## 刷战利品时从这个池子里随机取（和主 GM 面板同一份）
const LOOT_POOL := ["ammo_ar_1", "ammo_smg_1", "ammo_sht_1", "med_bandage",
	"med_medkit", "food_apple", "drink_water", "mat_scrap", "mat_electric",
	"mat_cloth", "cash"]
## 时间缩放档位（下拉框 id = 百分比）
const TIME_STEPS := [10, 25, 50, 100, 200, 400]
## 敌人难度档（顺序同 AiWorld 的 easy / normal / hard）
const AI_DIFFICULTY := ["easy", "normal", "hard"]
## 噪音行为表（顺序同 RustDefs.NOISE；蜂群 / 锈行者都吃这套 POI）
const NOISE_BEHAVIORS: Array[String] = ["crouch", "walk", "run", "vehicle_idle",
	"vehicle_move", "pistol", "rifle", "rifle_silenced", "explosion", "dismantle",
	"turret_fire"]
const NOISE_NAME := {"crouch": "蹲行", "walk": "走路", "run": "奔跑",
	"vehicle_idle": "车辆怠速", "vehicle_move": "车辆行驶", "pistol": "手枪",
	"rifle": "步枪", "rifle_silenced": "微声步枪", "explosion": "爆炸",
	"dismantle": "拆设备", "turret_fire": "炮塔开火"}

## 开关按钮开启时的配色：底色 + 边框 + 文字一起变绿（同主 GM 面板）
const TOGGLE_ON_FONT := Color(0.45, 1.0, 0.55)
const TOGGLE_ON_BG := Color(0.09, 0.30, 0.16)
const TOGGLE_ON_BORDER := Color(0.32, 0.85, 0.42)
const TOGGLE_STYLE_KEYS := ["normal", "hover", "pressed", "focus"]
const TOGGLE_FONT_KEYS := ["font_color", "font_hover_color", "font_pressed_color",
	"font_focus_color"]
const TOGGLE_ON_META := &"gm_on"

var _player: Player = null
var _arena: Node3D = null
var _built := false
var _root: Control = null
var _status: Label = null
var _notice: Label = null
var _kind_opt: OptionButton = null
var _count: SpinBox = null
var _kind_ids: Array[String] = []
var _noise_opt: OptionButton = null
var _time_opt: OptionButton = null
var _toggle_btns: Array[Dictionary] = []

var _inf_stamina := false
var _no_weight := false
var _no_survival := false
var _status_clock := 0.0
var _clock := 0.0


func setup(player: Player, arena: BattleTestArena) -> void:
	_player = player
	_arena = arena
	if not _built:
		_build_ui()
	visible = true


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo and k.keycode == KEY_QUOTELEFT:
			_toggle_panel()
			get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	if _inf_stamina and _player != null:
		var attrs := _player.get_attributes()
		if attrs != null:
			attrs.stamina.refill()
	_clock += delta
	_status_clock += delta
	if _status_clock < 0.2:
		return
	_status_clock = 0.0
	_refresh_status()


func _toggle_panel() -> void:
	visible = not visible
	_notice.text = "GM 面板已打开" if visible else "GM 面板已关闭"


func _build_ui() -> void:
	_built = true
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)
	DuckovSkin.apply(_root)

	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_RIGHT_WIDE)
	panel.offset_left = -360.0
	panel.offset_top = 16.0
	panel.offset_right = -16.0
	panel.offset_bottom = -16.0
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.custom_minimum_size = Vector2(360.0, 0.0)
	_root.add_child(panel)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	panel.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.mouse_filter = Control.MOUSE_FILTER_PASS
	scroll.add_child(box)

	_label(box, "战斗测试 GM", 20)
	_label(box, "` 开关面板", 14)
	_status = _label(box, "", 15)
	_notice = _label(box, "", 15)

	# ---- 生成
	var gen := _section(box, "生成")
	_kind_opt = OptionButton.new()
	_kind_ids.append("all")
	_kind_opt.add_item("全类型阵型", 0)
	for entry in _arena.kinds():
		var id := str(entry["id"])
		_kind_ids.append(id)
		_kind_opt.add_item(str(entry["label"]), _kind_ids.size() - 1)
	_kind_opt.select(0)
	gen.add_child(_kind_opt)
	_count = SpinBox.new()
	_count.min_value = 1.0
	_count.max_value = 20.0
	_count.step = 1.0
	_count.value = 1.0
	_count.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gen.add_child(_count)
	gen.add_child(_row([
		_button("生成", func() -> void: _spawn_selected()),
		_button("清空当前", func() -> void:
			_say("清掉 %d 个" % _arena.clear(_selected_kind()))),
	]))
	gen.add_child(_row([
		_button("清空全部", func() -> void: _say("清掉 %d 个" % _arena.clear("all"))),
		_button("重置默认阵型", func() -> void: _reset_default_layout()),
	]))

	# ---- 攻击
	var aggr := _section(box, "攻击")
	aggr.add_child(_toggle_button("攻击伤害", func() -> bool: return RULES.player_damage_enabled,
		func(on: bool) -> void: _set_aggression(on)))

	# ---- 玩家（生存 / buff / 死亡口径）
	var aux := _section(box, "玩家")
	aux.add_child(_row([
		_toggle_button("无敌", func() -> bool: return _invincible_on(),
			func(on: bool) -> void: _set_invincible(on)),
		_toggle_button("无限弹药", func() -> bool: return _infinite_ammo_on(),
			func(on: bool) -> void: _set_infinite_ammo(on)),
	]))
	aux.add_child(_row([
		_toggle_button("无限耐力", func() -> bool: return _inf_stamina,
			func(on: bool) -> void: _set_inf_stamina(on)),
		_toggle_button("无视负重", func() -> bool: return _no_weight,
			func(on: bool) -> void: _set_no_weight(on)),
		_toggle_button("关闭饥渴", func() -> bool: return _no_survival,
			func(on: bool) -> void: _set_no_survival(on)),
	]))
	aux.add_child(_row([
		_button("回满（血/耐力/饥渴）", func() -> void: _full_heal()),
		_button("补满弹药", func() -> void: _fill_all_ammo()),
	]))
	aux.add_child(_row([
		_button("复活", func() -> void:
			_attr().revive()
			_say("已复活")),
		_button("扣血 20", func() -> void:
			_attr().hit(20.0)
			_say("扣了 20 血")),
		_button("加血 20", func() -> void:
			_attr().heal(20.0)
			_say("加了 20 血")),
	]))
	aux.add_child(_row([
		_button("自杀", func() -> void:
			_player.debug_suicide()
			_say("已倒下")),
		_button("搜回最近尸体", func() -> void: _loot_nearby_corpse()),
		_button("清所有 buff", func() -> void:
			_attr().buffs.clear()
			_say("buff 已清空")),
	]))
	aux.add_child(_row([
		_button("流血", func() -> void: _add_buff(BuffData.bleeding())),
		_button("伤口", func() -> void: _add_buff(BuffData.wound())),
		_button("骨裂", func() -> void: _add_buff(BuffData.bone_crack())),
	]))
	aux.add_child(_row([
		_button("饥饿", func() -> void: _add_buff(BuffData.starve())),
		_button("口渴", func() -> void: _add_buff(BuffData.thirsty())),
		_button("超重", func() -> void: _add_buff(BuffData.weight_super_heavy())),
	]))
	# 死亡口径：默认关 = 装备留身上复活（测试场默认）；开着 = 主游戏同款
	# 落尸体 + 剥装备，方便单独测 S5 的尸体流程。
	aux.add_child(_toggle_button("死亡掉落（落尸体并清装备）",
		func() -> bool: return not _player.keep_equipment_on_death,
		func(on: bool) -> void:
			_player.keep_equipment_on_death = not on
			_say("死亡掉落 %s" % ("开：死后落尸体、装备留在尸体上" if on
				else "关：死后装备保持原样复活"))))

	# ---- 武器
	var cb := _section(box, "武器")
	cb.add_child(_row([
		_button("立即换弹", func() -> void:
			_weapon().start_reload()
			_say("换弹中")),
		_button("补满当前弹种", func() -> void: _fill_current_ammo()),
		_button("修好所有装备", func() -> void: _repair_all()),
	]))
	cb.add_child(_row([
		_button("换主武器", func() -> void:
			_weapon().select(0)
			_say("已切主武器")),
		_button("换副武器", func() -> void:
			_weapon().select(1)
			_say("已切副武器")),
		_button("换近战", func() -> void:
			_weapon().select(2)
			_say("已切近战")),
	]))
	cb.add_child(_button("切下一弹种", func() -> void:
		_weapon().cycle_ammo(1)
		_say("已切下一弹种")))

	# ---- 敌人 / AI
	var aib := _section(box, "敌人 / AI")
	aib.add_child(_row([
		_button("难度 易/中/难", func() -> void: _cycle_difficulty()),
		_button("最近敌人扔雷", func() -> void: _throw_grenade()),
	]))
	aib.add_child(_row([
		_button("强制夜晚", func() -> void: _force_light(0.15)),
		_button("恢复昼夜", func() -> void: _force_light(-1.0)),
		_button("打印 AI 统计", func() -> void: _ai_stats()),
	]))

	# ---- 噪音
	var nbb := _section(box, "噪音")
	_noise_opt = OptionButton.new()
	for ni in NOISE_BEHAVIORS.size():
		var bn := NOISE_BEHAVIORS[ni] as String
		_noise_opt.add_item("%s（%.0f m）" % [
			NOISE_NAME.get(bn, bn) as String,
			float((RustDefs.NOISE.get(bn, {}) as Dictionary).get("radius", 0.0))], ni)
	nbb.add_child(_noise_opt)
	nbb.add_child(_row([
		_button("在脚下发声", func() -> void: _noise_emit()),
		_button("清空 POI", func() -> void: _noise_clear()),
	]))

	# ---- 场景
	var wb := _section(box, "场景")
	_time_opt = OptionButton.new()
	for s in TIME_STEPS:
		_time_opt.add_item("时间 %.2fx" % (float(s) / 100.0), s)
	_time_opt.select(TIME_STEPS.find(100))
	_time_opt.item_selected.connect(func(_i: int) -> void:
		_apply_time_scale())
	wb.add_child(_time_opt)
	wb.add_child(_row([
		_button("传送到准星", func() -> void: _teleport_aim()),
		_button("回出生点", func() -> void:
			BattleTestGm.teleport_to(_player, Vector2(_player.get_spawn().x, _player.get_spawn().z))
			_say("已回出生点")),
	]))
	wb.add_child(_row([
		_button("刷一个靶子", func() -> void: _spawn_target()),
		_button("靶子全复活", func() -> void: _reset_targets()),
		_button("靶子全秒杀", func() -> void: _kill_targets()),
	]))
	wb.add_child(_row([
		_button("刷一坨战利品", func() -> void: _spawn_loot()),
		_button("清掉地上掉落", func() -> void: _clear_drops()),
	]))

	_paint_toggles()
	_paint_options()
	_refresh_status()


func _selected_kind() -> String:
	if _kind_opt == null or _kind_ids.is_empty():
		return "all"
	var i := _kind_opt.selected
	if i < 0 or i >= _kind_ids.size():
		return "all"
	return _kind_ids[i]


func _spawn_selected() -> void:
	if _arena == null:
		return
	var kind := _selected_kind()
	var count := int(_count.value)
	var n: int = _arena.spawn(kind, count)
	_say("生成 %s x%d（实际 %d）" % [kind, count, n])


func _reset_default_layout() -> void:
	if _arena == null:
		return
	_arena.clear("all")
	_arena.spawn("all", 1)
	_say("已重置默认阵型")


func _set_aggression(on: bool) -> void:
	RULES.set_player_damage_enabled(on)
	_say("攻击伤害 %s" % ("开" if on else "关"))


func _set_invincible(on: bool) -> void:
	var attrs := _attr()
	if attrs == null:
		return
	attrs.health.invincible = on
	_say("无敌 %s" % ("开" if on else "关"))


func _set_infinite_ammo(on: bool) -> void:
	var weapon := _weapon()
	if weapon == null:
		return
	weapon.infinite_ammo = on
	_say("无限弹药 %s" % ("开" if on else "关"))


func _set_inf_stamina(on: bool) -> void:
	_inf_stamina = on
	_say("无限耐力 %s" % ("开" if on else "关"))


func _set_no_weight(on: bool) -> void:
	_no_weight = on
	var attrs := _attr()
	if attrs == null:
		return
	attrs.weight_effects_enabled = not on
	attrs.set_load(_inv().total_weight())
	_say("无视负重 %s" % ("开" if on else "关"))


func _set_no_survival(on: bool) -> void:
	_no_survival = on
	var attrs := _attr()
	if attrs == null:
		return
	attrs.survival_enabled = not on
	_say("饥渴 %s" % ("关" if on else "开"))


func _full_heal() -> void:
	var attrs := _attr()
	if attrs == null:
		return
	attrs.health.set_health(attrs.health.max_health())
	attrs.stamina.refill()
	attrs.feed(9999.0)
	attrs.drink(9999.0)
	_say("已回满")


func _fill_all_ammo() -> void:
	var inv := _inv()
	if inv == null:
		return
	var got := 0
	for ammo in WeaponRegistry.all_ammo():
		var item := ItemRegistry.item_for_ammo(ammo as AmmoData)
		if item == null:
			continue
		var left := inv.pickup(item, 120)
		got += 120 - left
	_say("补弹 %d 发" % got)


func _fill_current_ammo() -> void:
	var weapon := _weapon()
	if weapon == null:
		return
	var build := weapon.get_build()
	if build == null or build.ammo == null:
		_say("当前武器不用弹药")
		return
	var item := _inv().ammo_item_for(build.ammo)
	if item == null:
		_say("找不到对应弹药物品")
		return
	var left := _inv().pickup(item, 300)
	_say("补弹 %s x%d%s" % [item.display_name, 300 - left,
		"" if left <= 0 else "（背包满了，剩 %d）" % left])


func _repair_all() -> void:
	var fixed := 0
	var inv := _inv()
	for s in ItemDefs.SLOT_NAMES:
		if _repair(inv.equipment.get_stack(int(s))):
			fixed += 1
	for i in inv.backpack.cells.size():
		if _repair(inv.backpack.get_stack(i)):
			fixed += 1
	_say("修好了 %d 件" % fixed)


func _repair(stack: ItemStack) -> bool:
	if stack == null or stack.data == null or stack.data.max_durability <= 0.0:
		return false
	if stack.durability >= stack.data.max_durability:
		return false
	stack.durability = stack.data.max_durability
	return true


func _add_buff(data: BuffData) -> void:
	if data == null:
		return
	_attr().buffs.add(data)
	_say("上了 buff：%s" % data.display_name)


## 走近把尸体上还没被拆走的东西搜回来（S5 §3.3 的抢回窗口）。
func _loot_nearby_corpse() -> void:
	var best: Corpse = null
	var bd := RustDefs.num("corpse", "loot_range", 2.5)
	for n in _player.get_tree().get_nodes_in_group("wreck"):
		var c := n as Corpse
		if c == null or not c.is_lootable():
			continue
		var d := c.global_position.distance_to(_player.global_position)
		if d <= bd:
			best = c
			bd = d
	if best == null:
		_say("附近（%.1f m）没有能搜的尸体" % RustDefs.num("corpse", "loot_range", 2.5))
		return
	var got := Corpse.stacks_of(best.loot())
	var n := 0
	for s in got:
		if _inv().pickup_stack(s):
			n += 1
	_say("搜回 %d 堆东西" % n)


func _cycle_difficulty() -> void:
	var w := _ai_world()
	if w == null:
		_say("没有 AiWorld")
		return
	var nxt: String = AI_DIFFICULTY[(AI_DIFFICULTY.find(str(w.get("difficulty"))) + 1) % AI_DIFFICULTY.size()]
	w.set("difficulty", nxt)
	for s in get_tree().get_nodes_in_group("ai_soldier"):
		var aim = s.get("aim")
		if aim != null:
			aim.set("difficulty", float(w.call("difficulty_mult")))
	_say("敌人难度：%s（散布 / 反应 × %.1f）" % [nxt, float(w.call("difficulty_mult"))])


func _throw_grenade() -> void:
	var best: Node3D = null
	var bd := INF
	for s in get_tree().get_nodes_in_group("ai_soldier"):
		var d := (s as Node3D).global_position.distance_to(_player.global_position)
		if d < bd:
			bd = d
			best = s
	if best == null:
		_say("场上没有敌人")
		return
	best.call("request_throw", _player.global_position)
	_say("%s 朝你扔了一颗雷（%.0f m）" % [best.name, bd])


func _force_light(v: float) -> void:
	var w := _ai_world()
	if w == null:
		_say("没有 AiWorld")
		return
	w.set("light_override", v)
	w.set("_light_left", 0.0)
	_say("敌人感知光照：%s" % ("强制 %.2f（视距 × (光照 + 夜视能力 × (1 - 光照))）" % v
		if v >= 0.0 else "跟随昼夜"))


func _ai_stats() -> void:
	var w := _ai_world()
	_say("AI %s" % (str(w.call("stats")) if w != null else "没有 AiWorld"))


func _noise_emit() -> void:
	var ni := _noise_opt.get_selected_id()
	if ni < 0 or ni >= NOISE_BEHAVIORS.size():
		return
	var behavior := NOISE_BEHAVIORS[ni] as String
	NoiseBus.emit(behavior, _player.global_position, "gm")
	_say("%s：POI %d 个，累计发声 %d 次" % [
		NOISE_NAME.get(behavior, behavior) as String, NoiseBus.size(),
		NoiseBus.total_emitted()])


func _noise_clear() -> void:
	NoiseBus.clear()
	_say("噪音 POI 已清空（累计发声 %d 次）" % NoiseBus.total_emitted())


func _apply_time_scale() -> void:
	Engine.time_scale = float(_time_opt.get_selected_id()) / 100.0
	_say("时间缩放 %.2fx" % Engine.time_scale)
	_paint_options()


func _teleport_aim() -> void:
	var p := _player.get_aim_point()
	BattleTestGm.teleport_to(_player, Vector2(p.x, p.z))


## 把人挪到 (x, z) 的地面上（同主 GM 面板那条路：头顶 60 m 往下打 200 m 射线找地面）。
static func teleport_to(player: Player, xz: Vector2) -> void:
	if player == null:
		return
	var at := Vector3(xz.x, ground_y(player, xz) + 0.05, xz.y)
	var v := player.get_vehicle() if player.is_riding() else null
	if v != null:
		v.global_position = at
	player.global_position = at
	print("[battle_test_gm] 传送到 (%.1f, %.1f, %.1f)" % [at.x, at.y, at.z])


static func ground_y(player: Player, xz: Vector2) -> float:
	var top := player.global_position.y + 60.0
	var space := player.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(xz.x, top, xz.y), Vector3(xz.x, top - 200.0, xz.y))
	q.collide_with_bodies = true
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return 0.0
	return (hit["position"] as Vector3).y


func _spawn_loot() -> void:
	var id := LOOT_POOL[randi() % LOOT_POOL.size()] as String
	var data := ItemRegistry.item_by_id(id)
	if data == null:
		_say("战利品池里没有 %s" % id)
		return
	var at := _player.get_aim_point()
	at.y = BattleTestGm.ground_y(_player, Vector2(at.x, at.z)) + 0.25
	var stack := ItemStack.new(data, mini(randi_range(1, 3) * 10, data.max_stack))
	WorldItem.spawn(stack, at)
	_say("刷了 %s x%d" % [data.display_name, stack.count])


func _clear_drops() -> void:
	var n := 0
	for node in get_tree().get_nodes_in_group(WorldItem.GROUP):
		(node as Node).queue_free()
		n += 1
	_say("清掉了 %d 坨掉落" % n)


func _spawn_target() -> void:
	var world := _player.get_parent()
	if world == null:
		return
	var t := TARGET_SCENE.instantiate() as Shootable
	world.add_child(t)
	t.add_to_group("map_marker")
	t.global_position = _player.get_aim_point()
	_say("靶子已放下")


func _targets() -> Array[Shootable]:
	var out: Array[Shootable] = []
	var world := _player.get_parent()
	if world == null:
		return out
	for c in world.get_children():
		var t := c as Shootable
		if t != null:
			out.append(t)
	return out


func _reset_targets() -> void:
	var n := 0
	for t in _targets():
		t.gm_reset()
		n += 1
	_say("复活了 %d 个靶子" % n)


func _kill_targets() -> void:
	var n := 0
	for t in _targets():
		var h := t.get_health_component()
		if h != null:
			h.kill()
			n += 1
	_say("秒了 %d 个靶子" % n)


func _invincible_on() -> bool:
	var attrs := _attr()
	return attrs != null and attrs.health != null and attrs.health.invincible


func _infinite_ammo_on() -> bool:
	var weapon := _weapon()
	return weapon != null and weapon.infinite_ammo


func _refresh_status() -> void:
	if _status == null or _arena == null:
		return
	var counts: Dictionary = _arena.counts()
	var parts: Array[String] = []
	for entry in BattleTestArena.KINDS:
		var id := str(entry["id"])
		parts.append("%s %d" % [str(entry["label"]), int(counts.get(id, 0))])
	var hp := ""
	var attrs := _attr()
	if attrs != null and attrs.health != null:
		hp = "HP %.0f / %.0f ｜ " % [attrs.health.current_health, attrs.health.max_health()]
	_status.text = "%s总数 %d ｜ 攻击伤害 %s ｜ FPS %d\n%s" % [
		hp,
		int(counts.get("total", 0)),
		"开" if RULES.player_damage_enabled else "关",
		Engine.get_frames_per_second(), " · ".join(parts)]


func _say(text: String) -> void:
	if _notice != null:
		_notice.text = text
	print("[battle_test_gm] %s" % text)


func _attr() -> AttributesComponent:
	return _player.get_attributes() if _player != null else null


func _inv() -> InventoryComponent:
	return _player.get_inventory() if _player != null else null


func _weapon() -> Weapon:
	return _player.get_weapon() if _player != null else null


func _ai_world() -> Node:
	return AiWorldScript.of()


func _section(parent: Node, title: String) -> VBoxContainer:
	_label(parent, "— %s —" % title, 16)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	parent.add_child(box)
	return box


func _row(buttons: Array) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 5)
	for b in buttons:
		var btn := b as Button
		if btn == null:
			continue
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(btn)
	return row


func _button(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", 14)
	b.pressed.connect(cb)
	return b


## 开关按钮：点一下切换，开启时整颗变绿（同主 GM 面板）。
## is_on 负责读当前状态，apply 负责写回，别处改了状态颜色也能跟着变回去。
func _toggle_button(text: String, is_on: Callable, apply: Callable) -> Button:
	var b := _button(text, func() -> void:
		apply.call(not is_on.call())
		_paint_toggles()
	)
	b.toggle_mode = true
	_toggle_btns.append({"btn": b, "on": is_on})
	return b


func _paint_toggles() -> void:
	for d in _toggle_btns:
		var b := d["btn"] as Button
		var on := bool((d["on"] as Callable).call())
		if b.has_meta(TOGGLE_ON_META) and bool(b.get_meta(TOGGLE_ON_META)) == on:
			continue
		b.set_meta(TOGGLE_ON_META, on)
		b.set_pressed_no_signal(on)
		_paint_toggle(b, on)


func _paint_toggle(b: Button, on: bool) -> void:
	if not on:
		for key in TOGGLE_STYLE_KEYS:
			b.remove_theme_stylebox_override(key)
		for key in TOGGLE_FONT_KEYS:
			b.remove_theme_color_override(key)
		return
	var sb := StyleBoxFlat.new()
	sb.bg_color = TOGGLE_ON_BG
	sb.border_color = TOGGLE_ON_BORDER
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(3)
	for key in TOGGLE_STYLE_KEYS:
		b.add_theme_stylebox_override(key, sb)
	for key in TOGGLE_FONT_KEYS:
		b.add_theme_color_override(key, TOGGLE_ON_FONT)


func _paint_options() -> void:
	_paint_option(_time_opt, _time_opt != null
		and not is_equal_approx(Engine.time_scale, 1.0))


func _paint_option(opt: OptionButton, on: bool) -> void:
	if opt == null:
		return
	for key in TOGGLE_FONT_KEYS:
		if on:
			opt.add_theme_color_override(key, TOGGLE_ON_FONT)
		else:
			opt.remove_theme_color_override(key)


func _label(parent: Node, text: String, size: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	parent.add_child(l)
	return l
