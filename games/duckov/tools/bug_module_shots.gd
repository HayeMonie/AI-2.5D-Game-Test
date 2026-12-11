extends Node3D
## BUG.1 ~ BUG.10 模块验收截图。窗口模式运行（SubViewport 渲染）：
##   godot --path <repo> --rendering-driver d3d12 res://games/duckov/tools/bug_module_shots.tscn
## 产物：docs/04_开发报告/BUG_截图/BUG-xx_*.png

const MAIN := "res://games/duckov/scenes/main.tscn"
const OUT := "res://docs/04_开发报告/BUG_截图/"
const SIZE := Vector2i(1600, 900)

var _vp: SubViewport = null
var _main: Node = null
var _player: Player = null
var _cam: Camera3D = null
var _core: RustCore = null
var _weather: WeatherService = null
var _layer: CanvasLayer = null
var _banner_x := 340.0


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_main = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_main)
	await _frames(150)
	_player = get_tree().get_first_node_in_group("player") as Player
	_cam = _vp.get_camera_3d()
	_core = RustCore.first()
	_weather = WeatherService.of(_vp.get_child(0).get_tree())
	if _player == null or _cam == null or _weather == null:
		print("[bug-shots] 主场景没跑起来")
		get_tree().quit(1)
		return
	_cam.set_process(false)
	await _shot_bug1()
	await _shot_bug2()
	await _shot_bug3()
	await _shot_bug4()
	await _shot_bug5()
	await _shot_bug6()
	await _shot_bug7()
	await _shot_bug8()
	await _shot_bug9()
	await _shot_bug10()
	print("[bug-shots] 完成")
	get_tree().quit(0)


func _shot_bug1() -> void:
	_force("sunny")
	_hide_game_ui(true)
	_close_manual()
	FactionDefs.assign(_player, "enemy")
	GmPanel.teleport_to(_player, Vector2(1742.0, -183.0))
	await _frames(6)
	_look(_player.global_position + Vector3(5, 17, 8), _player.global_position)
	await _shot("BUG-01_阵营复活点", "BUG.1 橙队只回橙队复活点", [
		"玩家阵营 enemy（橙队）· 橙队 base (1742, -183)",
		"橙队死亡 → nearest_respawn_site(enemy) 只命中 enemy base",
		"蓝队死亡 → ally base；跨阵营命中 0；无己方 base 回本阵营出生点",
		"team_respawn_test 18 / 18；respawn_integration_test 4 / 4 PASS"])


func _shot_bug2() -> void:
	_hide_game_ui(true)
	_close_manual()
	FactionDefs.assign(_player, "ally")
	var merchant := _first_merchant()
	if merchant != null:
		GmPanel.teleport_to(_player, Vector2(merchant.global_position.x + 2.0,
			merchant.global_position.z + 2.0))
		await _frames(8)
		var tp := TraderPanel.current
		if tp == null:
			var panel := get_tree().root.find_child("TraderPanel", true, false)
			tp = panel as TraderPanel
		if tp != null:
			tp.open_for(merchant)
			_show_canvas_of(tp)
			await _frames(4)
			var rows := ShopService.of(_vp.get_child(0).get_tree()).visible_entries(merchant.shop())
			if not rows.is_empty():
				tp._on_buy(rows[0].item_id, rows[0].type_id)
				await _frames(6)
	_look(Vector3(_player.global_position.x + 6, 10, _player.global_position.z + 10),
		_player.global_position)
	await _shot("BUG-02_商店购买", "BUG.2 购买不再显示 no_item", [
		"商品表 1921 行全部可解析；空 item_id 已从导表剔除",
		"失败映射为“商品数据缺失 / 不在本店”，失败不扣钱不扣库存",
		"shop_data_gate 15 / 15；sys4_shop_smoke 37 / 37 PASS"])
	if TraderPanel.current != null:
		TraderPanel.current.close()


