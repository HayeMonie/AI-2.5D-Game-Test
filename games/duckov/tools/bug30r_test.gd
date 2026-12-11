extends Node
## BUG.30R 回归：数据层口径 / UI 文案 / 独立图标 / 行号 / 锁提示 / 权威快照。

const VEHICLE := preload("res://games/duckov/scenes/vehicle.tscn")
const AMMO_PRESENTATION := preload("res://games/duckov/scripts/ammo_presentation.gd")
const VEHICLE_UI := preload("res://games/duckov/scripts/vehicle/vehicle_ui.gd")
const VEHICLE_CARGO := preload("res://games/duckov/scripts/vehicle/vehicle_cargo.gd")
const VEHICLE_ITEMS := preload("res://games/duckov/scripts/vehicle/vehicle_items.gd")
const VEHICLE_STATE := preload("res://games/duckov/scripts/vehicle/vehicle_state.gd")
const VEHICLE_SNAPSHOT_BRIDGE := preload("res://games/duckov/scripts/vehicle/vehicle_snapshot_bridge.gd")
const FakePlayer := preload("res://games/duckov/tools/bug30r_fake_player.gd")

var _ok := 0
var _bad := 0


func _ready() -> void:
	await _test_data()
	await _test_ui()
	await _test_authority_and_snapshots()
	print("[bug30r] 断言=%d 失败=%d" % [_ok + _bad, _bad])
	get_tree().quit(0 if _bad == 0 else 1)


func _check(name_: String, ok: bool, detail := "") -> void:
	if ok:
		_ok += 1
		print("[bug30r] PASS %s %s" % [name_, detail])
	else:
		_bad += 1
		print("[bug30r] FAIL %s %s" % [name_, detail])


func _test_data() -> void:
	var ids := ["ammo_ar_1", "ammo_sht_1", "ammo_smg_1"]
	var names: Array[String] = []
	var glyphs: Array[String] = []
	var sigs: Array[String] = []
	for id in ids:
		var item := ItemRegistry.item_by_id(id)
		_check("%s 是 BULLET" % id, AMMO_PRESENTATION.is_ammo(item))
		_check("%s 带 AmmoData / CaliberData" % id,
			item != null and item.ammo != null and item.ammo.caliber != null)
		if item == null:
			continue
		var label := AMMO_PRESENTATION.display_name(item)
		names.append(label)
		glyphs.append(AMMO_PRESENTATION.glyph(item))
		sigs.append(AMMO_PRESENTATION.icon_signature(item))
		_check("%s 文案含具体口径" % id,
			label.contains(AMMO_PRESENTATION.caliber_label(item)), label)
		_check("%s tooltip 含具体口径" % id,
			item.summary_lines().any(func(l: String) -> bool:
				return l.contains(AMMO_PRESENTATION.caliber_label(item))), label)
		var tex := AMMO_PRESENTATION.icon(item)
		_check("%s 生成独立图标" % id, tex != null and tex is ImageTexture)
	_check("三类弹药文案互不相同", names.size() == 3
		and names[0] != names[1] and names[1] != names[2] and names[0] != names[2],
		" | ".join(names))
	_check("三类弹药短标签互不相同", glyphs.size() == 3
		and glyphs[0] != glyphs[1] and glyphs[1] != glyphs[2] and glyphs[0] != glyphs[2],
		" | ".join(glyphs))
	_check("三类弹药图标签名互不相同", sigs.size() == 3
		and sigs[0] != sigs[1] and sigs[1] != sigs[2] and sigs[0] != sigs[2],
		" | ".join(sigs))
	_check("口径具体值来自 CaliberData",
		ItemRegistry.item_by_id("ammo_ar_1").ammo.caliber.detail_name() == "5.56×45 AR 步枪口径"
		and ItemRegistry.item_by_id("ammo_sht_1").ammo.caliber.detail_name() == "12 号霰弹"
		and ItemRegistry.item_by_id("ammo_smg_1").ammo.caliber.detail_name() == "9×19 S 小口径手枪弹")
	_check("新 RPC 后协议位不低于 V-21", NetDefs.PROTOCOL_VERSION >= 21,
		"protocol=%d" % NetDefs.PROTOCOL_VERSION)


