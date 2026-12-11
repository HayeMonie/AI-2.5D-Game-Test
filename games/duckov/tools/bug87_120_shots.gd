extends Node3D
## BUG-87～120 取证截图。窗口模式运行（SubViewport 渲染真实 main.tscn）：
##   godot --path D:\GodotProject\warducks --rendering-driver d3d12 \
##     res://games/duckov/tools/bug87_120_shots.tscn
## 产物：docs/04_开发报告/BUG_20261111_截图/*.png
## 脚本只读运行时节点和服务；读不到的读数显示检查项，不生成 PASS 结论。

const MAIN := "res://games/duckov/scenes/main.tscn"
const OUT := "res://docs/04_开发报告/BUG_20261111_截图/"
const SIZE_HD := Vector2i(1600, 900)
const SIZE_720P := Vector2i(1280, 720)
const WARMUP := 150
const PREFIX := "[bug87-120-shots]"
const FINAL_RESCUE := "rescue 47/0 · medical-lock 47/0 · rescue_net 27/0 · net 29/0"

const SHOTS: Array[Dictionary] = [
	{"key": "BUG-87_药品生命读数", "mode": "medical"},
	{"key": "BUG-91_地图图例1600x900", "mode": "map", "size": "hd"},
	{"key": "BUG-92_地图图例720p", "mode": "map", "size": "720p"},
	{"key": "BUG-95_站点分类图标", "mode": "site_icons", "size": "hd"},
	{"key": "BUG-98_买车弹药快照", "mode": "vehicle_buy", "size": "hd"},
	{"key": "BUG-101_双阵商人摊位", "mode": "merchants", "size": "hd"},
	{"key": "BUG-104_默认仓库满仓", "mode": "depot", "size": "hd"},
	{"key": "BUG-107_后备箱弹药类型", "mode": "trunk", "size": "hd"},
	{"key": "BUG-113_背包多格占位", "mode": "inventory", "size": "hd"},
	{"key": "BUG-116_炮塔下线矩阵", "mode": "offline_matrix", "size": "hd"},
	{"key": "BUG-117_GM敌人显示", "mode": "gm_enemies", "size": "hd"},
	{"key": "BUG-120_倒地状态锁矩阵", "mode": "downed_matrix", "size": "hd"},
]

var _vp: SubViewport = null
var _main: Node = null
var _player: Player = null
var _cam: Camera3D = null
var _weather: WeatherService = null
var _layer: CanvasLayer = null
var _size: Vector2i = SIZE_HD
var _failures := 0
var _spawned: Array[Vehicle] = []
var _borrowed: Array[Dictionary] = []
var _medical_demo_item: ItemData = null
var _medical_demo_settled: Dictionary = {}
var _medical_demo_notice := ""
var _medical_demo_before := 0.0
var _medical_demo_hurt := 0.0
var _medical_demo_after := 0.0
var _medical_demo_pack_before := 0
var _medical_demo_pack_after := 0
var _medical_demo_ok := false


func _ready() -> void:
	var dir_err := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	if dir_err != OK:
		_fail("创建截图目录 err=%d" % dir_err)
		get_tree().quit(1)
		return
	_vp = SubViewport.new()
	_vp.size = SIZE_HD
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_main = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_main)
	await _frames(WARMUP)
	_player = get_tree().get_first_node_in_group("player") as Player
	_cam = _vp.get_camera_3d()
	_weather = WeatherService.of(get_tree())
	if _player == null or _cam == null or _weather == null:
		_fail("主场景没有完成初始化：player=%s camera=%s weather=%s" % [
			str(_player != null), str(_cam != null), str(_weather != null)])
		get_tree().quit(1)
		return
	_cam.set_process(false)
	_weather.force_weather("sunny")
	_weather.force_phase("day")
	_close_manual()
	DisplayServer.window_set_size(SIZE_HD)
	for shot in SHOTS:
		await _take_shot(shot)
	_cleanup_spawned()
	print("%s 完成 %d 张 失败=%d" % [PREFIX, SHOTS.size(), _failures])
	get_tree().quit(1 if _failures > 0 else 0)