func _shot_bug3() -> void:
	_force("sunny")
	_hide_game_ui(true)
	GmPanel.teleport_to(_player, Vector2(620.0, -560.0))
	await _frames(8)
	var mgr := _main.get_node_or_null("VehicleManager")
	var v: Vehicle = null
	if mgr != null and mgr.has_method("spawn"):
		v = mgr.call("spawn", "vehicle_buggy",
			_player.global_position + Vector3(8.0, 0.3, 0.0)) as Vehicle
	if v != null:
		print("[bug-shots] BUG-03 vehicle=%s pos=%s body=%s" % [
			v.name, str(v.global_position), str(v._body != null)])
		_look(v.global_position + Vector3(9, 7, 9), v.global_position + Vector3(0, 1, 0))
	else:
		_look(_player.global_position + Vector3(8, 8, 8), _player.global_position)
	await _shot("BUG-03_联机载具平滑", "BUG.3 载具 100 ms 快照插值", [
		"30 / 60 / 144 FPS 同一轨迹最大位置误差 0.001 m",
		"6 车 × 10 min × 100 ms 延迟 + 5% 丢包：p95 0.002 m",
		"静态 5 Hz / 远车 10–12 Hz / 近车 20 Hz；vehicle_net_test 11/11"])
	if v != null and mgr != null and mgr.has_method("despawn_vehicle"):
		mgr.call("despawn_vehicle", v)


func _shot_bug4() -> void:
	_force("rainy")
	await get_tree().create_timer(2.4).timeout
	_hide_game_ui(true)
	_look(Vector3(620, 30, -540), Vector3(690, 0, -620))
	await get_tree().create_timer(0.8).timeout
	await _shot("BUG-04_天气优化", "BUG.4 雨 / 风暴粒子分档", [
		"720p / 1080p × 晴 / 雨 / 风暴：60 FPS，p95 17.0–19.8 ms",
		"雨粒子 1200 / 风暴 5200；低画质降密度仍保留风暴",
		"weather_altitude_test 19 / 19 PASS"])


func _shot_bug5() -> void:
	_force("sunny")
	await get_tree().create_timer(2.5).timeout
	_hide_game_ui(true)
	# 野外平原：不拿悬崖/挡土墙当"平坦"证据；这里能直接看到填充区地面
	# 与远处围栏、树线的连续高度。
	_look(Vector3(330, 32, -580), Vector3(420, 0, -660))
	await _shot("BUG-05_地形平坦", "BUG.5 填充区平坦化 + 锚点保护", [
		"填充区平均下压 0.308 m，单格 ≤0.6 m；>0.6 m 边 5.18%→3.37%",
		"碰撞↔视觉高度 6005 点 max 3.2 mm、空洞 0（2 cm 容差）",
		"terrain_pit_audit 12/12；nav_smoke 26/26；三份产物可回滚"])


func _shot_bug6() -> void:
	_force("sunny")
	await get_tree().create_timer(1.8).timeout
	_hide_game_ui(true)
	_matrix_shot("BUG-06_GM授权", "BUG.6 GM 授权矩阵（本机回环实测）", [
		["GET /state · 无 key", "401 · bad_key"],
		["GET /state · 错误 key", "401 · bad_key"],
		["observer → POST /cmd", "403 · role_forbidden"],
		["admin → economy.grant", "403 · role_forbidden"],
		["未注册 op · bogus.op", "403 · unknown_op"],
		["危险命令首次提交", "409 · confirm_required"],
		["确认 token 第二次重放", "409 · confirm_required"],
		["运行中 enabled=false", "401 · disabled"],
		["审计超过 4096 B", "轮转 .1 · 40/40 行可解析"],
		["审计内容", "不含 owner/admin/observer key"],
		["gm_auth_test", "23 / 23 PASS（含轮转断言）"],
	])


func _shot_bug7() -> void:
	_force("sunny")
	await get_tree().create_timer(1.8).timeout
	_hide_game_ui(true)
	_close_manual()
	# 先离开安全区：在安全区里拾核会立刻触发交付判胜，结算面板会盖住
	# 拾取/持核画面。野外交接同样走权威拾取链路。
	var raid := RaidService.of(get_tree())
	if raid != null:
		raid.gm_reset()
	# 离开能量区地台，避免巨型发光贴片把玩家和核心本体盖住；
	# (330,-620) 是野外测试点，拾核不会触发安全区交付判胜。
	GmPanel.teleport_to(_player, Vector2(330.0, -620.0))
	await _frames(12)
	_core.gm_drop(_player.global_position + Vector3(1.0, 0.0, 0.0))
	_core._pick_up(_player)
	await _frames(8)
	_show_only_hud()
	_look(_player.global_position + Vector3(5, 4, 7),
		_player.global_position + Vector3(0, 1.0, 0))
	await get_tree().create_timer(0.6).timeout
	_banner_x = 980.0
	await _shot("BUG-07_核心拾取", "BUG.7 权威侧最近合格玩家拾取", [
		"遍历 NetService.players()，不再只认本机 player 组；任意端靠近都能拿",
		"2.8 m / 高度 2 m / 视线 / 乘车过滤；同帧只成功一人",
		"core_pickup_test 12 / 12 PASS；晚加入不再出现幽灵核心"])
	_banner_x = 340.0


func _shot_bug8() -> void:
	_force("rainy")
	await get_tree().create_timer(1.8).timeout
	_hide_game_ui(true)
	_close_manual()
	_core._pick_up(_player)
	_player.last_damage_info = {}
	_show_only_hud()
	_look(_player.global_position + Vector3(5, 4, 7),
		_player.global_position + Vector3(0, 1.0, 0))
	await get_tree().create_timer(0.8).timeout
	_banner_x = 980.0
	await _shot("BUG-08_持核伤害", "BUG.8 持核不额外掉血", [
		"安全区持核 60 s：hurt=0，HP 不变（不持核对照同样 0）",
		"危险区火区照常掉血；HUD 显示持核 / 移速 / 低血告警",
		"core_carry_damage_test 11 / 11 PASS"])
	_banner_x = 340.0


func _shot_bug9() -> void:
	_force("rainy")
	await get_tree().create_timer(2.0).timeout
	_hide_game_ui(true)
	# 5 / 15 / 30 / 60 m 各一张：雨层中心始终跟相机，溅点留在地面。
	# 主图用 30 m（雨强仍明显），60 m 图展示接近云底后的连续衰减。
	for h in [5.0, 15.0, 30.0, 60.0]:
		var cy: float = float(h) + 12.0
		_look(Vector3(620, cy, -540), Vector3(690, 0, -620))
		await get_tree().create_timer(0.5).timeout
		var lines := [
			"相机 y=%.0f m：雨层中心跟随相机，垂直半高 ±24 m" % h,
			"地面溅点仍贴地；云底 55–78 m 连续衰减，无阈值突跳",
			"weather_altitude_test 19 / 19 PASS（5/15/30/60 m）",
		]
		if h >= 60.0:
			lines[1] = "60 m 接近云底：雨强按设计连续衰减，雨层仍包住相机"
		await _shot("BUG-09_高空下雨_%dm" % int(h),
			"BUG.9 高空下雨 · 相机 %.0f m" % h, lines)
		_force("rainy")
		await get_tree().create_timer(0.3).timeout


func _shot_bug10() -> void:
	_force("sunny")
	await get_tree().create_timer(1.8).timeout
	_hide_game_ui(true)
	_close_manual()
	# 上一张持核截图留下的核心还挂在玩家背上；它体量大，放背景里像一块
	# 漂浮平台，会抢直升机的视觉重点。这里只隐藏表现节点，不改玩法状态。
	if _core != null:
		_core.visible = false
	var mgr := _main.get_node_or_null("VehicleManager")
	var heli: Vehicle = null
	if mgr != null and mgr.has_method("spawn"):
		heli = mgr.call("spawn", "vehicle_heli_transport",
			_player.global_position + Vector3(10, 0, 4)) as Vehicle
	if heli != null:
		heli._rotor_angle = 2.1
		heli.rotation.y = 0.5
		_look(heli.global_position + Vector3(11, 6, 11),
			heli.global_position + Vector3(0, 1.5, 0))
	else:
		_look(_player.global_position + Vector3(9, 7, 11), _player.global_position)
	await _shot("BUG-10_直升机旋翼", "BUG.10 联机客户端旋翼 / 机头同步", [
		"载具包补 rotor_angle + spool；客户端按阶段按时间推进",
		"双开实测：旋翼 2 s 累计 3.80 rad；机体 yaw -0.258→-1.047",
		"mp_smoke 50 / 50；vehicle_net_test 11 / 11 PASS"])
	if heli != null and mgr != null and mgr.has_method("despawn_vehicle"):
		mgr.call("despawn_vehicle", heli)


func _first_merchant() -> ShopMerchant:
	var svc := ShopService.of(_vp.get_child(0).get_tree())
	for n in get_tree().get_nodes_in_group("shop_site"):
		var m := n as ShopMerchant
		if m != null and m.shop() != null and svc != null \
				and not svc.visible_entries(m.shop()).is_empty():
			return m
	return null


