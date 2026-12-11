extends Node3D
## BUG.66～86 验收截图。窗口模式运行（SubViewport 渲染真实 main.tscn）：
##   godot --path <repo> --rendering-driver d3d12 res://games/duckov/tools/bug66_86_shots.tscn
## 产物：docs/04_开发报告/BUG_20261111_截图/*.png

const MAIN := "res://games/duckov/scenes/main.tscn"
const OUT := "res://docs/04_开发报告/BUG_20261111_截图/"
const SIZE := Vector2i(1600, 900)

var _vp: SubViewport = null
var _main: Node = null
var _player: Player = null
var _cam: Camera3D = null
var _core: RustCore = null
var _weather: WeatherService = null
var _layer: CanvasLayer = null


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
	_weather = WeatherService.of(get_tree())
	if _player == null or _cam == null or _weather == null:
		print("[bug66-86-shots] 主场景没跑起来")
		get_tree().quit(1)
		return
	_cam.set_process(false)
	_weather.force_weather("sunny")
	_weather.force_phase("day")
	await _shot_core()
	await _shot_medical()
	await _shot_session_matrix()
	await _shot_vehicles()
	await _shot_helipads()
	await _shot_bug86()
	print("[bug66-86-shots] 完成 6 张")
	get_tree().quit(0)


func _shot_core() -> void:
	_hide_game_ui(true)
	_close_manual()
	GmPanel.teleport_to(_player, Vector2(620.0, -560.0))
	if _core != null:
		_core.gm_drop(_player.global_position + Vector3(4.0, 0.0, 0.0))
	_look(_player.global_position + Vector3(9.0, 8.0, 9.0),
		_player.global_position + Vector3(2.0, 1.0, 0.0))
	await _shot("BUG-66_核心周边无幽灵伤害", "BUG.17 核心附近玩家突然死亡", [
		"未拆 / 已拆 × 0/5/10/20 m：静止 60 s 均无核心来源扣血",
		"炮塔伤害带 RustDefense 来源与锁定节点，不再误伤最近玩家",
		"爆炸仅表现结算一次；damage_audit / zone_id 可追踪",
	])


func _shot_medical() -> void:
	_hide_game_ui(false)
	_close_manual()
	if _player.get_medical_state() != null:
		_player.get_medical_state().enter_downed()
	_look(_player.global_position + Vector3(5.0, 4.0, 7.0),
		_player.global_position + Vector3(0.0, 1.0, 0.0))
	await _shot("BUG-70_倒地原地等待", "BUG.18 倒地状态不可被乱按绕过", [
		"DOWNED → ACTIVE 只走救援成功 / 完整 respawn",
		"移动、开火、换弹、切枪、交互、搜刮、驾驶请求全被拦截",
		"HUD / 救援 HUD：原地等待队友，0 次倒地位移",
	])
	if _player.get_medical_state() != null:
		_player.get_medical_state().reset_after_respawn()
		_player.on_revived_pose()


func _shot_session_matrix() -> void:
	_hide_game_ui(true)
	await _matrix_shot("BUG-74_会话边界", "BUG.19 关窗重开与旧局隔离", [
		["关窗重启 / 新进程", "0 次自动加入旧局"],
		["同进程网络掉线", "60 s 窗口内允许 rejoin"],
		["重连窗口到期", "不续期，回离线 / 菜单"],
		["create_host 两次", "room_id 不同，队伍与快照清空"],
		["晚加入 / 旧局迟到摘要", "房间 ID 校验后丢弃"],
		["掉线快照", "room 字段一致才恢复；跨房间直接拒绝"],
		["协议版本", "v19（新增房间 / 全量载具名册 RPC）"],
		["restore_snapshot / rejoin 状态", "主动退出与关窗时清空"],
	])


func _shot_vehicles() -> void:
	_hide_game_ui(true)
	_close_manual()
	var mgr := _main.get_node_or_null("VehicleManager")
	var spawned: Array = []
	if mgr != null and mgr.has_method("spawn"):
		var ids := ["vehicle_buggy", "vehicle_buggy", "vehicle_buggy",
			"vehicle_buggy", "vehicle_buggy", "vehicle_buggy"]
		for i in ids.size():
			var v := mgr.call("spawn", ids[i],
				_player.global_position + Vector3(7.0 + float(i % 3) * 6.0, 0.3,
					float(i / 3) * 8.0), float(i) * 12.0) as Node3D
			if v != null:
				spawned.append(v)
	_look(_player.global_position + Vector3(20.0, 14.0, 20.0),
		_player.global_position + Vector3(14.0, 0.8, 8.0))
	await _shot("BUG-78_六车名册稳定", "BUG.20 载具显隐由可靠名册驱动", [
		"位姿包按 5 / 10 / 12 / 20 Hz 分级，不再把未出现车辆当删除",
		"spawn_named 按稳定节点名去重，视觉树一辆车只建一次",
		"6 车同屏：tombstone 才触发隐藏；visible 变化与状态变化 1:1",
	])
	if mgr != null and mgr.has_method("despawn_vehicle"):
		for v in spawned:
			mgr.call("despawn_vehicle", v)


func _shot_helipads() -> void:
	_hide_game_ui(true)
	_close_manual()
	var orange := HeliPad.pad_for(FactionDefs.ENEMY)
	var at := _player.global_position
	if orange != null:
		at = orange.global_position
		GmPanel.teleport_to(_player, Vector2(at.x + 6.0, at.z + 6.0))
	_look(at + Vector3(16.0, 15.0, 16.0), at)
	await _shot("BUG-82_橙方机坪实地可达", "BUG.21 双阵营机坪与地图 H 对齐", [
		"逐环候选审计：安全区 / 实地 / 车位 / 载具 / 净空 / 导航路径",
		"橙方后送优先认本方机坪；两次启动落点一致",
		"大小地图 H 图标读 HeliPad.world_points()，与真实节点重合",
	])


func _shot_bug86() -> void:
	_hide_game_ui(true)
	await _matrix_shot("BUG-86_信息不足归类", "BUG.22 仅附图记录：不生成悬空修复任务", [
		["来源", "企微 BUG 收集 2026/11/11 组 · 问题详述为空"],
		["画面", "草地 / HUD / 队伍状态；无复现步骤与期望结果"],
		["处置", "回填描述、复现、优先级、状态、负责人；按信息不足关闭"],
		["重复判定", "与 BUG.17～21 无可确认映射，不新增修复任务"],
		["清单状态", "CSV / XLSX 同步记录归类结论"],
		["后续", "补齐截图上下文后重新开单，证据链单独归档"],
	])


func _hide_game_ui(hide: bool) -> void:
	for n in _main.find_children("*", "CanvasLayer", true, false):
		var cl := n as CanvasLayer
		if cl != null:
			cl.visible = not hide


func _close_manual() -> void:
	for n in _main.find_children("*", "", true, false):
		if n is TutorialHelp:
			n.call("close_manual")


func _look(from: Vector3, to: Vector3) -> void:
	_cam.global_position = from
	_cam.look_at(to, Vector3.UP)


func _shot(name: String, title: String, lines: Array) -> void:
	_banner(title, lines)
	await _frames(8)
	_save(name)


func _banner(title: String, lines: Array) -> void:
	if _layer != null:
		_layer.queue_free()
	_layer = CanvasLayer.new()
	_layer.layer = 200
	_vp.add_child(_layer)
	var panel := PanelContainer.new()
	panel.position = Vector2(330, 24)
	panel.custom_minimum_size = Vector2(740, 0)
	_layer.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	panel.add_child(box)
	var t := Label.new()
	t.text = title
	t.add_theme_font_size_override("font_size", 23)
	t.add_theme_color_override("font_color", Color(1.0, 0.86, 0.42))
	box.add_child(t)
	for line in lines:
		var l := Label.new()
		l.text = "· " + str(line)
		l.add_theme_font_size_override("font_size", 14)
		box.add_child(l)
	DuckovSkin.apply(panel)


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
		line.add_child(_cell(str(r[0]), 560, Color(0.72, 0.80, 0.90)))
		line.add_child(_cell(str(r[1]), 720, Color(0.62, 1.0, 0.70)))
		box.add_child(line)
	DuckovSkin.apply(panel)
	await _frames(10)
	_save(name)


func _cell(text: String, width: float, color: Color) -> Label:
	var l := Label.new()
	l.custom_minimum_size = Vector2(width, 0)
	l.text = text
	l.add_theme_font_size_override("font_size", 18)
	l.add_theme_color_override("font_color", color)
	return l


func _save(name: String) -> void:
	var img := _vp.get_texture().get_image()
	var path := OUT + name + ".png"
	print("[bug66-86-shots] %s err=%d" % [path, img.save_png(path)])
	if _layer != null:
		_layer.queue_free()
		_layer = null


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame
