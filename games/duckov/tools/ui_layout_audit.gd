extends Node3D
## UI 布局审计截图：跑真实 main，把"主界面 / 背包 / 改枪台 / 驾驶"四个界面各拍一张，
## 每张再裁一条底部提示区（键位提示最挤的地方）单独存图，肉眼比对用。
##
## 除了出图，每次拍之前还会跑一次**提示矩形重叠自检**：每个提示元素绘制时把
## 自己的 Rect2 报给 HintBroker，这里两两求交，相交就把双方 owner 与矩形打出来。
## 人眼比对截图会漏，这个不会（§9）。
##
## 用法:
##   godot --path D:\GodotProject\warducks --resolution 1280x720 \
##         res://games/duckov/tools/ui_layout_audit.tscn
## 产物：games/duckov/tools/_ui/*.png

const MAIN := "res://games/duckov/scenes/main.tscn"
const WARMUP := 150
## 分辨率可以在命令行给：--resolution 1280x720 / 1024x768 / 1920x1080
var _size := Vector2i(1280, 720)
## 底部提示区：整屏最下面这一条，键位提示 / 武器信息 / 体征条全挤在这儿
var _bottom := Rect2i(0, 520, 1280, 200)
var _left := Rect2i(0, 380, 420, 340)
var _pre := "res://games/duckov/tools/_ui_1280x720_"

var _vp: SubViewport = null
var _game: Node = null
var _player: Player = null
var _car: Vehicle = null
var _inv: Control = null
var _bench: Control = null
var _frames := 0
var _busy := false
var _done := false
var _step := 0
var _fit_failed := false
var _step_started := false


func _ready() -> void:
	SettingsStore.cfg_path = "user://ui_layout_settings.cfg"
	SettingsStore.keybinds = {}
	SettingsStore.apply()
	var vp_size := get_viewport().get_visible_rect().size
	if vp_size.x > 0.0:
		_size = Vector2i(int(vp_size.x), int(vp_size.y))
	_apply_res_args()
	_bottom = Rect2i(0, maxi(_size.y - 200, 0), _size.x, mini(200, _size.y))
	_left = Rect2i(0, maxi(_size.y - 340, 0), mini(420, _size.x), mini(340, _size.y))
	_pre = "res://games/duckov/tools/_ui_%dx%d_" % [_size.x, _size.y]
	_vp = SubViewport.new()
	_vp.size = _size
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)
	_player = _game.get_node("Player") as Player


func _process(_delta: float) -> void:
	_frames += 1
	if _frames < WARMUP or _done:
		return
	if not _step_started:
		_step_started = true
		print("[audit] step=%d start" % _step)
		_run_step()


func _run_step() -> void:
	if _step == 0:
		await _shot_hud()
	elif _step == 1:
		await _shot_inventory()
	elif _step == 2:
		await _shot_bench()
	else:
		await _shot_drive()
		_done = true
	print("[audit] step=%d finished" % _step)
	_step += 1
	_step_started = false
	if _done:
		get_tree().quit(1 if _fit_failed else 0)


## 命令行可以强制 UI 基准尺寸：godot ... -- --ui 1024x768
##
## 游戏画在 SubViewport 里，真正决定 UI 布局的是 SubViewport 的大小；
## --resolution 只改窗口，stretch/canvas_items 下根视口还是基准尺寸。
## 自定义参数只在 `--` 之后，Godot 4 里得读 get_cmdline_user_args()。
func _apply_res_args() -> void:
	var args: Array[String] = []
	for a in OS.get_cmdline_args():
		args.append(String(a))
	for a in OS.get_cmdline_user_args():
		args.append(String(a))
	for i in args.size():
		var a := args[i]
		var val := ""
		if a.begins_with("--ui="):
			val = a.substr(5)
		elif a == "--ui" and i + 1 < args.size():
			val = args[i + 1]
		else:
			continue
		var p := val.split("x")
		if p.size() != 2:
			continue
		if not String(p[0]).is_valid_int() or not String(p[1]).is_valid_int():
			continue
		_size = Vector2i(int(p[0]), int(p[1]))
		print("[audit] 强制 UI 尺寸 %d x %d" % [_size.x, _size.y])
		return


# ---------------------------------------------------------------- 1 主界面
func _shot_hud() -> void:
	await _two_frames()
	await _check("主界面")
	_save(_pre + "hud.png", Rect2i(0, 0, _size.x, _size.y))
	_save(_pre + "hud_bottom.png", _bottom)
	_save(_pre + "hud_left.png", _left)
	print("[audit] 主界面 拍完")


