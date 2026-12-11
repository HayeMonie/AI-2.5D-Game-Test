extends SceneTree
func _initialize() -> void:
    ItemRegistry.ensure_loaded()
    var total := 0
    var bad := 0
    var empty := 0
    var dup := 0
    for s in ShopRegistry.all():
        var seen := {}
        for e in s.entries:
            total += 1
            if e.item_id == "":
                empty += 1
                continue
            if seen.has(e.item_id):
                dup += 1
            seen[e.item_id] = true
            if ItemRegistry.item_by_id(e.item_id) == null:
                bad += 1
                print("BAD shop=%d merchant=%s item=%s zh=%s" % [s.path_id, s.merchant_id, e.item_id, e.zh])
    print("shops=%d entries=%d empty=%d bad=%d dup_in_shop=%d" % [ShopRegistry.all().size(), total, empty, bad, dup])
    quit(0)