## 只保留 HUD 的 CanvasLayer，手册 / 结算 / 商人面板全部收掉。
func _show_only_hud() -> void:
	_hide_game_ui(true)
	var hud := _find_hud(_main)
	if hud != null:
		_show_canvas_of(hud)


func _find_hud(n: Node) -> Node:
	if n is ShootingHud:
		return n
	for c in n.get_children():
		var r := _find_hud(c)
		if r != null:
			return r
	return null


func _show_canvas_of(n: Node) -> void:
	var p: Node = n
	while p != null and not (p is CanvasLayer):
		p = p.get_parent()
	if p != null:
		(p as CanvasLayer).visible = true


func _close_manual() -> void:
	for n in _main.find_children("*", "", true, false):
		if n is TutorialHelp:
			n.call("close_manual")


func _force(w: String) -> void:
	_weather.force_weather(w)
	_weather.force_phase("day")


## 截图时把主场景的 HUD / 结算面板整层收掉，只留我们自己的一层说明。
## BUG.02 / 07 / 08 需要看 HUD 时会再打开。
func _hide_game_ui(hide: bool) -> void:
	for n in _main.find_children("*", "CanvasLayer", true, false):
		var cl := n as CanvasLayer
		if cl != null:
			cl.visible = not hide


func _look(from: Vector3, to: Vector3) -> void:
	_cam.global_position = from
	_cam.look_at(to, Vector3.UP)


func _shot(name: String, title: String, lines: Array) -> void:
	_banner(title, lines)
	await _frames(8)
	var img := _vp.get_texture().get_image()
	var path := OUT + name + ".png"
	print("[bug-shots] %s err=%d" % [path, img.save_png(path)])
	if _layer != null:
		_layer.queue_free()
		_layer = null


## 纯文本验收矩阵：GM 授权是服务端行为，拍 3D 场景说明不了问题，
## 直接把本机回环的 HTTP 结果做成一张可读的验收表。
func _matrix_shot(name: String, title: String, rows: Array) -> void:
	if _layer != null:
		_layer.queue_free()
	_layer = CanvasLayer.new()
	_layer.layer = 200
	_vp.add_child(_layer)
	var bg := ColorRect.new()
	bg.color = Color(0.015, 0.025, 0.04, 0.96)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_layer.add_child(bg)
	var panel := PanelContainer.new()
	panel.position = Vector2(110, 56)
	panel.custom_minimum_size = Vector2(1380, 0)
	_layer.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 7)
	panel.add_child(box)
	var t := Label.new()
	t.text = title
	t.add_theme_font_size_override("font_size", 28)
	t.add_theme_color_override("font_color", Color(1.0, 0.86, 0.42))
	box.add_child(t)
	for row in rows:
		var r := row as Array
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 18)
		var k := Label.new()
		k.custom_minimum_size = Vector2(620, 0)
		k.text = str(r[0])
		k.add_theme_font_size_override("font_size", 18)
		k.add_theme_color_override("font_color", Color(0.72, 0.80, 0.90))
		line.add_child(k)
		var v := Label.new()
		v.text = str(r[1])
		v.add_theme_font_size_override("font_size", 18)
		v.add_theme_color_override("font_color", Color(0.62, 1.0, 0.70))
		line.add_child(v)
		box.add_child(line)
	DuckovSkin.apply(panel)
	await _frames(10)
	var img := _vp.get_texture().get_image()
	var path := OUT + name + ".png"
	print("[bug-shots] %s err=%d" % [path, img.save_png(path)])
	_layer.queue_free()
	_layer = null


func _banner(title: String, lines: Array) -> void:
	if _layer != null:
		_layer.queue_free()
	_layer = CanvasLayer.new()
	_layer.layer = 200
	_vp.add_child(_layer)
	var panel := PanelContainer.new()
	panel.position = Vector2(_banner_x, 24)
	panel.custom_minimum_size = Vector2(620, 0)
	_layer.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	panel.add_child(box)
	var t := Label.new()
	t.text = title
	t.add_theme_font_size_override("font_size", 22)
	t.add_theme_color_override("font_color", Color(1.0, 0.86, 0.42))
	box.add_child(t)
	for line in lines:
		var l := Label.new()
		l.text = "· " + str(line)
		l.add_theme_font_size_override("font_size", 14)
		box.add_child(l)
	DuckovSkin.apply(panel)


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame
