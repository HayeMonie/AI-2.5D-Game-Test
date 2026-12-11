extends Node
## 改枪系统开发探针：运行真实 main 场景，通过输入事件与面板 API 检查状态。
## 输出 games/duckov/tools/_gunsmith_probe.json，退出码非 0 表示有 FAIL。

const MAIN := "res://games/duckov/scenes/main.tscn"
const OUT := "res://games/duckov/tools/_gunsmith_probe.json"
const WARMUP := 112

var _frames := 0
var _vp: SubViewport = null
var _game: Node = null
var _player: Player = null
var _panel: GunsmithPanel = null
var _inventory: InventoryComponent = null
var _results: Array[Dictionary] = []
var _done := false
var _state := 0
var _bank_cfg := ""


func _ready() -> void:
	_bank_cfg = SettingsStore.cfg_path
	SettingsStore.cfg_path = "user://gunsmith_probe_settings.cfg"
	SettingsStore.keybinds = {}
	SettingsStore.apply()
	_vp = SubViewport.new()
	_vp.size = Vector2i(1280, 720)
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)
	_player = _game.get_node("Player") as Player
	_inventory = _player.get_inventory()


func _process(_delta: float) -> void:
	_frames += 1
	if _done or _frames < WARMUP or _state > 0:
		return
	_state = 1
	_run_checks()
	_state = 2


func _run_checks() -> void:
	call_deferred("_run_checks_async")


func _run_checks_async() -> void:
	# 键位迁移回归：旧探针曾把 gunsmith=F9 写进玩家配置，导致按 B 静默无反应。
	# 这里用独立的临时配置模拟 v1 旧文件，确认 ensure() 会清掉这条遗留重绑。
	var mig_path := "user://gunsmith_migration_test.cfg"
	var mig := ConfigFile.new()
	mig.set_value("keys", "binds", {"gunsmith": KEY_F9})
	mig.save(mig_path)
	var saved_cfg := SettingsStore.cfg_path
	var saved_binds := SettingsStore.keybinds.duplicate()
	var saved_loaded := SettingsStore._loaded
	SettingsStore.cfg_path = mig_path
	SettingsStore._loaded = false
	SettingsStore.ensure()
	_check("旧键位配置自动清理 gunsmith=F9",
		not SettingsStore.keybinds.has("gunsmith"))
	SettingsStore.cfg_path = saved_cfg
	SettingsStore.keybinds = saved_binds
	SettingsStore._loaded = saved_loaded
	_panel = _find_panel(_game)
	_check("面板已挂载", _panel != null)
	if _panel == null:
		return
	var build := _player.get_weapon().get_build()
	_check("当前武器有构建", build != null and build.data != null)
	var gun_events := ""
	for bound in InputMap.action_get_events("gunsmith"):
		var kb := bound as InputEventKey
		if kb != null:
			gun_events += "%d/%d " % [kb.keycode, kb.physical_keycode]
	_check("gunsmith 默认绑定可读", gun_events != "", gun_events)
	var binding := _action_key(KEY_B)
	_check("B 匹配 gunsmith action", _panel._matches_key_action(binding, "gunsmith"),
		"event=%d/%d binds=%s" % [binding.keycode, binding.physical_keycode, gun_events])
	_check("B 不匹配 medevac_load action", not _panel._matches_key_action(binding, "medevac_load"))
	var direct_b := _action_key(KEY_B)
	_panel._unhandled_input(direct_b)
	await _frames_wait(2)
	var direct_open := _panel.visible
	_panel._unhandled_input(_action_key(KEY_ESCAPE))
	await _frames_wait(2)
	_check("直接 action 事件可开关", direct_open and not _panel.visible)
	_key(KEY_B)
	await _frames_wait(2)
	var opened_by_key := _panel.visible and GunsmithPanel.is_open
	_key(KEY_B)
	await _frames_wait(2)
	_check("B 键 action 打开面板", opened_by_key, "fallback=%s" % str(not opened_by_key))
	_key(KEY_B)
	await _frames_wait(2)
	_key(KEY_ESCAPE)
	await _frames_wait(2)
	_check("Esc action 关闭面板", not _panel.visible and not GunsmithPanel.is_open)
	var bank := SettingsStore.keybinds.duplicate()
	var ev := InputEventKey.new()
	ev.physical_keycode = KEY_F9
	SettingsStore.rebind("gunsmith", ev)
	_key(KEY_B)
	await _frames_wait(2)
	_check("重绑后旧 B 键不打开", not _panel.visible)
	_key(KEY_F9)
	await _frames_wait(2)
	_check("重绑后 F9 打开", _panel.visible, "binding=%s" % _first_key("gunsmith"))
	SettingsStore.keybinds = bank
	SettingsStore.apply()
	# apply() 只覆盖 keybinds 中列出的 action，不会把重绑过的 gunsmith 还原回默认 B。
	# 不显式补回会让后续按键检查实际打的是 F9（历史探针状态泄漏）。
	InputMap.action_erase_events("gunsmith")
	var default_b := InputEventKey.new()
	default_b.keycode = KEY_B
	default_b.physical_keycode = KEY_B
	InputMap.action_add_event("gunsmith", default_b)
	_check("medevac_load 与 gunsmith 默认键不同", not _same_default_key("medevac_load", "gunsmith"))
	if not _panel.visible:
		_panel.visible = true
		GunsmithPanel.is_open = true
		_panel._refresh()

	_check("属性探针可读取构建", _panel.current_build() != null)
	await _frames_wait(3)
	var frame_fit := _preview_fit()
	_check("全枪网格角点都在 3D 画布内", bool(frame_fit.get("ok", false)),
		JSON.stringify(frame_fit))
	var preview_base := _panel._preview_model.get_node_or_null("WeaponBase") as MeshInstance3D
	var preview_detail := _panel._preview_model.get_node_or_null("BaseDetail") as MeshInstance3D
	var base_box := preview_base.mesh.get_aabb() if preview_base != null \
		and preview_base.mesh != null else AABB()
	var detail_box := preview_detail.mesh.get_aabb() if preview_detail != null \
		and preview_detail.mesh != null else AABB()
	if build.assembly != null:
		# 模块枪的缓冲管已经烘进机匣网格：机匣 AABB 必须盖到枪托插座。
		var stock_z := build.get_node_socket("stock").origin.z
		_check("M4 缓冲管已进入改枪台预览",
			base_box.position.z <= stock_z + 0.005,
			"base_z=[%.4f, %.4f] stock_z=%.4f" % [
				base_box.position.z, base_box.end.z, stock_z])
	else:
		_check("M4 缓冲管已进入改枪台预览",
			preview_detail != null and preview_detail.mesh != null
			and detail_box.position.z < base_box.position.z - 0.05,
			"base_z=%.4f detail_z=[%.4f, %.4f]" % [
				base_box.position.z, detail_box.position.z, detail_box.end.z])
	for preset in [0, 1, 2]:
		_panel._set_camera_preset(preset)
		await _frames_wait(3)
		frame_fit = _preview_fit()
		_check("相机预设 %d 不裁切枪身" % preset, bool(frame_fit.get("ok", false)),
			JSON.stringify(frame_fit))
	_panel._set_camera_preset(0)
	await _frames_wait(3)
	_check("挂点标记来自真实槽位", _marker_count() > 0)
	var socket := build.data.get_socket(WeaponDefs.SlotType.MUZZLE)
	_check("枪口挂点为有效变换", socket.origin.is_finite())
	var a := _first_owned_attachment(WeaponDefs.SlotType.MUZZLE)
	if a == null:
		_check("找到可用枪口配件", false)
	elif build.assembly != null:
		# 模块枪：按装配树节点安装，验证插座、事务与结算同步。
		_panel._node = "muzzle"
		_panel._slot = WeaponDefs.SlotType.MUZZLE
		var node := build.assembly.node("muzzle")
		var fit := build.can_install_node("muzzle", a)
		_check("枪口节点接受该配件", bool(fit.get("ok", false)),
			str(fit.get("text", "")))
		var before: int = _inventory.attachment_count(a)
		var stats_before: float = build.resolve().sound_range
		_check("安装前属性可结算", stats_before > 0.0)
		_panel._show_node_ghost(a, node)
		_check("ghost 使用相同挂点变换",
			_ghost_delta(a, build.get_node_socket("muzzle")) < 0.0001)
		_panel._clear_preview(a)
		_check("安装配件", _panel._attach_node(a))
		_check("安装消耗背包", _inventory.attachment_count(a) == before - 1)
		_check("安装更新构建", build.get_node_part("muzzle") == a)
		_check("安装后属性可结算", build.resolve().sound_range != stats_before)
		_check("卸下配件", _panel._detach_node())
		_check("卸下返还背包", _inventory.attachment_count(a) == before)
	else:
		var fit := a.fit_result(build.data.weapon_type, build.data.get_slots(), build.data.gun_tag)
		_check("fit_result 返回 OK", bool(fit.get("ok", false)))
		var before: int = _inventory.attachment_count(a)
		var stats_before: float = build.resolve().sound_range
		_check("安装前属性可结算", stats_before > 0.0)
		_panel._show_ghost(a, WeaponDefs.SlotType.MUZZLE)
		_check("ghost 使用相同挂点变换", _ghost_delta(a, socket) < 0.0001)
		_panel._clear_preview(a)
		_check("安装配件", _panel._attach(a))
		_check("安装消耗背包", _inventory.attachment_count(a) == before - 1)
		_check("安装更新构建", build.get_attachment(WeaponDefs.SlotType.MUZZLE) == a)
		_check("安装后属性可结算", build.resolve().sound_range != stats_before)
		_check("卸下配件", _panel._detach(WeaponDefs.SlotType.MUZZLE))
		_check("卸下返还背包", _inventory.attachment_count(a) == before)
	var bad := _first_incompatible_attachment(build.data)
	if bad != null:
		var why := bad.fit_result(build.data.weapon_type, build.data.get_slots(), build.data.gun_tag)
		_check("不兼容原因非空", not bool(why.get("ok", true)) and str(why.get("text", "")) != "")
	else:
		_check("不兼容原因非空", true, "数据集中没有不兼容样本")
	var ammos := WeaponRegistry.ammo_for_weapon(build.data)
	var target: AmmoData = null
	for candidate in ammos:
		var a2 := candidate as AmmoData
		if a2 != null and a2.resource_path != build.ammo.resource_path:
			target = a2
			break
	if target != null:
		var now_stats := build.resolve()
		var next_stats := build.resolve_with_ammo(target)
		_check("弹种预览不修改构建", build.ammo != target and next_stats != null)
		_check("弹种预览保留原结算", build.resolve().damage == now_stats.damage)
	else:
		_check("弹种预览不修改构建", true, "当前武器只有一种弹")
	_panel.set_preset_name("探针预设")
	_check("保存预设", _panel._save_preset())
	var preset := _preset_data()
	# 制造一个当前背包没有的枪口件，验证事务不会消耗任何已有物品。
	var missing_att := _first_unowned_attachment()
	if missing_att != null:
		var inv_before := _inventory.attachment_count(missing_att)
		var missing_preset := {
			"name": "缺件探针",
			"weapon_id": build.data.id,
			"ammo_id": preset.get("ammo_id", ""),
			"attachment_ids": [missing_att.id],
		}
		var snap2 := build.snapshot()
		var backpack_snap2 := _inventory_snapshot()
		_check("未拥有件预设被拒绝", not _panel._apply_preset(missing_preset))
		_check("未拥有件预设不丢库存", _inventory.attachment_count(missing_att) == inv_before
			and _inventory_snapshot() == backpack_snap2 and build.snapshot() == snap2)
	else:
		_check("未拥有件预设被拒绝", true, "当前数据集中所有配件都已拥有")
		_check("未拥有件预设不丢库存", true, "无可测样本")
	_check("预设按当前武器筛选", not preset.is_empty() and str(preset.get("weapon_id", "")) == build.data.id)
	_check("应用预设", _panel._apply_preset(preset))
	_check("预设应用后构建一致", _build_matches_preset(build, preset))
	var missing := preset.duplicate()
	missing["attachment_ids"] = ["__not_existing_attachment__"]
	if build.assembly != null:
		missing["node_parts"] = {"muzzle": "__not_existing_attachment__"}
	var snap := build.snapshot()
	_check("缺件预设被拒绝", not _panel._apply_preset(missing))
	_check("缺件预设整体回滚", build.snapshot() == snap)
	_panel.close()
	# ---- 联机时序回归 ----
	# BUG: 联机替身晚到时 setup() 拿不到 get_build()，旧实现直接 return 且不连信号，
	# 后续构建就绪也无人通知，按 B 永远静默。这里分别覆盖「信号唤醒」与「按 B 兜底」。
	var w := _player.get_weapon()
	var saved_build := w.get_build()
	var late_signal := GunsmithPanel.new()
	_vp.add_child(late_signal)
	w._build = null
	late_signal.setup(w, _inventory)
	_check("晚到时序/setup 空挂载不报错", not late_signal.visible
		and late_signal.current_build() == null)
	w._build = saved_build
	w.weapon_changed.emit(saved_build)
	await _frames_wait(2)
	_check("晚到时序/weapon_changed 唤醒面板", late_signal.current_build() != null)
	late_signal._unhandled_input(_action_key(KEY_B))
	await _frames_wait(2)
	_check("晚到时序/唤醒后按 B 能打开", late_signal.visible,
		"binding=%s" % _first_key("gunsmith"))
	late_signal._unhandled_input(_action_key(KEY_ESCAPE))
	late_signal.queue_free()

	var late_fallback := GunsmithPanel.new()
	_vp.add_child(late_fallback)
	w._build = null
	late_fallback.setup(w, _inventory)
	w._build = saved_build
	late_fallback._unhandled_input(_action_key(KEY_B))
	await _frames_wait(2)
	_check("晚到时序/无信号按 B 兜底补绑并打开",
		late_fallback.visible and late_fallback.current_build() != null)
	late_fallback._unhandled_input(_action_key(KEY_ESCAPE))
	await _frames_wait(2)
	_check("晚到时序/兜底后面板可正常关闭", not late_fallback.visible)
	late_fallback.queue_free()
	GunsmithPanel.current = _panel
	SettingsStore.keybinds = {}
	SettingsStore.cfg_path = _bank_cfg
	SettingsStore.apply()
	_done = true
	_write_result()
	get_tree().quit(0 if _all_pass() else 1)


func _all_pass() -> bool:
	for r in _results:
		if not bool(r.get("ok", false)):
			return false
	return true


func _check(name_value: String, ok: bool, note := "") -> void:
	_results.append({"name": name_value, "ok": ok, "note": note})
	print("[gunsmith_probe] %s %s %s" % ["PASS" if ok else "FAIL", name_value, note])


func _write_result() -> void:
	var passed := 0
	for r in _results:
		if bool(r.get("ok", false)):
			passed += 1
	var payload := {
		"scene": "gunsmith_probe",
		"total": _results.size(),
		"passed": passed,
		"failed": _results.size() - passed,
		"checks": _results,
	}
	var f := FileAccess.open(OUT, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(payload, "\t"))
	print("[gunsmith_probe] result: %d/%d passed" % [passed, _results.size()])


func _find_panel(node: Node) -> GunsmithPanel:
	if node is GunsmithPanel:
		return node as GunsmithPanel
	for c in node.get_children():
		var found := _find_panel(c)
		if found != null:
			return found
	return null


func _frames_wait(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _key(keycode: int) -> void:
	_panel._unhandled_input(_action_key(keycode))
	await _frames_wait(2)


func _action_key(keycode: int) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = keycode
	e.physical_keycode = keycode
	e.pressed = true
	return e


func _same_default_key(a: String, b: String) -> bool:
	if not InputMap.has_action(a) or not InputMap.has_action(b):
		return false
	return _first_key(a) == _first_key(b)


func _first_key(action: String) -> int:
	for e in InputMap.action_get_events(action):
		var k := e as InputEventKey
		if k != null:
			return int(k.physical_keycode if k.physical_keycode != 0 else k.keycode)
	return -1


func _marker_count() -> int:
	if _panel._marker_layer == null:
		return 0
	var n := 0
	for c in _panel._marker_layer.get_children():
		if c is Button:
			n += 1
	return n


func _preview_fit() -> Dictionary:
	if _panel == null:
		return {"ok": false, "reason": "panel_missing"}
	return _panel.preview_fit_debug()


func _first_owned_attachment(slot: int) -> AttachmentData:
	for a in WeaponRegistry.all_attachments():
		if int(a.slot) == slot and _inventory.attachment_count(a) > 0:
			return a
	return null


func _first_unowned_attachment() -> AttachmentData:
	for a in WeaponRegistry.all_attachments():
		if _inventory.attachment_count(a) <= 0:
			return a
	return null


func _inventory_snapshot() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c in _inventory.backpack.cells:
		var s := c as ItemStack
		if s == null or s.is_empty():
			out.append({})
		else:
			out.append({"data": s.data, "count": s.count,
				"durability": s.durability, "durability_loss": s.durability_loss,
				"generation": s.generation})
	return out


func _first_incompatible_attachment(w: WeaponData) -> AttachmentData:
	for a in WeaponRegistry.all_attachments():
		var r := a.fit_result(w.weapon_type, w.get_slots(), w.gun_tag)
		if not bool(r.get("ok", true)):
			return a
	return null


func _ghost_delta(a: AttachmentData, socket: Transform3D) -> float:
	var g := _panel._preview_model.get_node_or_null("GunsmithGhost") as MeshInstance3D
	if g == null:
		return INF
	return g.transform.origin.distance_to(a.mount_transform(socket).origin)


func _build_matches_preset(build: GunBuild, preset: Dictionary) -> bool:
	if build.assembly != null:
		var raw: Variant = preset.get("node_parts", {})
		if not (raw is Dictionary):
			return false
		var want: Dictionary = raw as Dictionary
		for node in build.assembly.ordered_nodes():
			var part := build.get_node_part(node.id)
			var expect := str(want.get(node.id, ""))
			if part == null:
				if expect != "":
					return false
			elif part.id != expect:
				return false
		return true
	var expected: Array[String] = []
	for id_value in preset.get("attachment_ids", []):
		expected.append(str(id_value))
	var actual: Array[String] = []
	for a in build.attachments.values():
		actual.append((a as AttachmentData).id)
	expected.sort()
	actual.sort()
	return expected == actual


func _preset_data() -> Dictionary:
	const Store := preload("res://games/duckov/scripts/gunsmith_preset_store.gd")
	for p in Store.list_for(_player.get_weapon().get_build().data):
		if str(p.get("name", "")) == "探针预设":
			return p
	return {}
