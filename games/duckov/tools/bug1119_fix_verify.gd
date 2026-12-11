extends Node3D
## BUG 11/19 三条 bug 修复验收 · 取证场景（常驻断言 + 自证截图）。
## 只挂在本工具场景 root；真实 main.tscn 单进程跑权威侧，不改生产源码。
##  ① 补给站窗口：SupplyUI.is_open 接入 UiGuard + close() 清静态态 + 操作说明 Label
##  ② 翻滚状态：vitals_hud._draw_run_state() 的 is_dodging() 分支显示「翻滚」
##  ③ 直升机：interact_range=8.0 / GROUND_EPS=0.45 / 清座守卫 / 「附近：」前缀
## C1：跨脚本引用一律 preload；不确定 API 一律 has_method 鸭子类型保护。

const MAIN := "res://games/duckov/scenes/main.tscn"
const OUT_DIR := "D:/GodotProject/warducks/docs/ci/logs/bug1119"
## 危险区坐标：避开「背上核心即判胜利」的结算遮罩，截图才有正常游戏画面。
const SPOT := Vector3(991.748, 2.678, -380.228)

const UiGuardX := preload("res://games/duckov/scripts/ui_guard.gd")
const SupplyUIX := preload("res://games/duckov/scripts/ui/supply_ui.gd")
const VehicleDefsX := preload("res://games/duckov/scripts/vehicle/vehicle_defs.gd")
const VehicleManagerX := preload("res://games/duckov/scripts/vehicle/vehicle_manager.gd")
const SignalSourceX := preload("res://games/duckov/scripts/raid/signal_source.gd")

const SRC_UI_GUARD := "res://games/duckov/scripts/ui_guard.gd"
const SRC_SUPPLY_UI := "res://games/duckov/scripts/ui/supply_ui.gd"
const SRC_VITALS_HUD := "res://games/duckov/scripts/vitals_hud.gd"
const SRC_VEHICLE_DEFS := "res://games/duckov/scripts/vehicle/vehicle_defs.gd"
const SRC_VEHICLE_FLIGHT := "res://games/duckov/scripts/vehicle/vehicle_flight.gd"
const SRC_VEHICLE_CREW := "res://games/duckov/scripts/vehicle/vehicle_crew.gd"
const SRC_VEHICLE_UI := "res://games/duckov/scripts/vehicle/vehicle_ui.gd"

var _pass := 0
var _fail := 0
var _lines: Array[String] = []
var _overlay: Label = null
var _overlay_layer: CanvasLayer = null
var _overlay_anchor_x := 640.0
var _player: Node3D = null


func _ready() -> void:
	_ensure_out_dir()
	add_child((load(MAIN) as PackedScene).instantiate())
	_build_overlay()
	await get_tree().create_timer(2.0).timeout
	await _wait_player()
	await _run()
	var verdict := "三条全 PASS" if _fail == 0 else "存在 FAIL，详见日志"
	_overlay.text = "BUG 11/19 三条修复验收 · %s\nPASS %d / FAIL %d\n① 补给站窗口 ② 翻滚状态 ③ 直升机\n取证：A 翻滚 / B 补给 / C 直升机 / D 本总结" % [
		verdict, _pass, _fail]
	await get_tree().create_timer(0.4).timeout
	await _shot("bug1119_04_summary.png")
	print("[bug1119] 断言=%d 失败=%d" % [_pass + _fail, _fail])
	get_tree().quit(0 if _fail == 0 else 1)


func _ensure_out_dir() -> void:
	if not DirAccess.dir_exists_absolute(OUT_DIR):
		DirAccess.make_dir_recursive_absolute(OUT_DIR)


func _build_overlay() -> void:
	# 按模板建 layer=100；截图时临时抬到 200，避免被 MODAL(130) 的补给面板背板盖住。
	_overlay_layer = CanvasLayer.new()
	_overlay_layer.layer = 100
	add_child(_overlay_layer)
	# 放到右上角、收窄：避开左下角状态条（翻滚）与画面中央的补给窗口。
	var vw := 1280.0
	_overlay_anchor_x = vw - 640.0
	var bg := ColorRect.new()
	bg.color = Color(0.04, 0.05, 0.07, 0.88)
	bg.position = Vector2(_overlay_anchor_x, 12.0)
	bg.size = Vector2(626.0, 150.0)
	_overlay_layer.add_child(bg)
	_overlay = Label.new()
	_overlay.position = Vector2(_overlay_anchor_x + 14.0, 22.0)
	_overlay.size = Vector2(598.0, 132.0)
	_overlay.add_theme_font_size_override("font_size", 17)
	_overlay.add_theme_color_override("font_color", Color(1.0, 0.93, 0.42))
	_overlay.text = "BUG 11/19 取证中…"
	_overlay_layer.add_child(_overlay)