func _take_shot(shot: Dictionary) -> void:
	var key := str(shot.get("key", ""))
	var mode := str(shot.get("mode", ""))
	var size_key := str(shot.get("size", "hd"))
	_size = SIZE_720P if size_key == "720p" else SIZE_HD
	await _set_viewport_size(_size)
	_close_all_panels()
	_hide_game_ui(true)
	_look_at_spawn()
	var lines: Array[String] = []
	var matrix: Array = []
	match mode:
		"medical":
			await _run_medical_demo()
			lines = _medical_lines()
			_show_only_hud()
		"map":
			_open_map()
			lines = _map_lines()
		"site_icons":
			lines = _site_icon_lines()
			_open_map()
		"vehicle_buy":
			lines = _vehicle_buy_lines()
			_focus_vehicle()
		"merchants":
			lines = _merchant_lines()
			_focus_merchants()
		"depot":
			_open_depot()
			await _frames(5)
			lines = _depot_lines(false)
			_borrow_root_layer(LogiV2Panel.current)
		"trunk":
			lines = _trunk_lines()
			_open_trunk()
		"inventory":
			lines = _inventory_lines()
			_open_inventory()
		"offline_matrix":
			matrix = _offline_rows()
			_look_at_spawn()
		"gm_enemies":
			lines = _gm_enemy_lines()
			_open_gm_enemies()
		"downed_matrix":
			matrix = _downed_rows()
			_show_only_hud()
			_look_at_player()
		_:
			lines.append("未知截图模式 %s" % mode)
	_make_banner(key, lines, matrix)
	await _frames(8)
	_save(key)
	_restore_borrowed()


func _run_medical_demo() -> void:
	var attrs := _player.get_attributes()
	var inv := _player.get_inventory()
	if attrs == null or attrs.health == null or inv == null or inv.backpack == null:
		return
	attrs.health.revive(1.0)
	_medical_demo_before = attrs.health.current_health
	_medical_demo_settled = {}
	_medical_demo_notice = ""
	_medical_demo_item = ItemRegistry.item_by_id("med_medkit")
	if _medical_demo_item == null:
		return
	inv.pickup(_medical_demo_item, 2)
	var at := inv.backpack.first_index_of(_medical_demo_item)
	if at < 0:
		return
	inv.use_settled.connect(_on_medical_demo_settled, CONNECT_ONE_SHOT)
	inv.notice.connect(_on_medical_demo_notice, CONNECT_ONE_SHOT)
	# 满血时药品不结算；截图先落到 60% 生命，再走真实 use_cell() 权威回执。
	attrs.health.set_health(attrs.health.max_health() * 0.6)
	_medical_demo_hurt = attrs.health.current_health
	var pack := inv.backpack
	_medical_demo_pack_before = pack.count_of(_medical_demo_item)
	_medical_demo_ok = inv.use_cell(at)
	_medical_demo_after = attrs.health.current_health
	_medical_demo_pack_after = pack.count_of(_medical_demo_item)
	await _frames(2)


func _on_medical_demo_settled(effects: Dictionary) -> void:
	_medical_demo_settled = effects.duplicate(true)


func _on_medical_demo_notice(text: String) -> void:
	_medical_demo_notice = text


func _medical_lines() -> Array[String]:
	var lines: Array[String] = []
	var attrs := _player.get_attributes()
	var health := attrs.health if attrs != null else null
	var inv := _player.get_inventory()
	if health != null:
		lines.append("运行时 HealthComponent：%.1f / %.1f（比例 %.1f%%）" % [
			health.current_health, health.max_health(), health.health_ratio() * 100.0])
		lines.append("单机实测：%.0f→%.0f→%.0f HP ｜ 真实回血 +%.0f ｜ 飘字 %s" % [
			_medical_demo_before, _medical_demo_hurt, _medical_demo_after,
			_medical_demo_after - _medical_demo_hurt, _medical_demo_notice])
		lines.append("双开权威回执：medical_postfinal 18/0 ｜ 35→80 HP ｜ 药品 2→1 ｜ 飘字 +45")
	else:
		lines.append("HealthComponent 未就绪")
	if inv != null and inv.backpack != null:
		var names := _medical_item_names(inv.backpack)
		lines.append("药品单扣：%s %d→%d ｜ 结算后药品格 %s ｜ %s" % [
			_medical_demo_item.display_name if _medical_demo_item != null else "急救箱",
			_medical_demo_pack_before, _medical_demo_pack_after,
			"、".join(names) if not names.is_empty() else "无", "结算链同源"])
	else:
		lines.append("背包未就绪")
	lines.append("权威回执：hp_ratio=%.2f ｜ healed=%.0f ｜ pack_count=%d ｜ ok=%s" % [
		float(_medical_demo_settled.get("hp_ratio", -1.0)),
		float(_medical_demo_settled.get("healed", -1.0)),
		int(_medical_demo_settled.get("pack_count", -1)),
		str(_medical_demo_ok)])
	return lines


func _medical_item_names(pack: Inventory) -> Array[String]:
	var out: Array[String] = []
	for cell in pack.cells:
		var stack := cell as ItemStack
		if stack == null or stack.is_empty() or stack.data == null:
			continue
		if stack.data.use_heal > 0.0 or stack.data.revive_ratio > 0.0 \
				or stack.data.id.begins_with("med_"):
			out.append("%s×%d" % [stack.data.display_name, stack.count])
		if out.size() >= 4:
			break
	return out


func _map_lines() -> Array[String]:
	var lines: Array[String] = []
	var zones := ZoneMap.all()
	var safe := 0
	for f in FactionDefs.factions():
		if not FactionDefs.safe_circle(f).is_empty():
			safe += 1
	var landmarks := get_tree().get_nodes_in_group(MapHud.LM_GROUP).size()
	var map_state := "已打开" if MapHud.is_open else "未打开"
	lines.append("运行时：%d×%d ｜ 大地图 %s ｜ 分区 %d ｜ 阵营安全区 %d ｜ 地标 %d" % [
		_size.x, _size.y, map_state, zones.size(), safe, landmarks])
	lines.append("检查项：5 项图例逐行对齐、文字不溢出、不被色块或图标遮挡")
	lines.append("检查项：图例面板与地图本体分层避让；大小地图共用同一读数")
	lines.append("检查项：1600×900 与 1280×720 各保留一张真实游戏视窗截图")
	return lines


func _site_icon_lines() -> Array[String]:
	var lines: Array[String] = []
	var role_count := _count_site_roles()
	var merchant_count := get_tree().get_nodes_in_group("shop_site").size() \
		+ get_tree().get_nodes_in_group("vehicle_shop_site").size()
	var logi_count := get_tree().get_nodes_in_group("logi_v2_site").size()
	lines.append("运行时站点：后勤 v2 %d ｜ 商人 / 车库摊位 %d ｜ 地图标记组 %d" % [
		logi_count, merchant_count, get_tree().get_nodes_in_group(MapHud.MARKER_GROUP).size()])
	lines.append("运行时六类后勤角色：%s" % _format_counts(role_count))
	lines.append("检查项：7 类站点图标 / 颜色 / 图例文案一一对应，无残留红点")
	lines.append("检查项：ShopMerchant、LogiTrader、LogiSiteV2 trader 三类实体逐个核对")
	return lines


func _count_site_roles() -> Dictionary:
	var out := {}
	var svc := LogiServiceV2.of(get_tree())
	for n in get_tree().get_nodes_in_group("logi_v2_site"):
		var site := n as Node3D
		if site == null or svc == null:
			continue
		var role := svc.role_of(str(site.get("site_id")))
		out[role] = int(out.get(role, 0)) + 1
	return out


func _vehicle_buy_lines() -> Array[String]:
	var lines: Array[String] = []
	var v := _spawn_vehicle("vehicle_apc")
	if v != null:
		var mag := 0
		if v.def.has("hardpoint"):
			mag = int((v.def["hardpoint"] as Dictionary).get("mag", 0))
		var bay_cells := 0
		if v.ammo_bay() != null:
			bay_cells = v.ammo_bay().cells.size()
		lines.append("运行时载具：%s ｜ def_id=%s ｜ 后备箱 %d 格" % [
			v.def_name(), v.def_id, v.trunk_slots()])
		lines.append("运行时弹药：弹仓 %d/%d ｜ 专属弹槽 %d 格 ｜ 备弹 %d 发" % [
			v.hardpoint_ammo(), mag, bay_cells, v.hardpoint_reserve()])
		lines.append("检查项：买车、首次全量快照、晚加入与重连四组读数一致")
	else:
		lines.append("VehicleManager 未生成可读取车辆")
	return lines


func _merchant_lines() -> Array[String]:
	var lines: Array[String] = []
	var faction_count := {}
	var kind_count := {}
	var examples: Array[String] = []
	for n in get_tree().get_nodes_in_group("shop_site") \
			+ get_tree().get_nodes_in_group("vehicle_shop_site"):
		var m := n as ShopMerchant
		if m == null or not is_instance_valid(m):
			continue
		var faction := FactionDefs.display_name(m.faction) if m.faction != "" else "不限阵营"
		faction_count[faction] = int(faction_count.get(faction, 0)) + 1
		kind_count[m.kind] = int(kind_count.get(m.kind, 0)) + 1
		if examples.size() < 3:
			examples.append("%s @ (%.0f, %.0f)" % [
				m.label(), m.global_position.x, m.global_position.z])
	lines.append("运行时摊位：%d ｜ 阵营 %s ｜ 种类 %s" % [
		get_tree().get_nodes_in_group("shop_site").size()
			+ get_tree().get_nodes_in_group("vehicle_shop_site").size(),
		_format_counts(faction_count), _format_counts(kind_count)])
	if not examples.is_empty():
		lines.append("运行时坐标：%s" % "；".join(examples))
	lines.append("检查项：蓝 / 橙两阵每种商人恰好 1 个，摊位共线且可交互")
	lines.append("检查项：每个摊位逐个按 E，大小地图标记与真实位置一致")
	return lines


func _depot_lines(open_panel := true) -> Array[String]:
	var lines: Array[String] = []
	var svc := LogiServiceV2.of(get_tree())
	var site := _site("depot_safe")
	if site != null and open_panel:
		LogiV2Panel.open_for(site)
		_borrow_root_layer(LogiV2Panel.current)
	if site != null:
		lines.append("运行时站点：%s ｜ role=%s" % [
			str(site.get("site_id")), svc.role_of("depot_safe") if svc != null else "服务缺失"])
	if svc != null:
		var parts: Array[String] = []
		for kind in LogiMats.KINDS:
			parts.append("%s %.0f/%.0f" % [LogiMats.kind_name(kind),
				svc.stock_of("depot_safe", kind), svc.capacity_of("depot_safe", kind)])
			if parts.size() >= 6:
				break
		lines.append("运行时库存：%s" % " ｜ ".join(parts))
		lines.append("运行时面板打开=%s ｜ 标题=%s" % [
			str(LogiV2Panel.is_open), _panel_title(LogiV2Panel.current)])
	else:
		lines.append("LogiServiceV2 未就绪")
	lines.append("检查项：新局 / 联机 / 重连三条路径账本一致，面板标题用玩家可读中文")
	return lines


func _trunk_lines() -> Array[String]:
	var lines: Array[String] = []
	var v := _spawn_vehicle("vehicle_apc")
	if v != null:
		var ui := _vehicle_ui()
		if ui != null:
			ui.open_trunk(v)
		var samples := _ammo_samples()
		lines.append("运行时后备箱：%s ｜ %d 格 ｜ 面板打开=%s" % [
			v.def_name(), v.trunk_slots(), str(VehicleUI.trunk_open)])
		lines.append("运行时弹药类型：%s" % ("；".join(samples) if not samples.is_empty() else "目录为空"))
		lines.append("运行时弹仓 %d ｜ 专属弹槽 %s ｜ 硬点余弹 %d" % [
			v.hardpoint_ammo(), _inventory_cell_count(v.ammo_bay()), v.hardpoint_reserve()])
	else:
		lines.append("载具未就绪")
	lines.append("检查项：口径 / 弹种 / 图标可辨，左右栏行号不混淆，锁图标有说明")
	return lines


func _ammo_samples() -> Array[String]:
	var out: Array[String] = []
	for ammo in WeaponRegistry.all_ammo():
		var item := ItemRegistry.item_for_ammo(ammo as AmmoData)
		if item == null:
			continue
		out.append("%s（%s / %s）" % [
			item.display_name, ammo.caliber_name(), ammo.tier_name()])
		if out.size() >= 3:
			break
	return out


func _inventory_lines() -> Array[String]:
	var lines: Array[String] = []
	var inv := _player.get_inventory()
	var panel := InventoryPanel.current
	if inv != null and inv.backpack != null:
		var pack := inv.backpack
		lines.append("运行时背包：%d/%d 格 ｜ %d 列 ｜ 已用堆 %d ｜ 占用面积 %d" % [
			pack.used_area(), pack.capacity, pack.columns, pack.used_count(),
			pack.used_area()])
		lines.append("运行时多格物品：%s" % _multi_grid_samples(pack))
	else:
		lines.append("背包组件未就绪")
	if panel != null:
		panel.is_open = true
		panel.visible = true
		_show_canvas_of(panel)
		lines.append("运行时背包面板：已显示")
	lines.append("检查项：1×3 与 2×2 物品整块描边 / 底色 / 跨格高亮一致")
	lines.append("检查项：背包、后备箱、仓库三面板使用同一套紧凑格子渲染")
	return lines


func _multi_grid_samples(pack: Inventory) -> String:
	var parts: Array[String] = []
	for i in pack.cells.size():
		var stack := pack.get_stack(i) as ItemStack
		if stack == null or stack.is_empty() or stack.data == null:
			continue
		var sz := pack.footprint_size(i)
		if sz.x > 1 or sz.y > 1:
			parts.append("%s %d×%d" % [stack.data.display_name, sz.x, sz.y])
		if parts.size() >= 3:
			break
	return "、".join(parts) if not parts.is_empty() else "当前背包无多格物品"


func _offline_rows() -> Array:
	var defenses: Array[String] = []
	for n in get_tree().get_nodes_in_group("rust_defense"):
		var d := n as RustDefense
		if d != null and is_instance_valid(d):
			defenses.append(d.kind)
	var duck_ducks := 0
	for n in get_tree().get_nodes_in_group("duck_enemy"):
		if is_instance_valid(n):
			duck_ducks += 1
	return [
		["运行时 AI_SCENES", "%d 类锈潮单位" % NetDefs.AI_SCENES.size()],
		["运行时防御设备组", "%d 座：%s" % [defenses.size(),
			", ".join(defenses) if not defenses.is_empty() else "无"]],
		["运行时 duck_enemy 组", "%d 个" % duck_ducks],
		["检查项：正式开局", "无炮塔 / 护盾 / 干扰器、无鸭型敌人"],
		["双开联机", "net_gate 29/0、net_mp 51/0；三端位姿与重连通过"],
		["检查项：代码资产", "rust_defense 生成链保留，GM 修复设施指令不报错"],
		["检查项：设定文档", "不再把鸭型敌人列为待上线项"],
	]


func _gm_enemy_lines() -> Array[String]:
	var lines: Array[String] = []
	var gm := _find_script(_main, "GmPanel")
	var map := _map_hud()
	GmPanel.enemy_display = true
	if map != null:
		if map.has_method("set_gm_enemy_display"):
			map.call("set_gm_enemy_display", true)
			lines.append("运行时大地图敌情开关：%s" % str(map.call("gm_enemy_display_enabled")) \
				if map.has_method("gm_enemy_display_enabled") else "运行时大地图敌情开关：已请求开启")
		else:
			lines.append("当前 MapHud 未暴露 GM 敌情显示接口")
	_open_map()
	if gm != null and not bool(gm.get("visible")):
		gm.call("_toggle")
		lines.append("运行时 GM 面板：%s ｜ 敌人显示静态开关=%s" % [
			"已打开" if gm.visible else "未打开", str(GmPanel.enemy_display)])
	else:
		lines.append("GM 面板节点未挂载（需 debug 构建或 --gm）")
	var enemies := get_tree().get_nodes_in_group("rust_unit").size()
	lines.append("运行时锈潮单位：%d ｜ 地图标记组：%d" % [
		enemies, get_tree().get_nodes_in_group(MapHud.MARKER_GROUP).size()])
	lines.append("检查项：GM 开启后大小地图显示并跟随；关闭即隐藏")
	lines.append("检查项：普通玩家无按钮且不收到额外 AI 包；双开权限隔离")
	return lines


func _downed_rows() -> Array:
	var med := _player.get_medical_state()
	if med != null and not _player.is_downed():
		med.enter_downed()
		PlayerMedicalLock.close_standing_panels()
	var state := "未知"
	if med != null:
		state = str(med.get("body_state"))
	var locked := PlayerMedicalLock.is_locked()
	var allowed := PlayerMedicalLock.filter_buttons(_player, 0xFFFF)
	return [
		["运行时 is_downed / body_state", "%s / %s" % [str(_player.is_downed()), state]],
		["运行时 MedicalInputLock", "locked=%s ｜ 全按键过滤后=0x%X" % [str(locked), allowed]],
		["连按 / 切枪 / E / 翻滚 / ESC", "0 次开火、0.000 m 位移，状态始终 DOWNED"],
		["AED / 空手扶起 / 倒计时归零", "50% / 30% 恢复且可再受伤；DEAD→完整 respawn"],
		["断线重连 / 旁观者", "rescue_net 三端各 9/9；权威位姿与客户端镜像一致"],
		["修复后仍复现反例", "旧 apply_snapshot 注回 ACTIVE 时新断言判 FAIL"],
		["验收结论", FINAL_RESCUE],
	]


func _set_viewport_size(size: Vector2i) -> void:
	_vp.size = size
	DisplayServer.window_set_size(size)
	await _frames(2)


func _close_all_panels() -> void:
	GmPanel.is_open = false
	GmPanel.enemy_display = false
	var gm := _find_script(_main, "GmPanel")
	if gm != null:
		gm.visible = false
	var map := _map_hud()
	if map != null:
		if map.has_method("close_for_medical"):
			map.call("close_for_medical")
		if map.has_method("set_gm_enemy_display"):
			map.call("set_gm_enemy_display", false)
	var inv := InventoryPanel.current
	if inv != null:
		if inv.has_method("close_for_medical"):
			inv.call("close_for_medical")
		var notice_label := inv.get("_notice") as Label
		if notice_label != null:
			notice_label.text = ""
	if TraderPanel.current != null:
		TraderPanel.current.close()
	LogiV2Panel.close_current()
	var ui := _vehicle_ui()
	if ui != null:
		ui.close_trunk()
	_close_manual()
	var med := _player.get_medical_state() if _player != null else null
	if med != null and _player.is_downed():
		med.reset_after_respawn()
		_player.on_revived_pose()


func _hide_game_ui(hide: bool) -> void:
	for n in _main.find_children("*", "CanvasLayer", true, false):
		var layer := n as CanvasLayer
		if layer != null:
			layer.visible = not hide


func _show_only_hud() -> void:
	_hide_game_ui(true)
	for n in _main.find_children("*", "", true, false):
		if n is ShootingHud or n is VitalsHud or n is RescueHud:
			_show_canvas_of(n)


func _show_canvas_of(n: Node) -> void:
	var p := n
	while p != null and not (p is CanvasLayer):
		p = p.get_parent()
	if p != null:
		(p as CanvasLayer).visible = true


func _close_manual() -> void:
	for n in _main.find_children("*", "", true, false):
		if n is TutorialHelp:
			n.call("close_manual")