# ---------------------------------------------------------------- 2 背包
func _shot_inventory() -> void:
	_inv = InventoryPanel.current
	if _inv == null:
		print("[audit] 没找到背包面板")
		return
	_tap(KEY_TAB)
	await _two_frames()
	if not _inv.visible:
		InventoryPanel.is_open = true
		_inv.visible = true
		_inv._refresh()
	await _two_frames()
	var comp := _player.get_inventory()
	if comp != null:
		for i in comp.backpack.cells.size():
			if not comp.backpack.is_empty_cell(i):
				_inv._sel_cell = i
				break
		_inv._refresh()
	await _two_frames()
	await _check("背包")
	_save(_pre + "inv.png", Rect2i(0, 0, _size.x, _size.y))
	_save(_pre + "inv_bottom.png", _bottom)
	_save(_pre + "inv_left.png", _left)
	print("[audit] 背包 拍完 面板可见=%s" % str(_inv.visible))


# ---------------------------------------------------------------- 3 改枪台
func _shot_bench() -> void:
	if _inv != null and _inv.visible:
		_inv.visible = false
		InventoryPanel.is_open = false
		await _two_frames()
	_bench = _find_bench(_game)
	if _bench == null:
		print("[audit] 没找到改枪台面板")
		return
	_tap(KEY_B)
	await _two_frames()
	if not _bench.visible:
		print("[audit] gunsmith fallback_open=true reason=layout_capture")
		GunsmithPanel.is_open = true
		_bench.visible = true
		_bench._refresh()
	else:
		print("[audit] gunsmith fallback_open=false opened_by_key=true")
	await _two_frames()
	await _check("改枪台")
	_audit_preview_fit()
	_save(_pre + "bench.png", Rect2i(0, 0, _size.x, _size.y))
	_save(_pre + "bench_bottom.png", _bottom)
	print("[audit] 改枪台 拍完 面板可见=%s" % str(_bench.visible))


func _audit_preview_fit() -> void:
	var bench := _bench as GunsmithPanel
	if bench == null:
		print("[audit] FAIL 改枪台预览面板类型不可读")
		_fit_failed = true
		return
	var result: Dictionary = bench.preview_fit_debug()
	print("[audit] 改枪台 模型取景：%s" % JSON.stringify(result))
	if not bool(result.get("ok", false)):
		print("[audit] FAIL 枪身网格角点超出 3D 画布")
		_fit_failed = true


# ---------------------------------------------------------------- 4 驾驶
func _shot_drive() -> void:
	if _bench != null and _bench.visible:
		_bench.visible = false
		GunsmithPanel.is_open = false
		await _two_frames()
	for c in _game.get_children():
		var v := c as Vehicle
		if v != null and v.def_id == "vehicle_sedan":
			_car = v
	if _car == null:
		var mgr := _game.get_node_or_null("VehicleManager") as VehicleManager
		var shop := VehicleShopService.of(_game.get_tree())
		if mgr != null and shop != null:
			_car = mgr.spawn("vehicle_sedan", shop.slot_position(FactionDefs.ALLY, 1), 180.0)
	if _car == null:
		print("[audit] 没找到轿车")
		return
	_player.global_position = _car.global_position + Vector3(2.2, 1.0, 0.0)
	await _two_frames()
	_tap(KEY_E)
	await _two_frames()
	_press(KEY_W, true)
	for i in 90:
		await get_tree().process_frame
	await _two_frames()
	print("[audit] 驾驶中=%s 车速=%.0f km/h" % [str(_player.is_riding()),
		_car.speed_kmh()])
	await _check("驾驶")
	_save(_pre + "drive.png", Rect2i(0, 0, _size.x, _size.y))
	_save(_pre + "drive_bottom.png", _bottom)
	_save(_pre + "drive_left.png", _left)
	_press(KEY_W, false)
	print("[audit] 驾驶 拍完")


# ---------------------------------------------------------------- 工具
func _find_bench(node: Node) -> Control:
	if node is GunsmithPanel:
		return node as Control
	for c in node.get_children():
		var found := _find_bench(c)
		if found != null:
			return found
	return null


func _save(path: String, region: Rect2i) -> void:
	var img := _vp.get_texture().get_image()
	if region.size != _size:
		img = img.get_region(region)
	print("[audit] %s err=%d" % [path, img.save_png(path)])


## 重叠自检：先清空上一轮登记的矩形，等两帧让所有绘制者重新上报，再两两求交。
func _check(tag: String) -> void:
	HintBroker.clear_notes()
	await _two_frames()
	var conflicts := HintBroker.audit_conflicts()
	for line in HintBroker.audit_dump():
		print("[audit]   %s 槽位 %s" % [tag, line])
	if conflicts.is_empty():
		print("[audit] %s 提示自检：无重叠（登记 %d 个矩形）" % [
			tag, HintBroker.note_count()])
		return
	print("[audit] %s 提示自检：%d 处重叠" % [tag, conflicts.size()])
	for c in conflicts:
		print("[audit]   重叠 %s" % c)


func _tap(keycode: int) -> void:
	_press(keycode, true)
	_press(keycode, false)


func _press(keycode: int, pressed: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = pressed
	Input.parse_input_event(ev)


func _two_frames() -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
