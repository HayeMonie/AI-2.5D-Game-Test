extends Node3D
func _ready() -> void:
    add_child((load("res://games/duckov/scenes/main.tscn") as PackedScene).instantiate())
    await get_tree().create_timer(3.0).timeout
    var p := get_tree().get_first_node_in_group("player") as Player
    var svc := ShopService.of(get_tree())
    var inv := p.get_inventory()
    inv.money = 99999999
    var reasons := {}
    var bad := []
    var tried := 0
    for shop in ShopRegistry.all():
        for e in svc.visible_entries(shop):
            var iid := e.item_id
            tried += 1
            # reset bag space by clearing all stacks
            for i in inv.backpack.capacity:
                var st := inv.backpack.get_stack(i)
                if st != null and not st.is_empty():
                    inv.backpack.take_from(i, st.count)
            var r := svc.buy(shop, inv, iid, 1)
            var why := str(r.get("reason", "ok"))
            reasons[why] = int(reasons.get(why, 0)) + 1
            if why == "no_item" or why == "not_selling":
                bad.append([shop.path_id, shop.merchant_id, iid, why])
            if r.get("ok", false):
                # restore stock so the next readout isn't sold out
                svc._set_stock(shop.path_id, iid, int(svc.stock_of(shop.path_id, iid)) + int(r.get("bought", 1)))
    print("[shop-probe] tried=%d reasons=%s bad=%d %s" % [tried, str(reasons), bad.size(), str(bad.slice(0, 10))])
    get_tree().quit(0)
