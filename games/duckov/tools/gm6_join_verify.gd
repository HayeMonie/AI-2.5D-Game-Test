extends Node
## GM.6 真机验收：由 join_game.bat 启动的客户端进程里执行。
## 由环境变量 GM6_VERIFY=1 或客户端包根目录的 gm6_verify.flag 激活；
## 未激活时立即卸载，不影响正常游戏。
## 全程用 await 协程驱动，不依赖 _process 是否被启用。
## 产物：客户端包 _gm6_verify/ 下的入口截图、结果截图、report.json、DONE。

const OUT_DIR := "C:/Users/adrianxia/Desktop/warducks/_gm6_verify"
const ITEM_ID := "wpn_vector9"
const AMOUNT := 1

var _panel: GmPanel = null
var _scroll: ScrollContainer = null
var _grant: Dictionary = {}


func _ready() -> void:
	var cmdline := " ".join(OS.get_cmdline_args())
	# 只让连「修复后的本地权威服」的实例取证；并发的线上客户端不会覆盖产物。
	var host_ok := cmdline.contains("--client=127.0.0.1")
	var armed := (OS.get_environment("GM6_VERIFY") == "1" \
		or FileAccess.file_exists("C:/Users/adrianxia/Desktop/warducks/gm6_verify.flag")) \
		and host_ok
	if not armed:
		queue_free()
		return
	_grant["cmdline"] = cmdline
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	_diag("READY armed host=127.0.0.1")
	_run()


func _run() -> void:
	# 1. 等联机就绪 + 服务器确认 GM 白名单
	var deadline := Time.get_ticks_msec() + 90000
	var last_diag := Time.get_ticks_msec() - 4000
	var ready := false
	while Time.get_ticks_msec() < deadline:
		var pick := get_tree().root.get_node_or_null("TeamPick")
		if pick != null and pick.has_signal("picked"):
			pick.emit_signal("picked", "ally")
		var ns := NetService.of(get_tree())
		if ns != null and NetSession.state == NetSession.State.JOINED \
				and ns.local_player() != null:
			if _panel == null:
				_panel = _find_panel()
			if _panel != null and _panel._give_authorized:
				ready = true
				break
		if Time.get_ticks_msec() - last_diag > 5000:
			last_diag = Time.get_ticks_msec()
			_diag("WAIT t=%d state=%d net=%s player=%s panel=%s auth=%s teampick=%s scene=%s" % [
				Time.get_ticks_msec() / 1000, NetSession.state, str(ns != null),
				str(ns.local_player() != null if ns != null else false),
				str(_panel != null),
				str(_panel._give_authorized if _panel != null else false),
				str(pick != null),
				str(get_tree().current_scene.name if get_tree().current_scene != null else "null")])
		await get_tree().create_timer(0.25).timeout
	if not ready:
		_abort("90 秒内未达成：联机就绪 + GM 白名单")
		return
	_diag("READY_OK panel+auth")

	# 2. 摆出「Vector 9 · wpn_vector9 / 数量 1 / 目标 自己」
	if not _panel.visible:
		_panel._toggle()
	_panel._give_search.text = ITEM_ID
	_panel._fill_give_items()
	_panel._give_item_opt.select(0)
	_panel._give_count.value = float(AMOUNT)
	_panel._give_target_opt.select(0)
	_scroll = _find_node(_panel, func(n: Node) -> bool:
		return n is ScrollContainer) as ScrollContainer
	_scroll_to_section()
	_panel._paint_toggles()
	var sel := _panel._selected_give_item()
	_grant["selected_id"] = sel.id if sel != null else "null"
	_grant["display_name"] = sel.display_name if sel != null else "null"
	_diag("UI selected=%s" % str(_grant["selected_id"]))
	await get_tree().create_timer(0.5).timeout
	_hide_inventory()
	_scroll_to_section()
	await get_tree().create_timer(1.0).timeout
	_hide_inventory()
	await _save_shot("GM.6_真机_01_发放前.png")

	# 3. 走真实按钮逻辑发放，等服务器权威回执与背包快照
	var data := ItemRegistry.item_by_id(ITEM_ID)
	var inv := _panel._inv()
	var before := 0
	if data != null and inv != null and inv.backpack != null:
		before = inv.backpack.count_of(data)
	var rep := _panel._grant_custom_item()
	_grant["request"] = rep
	_diag("grant_request=%s" % str(rep))
	await get_tree().create_timer(4.0).timeout
	var after := 0
	if data != null and inv != null and inv.backpack != null:
		after = inv.backpack.count_of(data)
	_grant["result_text"] = _panel._give_result.text
	_grant["count_before"] = before
	_grant["count_after"] = after
	_grant["ok"] = _panel._give_result.text.contains("服务器结算") \
		and not _panel._give_result.text.contains("发放失败") \
		and after > before
	_hide_inventory()
	_scroll_to_section()
	await get_tree().create_timer(0.6).timeout
	_hide_inventory()
	await _save_shot("GM.6_真机_02_发放结果.png")
	_write_report()
	_diag("DONE ok=%s" % str(_grant.get("ok", false)))


func _find_panel() -> GmPanel:
	for c in get_tree().root.get_children():
		var p := c.get_node_or_null("GM/Panel")
		if p is GmPanel:
			return p as GmPanel
	return null


func _find_node(node: Node, ok: Callable) -> Node:
	if ok.call(node):
		return node
	for c in node.get_children():
		var found := _find_node(c, ok)
		if found != null:
			return found
	return null


func _scroll_to_section() -> void:
	if _scroll == null or _panel == null:
		_diag("scroll SKIP: no scroll/panel")
		return
	var label := _find_node(_panel, func(n: Node) -> bool:
		return n is Label and (n as Label).text.contains("GM 自定义物品发放")) as Label
	if label == null:
		_diag("scroll SKIP: no section label")
		return
	var want := int(label.get_global_rect().position.y
		- _scroll.get_global_rect().position.y) + _scroll.scroll_vertical - 90
	_scroll.scroll_vertical = maxi(want, 0)
	_diag("scroll to=%d label_y=%.0f" % [_scroll.scroll_vertical,
		label.get_global_rect().position.y])


func _hide_inventory() -> void:
	_walk_hide(get_tree().root)


func _walk_hide(n: Node) -> void:
	if n is InventoryPanel:
		n.visible = false
	for c in n.get_children():
		_walk_hide(c)


func _save_shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img == null or img.is_empty():
		_diag("shot FAILED empty: %s" % name)
		return
	var err := img.save_png(OUT_DIR + "/" + name)
	_diag("shot=%s err=%d" % [name, err])


func _write_report() -> void:
	_grant["item_id"] = ITEM_ID
	_grant["amount"] = AMOUNT
	_grant["target"] = "自己"
	var f := FileAccess.open(OUT_DIR + "/report.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_grant, "\t"))
		f.close()
	var done := FileAccess.open(OUT_DIR + "/DONE", FileAccess.WRITE)
	if done != null:
		done.store_string("ok=%s\n" % str(_grant.get("ok", false)))
		done.close()
	_diag("report=%s" % str(_grant))


func _diag(line: String) -> void:
	print("[gm6-verify] %s" % line)
	var f := FileAccess.open(OUT_DIR + "/diag.log", FileAccess.READ_WRITE)
	if f == null:
		f = FileAccess.open(OUT_DIR + "/diag.log", FileAccess.WRITE)
	if f != null:
		f.seek_end()
		f.store_line(line)
		f.close()


func _abort(reason: String) -> void:
	_grant["ok"] = false
	_grant["reason"] = reason
	_write_report()
