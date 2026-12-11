extends Node3D
## Isolated viewer: real player rig, equipment stack, weapon timers and weapon
## audio. No raid, terrain, weather, ambience, inventory HUD or other units.
const PlayerScene := preload("res://games/duckov/scenes/player.tscn")
const Presenter := preload("res://games/duckov/scripts/character/field_m4_visual.gd")
const Items := preload("res://games/duckov/scripts/item_registry.gd")
const ItemSlots := preload("res://games/duckov/scripts/item_defs.gd")
const Stack := preload("res://games/duckov/scripts/item_stack.gd")
const Modes := preload("res://games/duckov/scripts/weapon_defs.gd")
const Catalog := preload("res://games/duckov/data/levels/forkland_arsenal30.tres")
const AIM := Vector3(0,1.37,25)
var actor
var weapon
var inventory
var visual
var camera := Camera3D.new()
var detail_camera := Camera3D.new()
var detail_holder := SubViewportContainer.new()
var detail_subject := Vector3.ZERO
var lens_initialized := false
var follow_exchange := true
var ids: Array[String] = []
var selected := -1
var held := false
var edge := false
var one_press := false
var disabled_controls := false

func _ready() -> void:
	var world := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("#26343b")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("#d8e4ec")
	env.ambient_light_energy = .58
	world.environment = env
	add_child(world)
	for lamp in [[Vector3(3,4,2),.93,Color("#fff2df")],[Vector3(-2,3,-2),1.04,Color("#d0e5f2")],[Vector3(2,.4,-2),.27,Color("#e7eceb")]]:
		var light := DirectionalLight3D.new()
		add_child(light)
		light.position = lamp[0]
		light.look_at(Vector3.ZERO)
		light.light_energy = lamp[1]
		light.light_color = lamp[2]
	add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.near = .035
	camera.size = 1.42
	camera.make_current()
	_setup_detail_view()
	actor = PlayerScene.instantiate()
	actor.name = "Performer"
	actor.stock_vehicle_supplies = false
	actor.get_node("ModelPivot/Weapon").defer_loadout = true
	add_child(actor)
	# Forward only preview controls. PalworldPoCVisual still evaluates the real
	# skeleton in physics and commits any pending shot on that same tick.
	actor.set_physics_process(false)
	actor.set_process(false)
	actor.set_process_input(false)
	actor.set_process_unhandled_input(false)
	actor.get_node("Silhouette").hide()
	actor.set_aim_point(AIM)
	weapon = actor.get_weapon()
	inventory = actor.get_inventory()
	visual = Presenter.new()
	visual.name = "FieldM4Visual"
	actor.add_child(visual)
	visual.bind(actor)
	camera.set_meta(&"inspect_unit",actor.get_instance_id())
	process_physics_priority = -100
	process_priority = 30
	for entry in Catalog.cases:ids.append_array(entry.weapons)
	equip_weapon("m4")
	frame_subject()

func equip_weapon(id: String) -> bool:
	if not ids.has(id):return false
	var item = Items.item_by_id("wpn_"+id)
	if item == null or item.weapon == null:return false
	release_trigger()
	weapon.cancel_reload()
	weapon.cancel_burst()
	var slot := ItemSlots.EquipSlot.PISTOL if inventory.equipment.accepts(ItemSlots.EquipSlot.PISTOL,item) else ItemSlots.EquipSlot.PRIMARY
	inventory.equipment.equip(slot,Stack.new(item,1))
	weapon.setup_from_equipment(inventory.equipment,slot)
	weapon.set_holstered(false)
	var rounds = Items.item_for_ammo(item.weapon.default_ammo)
	if rounds == null:return false
	var stock: int = inventory.backpack.count_of(rounds)
	if stock < 24 and inventory.pickup(rounds,24-stock)!=0:return false
	weapon.set_aim_point(AIM)
	weapon.set_aim_direction(Vector3.BACK)
	selected = ids.find(id)
	lens_initialized=false
	follow_exchange=true
	return weapon.get_build()!=null and weapon.get_build().data.id==id

func available_sections() -> Array[String]:
	var result:Array[String]=["tap"]
	var modes:Array=weapon._available_fire_modes()
	if Modes.FireMode.BURST in modes and int(weapon.get_stats().burst_count)==3:result.append("burst")
	if Modes.FireMode.AUTO in modes:result.append("auto")
	return result

func select_section(which:String)->bool:
	if which not in available_sections():return false
	follow_exchange=false
	lens_initialized=false
	release_trigger()
	var modes:Array=weapon._available_fire_modes()
	var mode:int=weapon.get_build().data.default_fire_mode
	match which:
		"tap":
			for candidate in [Modes.FireMode.SEMI,Modes.FireMode.BOLT,Modes.FireMode.PUMP,Modes.FireMode.AUTO]:
				if candidate in modes:
					mode=candidate
					break
		"burst":mode=Modes.FireMode.BURST
		"auto":mode=Modes.FireMode.AUTO
	weapon.set_fire_mode(mode)
	return weapon._fire_mode==mode

func press_trigger(single:=false)->void:
	if held:return
	held=true
	edge=true
	one_press=single

func release_trigger()->void:
	held=false
	edge=false
	one_press=false

func _physics_process(delta:float)->void:
	if not is_instance_valid(weapon):return
	weapon.update(delta,held,edge)
	if one_press:
		held=false
		one_press=false
	edge=false

func frame_subject()->void:
	var at:Vector3=actor.global_position+Vector3.UP*1.21
	if visual.pose!=null and visual.pose.is_visible_in_tree():
		at=visual.pose.get_node("Gun").to_global(Vector3(0,.015,.11))-Vector3.UP*.13
	elif weapon.get_build()!=null:
		at=weapon.inspection_center()-Vector3.UP*.13
	var primary_side:float=visual.handoff.side if visual.handoff!=null else 1.
	var dir:=Vector3(2.8*primary_side,.37,1.02).normalized()
	if visual.pose!=null and visual.pose.is_visible_in_tree() and visual.handoff!=null:
		# Keep the visible reserve, shoulder and whole silhouette inside the studio crop.
		var body:Node3D=visual.pose.get_node("Gun")
		var mesh:Mesh=weapon.get_build().data.weapon_mesh
		if mesh!=null:
			var bb:=mesh.get_aabb()
			at=body.to_global(bb.get_center())*.53+visual.handoff.socket.global_position*.27+(actor.global_position+Vector3.UP*1.52)*.20
			camera.size=clampf(maxf(1.52,bb.size.z*.77),1.52,1.85)
	camera.size = 1.46 if visual.handoff == null else camera.size
	# Both lenses observe the same rendered instant. Leave the right third to the
	# detail lens so the main view still shows the complete silhouette.
	var right:=Vector3.UP.cross(dir).normalized()
	var aspect:=get_viewport().get_visible_rect().size.aspect()
	var span:=Vector2(INF,-INF)
	if visual.pose!=null and visual.pose.is_visible_in_tree():
		for m:MeshInstance3D in visual.pose.get_node("Gun").find_children("*","MeshInstance3D",true,false):
			if m.mesh==null or not m.is_visible_in_tree():continue
			var box:=m.get_aabb()
			for i in 8:
				var x:=right.dot(m.to_global(box.get_endpoint(i))-at)
				span=Vector2(minf(x,span.x),maxf(x,span.y))
	if span.x < span.y:
		var back:=right.dot(actor.global_position-at)
		span.y=maxf(span.y,back+.18)
		span.x=minf(span.x,back-.18)
		camera.size=maxf(1.40,(span.y-span.x+.16)/(.665*aspect))
		at+=right*(span.x+span.y)*.5
	at+=right*camera.size*aspect*.1675
	camera.global_position=at+dir*3.2
	camera.look_at(at,Vector3.UP)

func _frame_detail(delta:float)->void:
	if visual.pose==null or visual.skeleton==null:return
	var sk:Skeleton3D=visual.skeleton
	var hand:=sk.global_transform*sk.get_bone_global_pose(sk.find_bone("lefthandmiddle1"))
	var focus:Vector3=hand.origin
	if not follow_exchange:
		var other:=sk.global_transform*sk.get_bone_global_pose(sk.find_bone("righthandmiddle1"))
		focus=(hand.origin+other.origin)*.5
	elif visual.handoff!=null and visual.handoff.socket!=null:
		var hip:Vector3=visual.handoff.socket.global_position
		var q:MeshInstance3D
		if visual.handoff.is_tube or visual.handoff.native_packet:
			q=visual.handoff.current_loose_prop()
			hand.origin=visual.handoff.palm()
		else:
			q=visual.shells[1-visual.seated] if visual.loaded_path=="" else visual.pose.get_node_or_null("Fresh/Prop")
		if is_instance_valid(q) and q.is_visible_in_tree() and q.mesh!=null:
			focus=q.to_global(q.get_aabb().get_center())
		elif not weapon.is_reloading():
			focus=hip
		else:
			focus=hand.origin
	focus+=Vector3.UP*.018
	if not lens_initialized:
		detail_subject=focus;lens_initialized=true
	else:
		detail_subject=detail_subject.lerp(focus,1.-exp(-maxf(delta,0.)*18.0))
	var side:float=visual.handoff.side if visual.handoff!=null and follow_exchange else 1.
	var detail_dir:=Vector3(1.42*side,.68,1.20).normalized()
	if follow_exchange:
		# These two carry loops turn toward the other side of the studio.
		# Keep a fixed three-quarter angle so fingers remain legible without
		# orbiting the camera every time the hand moves.
		match str(weapon.get_build().data.id):
			"a3_mk200","a3_lim85":detail_dir=Vector3(1.,-.65,0.).normalized()
	detail_camera.global_position=detail_subject+detail_dir*2.3
	detail_camera.look_at(detail_subject,Vector3.UP)

func focus_reload_view()->void:
	follow_exchange=true
	lens_initialized=false

func _setup_detail_view()->void:
	var layer:=CanvasLayer.new()
	add_child(layer)
	var border:=ColorRect.new()
	layer.add_child(border)
	border.mouse_filter=Control.MOUSE_FILTER_IGNORE
	border.color=Color("#607377")
	border.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	border.anchor_left=.663
	layer.add_child(detail_holder)
	detail_holder.mouse_filter=Control.MOUSE_FILTER_IGNORE
	detail_holder.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	detail_holder.anchor_left=.665
	detail_holder.stretch=true
	var vp:=SubViewport.new()
	vp.world_3d=get_world_3d()
	vp.render_target_update_mode=SubViewport.UPDATE_ALWAYS
	detail_holder.add_child(vp)
	detail_camera.projection=Camera3D.PROJECTION_ORTHOGONAL
	detail_camera.keep_aspect=Camera3D.KEEP_HEIGHT
	detail_camera.near=.035
	detail_camera.size=.67
	vp.add_child(detail_camera)
	detail_camera.make_current()

func _process(delta:float)->void:
	if not disabled_controls:frame_subject()
	_frame_detail(delta)

func _unhandled_key_input(ev:InputEvent)->void:
	if disabled_controls or not ev is InputEventKey or ev.echo:return
	if not ev.pressed:
		if ev.keycode==KEY_3:release_trigger()
		return
	match ev.keycode:
		KEY_LEFT:equip_weapon(ids[posmod(selected-1,ids.size())])
		KEY_RIGHT:equip_weapon(ids[posmod(selected+1,ids.size())])
		KEY_1:if select_section("tap"):press_trigger(true)
		KEY_2:if select_section("burst"):press_trigger(true)
		KEY_3:if select_section("auto"):press_trigger()
		KEY_R:
			focus_reload_view()
			weapon.start_reload()
