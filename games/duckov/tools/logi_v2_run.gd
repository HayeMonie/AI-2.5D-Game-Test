extends Node3D
## 后勤 v2 全链**自动跑一遍** + 关键节点截图（真机、真玩家、真账本）。
##
## 与 logi_v2_play.tscn 的差别：那份是给人手动点的驾驶舱，这份是我自己
## 按同样顺序把六步跑完，每步截一张图留档 —— 跑链走的是**同一批服务 API**
## （采集那步是真挖，走 LogiSiteV2.harvest_once），账目和手动跑完全一致。
##
## 产物：tools/_logi_v2_run_1_harvest.png … _run_6_base.png（六张）
## 用法：godot --headless --path D:\GodotProject\warducks \
##         res://games/duckov/tools/logi_v2_run.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const SIZE := Vector2i(1280, 720)
const OUT := "res://games/duckov/tools/_logi_v2_run_%d_%s.png"

const SPOT_FIELD := Vector2(452, -512)
const SPOT_PARK := Vector2(230, -600)
const SPOT_BASE := Vector2(400, -534)

var _frames := 0
var _vp: SubViewport = null
var _player: Player = null
var _svc: LogiServiceV2 = null
var _banner: Label = null
var _status: Label = null
var _coins0 := 0


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_vp.add_child((load(MAIN) as PackedScene).instantiate())
	_build_hud()


func _process(_delta: float) -> void:
	_frames += 1
	match _frames:
		25:
			_setup()
		35:
			_step_harvest()
		43:
			_shot(1, "harvest")
		51:
			_step_refine()
		59:
			_shot(2, "refine")
		67:
			_step_factory()
		75:
			_shot(3, "factory")
		83:
			_step_depot()
		91:
			_shot(4, "depot")
		95:
			_step_haul()
		103:
			_shot(5, "haul")
		108:
			_step_base()
		115:
			_shot(6, "base")
		117:
			print("[logi-v2-run] 六步跑完，退出码 0")
			get_tree().quit(0)


func _setup() -> void:
	_player = get_tree().get_first_node_in_group("player") as Player
	_svc = LogiServiceV2.of(get_tree())
	if _player == null or _svc == null:
		print("[logi-v2-run] 主场景没起来，中止")
		get_tree().quit(1)
		return
	_player.get_attributes().health.invincible = true
	_svc.set_auto(false)
	GmPanel.teleport_to(_player, SPOT_FIELD)
	_coins0 = Wallet.balance_of(_net())
	print("[logi-v2-run] 就位：无敌开 / 自动产能关 / 已传到锈料田")


## ① 采集：真挖（读条那套逻辑的即时版），挖 7 次每次 6 个 = 42
## （够精炼厂连烧两批 20+20，第二批建材才够弹药箱配方吃）
func _step_harvest() -> void:
	var field := _site("field_scrap_a")
	var got := 0
	for _i in 7:
		got += field.harvest_once(_player)
	_banner.text = "① 采集 · 锈料田"
	_status.text = "背包锈料 %d 个（挖 %d 次 × 6，采空后 150 s 回 30%%）" % [
		LogiItemsV2.count_of(LogiItemsV2.pack_of(_player), "scrap"), got / 6 if got >= 6 else 1]
	print("[logi-v2-run] ① 采集：进背包 %d（现存 %d）" % [got,
		LogiItemsV2.count_of(LogiItemsV2.pack_of(_player), "scrap")])


## ② 精炼：20 锈料 → 10 建材，25 s 一批
func _step_refine() -> void:
	var pack := LogiItemsV2.pack_of(_player)
	var have := LogiItemsV2.count_of(pack, "scrap")
	_svc.store_from_pack(pack, "refinery_safe", "scrap", have, "run")
	var ok := _svc.enqueue("refinery_safe", "r_bmats", "") > 0
	var ok2 := _svc.enqueue("refinery_safe", "r_bmats", "") > 0
	for _i in 520:
		_svc.tick(0.1)
	GmPanel.teleport_to(_player, SPOT_PARK)
	_banner.text = "② 精炼 · 工业园（一次到场：炼→造→存）"
	_status.text = "锈料 %d 入厂 → 下单建材×2 %s ｜ 厂内：锈料 %.0f → 建材 %.0f（2 批 × 20→10）" % [
		have, "成功" if ok and ok2 else "失败", _svc.stock_of("refinery_safe", "scrap"),
		_svc.stock_of("refinery_safe", "bmats")]
	print("[logi-v2-run] ② 精炼：%s" % _status.text)