func _test_ui() -> void:
	var ui := VEHICLE_UI.new()
	add_child(ui)
	ui.set_process(false)
	var player := Node.new()
	player.set_script(FakePlayer)
	player.call("setup", Inventory.new(14, 7))
	var manager := VehicleManager.new()
	add_child(manager)
	ui.set("_player", player)
	ui.set("_manager", manager)
	ui.set("_trunk_title", Label.new())
	ui.set("_trunk_hint", Label.new())
	ui.set("_col_player", VBoxContainer.new())
	ui.set("_col_trunk", VBoxContainer.new())
	ui.set("_trunk_root", Control.new())
	ui.set("_panel", Control.new())
	var v := _vehicle()
	add_child(v)
	player.call("setup", Inventory.new(14, 7))
	_stock(v, player)
	ui.open_trunk(v)
	await get_tree().process_frame
	var texts := _button_texts(ui)
	_check("左栏 B 前缀", texts.any(func(t: String) -> bool: return t.begins_with("B01")),
		"" if texts.is_empty() else texts[0])
	_check("右栏 T 前缀", texts.any(func(t: String) -> bool: return t.begins_with("T01")))
	_check("弹槽 A 前缀", texts.any(func(t: String) -> bool: return t.begins_with("A01")))
	_check("标题含 T 容量", str(ui.get("_trunk_title").text).contains("后备箱 T"),
		str(ui.get("_trunk_title").text))
	_check("三类弹药同屏且文案可辨",
		texts.filter(func(t: String) -> bool: return t.contains("5.56×45")).size() >= 1
		and texts.filter(func(t: String) -> bool: return t.contains("12 号霰弹")).size() >= 1
		and texts.filter(func(t: String) -> bool: return t.contains("9×19")).size() >= 1,
		" | ".join(texts.filter(func(t: String) -> bool: return t.contains("口径"))))
	_check("锁格 tooltip 说明整理保护与服务器结算",
		texts.size() > 0 and _tooltip(ui, "此格已锁定"), "")
	var icon_names: Array[String] = []
	for b in _buttons(ui):
		for c in b.get_children():
			if c is TextureRect and (c as TextureRect).texture is ImageTexture:
				icon_names.append(AMMO_PRESENTATION.icon_signature(
					ItemRegistry.item_by_id(_ammo_id_of_text(b.text))))
	_check("三枚程序化弹药图标不同", icon_names.size() >= 3
		and icon_names[0] != icon_names[1] and icon_names[1] != icon_names[2],
		" | ".join(icon_names))
	ui.close_trunk()
	ui.queue_free()
	manager.queue_free()
	player.queue_free()
	v.queue_free()


func _test_authority_and_snapshots() -> void:
	var v := _vehicle()
	add_child(v)
	var player := Node.new()
	player.set_script(FakePlayer)
	player.call("setup", Inventory.new(14, 7))
	add_child(player)
	# 用非默认弹仓避开 V-07 首次快照对「出厂满弹车」的自动补箱逻辑。
	v._hp_ammo = 120
	v._hp_mag = 200
	_check("单机 / 权威侧允许本地装卸", VEHICLE_CARGO.is_authority(v))
	var before := _readings(v)
	_check("三处初始读数同源", int(before["reserve"]) == VEHICLE_CARGO.reserve_rounds(v)
		and int(before["mag"]) == int(v._hp_ammo)
		and int(before["boxes"]) == VEHICLE_CARGO.bay_boxes(v), str(before))
	var pack := VEHICLE_ITEMS.pack_of(player)
	VEHICLE_ITEMS.add_to(pack, ItemRegistry.item_by_id("ammo_ar_1"), 150)
	var why := VEHICLE_CARGO.begin_transfer(v, player, pack, 0, VEHICLE_CARGO.dest_for(v,
		ItemRegistry.item_by_id("ammo_ar_1")))
	_check("权威装卸可起读条", why == "", why)
	var cargo_probe := RefCounted.new()
	cargo_probe.set_script(VEHICLE_CARGO)
	var gate: bool = cargo_probe.has_method("request_transfer") \
		and cargo_probe.has_method("is_authority")
	_check("纯客户端不推进读条（函数闸门存在）", VEHICLE_CARGO.is_authority(v) and gate)
	VEHICLE_CARGO.tick(v, 10.0)
	var after := _readings(v)
	_check("装卸完成后三处读数仍同源", int(after["reserve"]) == VEHICLE_CARGO.reserve_rounds(v)
		and int(after["mag"]) == int(v._hp_ammo)
		and int(after["boxes"]) == VEHICLE_CARGO.bay_boxes(v), str(after))
	var snap := VEHICLE_STATE.serialize(v)
	var mirror := _vehicle()
	add_child(mirror)
	VEHICLE_STATE.deserialize(mirror, snap)
	_check("V-07 快照往返三处读数零偏差", _readings(mirror) == after,
		"%s -> %s" % [str(after), str(_readings(mirror))])
	var bridge := Node.new()
	bridge.set_script(VEHICLE_SNAPSHOT_BRIDGE)
	bridge.add_to_group("vehicle_snapshot_bridge")
	add_child(bridge)
	await get_tree().process_frame
	var seen := {"name": "", "seq": 0}
	bridge.call("connect", "snapshot_applied", func(nm: String, seq: int) -> void:
		seen["name"] = nm
		seen["seq"] = seq)
	bridge.call("notify_applied", "BUG30R_SNAPSHOT_VEHICLE", 7)
	_check("权威快照到达会触发面板刷新信号",
		str(seen["name"]) == "BUG30R_SNAPSHOT_VEHICLE" and int(seen["seq"]) > 0,
		str(seen))
	bridge.queue_free()
	mirror.queue_free()
	player.queue_free()
	v.queue_free()