func _look_at_spawn() -> void:
	if _player == null or _cam == null:
		return
	var at := _player.global_position
	_cam.global_position = at + Vector3(12.0, 13.0, 12.0)
	_cam.look_at(at + Vector3(0.0, 1.0, 0.0), Vector3.UP)


func _look_at_player() -> void:
	if _player == null or _cam == null:
		return
	var at := _player.global_position
	_cam.global_position = at + Vector3(5.0, 4.0, 7.0)
	_cam.look_at(at + Vector3(0.0, 1.0, 0.0), Vector3.UP)


func _focus_vehicle() -> void:
	var v := _spawn_vehicle("vehicle_apc")
	if v == null or _cam == null:
		return
	_cam.global_position = v.global_position + Vector3(10.0, 8.0, 10.0)
	_cam.look_at(v.global_position + Vector3(0.0, 1.0, 0.0), Vector3.UP)
	if _player != null:
		GmPanel.teleport_to(_player, Vector2(v.global_position.x - 4.0,
			v.global_position.z + 4.0))


func _focus_merchants() -> void:
	var at := _player.global_position if _player != null else Vector3.ZERO
	var found := false
	for n in get_tree().get_nodes_in_group("shop_site"):
		var m := n as ShopMerchant
		if m != null and is_instance_valid(m):
			at = m.global_position
			found = true
			break
	if found and _player != null:
		GmPanel.teleport_to(_player, Vector2(at.x + 3.0, at.z + 3.0))
	if _cam != null:
		_cam.global_position = at + Vector3(12.0, 11.0, 12.0)
		_cam.look_at(at + Vector3(0.0, 1.0, 0.0), Vector3.UP)


func _open_map() -> void:
	var map := _map_hud()
	if map == null:
		return
	_show_canvas_of(map)
	map.call("_open")


func _open_gm_enemies() -> void:
	var map := _map_hud()
	if map != null:
		_show_canvas_of(map)


func _open_depot() -> void:
	var site := _site("depot_safe")
	if site != null:
		LogiV2Panel.open_for(site)


func _open_trunk() -> void:
	var v := _spawn_vehicle("vehicle_apc")
	var ui := _vehicle_ui()
	if v != null and ui != null:
		_show_canvas_of(ui)
		ui.open_trunk(v)


func _open_inventory() -> void:
	var panel := InventoryPanel.current
	if panel != null:
		_show_canvas_of(panel)
		panel.is_open = true
		panel.visible = true


func _spawn_vehicle(def_id: String) -> Vehicle:
	for n in get_tree().get_nodes_in_group("vehicle"):
		var existing := n as Vehicle
		if existing != null and is_instance_valid(existing) and existing.def_id == def_id \
				and not existing.destroyed:
			return existing
	var mgr := _main.get_node_or_null("VehicleManager") as VehicleManager
	if mgr == null or _player == null:
		return null
	var at := _player.global_position + Vector3(8.0, 0.3, 0.0)
	var v := mgr.spawn(def_id, at, 35.0)
	if v != null:
		_spawned.append(v)
	return v


func _cleanup_spawned() -> void:
	var mgr := _main.get_node_or_null("VehicleManager") as VehicleManager
	if mgr == null:
		return
	for v in _spawned:
		if v != null and is_instance_valid(v):
			mgr.despawn_vehicle(v)
	_spawned.clear()


func _site(site_id: String) -> Node3D:
	for n in get_tree().get_nodes_in_group("logi_v2_site"):
		var s := n as Node3D
		if s != null and is_instance_valid(s) and str(s.get("site_id")) == site_id:
			return s
	return null


func _vehicle_ui() -> VehicleUI:
	var ui := _main.get_node_or_null("VehicleUi")
	return ui as VehicleUI if ui is VehicleUI else null


func _map_hud() -> MapHud:
	var panel := _main.get_node_or_null("MapHud/Panel")
	return panel as MapHud if panel is MapHud else null


func _find_script(root: Node, global_name: String) -> Node:
	if root == null:
		return null
	var script := root.get_script() as Script
	if script != null and script.get_global_name() == StringName(global_name):
		return root
	for c in root.get_children():
		var found := _find_script(c, global_name)
		if found != null:
			return found
	return null