## ③ 工厂：建材 20 → 弹药箱 4 箱（20 单位），30 s
func _step_factory() -> void:
	var bmats := _svc.stock_of("refinery_safe", "bmats")
	_svc.submit("fac_safe", "bmats", _svc.withdraw("refinery_safe", "bmats", bmats, "run"), "run")
	var ok := _svc.enqueue("fac_safe", "f_ammo", "") > 0
	for _i in 300:
		_svc.tick(0.1)
	_banner.text = "③ 兵工厂 · 出厂即箱（5 单位/箱）"
	_status.text = "建材 %.0f 转入 → 下单弹药箱 %s ｜ 厂内弹药箱 %.0f（= %.0f 箱）" % [
		bmats, "成功" if ok else "失败", _svc.stock_of("fac_safe", "ammo"),
		_svc.stock_of("fac_safe", "ammo") / 5.0]
	print("[logi-v2-run] ③ 工厂：%s" % _status.text)


## ④ 入库：弹药箱进安全区大库
func _step_depot() -> void:
	var crates := _svc.stock_of("fac_safe", "ammo")
	var got := _svc.withdraw("fac_safe", "ammo", crates, "run")
	var put := _svc.submit("depot_safe", "ammo", got, "run")
	_banner.text = "④ 大库 · 补给囤货（按类分账）"
	_status.text = "弹药箱 %.0f → 安全区大库（收 %.0f）｜ 大库现弹药 %.0f / 上限 %.0f" % [
		got, put, _svc.stock_of("depot_safe", "ammo"), _svc.capacity_of("depot_safe", "ammo")]
	print("[logi-v2-run] ④ 入库：%s" % _status.text)


## ⑤ 需求板：把 base_bridge 的兵员补给掏空 → 一键补票结算
func _step_haul() -> void:
	# 掏空兵员补给：让一键补票能显示补货结算
	_svc.gm_fill("base_bridge", "shirt", -9999.0)
	_svc.gm_fill("depot_safe", "shirt", 400.0)
	_svc.gm_fill("depot_cache", "shirt", 400.0)
	var base := "base_bridge"
	var man := LogiDemandV2.manifest_for(_svc, base, 16)
	var res := LogiDemandV2.apply_manifest(_svc, man, _player)
	GmPanel.teleport_to(_player, SPOT_BASE)
	_banner.text = "⑤ 兵员补给需求 · 一键补票"
	_status.text = "%s 兵员不足 → 送到 %d 箱 / %.0f 份，金币 +%d（钱包 %d→%d）" % [
		base, int(res.get("crates", 0)), float(res.get("units", 0.0)),
		Wallet.balance_of(_net()) - _coins0, _coins0, Wallet.balance_of(_net())]
	print("[logi-v2-run] ⑤ 补票：%s" % _status.text)


## ⑥ 静置：快进 60 s 看基地库存不随时间变化
func _step_base() -> void:
	var shirts0 := _svc.stock_of("base_bridge", "shirt")
	for _i in 600:
		_svc.tick(0.1)
	_banner.text = "⑥ 前线基地静置（不随时间消耗 · 只按本队复活扣费）"
	_status.text = "快进 60 秒：兵员补给 %.0f → %.0f ｜ 每次本队复活消耗 %.0f ｜ 弹药 %.0f" % [
		shirts0, _svc.stock_of("base_bridge", "shirt"), LogiMats.respawn_cost(),
		_svc.stock_of("base_bridge", "ammo")]
	print("[logi-v2-run] ⑥ 静置：%s" % _status.text)


func _shot(idx: int, tag: String) -> void:
	var img := _vp.get_texture().get_image()
	var path := OUT % [idx, tag]
	var err := img.save_png(path)
	print("[logi-v2-run] 截图 %s err=%d" % [path, err])


func _build_hud() -> void:
	# 字幕必须画进离屏视口：截图取的是 SubViewport 的纹理，
	# 挂在根窗口上的 CanvasLayer 只会出现在录制器的灰底帧里
	var layer := CanvasLayer.new()
	layer.layer = 50
	_vp.add_child(layer)
	var banner := Label.new()
	banner.position = Vector2(24, 20)
	banner.add_theme_font_size_override("font_size", 26)
	banner.modulate = Color(1.0, 0.84, 0.30)
	layer.add_child(banner)
	var status := Label.new()
	status.position = Vector2(24, 64)
	status.size = Vector2(860, 60)
	status.add_theme_font_size_override("font_size", 17)
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	layer.add_child(status)
	_banner = banner
	_status = status


func _site(id: String) -> LogiSiteV2:
	for n in get_tree().get_nodes_in_group("logi_v2_site"):
		var s := n as LogiSiteV2
		if s != null and s.site_id == id:
			return s
	return null


func _worst_base() -> String:
	var worst := ""
	var low := INF
	for b in LogiDemandV2.base_ids(_svc):
		var shirts := _svc.stock_of(b, "shirt")
		if shirts < low:
			low = shirts
			worst = b
	return worst


func _net() -> int:
	return int(_player.net_id) if _player != null and "net_id" in _player else 0