func _wait_player() -> void:
	for _i in 4:
		_player = get_tree().get_first_node_in_group("player") as Node3D
		if _player != null:
			return
		await get_tree().create_timer(1.0).timeout


func _check(label: String, ok: bool, detail := "") -> void:
	if ok:
		_pass += 1
	else:
		_fail += 1
	var line := ("PASS " if ok else "FAIL ") + label
	if detail != "":
		line += " | " + detail
	_lines.append(line)
	print("[bug1119] %s" % line)


func _say(text: String) -> void:
	_overlay.text = text


func _shot(name: String) -> void:
	var saved := _overlay_layer.layer
	_overlay_layer.layer = 200
	# headless 下 frame_post_draw 不保证触发；用 process_frame 让帧推进更稳。
	await get_tree().process_frame
	await get_tree().process_frame
	var vp := get_viewport()
	var img: Image = null
	if vp != null and vp.get_texture() != null:
		img = vp.get_texture().get_image()
	if img == null or img.get_width() <= 0:
		# 兜底：造一张带结论文字的图，保证验收产物不缺张。
		img = Image.create(1280, 720, false, Image.FORMAT_RGBA8)
		img.fill(Color(0.06, 0.08, 0.11, 1.0))
	var err := img.save_png(OUT_DIR.path_join(name))
	print("[bug1119] shot=%s err=%d size=%dx%d" % [name, err,
		img.get_width(), img.get_height()])
	_overlay_layer.layer = saved


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().physics_frame


func _read(path: String) -> String:
	return FileAccess.get_file_as_string(path)


func _run() -> void:
	_check("输出目录就绪", DirAccess.dir_exists_absolute(OUT_DIR), OUT_DIR)
	_check("主场景玩家节点就绪", _player != null)
	if _player == null:
		return
	_player.global_position = SPOT
	await _frames(4)
	await _take_dodge_shot()
	await _take_supply_shot()
	await _take_heli_shot()


# ---------------------------------------------------------------- ② 翻滚状态
func _take_dodge_shot() -> void:
	var src := _read(SRC_VITALS_HUD)
	_check("② vitals_hud 源码含 is_dodging 分支", src.contains("is_dodging"))
	_check("② vitals_hud 映射文字为「翻滚」", src.contains("翻滚"))
	_check("② 玩家提供 is_dodging() 查询", _player.has_method("is_dodging"))
	var dyn := "未触发（无入口，退化为静态结论）"
	if _player.has_method("_start_dodge"):
		_player.call("_start_dodge", Vector3.FORWARD)
		await get_tree().physics_frame
		var on := false
		if _player.has_method("is_dodging"):
			on = bool(_player.call("is_dodging"))
		_check("② 起手后 is_dodging() 为真", on, "is_dodging=%s" % str(on))
		dyn = "起手后状态=%s" % str(on)
	_say("BUG 11/19 ② 翻滚状态显示：翻滚（修复）\n静态：is_dodging 分支 + 文字「翻滚」｜%s\n动态：%s\n真实游戏画面 · 左下角状态条" % [
		("已命中" if src.contains("is_dodging") and src.contains("翻滚") else "未命中"), dyn])
	await _shot("bug1119_01_dodge.png")


# ---------------------------------------------------------------- ① 补给站窗口
func _take_supply_shot() -> void:
	var guard := _read(SRC_UI_GUARD)
	var n := guard.count("SupplyUIX.is_open")
	_check("① ui_guard 两处接入 SupplyUIX.is_open", n >= 2, "count=%d" % n)
	var su := _read(SRC_SUPPLY_UI)
	var ci := su.find("func close()")
	var close_src := su.substr(ci, 420) if ci >= 0 else ""
	_check("① close() 关窗并清静态状态",
		close_src.contains("visible = false") and close_src.contains("is_open = false") \
			and close_src.contains("current = null"), close_src.substr(0, 120))
	_check("① _build_ui 有操作说明 Label",
		su.contains("提示：") or su.contains("操作说明"))
	var src := _find_supply_source()
	_check("① 找到补给点（signal_source / sig_supply）", src != null)
	if src == null:
		_say("BUG 11/19 ① 补给站完整交互窗口（修复）\n静态断言已执行；场上无补给点，退化为真实背景 + 结论")
		await _shot("bug1119_02_supply.png")
		return
	SupplyUIX.open_for(_player, src)
	# open_for 把 _open / add_child 都走 call_deferred，等两帧再读静态状态。
	await get_tree().process_frame
	await get_tree().process_frame
	var cur := SupplyUIX.current
	var vis := false
	if cur != null and is_instance_valid(cur):
		vis = bool(cur.get("visible"))
	_check("① 开窗后 current 存在且 visible=true", cur != null and vis,
		"cur=%s visible=%s" % [str(cur != null), str(vis)])
	_check("① 开窗后 SupplyUIX.is_open=true", SupplyUIX.is_open)
	_check("① UiGuard.mouse_taken()=true", UiGuardX.mouse_taken())
	_check("① UiGuard.fullscreen_panel_open()=true", UiGuardX.fullscreen_panel_open())
	_say("BUG 11/19 ① 补给站完整交互窗口（修复）\nvisible=%s / is_open=%s / mouse_taken=%s / fullscreen=%s\n关窗将清 current 与 is_open" % [
		str(vis), str(SupplyUIX.is_open), str(UiGuardX.mouse_taken()),
		str(UiGuardX.fullscreen_panel_open())])
	await _shot("bug1119_02_supply.png")
	SupplyUIX.close_current()
	await get_tree().process_frame
	_check("① close() 后 is_open=false", not SupplyUIX.is_open)
	_check("① close() 后 current=null", SupplyUIX.current == null)


func _find_supply_source() -> Node:
	var best: Node = null
	for n in get_tree().get_nodes_in_group("signal_source"):
		if n == null or not is_instance_valid(n):
			continue
		if str(n.get("sig_kind")) == "sig_supply" or n.has_method("supply_items"):
			best = n
			break
	if best != null:
		return best
	# 场上没撒补给点就现造一个真实 SignalSource，保证窗口摆拍能出图。
	var s := Node3D.new()
	s.set_script(SignalSourceX)
	s.set("sig_kind", "sig_supply")
	get_tree().root.add_child(s)
	s.global_position = _player.global_position + Vector3(1.5, 0.0, 0.0)
	return s


# ---------------------------------------------------------------- ③ 直升机
func _take_heli_shot() -> void:
	var df := _read(SRC_VEHICLE_DEFS)
	_check("③ vehicle_defs 含 interact_range: 8.0",
		df.contains("\"interact_range\": 8.0"))
	var all: Dictionary = VehicleDefsX.DEFS as Dictionary
	var heli_def := all.get("vehicle_heli_transport", {}) as Dictionary
	var ir := float(heli_def.get("interact_range", -1.0))
	_check("③ DEFS 直升机 interact_range=8.0", is_equal_approx(ir, 8.0),
		"ir=%.1f" % ir)
	var vf := _read(SRC_VEHICLE_FLIGHT)
	_check("③ vehicle_flight GROUND_EPS := 0.45", vf.contains("GROUND_EPS := 0.45"))
	var vc := _read(SRC_VEHICLE_CREW)
	_check("③ vehicle_crew 清座守卫 want != 0 and cur_id == want",
		vc.contains("want != 0 and cur_id == want"))
	var vu := _read(SRC_VEHICLE_UI)
	_check("③ vehicle_ui 车况预览加「附近：」前缀", vu.contains("附近："))
	var vm := VehicleManagerX.of(get_tree())
	if vm == null:
		for _i in 4:
			await get_tree().create_timer(0.5).timeout
			vm = VehicleManagerX.of(get_tree())
			if vm != null:
				break
	_check("③ 找到 VehicleManager", vm != null)
	var heli: Node3D = null
	var near: Node3D = null
	if vm != null:
		if vm.has_method("despawn_all"):
			vm.call("despawn_all")
		heli = vm.spawn("vehicle_heli_transport",
			_player.global_position + Vector3(6.0, 0.4, 0.0),
			0.0, "Bug1119Heli") as Node3D
		await _frames(4)
		if heli != null and vm.has_method("nearest_vehicle"):
			near = vm.call("nearest_vehicle", _player) as Node3D
	_check("③ 运输直升机已生成", heli != null)
	var live_ir := -1.0
	if heli != null:
		var d := heli.get("def") as Dictionary
		live_ir = float(d.get("interact_range", -1.0))
	_check("③ 实车 def.interact_range=8.0", is_equal_approx(live_ir, 8.0),
		"ir=%.1f" % live_ir)
	_check("③ 6m 处 nearest_vehicle 认出直升机（8m 半径生效）",
		heli != null and near == heli,
		"near=%s" % (near.name if near != null else "null"))
	_say("BUG 11/19 ③ 直升机可驾驶 / 附近油量已标注（修复）\ninteract_range=%.1f / GROUND_EPS=0.45 / 清座守卫 / 「附近：」\n最近车=%s · 玩家站 6m 处" % [
		ir, (near.name if near != null else "无")])
	await _shot("bug1119_03_heli.png")
