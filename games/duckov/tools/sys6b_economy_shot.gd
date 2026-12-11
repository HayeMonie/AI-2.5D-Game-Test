extends Node3D
## SYS.6b 通用金币与经济系统的肉眼验收：把经济总览面板同一屏拍几张。
##
## 四张图，每张对应一条验收标准里"肉眼看得出"的那一半：
##   ① 开局：金币 800000、七路战地分全 0、供给系数 1.00
##   ② 抛售同一品类四轮后：供给系数被压到地板、单价逐次下降
##   ③ 局末结算：固定转化率，金币 + 经验两个数字都出来
##   ④ 赛季重置前后：密度回升、代数冲刷、金币一分不动
##
## 用法：
##   godot --path D:\GodotProject\warducks --resolution 1280x720 \
##         res://games/duckov/tools/sys6b_economy_shot.tscn
## 产物：games/duckov/tools/_econ_*.png

const MAIN := "res://games/duckov/scenes/main.tscn"
const SIZE := Vector2i(1280, 720)
const OUT_DIR := "res://games/duckov/tools/"

var _vp: SubViewport = null
var _panel: EconomyPanel = null
var _player: Player = null
var _econ: EconomyService = null
var _net := 0


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	var game := (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(game)
	await _sec(3.0)
	_player = get_tree().get_first_node_in_group("player") as Player
	_econ = EconomyService.of(get_tree())
	_panel = _find_panel(game)
	if _player == null or _panel == null or _econ == null:
		print("[econ-shot] 场景没起来 player=%s panel=%s econ=%s" % [
			str(_player != null), str(_panel != null), str(_econ != null)])
		get_tree().quit(1)
		return
	_net = _player.net_id
	# 面板由 `main._setup_economy()` 建好并 setup 过了，这里只负责显示

	await _shot_start()
	await _shot_supply()
	await _shot_settle()
	await _shot_season()
	get_tree().quit(0)


# ---------------------------------------------------------------- ① 开局

func _shot_start() -> void:
	await _show("① 开局：金币 %d ｜ 供给系数 %.2f" % [
		Wallet.balance_of(_net), _econ.supply_factor(0)])
	_save("_econ_1_start.png")


# ---------------------------------------------------------------- ② 供给系数

func _shot_supply() -> void:
	var svc := ShopService.of(get_tree())
	var data := _sellable_item()
	if svc == null or data == null:
		print("[econ-shot] 没有商人 / 可卖物品，跳过 ②")
		return
	var lines: Array[String] = []
	for i in 4:
		_player.get_inventory().backpack.add(data, 20)
		var idx := _player.get_inventory().backpack.first_index_of(data)
		var r := svc.sell(_dummy_shop(), _player.get_inventory(), idx, 20)
		lines.append("%d" % int(r.get("price", 0)))
	await _show("② 连续抛售同一品类四轮：单价 %s ｜ 供给系数 %.2f" % [
		" → ".join(lines), _econ.supply_factor(data.category)])
	_save("_econ_2_supply.png")


# ---------------------------------------------------------------- ③ 局末分流

func _shot_settle() -> void:
	EconomyService.gm_gold_rate = -1.0
	_econ.settle(_net)
	_econ.add_score(_net, "capture", 20.0)
	_econ.add_score(_net, "haul", 20.0)
	var p := _econ.settle(_net)
	await _show("③ 局末结算：金币 %d ＋ 经验 %.0f ｜ 转化率 %.2f" % [
		int(p.get("gold", 0)), float(p.get("exp", 0.0)), float(p.get("rate", 0.0))])
	_save("_econ_3_settle.png")


# ---------------------------------------------------------------- ④ 赛季重置

func _shot_season() -> void:
	var before := Wallet.balance_of(_net)
	await _show("④ 重置前：金币 %d ｜ 赛季 %d ｜ 密度 %.0f ｜ 代数下限 %d" % [
		before, _econ.season(), ZoneMap.density_max(), _econ.gen_floor()])
	_save("_econ_4_before_season.png")
	var p := _econ.reset_season()
	await _show("④ 重置后：金币 %d（不变）｜ 赛季 %d ｜ 密度 %.0f ｜ 代数下限 %d" % [
		int(p.get("gold_after", 0)), _econ.season(), ZoneMap.density_max(), _econ.gen_floor()])
	_save("_econ_5_after_season.png")


# ---------------------------------------------------------------- 小工具

func _show(note: String) -> void:
	_panel.refresh_now()
	_panel.visible = true
	_panel.status_text(note)
	await _frames(6)
	_panel.visible = true
	EconomyPanel.is_open = true
	await _frames(2)


func _save(name: String) -> void:
	var img := _vp.get_texture().get_image()
	var err := img.save_png(OUT_DIR + name)
	print("[econ-shot] %s err=%d visible=%s" % [name, err, str(_panel.visible)])


func _dummy_shop() -> ShopData:
	var shop := ShopData.new()
	shop.path_id = -1
	shop.sell_factor = 1.0
	shop.return_cash = false
	return shop


func _sellable_item() -> ItemData:
	for d in ItemRegistry.items():
		if d == null or d.sticky:
			continue
		if d.value >= 100 and d.is_stackable():
			return d
	return null


func _find_panel(node: Node) -> EconomyPanel:
	if node is EconomyPanel:
		return node as EconomyPanel
	for c in node.get_children():
		var found := _find_panel(c)
		if found != null:
			return found
	return null


func _sec(t: float) -> void:
	var end := Time.get_ticks_msec() + int(t * 1000.0)
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame
