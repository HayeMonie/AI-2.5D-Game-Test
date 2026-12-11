extends "res://games/duckov/scripts/level/building_swing_door.gd"
## A door whose authored frame, leaf colliders and reach anchor share one opening.
## Parent yaw points +Z out of the room. Both skins are mounted on physical hinges.
const FRAME := Color("#465550")
const OAK := Color("#b79970")
const EDGE := Color("#cebb96")
const HARDWARE := Color("#828d8b")
const GLASS := Color(0.51, 0.69, 0.71, 0.31)
const PAINT := Color("#9bada5")
static var _materials: Dictionary = {}
var _clear_width := 1.2
var _clear_height := 2.25


func build(id: String, aperture: float, height: float, kind: String, outside: bool, room: String) -> void:
	_clear_width = aperture
	_clear_height = height
	set_meta(&"qijuan_room", room)
	var frame := Node3D.new()
	frame.name = "Frame"
	add_child(frame)
	var jamb := 0.052 if outside else 0.04
	for side in [-1, 1]:
		var x: float = side * (aperture - jamb) * 0.5
		_box(frame, "Jamb", Vector3(x,height*.5,0), Vector3(jamb,height,.15), FRAME)
	_box(frame, "Header", Vector3(0,height-jamb*.5,0), Vector3(aperture,jamb,.15), FRAME)
	frame.set_meta(&"qijuan_door_trim", true)
	var half := aperture*.5 - jamb
	var leaf_height := height - jamb - .025
	var left := _pivot("LeftHinge", -half)
	var right := _pivot("RightJamb", half)
	var paired := outside or aperture >= 1.7
	if paired:
		_leaf(left, half-.005, leaf_height, 1, outside, kind)
		_leaf(right, half-.005, leaf_height, -1, outside, kind)
	else:
		# The opposite jamb still provides an unmoving central reach target.
		_leaf(left, half*2.-.007, leaf_height, 1, false, kind)
	setup(id, left, right)
	set_physics_process(false)


func _pivot(label: String, x: float) -> Node3D:
	var n := Node3D.new()
	n.name = label
	add_child(n)
	n.position.x = x
	return n


func _mat(color: Color) -> StandardMaterial3D:
	if not _materials.has(color):
		var m := StandardMaterial3D.new()
		m.albedo_color = color
		m.roughness = .28 if color == GLASS else .58
		if color.a < 1.: m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.metallic = .55 if color in [FRAME,HARDWARE] else 0.
		_materials[color] = m
	return _materials[color]


func _box(root: Node3D, label: String, at: Vector3, dimensions: Vector3, color: Color) -> MeshInstance3D:
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = label
	var mesh := BoxMesh.new()
	mesh.size = dimensions
	mesh.material = _mat(color)
	mesh_instance.mesh = mesh
	mesh_instance.position = at
	root.add_child(mesh_instance, true)
	return mesh_instance


func _leaf(pivot: Node3D, w: float, h: float, sign_x: int, glazed: bool, kind: String) -> void:
	var center := sign_x*w*.5
	var y := .018
	var face := .052
	var steel := kind.to_lower() in ["service","toilet","wc","service_room","utility"]
	if glazed:
		_box(pivot,"Glass",Vector3(center,y+h*.5,0),Vector3(w-.10,h-.17,.021),GLASS)
		_box(pivot,"LowRail",Vector3(center,y+.062,0),Vector3(w,.124,.064),FRAME)
		_box(pivot,"TopRail",Vector3(center,y+h-.032,0),Vector3(w,.064,.064),FRAME)
		for x in [sign_x*.027,sign_x*(w-.027)]:
			_box(pivot,"Stile",Vector3(x,y+h*.5,0),Vector3(.054,h,.064),FRAME)
		_box(pivot,"SightStripe",Vector3(center,1.40,0),Vector3(w-.10,.027,.024),Color("#9cafa8"))
		for s in [-1,1]:
			_box(pivot,"Pull",Vector3(sign_x*(w-.11),1.10,s*.082),Vector3(.035,.39,.032),HARDWARE)
			for bar_y in [.96,1.24]:
				_box(pivot,"PullBoss",Vector3(sign_x*(w-.11),bar_y,s*.054),Vector3(.029,.029,.055),HARDWARE)
	else:
		_box(pivot,"Leaf",Vector3(center,y+h*.5,0),Vector3(w,h,face),PAINT if steel else OAK)
		for s in [-1,1]:
			_box(pivot,"KickPlate",Vector3(center,y+.133,s*.028),Vector3(w-.045,.23,.006),HARDWARE if steel else EDGE)
			_box(pivot,"Escutcheon",Vector3(sign_x*(w-.12),1.,s*.035),Vector3(.055,.13,.026),HARDWARE)
			_box(pivot,"Lever",Vector3(sign_x*(w-.166),1.02,s*.059),Vector3(.13,.025,.028),FRAME)
	var body := AnimatableBody3D.new()
	body.name = "PanelBody"
	body.sync_to_physics = false
	body.collision_layer = 1
	body.collision_mask = 0
	body.add_to_group(&"no_auto_step")
	pivot.add_child(body)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(w,h,.064)
	shape.shape = box
	shape.position = Vector3(center,y+h*.5,0)
	body.add_child(shape)


func _within_operating_area(p: Vector3) -> bool:
	return absf(p.y) < .8 and absf(p.x) <= minf(1.5,_clear_width*.5+.32) and p.x*p.x+p.z*p.z <= 4.


func request_use(who: Node3D) -> void:
	super.request_use(who)
	if not is_equal_approx(door_fraction, float(door_open)):
		set_physics_process(true)


func _physics_process(delta: float) -> void:
	super._physics_process(delta)
	if is_equal_approx(door_fraction, float(door_open)):
		set_physics_process(false)
