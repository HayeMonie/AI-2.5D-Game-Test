extends Node3D
## 临时冒烟：走近箱子 → HUD 提示 → 按 E → 逐格显形 → 取走 → 收手。
## 跑的是 player / hud / inventory_ui 这条接线，S6 的逻辑用例在 rust_test.gd 里。

const P_SCENE := preload("res://games/duckov/scenes/player.tscn")
const HUD_SCENE := preload("res://games/duckov/scenes/hud.tscn")
const INV_SCENE := preload("res://games/duckov/scenes/inventory.tscn")

var _bad := 0


func _ck(name: String, ok: bool, detail: String) -> void:
	print("[smoke] %s  %s  %s" % [name, "OK" if ok else "BAD", detail])
	if not ok:
		_bad += 1


func _wait(frames: int) -> void:
	for _i in frames:
		await get_tree().physics_frame


func _ready() -> void:
	var p := P_SCENE.instantiate() as Player
	add_child(p)
	p.global_position = Vector3(0.0, 0.0, 0.0)
	await _wait(3)

	var hud_inst := HUD_SCENE.instantiate()
	add_child(hud_inst)
	var hud := hud_inst.get_node("Panel") as ShootingHud
	hud.setup(p, p.get_weapon(), null)
	p.set_hud(hud)

	var inv_inst := INV_SCENE.instantiate()
	add_child(inv_inst)
	var panel := inv_inst.get_node("Panel") as InventoryPanel
	panel.setup(p.get_inventory())

	var box := ItemRegistry.item_by_id("container_m")
	var lc := LootContainer.spawn(p.global_position + Vector3(1.0, 0.0, 0.0), box,
		LootContainer.roll_contents(box, 9))
	await _wait(3)
	_ck("箱子落地", lc != null and lc.can_search(), "格数=%d" % lc.contents.used_count())

	p._update_prompt()
	_ck("走近出提示", hud.get("_prompt") != ""
		and str(hud.get("_prompt")).contains("搜索"), str(hud.get("_prompt")))

	p._try_interact()
	await _wait(3)
	_ck("按 E 打开搜索面板", panel.visible and panel._search != null
		and panel._right_grid.get_child_count() > 0,
		"is_open=%s 右列格子=%d" % [str(InventoryPanel.is_open),
			panel._right_grid.get_child_count()])
	_ck("搜索中提示让位（不再叠一行）", str(hud.get("_prompt")) == "",
		str(hud.get("_prompt")))

	# 容器 1.5 s + 每格 0.12 s：6 格要 2.22 s，给 200 帧（3.3 s）留足
	await _wait(200)
	var shown := panel._search.revealed_count()
	_ck("摸够时间 → 全部显形", shown == panel._search.slot_count(),
		"显形 %d / %d" % [shown, panel._search.slot_count()])

	# 三列固定：左=角色信息 / 中=自己背包 / 右=搜刮目标
	_ck("搜刮和背包是同一块界面（左角色 / 中背包 / 右目标）",
		panel._right_grid.get_child_count() > 0
		and panel._grid.get_child_count() > 0
		and panel._stat_box.get_child_count() > 0
		and panel._slot_box.get_child_count() > 0,
		"左 状态%d行 装备%d件 / 中 %d 格 / 右 %d 格" % [
			panel._stat_box.get_child_count(), panel._slot_box.get_child_count(),
			panel._grid.get_child_count(), panel._right_grid.get_child_count()])

	# 真实鼠标左键（fire 就绑在左键上）落在格子上：搜索不许被打断、不许走火。
	# 这是之前的 bug：左键被当成"想开枪"→ 收手关面板 → 同一帧开火判定已放行。
	var shots := 0
	if p.get_weapon() != null:
		p.get_weapon().fired.connect(func(_stats: WeaponStats) -> void:
			shots += 1)
	var cell := panel._right_grid.get_child(0) as Button
	var at := cell.get_global_rect().get_center()
	var down := InputEventMouseButton.new()
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	down.position = at
	down.global_position = at
	Input.parse_input_event(down)
	await _wait(2)
	var up := down.duplicate() as InputEventMouseButton
	up.pressed = false
	Input.parse_input_event(up)
	await _wait(2)
	_ck("真实左键点格子：搜索没被打断、也没走火",
		panel._search != null and InventoryPanel.is_open and panel.visible
		and p.get("_search") != null and shots == 0,
		"is_open=%s search=%s 开火 %d 次" % [str(InventoryPanel.is_open),
			str(p.get("_search") != null), shots])

	# 取走一件走按钮回调（headless 里 GUI 投递点不动真实按钮，click 语义等价）
	var before := p.get_inventory().backpack.used_count()
	cell.pressed.emit()
	await _wait(2)
	_ck("点左栏格子取走一件，面板保持打开",
		p.get_inventory().backpack.used_count() == before + 1
		and panel._search != null and InventoryPanel.is_open and panel.visible,
		"背包 %d → %d，is_open=%s" % [before, p.get_inventory().backpack.used_count(),
			str(InventoryPanel.is_open)])

	panel._search_take_all.pressed.emit()
	await _wait(3)
	var pack := p.get_inventory().backpack
	# 背包只有 10 格，装不下就只剩"装满"这一个结果，两者都算搬到位
	_ck("全部拿走 → 搬空（或背包装满）",
		lc.contents.used_count() == 0 or pack.used_count() == pack.cells.size(),
		"箱里剩 %d，背包 %d 堆" % [lc.contents.used_count(),
			pack.used_count()])

	panel.close_search()
	# 缓冲只有 0.25 s，headless 一帧可能就 0.1 s，取这几帧里的峰值最稳
	var grace_seen := 0.0
	for _k in 5:
		await get_tree().process_frame
		grace_seen = maxf(grace_seen, float(p.get("_ui_fire_grace")))
	_ck("刚收手的那一帧不许顺着左键开火", grace_seen > 0.0,
		"缓冲峰值 %.2f s" % grace_seen)
	await _wait(3)
	_ck("收手 → 解锁、面板收起",
		p.get("_search") == null and p.get("_search_lock") == false
		and not panel.visible and not InventoryPanel.is_open,
		"search=%s lock=%s" % [str(p.get("_search")), str(p.get("_search_lock"))])

	p._update_prompt()
	_ck("空箱子不再给提示", str(hud.get("_prompt")) == "", str(hud.get("_prompt")))

	print("[smoke] 失败项=%d" % _bad)
	get_tree().quit()
