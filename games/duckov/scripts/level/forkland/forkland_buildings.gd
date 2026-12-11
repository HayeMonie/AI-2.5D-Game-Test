extends RefCounted
## The playable gallery prototypes placed at the approved parcel transforms.
const Ground := preload("res://games/duckov/scripts/level/forkland_mvp_ground.gd")
const Doors := preload("res://games/duckov/scripts/level/batch_interior_preview.gd")
const Frames := preload("res://games/duckov/scripts/level/preview_door_frames.gd")
const Rear := preload("res://games/duckov/scripts/level/preview_rear_entrance.gd")
const Shop := preload("res://games/duckov/scripts/level/shop01_interior.gd")
const Storey := preload("res://games/duckov/scripts/level/preview_storey_view.gd")
const Loot := preload("res://games/duckov/scripts/loot_container.gd")
const Stack := preload("res://games/duckov/scripts/item_stack.gd")
const Items := preload("res://games/duckov/scripts/item_registry.gd")
const MODELS := {
	"SHOP01": preload("res://games/duckov/scenes/shop01_playable.tscn"),
	"HOUSE01": preload("res://games/duckov/art/level/assets_preview/interiors_b02/buildings/HOUSE01.tscn"),
	"CLINIC01": preload("res://games/duckov/art/level/assets_preview/interiors_b02/buildings/CLINIC01.tscn"),
	"MARKET01": preload("res://games/duckov/art/level/assets_preview/interiors_b02/buildings/MARKET01.tscn"),
	"KIOSK01": preload("res://games/duckov/art/level/assets_preview/interiors_b02/buildings/KIOSK01.tscn"),
	"WARE02": preload("res://games/duckov/art/level/assets_preview/interiors_b02/buildings/WARE02.tscn"),
	"POWER01": preload("res://games/duckov/art/level/assets_preview/interiors_b02/buildings/POWER01.tscn"),
	"GARAGE01": preload("res://games/duckov/art/level/assets_preview/interiors_b02/buildings/GARAGE01.tscn"),
}

var sites := {}
var interiors: Array[Node] = []
var shops: Array[Shop] = []
var view := Storey.new()
var _doors := Doors.new()

func place(parent: Node3D, rows: Array, camera: Camera3D, preview: bool) -> bool:
	for row: Dictionary in rows:
		var id: String = row.id
		if sites.has(id) or not MODELS.has(row.ar):
			return false
		var plot := Node3D.new()
		plot.name = id
		var p := Ground.xz(row.p)
		plot.position = Vector3(p.x, float(row.y), p.y)
		plot.rotation.y = deg_to_rad(float(row.yaw))
		plot.set_meta(&"display_name", row.name)
		var model := (MODELS[row.ar] as PackedScene).instantiate() as Node3D
		model.name = row.ar
		model.set_meta(&"forkland_site_id", id)
		model.set_meta(&"preview_size", Vector3(float(row.w), 5.5, float(row.d)))
		if model is Shop:
			model.store_id = id
			model.set_meta(&"entrance_id", id + "/D01")
			if row.mode == "地标":
				model.set_meta(&"forkland_closed_landmark", true)
			else:
				model.set_meta(&"fixed_search_stock", preview)
				shops.append(model)
		elif row.mode in ["入室", "深搜"] and row.ar != "WARE02":
			interiors.append(model)
		parent.add_child(plot)
		plot.add_child(model)
		Frames.install(model)
		_doors.install_doors(model)
		if camera != null:
			Rear.install(model, camera)
		view.register(model)
		sites[id] = model
	return true

func add_supplies(rows: Array, ground: Ground) -> int:
	var count := 0
	for row: Dictionary in rows:
		var model: Node3D = sites[row.id]
		for spec: Array in row.get("crates", []):
			var c := Loot.new()
			model.add_child(c)
			c.name = "Supply%02d" % (count + 1)
			var point := model.to_global(Vector3(float(spec[0]), 0.0, float(spec[1])))
			if row.ar in ["MARKET01", "WARE02"]:
				point.y = model.global_position.y + (0.05 if row.ar == "MARKET01" else 0.07)
			else:
				point.y = ground.ground_at(Vector2(point.x, point.z)) + 0.025
			c.global_position = point
			c.set_meta(&"forkland_site_id", row.id)
			var goods: Array[Stack] = []
			for id: String in spec[3]:
				var item := Items.item_by_id(id)
				if item != null:
					goods.append(Stack.new(item, 1))
			c.setup(Items.item_by_id("container_s"), goods)
			c.search.label = str(spec[2])
			c.rotation = Vector3.ZERO
			count += 1
	return count
