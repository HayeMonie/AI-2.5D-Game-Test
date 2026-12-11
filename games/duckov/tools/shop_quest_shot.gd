extends Node3D
## SYS.4 商店 + SYS.5 任务的肉眼验收三张图：交易页 / 任务板 / 任务日志。
##
## 走真主场景（真地形 + 真玩家 + 真 ShopService / QuestService + 真
## TraderPanel），不用替身，所以截图里看到的就是玩家会看到的。装进离屏
## SubViewport 是为了让出图不受窗口大小和显卡刷新影响，尺寸固定 1280×720。
##
## 用法：
##   godot --path D:\GodotProject\warducks --resolution 1280x720 \
##         res://games/duckov/tools/shop_quest_shot.tscn
## 产物：tools/_shop_open.png / _quest_open.png / _quest_journal.png

const MAIN := "res://games/duckov/scenes/main.tscn"
const SIZE := Vector2i(1280, 720)
## 主场景要几帧才把地形、玩家、64 个商人摆点、面板都挂好
const WARMUP_SEC := 4.0

var _vp: SubViewport = null
var _game: Node = null
var _player: Player = null
var _merchant: ShopMerchant = null


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)
	await _sec(WARMUP_SEC)
	_player = get_tree().get_first_node_in_group("player") as Player
	if _player == null or not _pick_merchant():
		print("[shop-quest-shot] 没捞到玩家或有货的商人，出不了图")
		get_tree().quit(1)
		return
	await _shot_shop()
	await _shot_quest()
	await _shot_journal()
	get_tree().quit(0)


## 挑一家真有货的（本体里有 4 家空货架，截出来是空的没意义）
func _pick_merchant() -> bool:
	var svc := ShopService.of(get_tree())
	for n in get_tree().get_nodes_in_group("shop_site"):
		var m := n as ShopMerchant
		if m == null or m.shop() == null:
			continue
		if svc != null and svc.visible_entries(m.shop()).is_empty():
			continue
		_merchant = m
		return true
	return false


# ---------------------------------------------------------------- ① 交易页
func _shot_shop() -> void:
	# 现金走通用钱包 `Wallet`：开局就有 800000，"买入"不会是灰的，
	# 所以这里不用再人工塞钱，拍到的就是真实开局的面板。
	var p := _merchant.global_position
	GmPanel.teleport_to(_player, Vector2(p.x + 2.0, p.z + 2.0))
	await _sec(1.2)
	Input.action_press("interact")
	await _frames(2)
	Input.action_release("interact")
	await _sec(0.6)
	# 摆点旁边常有补给点 / 箱子把这一下 E 吃掉（不算 bug），兜底直接开
	if not TraderPanel.is_open and TraderPanel.current != null:
		TraderPanel.current.open_for(_merchant)
		await _sec(0.4)
	var svc := ShopService.of(get_tree())
	var inv := _player.get_inventory() if _player != null else null
	var n_rows := 0 if svc == null else svc.visible_entries(_merchant.shop()).size()
	print("[shop-quest-shot] ① 交易页：%s 货架 %d 件 / 标题「%s」" % [
		_merchant.label(), n_rows,
		"" if TraderPanel.current == null else TraderPanel.current.title_text()])
	print("[shop-quest-shot] ① 距离 %.1f m（够得着 %.0f m）is_open=%s 现金=%d" % [
		_player.global_position.distance_to(_merchant.global_position),
		_merchant.reach(), str(TraderPanel.is_open),
		0 if inv == null else inv.money])
	_save("res://games/duckov/tools/_shop_open.png")


# ---------------------------------------------------------------- ② 任务板
func _shot_quest() -> void:
	if TraderPanel.current == null:
		return
	TraderPanel.current.open_quests()
	await _sec(0.4)
	var qs := QuestService.of(get_tree())
	var n_av := 0 if qs == null else qs.available().size()
	# 右栏要挑中一条才刷得出任务详情，不然就是一句"左边挑一条看看"
	if qs != null:
		var list := qs.available()
		if not list.is_empty():
			TraderPanel.current._on_select((list[0] as QuestData).id)
		await _sec(0.3)
	print("[shop-quest-shot] ② 任务板：可接 %d 条 / 标题「%s」" % [
		n_av, TraderPanel.current.title_text()])
	_save("res://games/duckov/tools/_quest_open.png")


# ---------------------------------------------------------------- ③ 任务日志
## 野外按 J。先接一条，日志里才有"进行中"可看；再走开几步 —— 日志页不跟着
## "走开就收"（`open_journal` 把 `_site_locked` 放掉了），这一步顺手验了它。
func _shot_journal() -> void:
	var qs := QuestService.of(get_tree())
	var picked := -1
	if qs != null:
		for q in qs.available():
			if q == null:
				continue
			if qs.accept(q.id):
				picked = q.id
				break
	if TraderPanel.current != null:
		TraderPanel.current.close()
	var p := _merchant.global_position
	GmPanel.teleport_to(_player, Vector2(p.x + 14.0, p.z + 14.0))
	await _sec(1.2)
	Input.action_press("quest_log")
	await _frames(2)
	Input.action_release("quest_log")
	await _sec(0.6)
	if not TraderPanel.is_open and TraderPanel.current != null:
		TraderPanel.current.open_journal()
		await _sec(0.3)
	if picked >= 0 and TraderPanel.current != null:
		TraderPanel.current._on_select(picked)
	await _sec(0.3)
	print("[shop-quest-shot] ③ 任务日志：走开到 %.1f m（够得着 %.0f m）后还开着=%s / 选中 #%d" % [
		_player.global_position.distance_to(_merchant.global_position),
		_merchant.reach(), str(TraderPanel.is_open), picked])
	_save("res://games/duckov/tools/_quest_journal.png")


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	print("[shop-quest-shot] %s err=%d" % [path, img.save_png(path)])


func _sec(t: float) -> void:
	await get_tree().create_timer(t).timeout


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame
