extends Node3D
## GM 调试面板自检：跑真实 main 场景，把面板上的每个开关 / 按钮挨个按一遍，
## 检查它到底有没有改到该改的东西（属性、背包、世界、载具、禁火）。
##
## 用法: godot --headless --path <proj> res://games/duckov/tools/gm_test.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"

var _frames := 0
var _main: Node = null
var _player: Player = null
var _gm: GmPanel = null
var _results: Array = []
var _state := 0
var _state_frame := 0
var _collected := false
var _shots_before := 0
var _mag_before := 0
var _vehicles_before := 0
var _done := false
## 固定白天时记下的平行光能量（_test_wiring 强制、_finish_wiring 里复查）
var _lit_day := 0.0


func _ready() -> void:
	var packed := load(MAIN) as PackedScene
	_main = packed.instantiate()
	add_child(_main)


func _physics_process(_delta: float) -> void:
	_frames += 1
	if _done:
		return
	if not _collected:
		if _frames < 8:
			return
		# main 在第 3 个 _process 帧才挂面板，headless 下物理帧和它不同步，
		# 所以这里轮询等它出现（和 shoot_test 等靶子一个道理）
		if _main.get_node_or_null("GM/Panel") == null and _frames < 400:
			return
		_collect()
		return
	var held := _frames - _state_frame
	if _frames > 2000:
		print("[gm] timeout at state=%d" % _state)
		_finish()
		return
	match _state:
		0:  # 等角色落地
			if held >= 30 or _player.is_on_floor():
				_go(1)
		1:
			if held >= 2:
				_test_flags()
				_test_green()
				_go(2)
		2:  # 无限耐力要跑几帧才看得出效果
			if held == 2:
				_gm._attr().stamina.current = 5.0
				_gm._inf_stamina = true
			if held >= 10:
				_test_stamina()
				_go(3)
		3:
			if held >= 2:
				_test_vitals()
				_test_items()
				_test_loadout()
				_test_custom_give()
				_go(4)
		4:
			if held >= 2:
				_test_wiring()
				_go(41)
		41:  # S-59 相位过渡是渐变（~1 s）：等它追到目标再读平行光
			if held >= 45:
				_finish_wiring()
				_test_vehicles()
				_test_world()
				_go(5)
		5:  # 无限弹药：连打半秒，弹匣不许掉
			if held == 2:
				_begin_infinite_ammo()
			if held == 3:
				_mouse_button(MOUSE_BUTTON_LEFT, true)
			if held >= 40:
				_mouse_button(MOUSE_BUTTON_LEFT, false)
				_test_infinite_ammo()
				_go(6)
		6:  # GM 面板开着：鼠标不该开火
			if held == 4:
				_gm._toggle()
				_shots_before = _gm._weapon().get_shot_count()
			if held >= 8 and held <= 68 and (held - 8) % 12 == 0:
				_mouse_button(MOUSE_BUTTON_LEFT, true)
			if held >= 14 and held <= 74 and (held - 14) % 12 == 0:
				_mouse_button(MOUSE_BUTTON_LEFT, false)
			if held >= 84:
				_report_blocked(true)
				_go(7)
		7:  # 关掉面板后恢复开火
			if held == 4:
				_gm._toggle()
				_shots_before = _gm._weapon().get_shot_count()
			if held >= 12 and held <= 92 and (held - 12) % 20 == 0:
				_mouse_button(MOUSE_BUTTON_LEFT, true)
			if held >= 18 and held <= 98 and (held - 18) % 20 == 0:
				_mouse_button(MOUSE_BUTTON_LEFT, false)
			if held >= 110:
				_report_blocked(false)
				_finish()


func _go(state: int) -> void:
	_state = state
	_state_frame = _frames


func _collect() -> void:
	_collected = true
	# main 的 _process 只负责"鼠标 -> 瞄准点"，headless 下鼠标坐标是垃圾值，
	# 这里关掉它、自己喂瞄准点，传送 / 刷东西才有确定的落点。
	_main.set_process(false)
	_player = _main.get_node("Player") as Player
	_gm = _main.get_node_or_null("GM/Panel") as GmPanel
	print("[gm] panel=%s player=%s" % [str(_gm), str(_player)])
	_check("GM 面板挂在 main 上", _gm != null, str(_gm))
	if _gm == null or _player == null:
		_finish()
		return
	_go(0)


# ---------------------------------------------------------------- 各组检查


func _test_flags() -> void:
	var a := _gm._attr()
	_gm._god = true
	a.health.invincible = true
	_check("无敌可开启", a.health.invincible)
	_gm._no_weight = true
	a.weight_effects_enabled = false
	_check("无视负重可关闭负重效果", not a.weight_effects_enabled)
	_gm._no_survival = true
	a.survival_enabled = false
	_check("饥渴可关闭", not a.survival_enabled)
	# 复原：GM 开关是调试用的，测完别把游戏留在不正常的状态
	a.health.invincible = false
	a.weight_effects_enabled = true
	a.survival_enabled = true
	a.set_load(_gm._inv().total_weight())
	# 面板上的开关变量也要一起复原，否则后面的用例是从"半开"的状态起步的
	_gm._god = false
	_gm._no_weight = false
	_gm._no_survival = false


## 开关按钮：开启时整颗变绿（字色 + 底色 + 边框），关掉要能变回默认色。
## 这里走的是真按钮（发 pressed 信号），所以顺带把开关本身也验了一遍。
func _test_green() -> void:
	const TOGGLES := ["无敌", "无限耐力", "无视负重", "关闭饥渴", "无限弹药"]
	for t in TOGGLES:
		var btn := _find_button(t)
		if not _check("面板上有 %s 按钮" % t, btn != null, ""):
			continue
		if btn.button_pressed:
			btn.pressed.emit()  # 前面的用例可能留着开着，先关掉再测
		btn.pressed.emit()
		_check("%s 开启时按钮变绿" % t, btn.button_pressed and _green_font(btn) and _green_bg(btn),
				"%s 底色 %s" % [_color_str(btn), _bg_str(btn)])
		btn.pressed.emit()
		_check("%s 关掉后恢复默认色" % t, not btn.button_pressed and not _green_font(btn),
				_color_str(btn))
	# 时间缩放不是 1.00x 时，下拉框同样标绿
	_select_time(200)
	_check("时间缩放非 1.00x 时下拉框标绿", _green_font(_gm._time_opt), _color_str(_gm._time_opt))
	_select_time(100)
	_check("时间缩放复原后下拉框恢复默认色", not _green_font(_gm._time_opt), _color_str(_gm._time_opt))


func _test_stamina() -> void:
	var a := _gm._attr()
	_check("无限耐力把耐力补满", a.stamina.current >= a.stamina.max_stamina() - 0.01,
		"%.1f / %.1f" % [a.stamina.current, a.stamina.max_stamina()])
	_gm._inf_stamina = false


func _test_vitals() -> void:
	var a := _gm._attr()
	a.health.set_health(5.0)
	_gm._full_heal()
	_check("一键回满把血拉满", a.health.current_health >= a.health.max_health() - 0.01,
		"%.1f / %.1f" % [a.health.current_health, a.health.max_health()])
	a.buffs.clear()
	_gm._add_buff(BuffData.bleeding())
	_check("可以上流血 buff", a.buffs.has(BuffData.ID_BLEED),
		"buffs=%d" % a.buffs.all().size())
	a.buffs.clear()
	_check("可以清空 buff", a.buffs.all().size() == 0)


func _test_items() -> void:
	var inv := _gm._inv()
	_gm._fill_current_ammo()
	_check("补满当前弹种后备弹 > 0", _gm._weapon().get_reserve() > 0,
		"reserve=%d" % _gm._weapon().get_reserve())
	_repair_probe()
	_gm._repair_all()
	_check("修好所有装备把耐久拉满", _all_repaired(), "")
	var before := inv.money
	_gm._add_money(1000)
	_check("给钱生效", inv.money == before + 1000, "%d -> %d" % [before, inv.money])

	# 生成物品：选"药品"分类里第一个，塞 3 个进背包
	_select_category(int(ItemDefs.Category.MEDIC))
	_gm._item_opt.select(0)
	_gm._count.value = 3.0
	var data := _gm._selected_item()
	var had := inv.backpack.count_of(data) if data != null else -1
	_gm._give_selected(false)
	var now := inv.backpack.count_of(data) if data != null else 0
	_check("生成物品进背包", data != null and now >= had + 3,
		"%s %d -> %d" % [str(data.display_name if data != null else "null"), had, now])

	_gm._give_selected(true)
	_check("生成物品掉在地上",
		get_tree().get_nodes_in_group(WorldItem.GROUP).size() > 0, "")

	_gm._clear_backpack()
	_check("清空背包", inv.backpack.used_count() == 0, "used=%d" % inv.backpack.used_count())
	# 清空之后把弹药补回来，后面的开火测试才有子弹
	_gm._fill_current_ammo()


func _test_loadout() -> void:
	var inv := _gm._inv()
	_check("扫到配装 .tres", _gm._loadouts.size() > 0, "共 %d 套" % _gm._loadouts.size())
	if _gm._loadouts.is_empty():
		return
	_gm._loadout_opt.select(0)
	var lo := _gm._selected_loadout()
	_check("能取到选中的配装", lo != null, str(lo.loadout_name if lo != null else "null"))
	if lo == null:
		return
	# 起始装备把槽占满了，先腾出配装要去的几个槽，才能试到"穿上去"这条分支
	for slot in [ItemDefs.EquipSlot.PRIMARY, ItemDefs.EquipSlot.ARMOR,
			ItemDefs.EquipSlot.HELMET]:
		inv.equipment.unequip(slot)
	var armor_item := _loadout_item(lo, ItemDefs.EquipSlot.ARMOR)
	var helmet_item := _loadout_item(lo, ItemDefs.EquipSlot.HELMET)
	var gun_item := _loadout_item(lo, ItemDefs.EquipSlot.PRIMARY)
	var ammo_before := _preferred_ammo_count(gun_item)
	_gm._apply_loadout()
	_check("配装穿上护甲", _slot_is(inv, ItemDefs.EquipSlot.ARMOR, armor_item), "")
	_check("配装穿上头盔", _slot_is(inv, ItemDefs.EquipSlot.HELMET, helmet_item), "")
	_check("配装穿上主武器", _slot_is(inv, ItemDefs.EquipSlot.PRIMARY, gun_item), "")
	_check("配装给穿上的枪补弹", _preferred_ammo_count(gun_item) > ammo_before,
		"%d -> %d" % [ammo_before, _preferred_ammo_count(gun_item)])
	# 再按一次：槽都占着，不许覆盖，多出来的那份进背包
	var armor_in_pack_before := inv.backpack.count_of(armor_item) if armor_item != null else 0
	_gm._apply_loadout()
	_check("重复应用不覆盖已占槽",
		_slot_is(inv, ItemDefs.EquipSlot.ARMOR, armor_item), "")
	_check("槽被占时改塞背包",
		armor_item != null and inv.backpack.count_of(armor_item) > armor_in_pack_before,
		"%d -> %d" % [armor_in_pack_before,
			inv.backpack.count_of(armor_item) if armor_item != null else -1])
	# 背包空了不好过日子：把起始那套弹药补回来
	_gm._fill_current_ammo()


## G-17 / G-18：自定义发放区在单机可见；超 max_stack 分批占多格；
## 背包满立即返回；未授权时整块入口隐藏。服务器权限矩阵在 gm_give_test 里。
func _test_custom_give() -> void:
	var inv := _gm._inv()
	_check("GM 自定义发放区在单机可见",
		_gm._give_wrap != null and _gm._give_wrap.visible, "")
	_gm._clear_backpack()
	var data: ItemData = ItemRegistry.item_by_id("ammo_ar_1")
	if data == null or data.max_stack <= 1:
		for raw in ItemRegistry.items():
			var it := raw as ItemData
			if it != null and it.max_stack > 1:
				data = it
				break
	if not _check("找到可堆叠物品测试分批", data != null and data.max_stack > 1,
			str(data.id if data != null else "null")):
		_gm._fill_current_ammo()
		return
	_gm._give_search.text = data.id
	_gm._fill_give_items()
	var found := _gm._selected_give_item()
	_check("物品检索能按 ID 命中", found != null and found.id == data.id,
		str(found.id if found != null else "null"))
	var amount := data.max_stack * 2 + 3
	_gm._give_count.value = amount
	_gm._give_target_opt.select(0)
	var got := _gm._grant_custom_item()
	_check("自定义发放按 max_stack 分批入包",
		int(got.get("given", 0)) == amount
			and inv.backpack.count_of(data) == amount,
		"%s x%d -> %d" % [data.id, amount, inv.backpack.count_of(data)])
	_check("超堆叠数量占多格", inv.backpack.used_count() >= 3,
		"used=%d" % inv.backpack.used_count())
	# 背包填满后不能再塞：函数必须立即返回，不能围着 pickup 死循环。
	_gm._clear_backpack()
	var filler: ItemData = null
	for raw in ItemRegistry.items():
		var it := raw as ItemData
		if it != null and it.max_stack <= 1 and it.grid_size() == Vector2i(1, 1):
			filler = it
			break
	if filler != null:
		for _i in inv.backpack.capacity + 4:
			if inv.pickup(filler, 1) > 0:
				break
	_check("背包填满用例就绪", filler != null and inv.backpack.is_full(),
		str(filler.id if filler != null else "null"))
	var full := _gm._grant_custom_item()
	_check("背包满立即返回且不吞请求",
		int(full.get("left", 0)) == amount and inv.backpack.count_of(data) == 0,
		"left=%d count=%d" % [int(full.get("left", 0)), inv.backpack.count_of(data)])
	# 普通玩家没拿到服务器授权时整块隐藏；授权后恢复。
	_gm._apply_give_access(false)
	_check("未授权时自定义发放入口隐藏",
		not _gm._give_wrap.visible and not _gm._give_wrap.is_visible_in_tree(), "")
	_gm._apply_give_access(true)
	_check("授权后自定义发放入口恢复", _gm._give_wrap.visible, "")
	_gm._clear_backpack()
	_gm._fill_current_ammo()


## 配装里第一个"会进这个槽"的物品
func _loadout_item(lo: GmLoadout, slot: int) -> ItemData:
	for e in lo.entries:
		var entry := e as GmLoadoutEntry
		if entry == null or entry.item == null:
			continue
		if entry.slot == slot or entry.item.equip_slot == slot:
			return entry.item
	return null


func _slot_is(inv: InventoryComponent, slot: int, data: ItemData) -> bool:
	if data == null:
		return false
	var st := inv.equipment.get_stack(slot)
	return st != null and not st.is_empty() and st.data != null \
			and st.data.resource_path == data.resource_path


## 这把枪首选弹种在背包里的发数
func _preferred_ammo_count(gun: ItemData) -> int:
	if gun == null or gun.weapon == null:
		return 0
	var ammos := WeaponRegistry.ammo_for_weapon(gun.weapon)
	if ammos.is_empty():
		return 0
	var item := _gm._inv().ammo_item_for(ammos[0] as AmmoData)
	return 0 if item == null else _gm._inv().backpack.count_of(item)


## 第二批接线的七个区：局内循环 / 天气与昼夜 / 锈蚀敌人 / 锈蚀设施 / 分区传送 /
## 载具油损 / 噪音。跑完把人和核心都送回原处，别污染后面的开火用例。
func _test_wiring() -> void:
	# ---- 局内循环
	var s := _gm._raid()
	if _check("主场景里跑着局内循环服务", s != null, str(s)):
		_select_raid(RaidDefs.PHASE_ASSAULT)
		_gm._raid_advance()
		_check("推进到选中阶段", s.phase == RaidDefs.PHASE_ASSAULT, s.phase_label())
		_gm._raid_reset()
		_check("重置本局回到出生阶段", s.phase == RaidDefs.PHASE_BOOT, s.phase_label())
		_gm._raid_deliver(true)
		_check("我方送达即判胜", s.resolved and s.winner == FactionDefs.ALLY,
			"resolved=%s winner=%s" % [str(s.resolved), s.winner])
		_gm._raid_reset()
		_check("判过之后能重置", not s.resolved and s.winner == "",
			"resolved=%s winner=%s" % [str(s.resolved), s.winner])
		# 判胜会弹全屏结算面板；它带 STOP 背景，留着会挡住后面的开火用例。
		# 这是测试自己打开的面板，测完必须收回，不能污染后续状态。
		if RaidPanel.current != null:
			RaidPanel.current._close()

	# ---- 天气 / 昼夜
	var wx := _gm._weather()
	if _check("主场景里跑着天气服务", wx != null, str(wx)):
		_select_weather("rainy")
		_gm._weather_force(true)
		_check("强制天气生效", wx.current_weather() == "rainy" and wx.forced_weather() == "rainy",
			"%s / forced=%s" % [wx.current_weather(), wx.forced_weather()])
		_check("强制天气的下游系数跟着走", wx.coeff("rust_mult", 1.0) > 1.0,
			"锈蚀 ×%.2f" % wx.coeff("rust_mult", 1.0))
		# 画面那一层：GM 上切完档，粒子层与打光必须同一帧跟上
		var vw := _gm._weather_view()
		if _check("主场景里有天气表现层", vw != null, str(vw)):
			var rain := vw.get_node_or_null("Rain") as Node3D
			if _check("表现层挂着雨粒子层", rain != null, str(rain)):
				_check("强制雨时雨层开着", rain.visible and rain.emitting,
					"visible=%s emitting=%s" % [str(rain.visible), str(rain.emitting)])
			var old_fog := vw.get_node_or_null("Fog")
			var old_dust := vw.get_node_or_null("WindDust")
			_check("天气云雾特效已移除", old_fog == null and old_dust == null,
				"Fog=%s WindDust=%s" % [str(old_fog), str(old_dust)])
		_gm._weather_force(false)
		_check("解除强制后交回时钟", wx.forced_weather() == "", wx.forced_weather())
		wx.force_weather("sunny")
		_lit_day = _sun_energy()
		wx.force_phase("night")
		_check("请求夜间仍固定白天", wx.current_phase() == "day" and wx.forced_phase() == "",
			"%s / forced=%s" % [wx.current_phase(), wx.forced_phase()])
		_check("GM 面板没有昼夜切换按钮",
			_find_button("下一相位") == null and _find_button("钉在这个相位") == null, "")


## _test_wiring 的收尾：晴天过渡已跑 45 帧，确认画面没有切到夜间。
func _finish_wiring() -> void:
	var wx := _gm._weather()
	if wx == null:
		return
	_check("固定白天：平行光保持白天亮度",
		_sun_energy() >= 0.5 and wx.current_phase() == "day",
		"%.2f -> %.2f" % [_lit_day, _sun_energy()])
	_check("强制夜间被忽略", wx.forced_phase() == "", wx.forced_phase())
	# 上一步为了读白天光照强制了晴天；风暴用例要交回自动天气，否则
	# storm_ii 会被这次强制压住（_finish_wiring 的失败就是这么来的）。
	wx.force_weather("")
	var h0 := wx.cycle_hours()
	_gm._weather_skip(1.0)
	_check("快进推动局内时钟", not is_equal_approx(wx.cycle_hours(), h0),
		"%.2f -> %.2f" % [h0, wx.cycle_hours()])
	_gm._storm_reset()
	_gm._storm_core()
	_check("核心掉落直接进风暴一阶", wx.storm_stage() == 1, "stage=%d" % wx.storm_stage())
	_gm._storm_step()
	_check("风暴推进到二阶", wx.storm_stage() == 2, "stage=%d" % wx.storm_stage())
	_check("二阶时天气换成 storm_ii", wx.current_weather() == "storm_ii", wx.current_weather())
	_gm._storm_reset()
	_check("风暴归零", wx.storm_stage() == 0, "stage=%d" % wx.storm_stage())
	var clock := _find_button("暂停时钟")
	if _check("面板上有暂停时钟按钮", clock != null, ""):
		clock.pressed.emit()
		_check("暂停时钟停掉推进", not wx.is_enabled(), str(wx.is_enabled()))
		clock.pressed.emit()
		_check("再按恢复推进", wx.is_enabled(), str(wx.is_enabled()))

	# ---- 分区 / 传送
	_gm._ensure_zones()
	_check("分区表非空", _gm._zone_ids.size() > 0, "共 %d 个" % _gm._zone_ids.size())
	if not _gm._zone_ids.is_empty():
		var zid := _gm._zone_ids[0] as String
		_gm._zone_tp_opt.select(0)
		_gm._teleport_zone()
		var c := ZoneMap.center_of(zid)
		var flat := Vector2(_player.global_position.x - c.x, _player.global_position.z - c.z)
		_check("传送到分区中心", flat.length() < 1.0, "离中心 %.1f m" % flat.length())

	# ---- 锈蚀敌人
	var sp := _gm._spawner()
	if _check("拿得到补簇生成器", sp != null, str(sp)) and not _gm._zone_ids.is_empty():
		var szid := _gm._zone_ids[0] as String
		_gm._zone_opt.select(0)
		_gm._rust_kind_opt.select(0)
		var had := sp.alive_count(szid)
		_gm._rust_spawn()
		_check("在分区里刷一只锈蚀单位", sp.alive_count(szid) == had + 1,
			"%d -> %d" % [had, sp.alive_count(szid)])
		_gm._rust_clear()
		_check("清空补簇单位", sp.alive_count(szid) == 0, "剩 %d" % sp.alive_count(szid))

	# ---- 锈蚀设施
	var f := _gm._field()
	if _check("主场景里有 RustField", f != null, str(f)):
		var core := f.core()
		if _check("场上摆了核心", core != null, str(core)):
			var home := core.global_position
			_gm._core_drop()
			_check("核心能丢在脚下",
				core.destroyed and core.global_position.distance_to(_player.global_position) < 5.0,
				"%.1f m" % core.global_position.distance_to(_player.global_position))
			_gm._core_repair()
			_check("核心能收回装置", not core.destroyed, str(core.destroyed))
			core.global_position = home

	# ---- 载具油损
	_gm._spawn_vehicle(true)
	var v := _gm._cur_vehicle()
	if _check("油损那排拿得到车", v != null, str(v)):
		_gm._vehicle_fuel(false)
		_check("抽干油", v.fuel <= 0.001, "%.1f" % v.fuel)
		_gm._vehicle_fuel(true)
		_check("加满油", v.fuel > 0.0, "%.1f" % v.fuel)
		_gm._vehicle_part_opt.select(0)
		_gm._vehicle_break(false)
		_check("打废选中的部件", v.is_part_dead(RustDefs.part_names()[0] as String),
			"%.1f" % v.part_hp(RustDefs.part_names()[0] as String))
		var live_before := _gm._live_parts(v)
		_gm._vehicle_break(true)
		# 按"活部件少一个"判，不按 `_dead_parts()` 数到 2 —— 后者只在
		# RustDefs.part_names()（tire / engine / armor）里数，随机打废
		# fuel_tank 这类部件时数不到，断言就变成掷骰子。
		_check("随机再打废一个部件", _gm._live_parts(v) == live_before - 1,
			"活部件 %d → %d" % [live_before, _gm._live_parts(v)])
		_gm._vehicle_fix_parts()
		_check("修好全部部件", _dead_parts(v) == 0, "还废着 %d 个" % _dead_parts(v))
	_gm._clear_vehicles()

	# ---- 噪音
	NoiseBus.clear()
	_select_noise("rifle")
	_gm._noise_emit()
	_check("在脚下发声会留下 POI", NoiseBus.size() > 0, "POI=%d" % NoiseBus.size())
	_check("发的是选中的那种声", NoiseBus.last_behavior() == "rifle", NoiseBus.last_behavior())
	_gm._noise_clear()
	_check("清空噪音 POI", NoiseBus.size() == 0, "POI=%d" % NoiseBus.size())

	# 上面的分区传送把人挪走了，后面的开火用例要在出生点附近才作数
	_player.global_position = _player.get_spawn()


func _dead_parts(v: Vehicle) -> int:
	var n := 0
	# V-11 之后部件集扩到 hull / 车轮 / 油箱 / 挂点；随机打件不会再只落在
	# RustDefs 那三个迁移键上，按车身上的真实部件表数。
	for p in v.parts:
		if v.is_part_dead(str(p)):
			n += 1
	return n


func _select_raid(phase: String) -> void:
	for i in _gm._raid_opt.item_count:
		var idx := _gm._raid_opt.get_item_id(i)
		if idx >= 0 and idx < RaidDefs.PHASES.size() and RaidDefs.PHASES[idx] == phase:
			_gm._raid_opt.select(i)
			return


func _select_noise(behavior: String) -> void:
	for i in GmPanel.NOISE_BEHAVIORS.size():
		if GmPanel.NOISE_BEHAVIORS[i] == behavior:
			_gm._noise_opt.select(i)
			return


func _select_weather(key: String) -> void:
	for i in _gm._weather_opt.item_count:
		var idx := _gm._weather_opt.get_item_id(i)
		if idx >= 0 and idx < WeatherDefs.WEATHER_KEYS.size() \
				and WeatherDefs.WEATHER_KEYS[idx] == key:
			_gm._weather_opt.select(i)
			return


## 主场景那盏平行光现在多亮（表现层是 Main 的子节点，Sun 是它兄弟）
func _sun_energy() -> float:
	var vw := _gm._weather_view()
	if vw == null:
		return -1.0
	var sun := vw.get_node_or_null("../Sun") as DirectionalLight3D
	return sun.light_energy if sun != null else -1.0


func _test_vehicles() -> void:
	var mgr := _main.get_node_or_null("VehicleManager") as VehicleManager
	if mgr == null:
		_check("场景里有 VehicleManager", false, "")
		return
	var before := mgr.vehicles().size()
	_gm._spawn_vehicle(true)
	_check("在脚下刷车", mgr.vehicles().size() == before + 1,
		"%d -> %d" % [before, mgr.vehicles().size()])
	_gm._auto_enter = true
	_gm._spawn_vehicle(true)
	_check("刷完自动上车", _player.is_riding(), "")
	# 复位，否则后面"在准星刷车"会把人塞进车里，开火类用例全部打不响
	_gm._auto_enter = false
	_gm._clear_vehicles()
	_check("清掉全部载具", mgr.vehicles().size() == 0, "剩 %d" % mgr.vehicles().size())
	_check("清车后人在车下", not _player.is_riding(), "")


func _test_world() -> void:
	var from := _player.global_position
	_player.set_aim_point(from + Vector3(4.0, 0.0, 4.0))
	_gm._teleport_aim()
	_check("传送到准星改变了位置", _player.global_position.distance_to(from) > 1.0,
		"%.1f -> %.1f" % [from.x, _player.global_position.x])

	var drops_before := get_tree().get_nodes_in_group(WorldItem.GROUP).size()
	_gm._spawn_loot()
	_check("刷战利品多出一坨掉落",
		get_tree().get_nodes_in_group(WorldItem.GROUP).size() == drops_before + 1)
	_gm._clear_drops()
	# queue_free 是延迟到帧末的，所以按"没被标记删除"来数
	var left := 0
	for n in get_tree().get_nodes_in_group(WorldItem.GROUP):
		if not (n as Node).is_queued_for_deletion():
			left += 1
	_check("清掉落清空地面", left == 0, "left=%d" % left)

	_gm._kill_targets()
	var dead := 0
	for t in _gm._targets():
		if t.is_dead():
			dead += 1
	_check("靶子全部秒杀", _gm._targets().size() > 0 and dead == _gm._targets().size(),
		"%d / %d" % [dead, _gm._targets().size()])
	_gm._reset_targets()
	var alive := 0
	for t in _gm._targets():
		if not t.is_dead():
			alive += 1
	_check("靶子全部复活", alive == _gm._targets().size(), "%d / %d" % [alive, _gm._targets().size()])

	_vehicles_before = (_main.get_node("VehicleManager") as VehicleManager).vehicles().size()
	_player.set_aim_point(_player.global_position + Vector3(6.0, 0.0, 0.0))
	_gm._spawn_vehicle()
	var now := (_main.get_node("VehicleManager") as VehicleManager).vehicles().size()
	_check("在准星刷车", now == _vehicles_before + 1, "%d -> %d" % [_vehicles_before, now])

	_select_time(200)
	_check("时间缩放生效", is_equal_approx(Engine.time_scale, 2.0), "%.2f" % Engine.time_scale)
	_select_time(100)
	_check("时间缩放能复原", is_equal_approx(Engine.time_scale, 1.0), "%.2f" % Engine.time_scale)


func _begin_infinite_ammo() -> void:
	var w := _gm._weapon()
	_mag_before = w.get_ammo()
	_shots_before = w.get_shot_count()
	w.infinite_ammo = true
	_gm._inf_ammo = true
	# 打之前先把弹匣压满，否则"弹匣没掉"没有说服力
	w.start_reload()


func _test_infinite_ammo() -> void:
	var w := _gm._weapon()
	w.infinite_ammo = false
	_gm._inf_ammo = false
	if not w.uses_ammo():
		_check("无限弹药（当前武器不用弹药，跳过）", true, w.get_weapon_name())
		return
	var shots := w.get_shot_count() - _shots_before
	_check("无限弹药：打了枪但弹匣不掉", shots > 0 and w.get_ammo() >= _mag_before,
		"shots=%d mag=%d (before %d)" % [shots, w.get_ammo(), _mag_before])


func _report_blocked(blocked: bool) -> void:
	var shots := _gm._weapon().get_shot_count() - _shots_before
	if blocked:
		_check("GM 面板确实打开了", GmPanel.is_open, str(GmPanel.is_open))
		_check("GM 面板打开时鼠标不开火", shots == 0, "shots=%d" % shots)
	else:
		_check("关掉 GM 面板后恢复开火", not GmPanel.is_open and shots > 0, "shots=%d" % shots)


# ---------------------------------------------------------------- 辅助


## 绿 = 绿色通道明显压过红蓝；默认灰白字 / 默认灰底都不满足
func _green_font(c: Control) -> bool:
	if c == null:
		return false
	var col := c.get_theme_color("font_color")
	return col.g > col.r + 0.2 and col.g > col.b + 0.2


func _green_bg(c: Control) -> bool:
	var sb := c.get_theme_stylebox("normal") as StyleBoxFlat
	return sb != null and sb.bg_color.g > sb.bg_color.r + 0.1


func _color_str(c: Control) -> String:
	return str(c.get_theme_color("font_color")) if c != null else "null"


func _bg_str(c: Control) -> String:
	var sb := c.get_theme_stylebox("normal") as StyleBoxFlat
	return str(sb.bg_color) if sb != null else "无"


func _find_button(text: String) -> Button:
	return _find_button_in(_gm, text)


func _find_button_in(node: Node, text: String) -> Button:
	if node is Button and (node as Button).text == text:
		return node as Button
	for c in node.get_children():
		var found := _find_button_in(c, text)
		if found != null:
			return found
	return null


func _select_category(cat: int) -> void:
	for i in _gm._cat_opt.item_count:
		if _gm._cat_opt.get_item_id(i) == cat:
			_gm._cat_opt.select(i)
			# 代码里 select() 在本引擎构建下不触发 item_selected，手动刷一次列表
			_gm._fill_items()
			return


func _select_time(step_id: int) -> void:
	for i in _gm._time_opt.item_count:
		if _gm._time_opt.get_item_id(i) == step_id:
			_gm._time_opt.select(i)
			_gm._apply_time_scale()
			return


## 先把一件装备的耐久打掉，再验"修好所有装备"能不能补回来。
func _repair_probe() -> void:
	for s in ItemDefs.SLOT_NAMES:
		var st := _gm._inv().equipment.get_stack(int(s))
		if st != null and st.data != null and st.data.max_durability > 0.0:
			st.durability = st.data.max_durability * 0.4
			return


func _all_repaired() -> bool:
	for s in ItemDefs.SLOT_NAMES:
		var st := _gm._inv().equipment.get_stack(int(s))
		if st != null and st.data != null and st.data.max_durability > 0.0 \
				and st.durability < st.data.max_durability:
			return false
	return true


func _mouse_button(index: int, pressed: bool) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = index
	ev.pressed = pressed
	Input.parse_input_event(ev)


func _check(name: String, ok: bool, detail := "") -> bool:
	_results.append(ok)
	print("[gm] %-28s %s  %s" % [name, "PASS" if ok else "FAIL", detail])
	return ok


func _finish() -> void:
	_done = true
	Engine.time_scale = 1.0
	var passed := 0
	for r in _results:
		if r as bool:
			passed += 1
	print("[gm] result: %d/%d passed" % [passed, _results.size()])
	get_tree().quit(0)
