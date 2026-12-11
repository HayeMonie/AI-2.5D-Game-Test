extends Node3D
## 临时诊断：真实主场景下逐个商人打印货架状态。

const MAIN := "res://games/duckov/scenes/main.tscn"

var _main: Node = null


func _ready() -> void:
	_main = (load(MAIN) as PackedScene).instantiate()
	add_child(_main)
	await get_tree().create_timer(5.0).timeout
	var svc := ShopService.of(get_tree())
	print("[merchant-probe] svc=%s catalog=%s rows=%d shops=%d state=%d" % [
		str(svc != null), str(svc != null and svc.catalog_received),
		0 if svc == null else svc.authoritative_rows.size(),
		ShopRegistry.all().size(), 0 if svc == null else svc._state.size()])
	if svc != null:
		for shop in ShopRegistry.all():
			if shop == null:
				continue
			var vis := svc.visible_entries(shop)
			var ids := []
			for e in vis.slice(0, 3):
				ids.append("%s:%d" % [e.item_id, svc.stock_of(shop.path_id, e.item_id)])
			print("[merchant-probe] shop=%d merchant=%s entries=%d vis=%d sample=%s" % [
				shop.path_id, shop.merchant_id, shop.entries.size(), vis.size(), str(ids)])
	var merchants := get_tree().get_nodes_in_group("shop_site") \
		+ get_tree().get_nodes_in_group("vehicle_shop_site")
	for n in merchants:
		var m := n as ShopMerchant
		if m != null:
			print("[merchant-probe] prompt=%s" % m.logi_prompt())
	await get_tree().create_timer(1.0).timeout
	get_tree().quit(0)
