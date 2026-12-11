extends Node
const VEHICLE := preload("res://games/duckov/scenes/vehicle.tscn")
const VEHICLE_ITEMS := preload("res://games/duckov/scripts/vehicle/vehicle_items.gd")
func _ready() -> void:
	var p = Node.new()
	var inv = Inventory.new(14,7)
	p.set("inventory", inv)
	add_child(p)
	var got0 = VEHICLE_ITEMS.pack_of(p)
	var own = p.get("inventory") as Inventory
	print("[probe] direct=", own, " pack=", got0)
	VEHICLE_ITEMS.add_to(own, ItemRegistry.item_by_id("ammo_ar_1"), 150)
	print("[probe] cell0=", own.cells[0], " pack_after=", VEHICLE_ITEMS.pack_of(p))
	get_tree().quit(0)
