extends Node3D
## BUG.40 截图：联机客户端拿到服务器权威商品目录后的交易页，
## 以及 no_item / 旧目录两种失败的中文提示。窗口 / SubViewport 均可运行。
##
## godot --path <repo> res://games/duckov/tools/bug40_shop_shot.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const OUT := "res://docs/04_开发报告/BUG_20261113_截图/"
const SIZE := Vector2i(1600, 900)

var _vp: SubViewport = null
var _main: Node = null
var _player: Player = null
var _merchant: ShopMerchant = null


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_main = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_main)
	# 主场景的商人 / 面板在 `_post_start()` 才建好；固定 5 秒在冷启动时会
	# 拍到“面板还没挂上”的空场景。这里/等面板真正就位。
	var deadline := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < deadline:
		if TraderPanel.current != null and is_instance_valid(TraderPanel.current) \
				and TraderPanel.current.get_parent() != null:
			break
		await get_tree().create_timer(0.5).timeout
	_player = get_tree().get_first_node_in_group("player") as Player
	if _player == null or not _pick_merchant():
		print("[bug40-shot] 主场景没跑起来")
		get_tree().quit(1)
		return
	await _shot_before()
	await _shot_catalog()
	await _shot_no_item()
	await _shot_stale()
	await _shot_path_drift()
	await _shot_mud_recovery()
	await _shot_material_terminal()
	print("[bug40-shot] 完成")
	get_tree().quit(0)


func _pick_merchant() -> bool:
	var svc := ShopService.of(get_tree())
	for n in get_tree().get_nodes_in_group("shop_site"):
		var m := n as ShopMerchant
		if m == null or m.shop() == null or m.shop().is_vehicle_shop():
			continue
		if svc != null and not svc.visible_entries(m.shop()).is_empty():
			_merchant = m
			return true
	return false


func _open_panel() -> void:
	if _merchant == null or not is_instance_valid(_merchant):
		_pick_merchant()
	if _merchant == null or not is_instance_valid(_merchant):
		print("[bug40-shot] 商人实体无效")
		return
	var p := _merchant.global_position
	GmPanel.teleport_to(_player, Vector2(p.x + 2.0, p.z + 2.0))
	await get_tree().create_timer(0.8).timeout
	var panel := TraderPanel.current
	if panel == null:
		print("[bug40-shot] 面板没有挂上")
		return
	panel.open_for(_merchant)
	# 主场景重建商人时，面板可能拿到旧引用；截图前再认一次当前实体。
	if panel._merchant == null or not is_instance_valid(panel._merchant):
		panel._merchant = _merchant
		panel._refresh()
	# 截图场景不跟“走开自动收”抢：传送后的地形高度差可能让距离判定失败。
	panel._site_locked = false
	# 截图场景里玩家可能刚被传送，`_site_locked` 的走开逻辑会在下一帧收起。
	# 这里明确保持面板打开，画面内容仍取自真实 TraderPanel。
	panel.is_open = true
	panel.visible = true
	await get_tree().create_timer(0.5).timeout


func _shot_catalog() -> void:
	await _open_panel()
	var svc := ShopService.of(get_tree())
	var catalog := svc.export_authoritative_catalog()
	svc.apply_authoritative_catalog(catalog)
	if TraderPanel.current != null:
		TraderPanel.current._ensure_catalog()
		TraderPanel.current._refresh()
		TraderPanel.current.visible = true
	await get_tree().create_timer(0.4).timeout
	var rows := svc.visible_entries(_merchant.shop()).size()
	print("[bug40-shot] 目录页：%s 行=%d sig=%s 标题=%s visible=%s 商人在面板=%s" % [
		_merchant.label(), rows, svc.authoritative_sig,
		"" if TraderPanel.current == null else TraderPanel.current.title_text(),
		str(TraderPanel.current != null and TraderPanel.current.visible),
		str(TraderPanel.current != null and TraderPanel.current._merchant != null)])
	_save("BUG-40_联机权威商品目录_修复后.png")


## 修复前文案来自 HEAD 的 trader_ui.gd；用户工单没有配图，这里按旧代码
## 原样还原同一面板状态，仅用于前后对照，不冒充线上截图。
func _shot_before() -> void:
	await _open_panel()
	if TraderPanel.current != null:
		TraderPanel.current._say("商品数据缺失（no_item），请联系管理员")
		TraderPanel.current._refresh()
		TraderPanel.current.visible = true
	await get_tree().create_timer(0.35).timeout
	_save("BUG-40_no_item_修复前_代码还原.png")


func _shot_no_item() -> void:
	if TraderPanel.current == null:
		return
	TraderPanel.current._say(TraderPanel.current._buy_text(
		ShopService.failure("no_item")))
	TraderPanel.current._refresh()
	await get_tree().create_timer(0.35).timeout
	_save("BUG-40_no_item_中文提示_修复后.png")


func _shot_stale() -> void:
	if TraderPanel.current == null:
		return
	TraderPanel.current._say(TraderPanel.current._buy_text(
		ShopService.failure("catalog_stale")))
	TraderPanel.current._refresh()
	await get_tree().create_timer(0.35).timeout
	_save("BUG-40_旧目录重取提示_修复后.png")


## 模拟“服务器商店表 path 与客户端不同、merchant_id 相同”的线上情况：
## 目录同步后所有商人曾一起变成“暂无货”，修复后应按 merchant_id 对齐。
func _shot_path_drift() -> void:
	var svc := ShopService.of(get_tree())
	if svc == null or _merchant == null:
		return
	var catalog := svc.export_authoritative_catalog()
	var shops: Dictionary = (catalog.get("shops", {}) as Dictionary).duplicate(true)
	var moved: Dictionary = {}
	for key in shops.keys():
		var row := (shops[key] as Dictionary).duplicate(true)
		var server_path := int(row.get("path_id", key)) + 100000
		row["path_id"] = server_path
		moved[str(server_path)] = row
	catalog["shops"] = moved
	svc.apply_authoritative_catalog(catalog)
	if TraderPanel.current != null:
		TraderPanel.current._say("")
		TraderPanel.current._refresh()
		TraderPanel.current.visible = true
	await get_tree().create_timer(0.4).timeout
	var rows := svc.visible_entries(_merchant.shop()).size()
	var mapped := svc.authoritative_path_for(_merchant.shop().path_id)
	var stocked := 0
	var empty := 0
	var bad_prompt: Array[String] = []
	for n in get_tree().get_nodes_in_group("shop_site"):
		var m := n as ShopMerchant
		if m == null or m.shop() == null:
			continue
		if svc.visible_entries(m.shop()).is_empty():
			empty += 1
		else:
			stocked += 1
			if m.logi_prompt().contains("暂无货"):
				bad_prompt.append(m.merchant_id)
	print("[bug40-shot] path 漂移世界商人：有货=%d 空=%d 错误提示=%s" % [
		stocked, empty, str(bad_prompt)])
	print("[bug40-shot] path 漂移页：%s 行=%d 本地=%d 服务器=%d hint=%s" % [
		_merchant.label(), rows, _merchant.shop().path_id, mapped,
		_merchant.logi_prompt()])
	_save("BUG-40_主客端path漂移_货架恢复.png")


## 用户实机：泥巴摊位显示“暂无货”。模拟旧目录 `rows: {}` + 本地状态
## 被清空，修复后应重建 20 行；这张图直接对应实机摊位。
func _shot_mud_recovery() -> void:
	var svc := ShopService.of(get_tree())
	var mud := _merchant_by_path(96435)
	if svc == null or mud == null:
		print("[bug40-shot] 找不到泥巴摊位")
		return
	svc.clear_authoritative_catalog()
	var catalog := svc.export_authoritative_catalog()
	var shops: Dictionary = (catalog.get("shops", {}) as Dictionary).duplicate(true)
	var key := str(mud.path_id)
	var shop_row: Dictionary = (shops.get(key, {}) as Dictionary).duplicate(true)
	shop_row["rows"] = {}
	shop_row.erase("has_entries")
	shops[key] = shop_row
	catalog["shops"] = shops
	svc._state.clear()
	svc.apply_authoritative_catalog(catalog)
	_merchant = mud
	await _open_panel()
	if TraderPanel.current != null:
		TraderPanel.current._say("")
		TraderPanel.current._refresh()
		TraderPanel.current.visible = true
	await get_tree().create_timer(0.4).timeout
	var rows := svc.visible_entries(mud.shop()).size()
	print("[bug40-shot] 泥巴空目录自愈：行=%d hint=%s mapped=%d" % [
		rows, mud.logi_prompt(), svc.authoritative_path_for(mud.path_id)])
	_save("BUG-40_泥巴空目录自愈_修复后.png")


func _merchant_by_path(path_id: int) -> ShopMerchant:
	for n in get_tree().get_nodes_in_group("shop_site"):
		var m := n as ShopMerchant
		if m != null and m.path_id == path_id:
			return m
	return null


func _shot_material_terminal() -> void:
	var terminal := _merchant_by_path(55747)
	if terminal == null:
		return
	var svc := ShopService.of(get_tree())
	if svc != null:
		svc.clear_authoritative_catalog()
	_merchant = terminal
	await _open_panel()
	if TraderPanel.current != null:
		TraderPanel.current._say("")
		TraderPanel.current._refresh()
		TraderPanel.current.visible = true
	await get_tree().create_timer(0.4).timeout
	print("[bug40-shot] 材料终端：hint=%s 面板=%s" % [
		terminal.logi_prompt(),
		"" if TraderPanel.current == null else TraderPanel.current.title_text()])
	_save("BUG-40_材料终端_不再暂无货.png")


func _save(name: String) -> void:
	var path := OUT + name
	var img := _vp.get_texture().get_image()
	print("[bug40-shot] %s err=%d" % [path, img.save_png(path)])