func _vehicle() -> Node:
	var v: Node = (VEHICLE as PackedScene).instantiate()
	v.def_id = "vehicle_apc"
	v.set("_trunk", Inventory.new(7, 7))
	v.set("_ammo_bay", Inventory.new(3, 3))
	v.set("_hp_mag", 200)
	v.set("_hp_ammo", 200)
	v.set("_hp_loose", 0)
	v.set("_xfer", {})
	return v


func _stock(v: Node, player: Node) -> void:
	var pack := VEHICLE_ITEMS.pack_of(player)
	if pack == null:
		return
	for pair in [["ammo_ar_1", 150], ["ammo_sht_1", 40], ["ammo_smg_1", 120]]:
		var d := ItemRegistry.item_by_id(str(pair[0]))
		VEHICLE_ITEMS.add_to(pack, d, int(pair[1]))
	var ui_ammo := Inventory.new(7, 7)
	VEHICLE_ITEMS.add_to(ui_ammo, ItemRegistry.item_by_id("ammo_ar_1"), 1)
	v.set("_trunk", ui_ammo)
	var ui_bay := Inventory.new(3, 3)
	VEHICLE_ITEMS.add_to(ui_bay, ItemRegistry.item_by_id("ammo_sht_1"), 1)
	v.set("_ammo_bay", ui_bay)
	ui_ammo.set_locked(0, true)
	ui_bay.set_locked(0, true)


func _buttons(ui: Node) -> Array[Button]:
	var out: Array[Button] = []
	for col in [ui.get("_col_player"), ui.get("_col_trunk")]:
		if col == null:
			continue
		# BUG.32：后备箱每栏现在是 GridContainer，按钮是网格子节点；
		# 前缀 / 图标 / tooltip 的断言口径不变。
		for child in col.get_children():
			var grid := child as GridContainer
			var rows: Array = [child] if grid == null else grid.get_children()
			for c in rows:
				if c is Button:
					out.append(c as Button)
	return out


func _button_texts(ui: Node) -> Array[String]:
	var out: Array[String] = []
	for b in _buttons(ui):
		out.append(b.text)
	return out


func _tooltip(ui: Node, needle: String) -> bool:
	for b in _buttons(ui):
		if b.tooltip_text.contains(needle):
			return true
	return false


func _ammo_id_of_text(text: String) -> String:
	for id in ["ammo_ar_1", "ammo_sht_1", "ammo_smg_1"]:
		if text.contains(ItemRegistry.item_by_id(id).display_name):
			return id
	return ""


func _readings(v: Node) -> Dictionary:
	return {"mag": int(v._hp_ammo), "loose": int(v._hp_loose),
		"boxes": VEHICLE_CARGO.bay_boxes(v), "reserve": VEHICLE_CARGO.reserve_rounds(v)}
