extends Node3D
## 载具商人肉眼验收图：蓝队商人+车位 / 载具页 / 购买后交付 / 橙队商人+车位。
##
## 用法：
##   godot --path D:\GodotProject\warducks --resolution 1600x900 \
##         res://games/duckov/tools/vehicle_shop_shot.tscn
## 产物：games/duckov/tools/_veh_shop_*.png

const MAIN := "res://games/duckov/scenes/main.tscn"
const SIZE := Vector2i(1600, 900)
const WARMUP := 4.0

var _vp: SubViewport = null
var _game: Node = null
var _player: Player = null
var _blue: ShopMerchant = null
var _enemy: ShopMerchant = null
var _svc: VehicleShopService = null
var _overview: Camera3D = null


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)
	await _sec(WARMUP)
	_player = get_tree().get_first_node_in_group("player") as Player
	_svc = VehicleShopService.of(get_tree())
	for n in get_tree().get_nodes_in_group("vehicle_shop_site"):
		var m := n as ShopMerchant
		if m.faction == FactionDefs.ALLY:
			_blue = m
		elif m.faction == FactionDefs.ENEMY:
			_enemy = m
	if _player == null or _svc == null or _blue == null or _enemy == null:
		print("[veh-shop-shot] 缺玩家 / 服务 / 商人，出不了图")
		get_tree().quit(1)
		return
	_overview = Camera3D.new()
	_overview.fov = 50.0
	_vp.add_child(_overview)
	await _shot_world(_blue, "res://games/duckov/tools/_veh_shop_blue.png")
	await _shot_panel()
	await _shot_bought()
	await _shot_world(_enemy, "res://games/duckov/tools/_veh_shop_orange.png")
	get_tree().quit(0)


## 用一张俯瞰机位把柜台和六个车位一起收进画面。
## 主相机的默认距离只有 19 m，出生点附近这一组摊位会刚好落在取景上沿之外。
func _shot_world(m: ShopMerchant, path: String) -> void:
	var faction := m.faction
	_player.global_position = Vector3(m.global_position.x,
		m.global_position.y + 0.5, m.global_position.z + 4.0)
	_player.velocity = Vector3.ZERO
	if TraderPanel.current != null:
		TraderPanel.current.close()
	_frame_shop(m)
	await _sec(1.0)
	_save(path)


func _shot_panel() -> void:
	_player.global_position = Vector3(_blue.global_position.x + 2.0,
		_blue.global_position.y + 0.5, _blue.global_position.z + 2.0)
	await _sec(0.5)
	if TraderPanel.current != null:
		TraderPanel.current.open_for(_blue)
	await _sec(0.6)
	_save("res://games/duckov/tools/_veh_shop_panel.png")


func _shot_bought() -> void:
	if TraderPanel.current != null:
		TraderPanel.current.close()
	_player.global_position = Vector3(_blue.global_position.x + 2.0,
		_blue.global_position.y + 0.5, _blue.global_position.z + 2.0)
	await _sec(0.4)
	var res := _svc.buy("vehicle_sedan", _player)
	print("[veh-shop-shot] buy %s" % str(res))
	await _sec(1.0)
	_frame_delivery(res.get("pos", Vector3.ZERO) as Vector3)
	await _sec(1.0)
	_save("res://games/duckov/tools/_veh_shop_bought.png")


## 六个车位 + 柜台的包围盒中心。蓝队柜台在北、橙队柜台在西，
## 只按车位中心取景会把橙队的柜台挤到画面边上。
func _frame_shop(m: ShopMerchant) -> void:
	if _overview == null:
		return
	var lo := Vector2(m.global_position.x, m.global_position.z)
	var hi := lo
	for p in _svc.lot_spots(m.faction):
		lo.x = minf(lo.x, p.x)
		lo.y = minf(lo.y, p.z)
		hi.x = maxf(hi.x, p.x)
		hi.y = maxf(hi.y, p.z)
	var center := Vector3((lo.x + hi.x) * 0.5, m.global_position.y,
		(lo.y + hi.y) * 0.5)
	_overview.global_position = center + Vector3(0.0, 28.0, 24.0)
	_overview.look_at(center + Vector3(0.0, 1.2, 0.0), Vector3.UP)
	_overview.make_current()


## 交付近景：从车位南侧看过去，车体和黄色前缘线都在画面里。
func _frame_delivery(slot: Vector3) -> void:
	if _overview == null:
		return
	_overview.global_position = slot + Vector3(6.0, 6.5, 9.0)
	_overview.look_at(slot + Vector3(0.0, 0.7, 0.0), Vector3.UP)
	_overview.make_current()


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	print("[veh-shop-shot] %s err=%d" % [path, img.save_png(path)])


func _sec(t: float) -> void:
	await get_tree().create_timer(t).timeout
