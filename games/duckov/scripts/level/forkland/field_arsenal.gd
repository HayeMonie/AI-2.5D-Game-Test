extends Node3D
const Catalog := preload("res://games/duckov/data/levels/forkland_arsenal30.tres")
const Loot := preload("res://games/duckov/scripts/loot_container.gd")
const Items := preload("res://games/duckov/scripts/item_registry.gd")
const Weapons := preload("res://games/duckov/scripts/weapon_registry.gd")
const Stack := preload("res://games/duckov/scripts/item_stack.gd")
const Rules := preload("res://games/duckov/scripts/net/net_defs.gd")

func install(ground, spawn: Vector3, role: int) -> bool:
	# This pilot is a single-player supply site. Do not mint free inventory in live multiplayer.
	if role != Rules.Role.OFFLINE or not Rules.simulates(role) or get_child_count() != 0:
		return false
	var box = Items.item_by_id("container_l")
	if box == null or Catalog.cases.size() != 6:
		return false
	var seen := {}
	var prepared: Array = []
	for section: Dictionary in Catalog.cases:
		var contents: Array[Stack] = []
		var ammo := {}
		var names_: PackedStringArray = section.weapons
		if names_.size() != 5:
			return false
		for id: String in names_:
			var w = Weapons.weapon_by_id(id)
			if w == null or seen.has(id):
				return false
			var item = Items.item_for_weapon(w)
			var rounds = Items.item_for_ammo(w.default_ammo)
			if item == null or rounds == null:
				return false
			seen[id] = true
			contents.append(Stack.new(item,1))
			ammo[rounds.id] = rounds
		for rounds in ammo.values():
			contents.append(Stack.new(rounds,mini(60, rounds.max_stack)))
		prepared.append(contents)
	for i in prepared.size():
		var c := Loot.new()
		c.name = "Case%02d" % (i+1)
		add_child(c)
		var offset := Vector3((i%3-1)*3.0,0.0,-2.6-3.1*floori(i/3.0)).rotated(Vector3.UP,PI/4.0)
		c.global_position = ground.at(Vector2(spawn.x + offset.x, spawn.z + offset.z),0.035)
		c.setup(box,prepared[i])
		if c.search_entries().size() != prepared[i].size():
			push_error("Arsenal does not fit in case %d" % (i+1))
			return false
		c.rotation.y = PI/4.0
		c.search.label = "试用箱 %02d · %s" % [i+1,Catalog.cases[i].label]
		c.set_meta(&"catalog_index",i)
		var sign := Label3D.new()
		sign.name = "CaseLabel"
		sign.layers = 1 << 15
		sign.text = "%02d · %s" % [i+1,Catalog.cases[i].label]
		sign.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		sign.position.y = 0.76
		sign.font_size = 38
		sign.pixel_size = 0.0042
		sign.outline_size = 8
		sign.modulate = Color("#efebcc")
		sign.visibility_range_end = 48.0
		c.add_child(sign)
	print("[field-arsenal] offline cases=%d weapons=%d" % [get_child_count(),seen.size()])
	return seen.size() == 30