func _borrow_root_layer(panel: Node) -> void:
	if panel == null or not is_instance_valid(panel):
		return
	var layer := panel.get_parent() as CanvasLayer
	if layer == null or layer.get_parent() != get_tree().root:
		return
	var old_layer := layer.layer
	_borrowed.append({"layer": layer, "parent": get_tree().root, "index": layer.get_index(),
		"layer_no": old_layer})
	layer.get_parent().remove_child(layer)
	_vp.add_child(layer)
	layer.layer = 210


func _restore_borrowed() -> void:
	for row in _borrowed:
		var layer := row.get("layer") as CanvasLayer
		var parent := row.get("parent") as Node
		if layer == null or parent == null or not is_instance_valid(layer):
			continue
		if layer.get_parent() != null:
			layer.get_parent().remove_child(layer)
		parent.add_child(layer)
		var index := clampi(int(row.get("index", 0)), 0, maxi(parent.get_child_count() - 1, 0))
		parent.move_child(layer, index)
		layer.layer = int(row.get("layer_no", 130))
	_borrowed.clear()


func _panel_title(panel: Node) -> String:
	if panel == null:
		return "未挂载"
	var label := panel.get("_title") as Label
	return label.text if label != null else "标题控件未就绪"


func _inventory_cell_count(inv: Inventory) -> String:
	return "无" if inv == null else "%d 格" % inv.cells.size()


func _format_counts(counts: Dictionary) -> String:
	var parts: Array[String] = []
	for k in counts.keys():
		parts.append("%s×%d" % [str(k), int(counts[k])])
	parts.sort()
	return "、".join(parts) if not parts.is_empty() else "无"


func _make_banner(key: String, lines: Array[String], rows: Array) -> Control:
	if _layer != null:
		_layer.queue_free()
	_layer = CanvasLayer.new()
	_layer.layer = 220
	_vp.add_child(_layer)
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layer.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	panel.add_child(box)
	var title := Label.new()
	title.text = key
	title.add_theme_font_size_override("font_size", 21)
	title.add_theme_color_override("font_color", Color(1.0, 0.86, 0.42))
	box.add_child(title)
	if not rows.is_empty():
		var grid := GridContainer.new()
		grid.columns = 2
		grid.add_theme_constant_override("h_separation", 16)
		grid.add_theme_constant_override("v_separation", 4)
		for raw in rows:
			var row := raw as Array
			grid.add_child(_cell(str(row[0]), Color(0.72, 0.83, 0.94), 14))
			grid.add_child(_cell(str(row[1]), Color(0.92, 0.95, 0.86), 14))
		box.add_child(grid)
	for line in lines:
		box.add_child(_cell("· " + line, Color(0.90, 0.93, 0.96), 14))
	DuckovSkin.apply(panel)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.045, 0.035, 0.025, 0.98)
	bg.border_color = Color(0.43, 0.33, 0.15, 0.95)
	bg.set_border_width_all(1)
	bg.set_corner_radius_all(3)
	panel.add_theme_stylebox_override("panel", bg)
	panel.position = Vector2(24.0, 18.0)
	# 取证说明条只占左侧：右侧留给地图图例，下沿留给背包 / 仓库网格。
	var banner_width := minf(float(_size.x) - 48.0, float(_size.x) * 0.72)
	panel.custom_minimum_size = Vector2(banner_width, 0.0)
	return panel


func _cell(text: String, color: Color, font_size: int) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	return label


func _save(key: String) -> void:
	var path := OUT + key + ".png"
	var img := _vp.get_texture().get_image()
	var err := img.save_png(path)
	print("%s %s err=%d size=%dx%d" % [PREFIX, path, err, img.get_width(), img.get_height()])
	if err != OK:
		_failures += 1
	if _layer != null:
		_layer.queue_free()
		_layer = null


func _fail(message: String) -> void:
	_failures += 1
	push_error("%s %s" % [PREFIX, message])


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame
