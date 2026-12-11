extends RefCounted
## Ordinary, depth-tested entrance paving. It has no input, proximity state or collision.

static func install(building:Node3D, camera:Camera3D) -> void:
	var doors:=building.get_node_or_null("Doors")
	if doors==null:return
	var rooms:Array[Rect2]=[]
	for zone:Dictionary in building.get_meta(&"batch_interior_zones",{}).values():
		if zone.kind=="room":rooms.append_array(zone.rects)
	for door:Node3D in doors.get_children():
		if not door.has_meta(&"batch_door_kind"):continue
		var at:=building.to_local(door.global_position)
		var outward:=_outside(Vector2(at.x,at.z),rooms)
		if outward==Vector2.ZERO:continue
		var normal:=Vector3(outward.x,0,outward.y)
		var world_normal:Vector3=(building.global_basis*normal).normalized()
		if world_normal.dot(camera.get_camera_transform().basis.z)>=-.15:continue
		door.set_meta(&"preview_approach_normal",normal)
		# Ground the approach on the actual pavement after the physics space syncs.
		building.get_tree().physics_frame.connect(func():_lay(building,door,world_normal),CONNECT_ONE_SHOT)

static func _outside(point:Vector2, rooms:Array[Rect2]) -> Vector2:
	var nearest:=.65
	var outward:=Vector2.ZERO
	for r in rooms:
		for n:Vector2 in [Vector2.LEFT,Vector2.RIGHT,Vector2.UP,Vector2.DOWN]:
			var dist:float=(point-r.get_center()).dot(n)-r.size.dot(n.abs())*.5
			if absf(dist)>=nearest or not r.has_point(point-n*.68):continue
			var inside:=false
			for other in rooms:
				if other.has_point(point+n*.68):inside=true;break
			if not inside:
				outward=n
				nearest=absf(dist)
	return outward

static func _lay(building:Node3D, door:Node3D, normal:Vector3) -> void:
	if not is_instance_valid(building) or not is_instance_valid(door):return
	var landing:=Node3D.new()
	landing.name="RearLanding_"+str(door.name)
	building.add_child(landing)
	landing.look_at_from_position(door.global_position,door.global_position+normal,Vector3.UP,true)
	var concrete:=_finish(Color("#8e8980"))
	var rubber:=_finish(Color("#3c3933"))
	var tread:=_finish(Color("#564f45"))
	var width:=1.10
	var leaf:=door.get_node_or_null("Leaf/Surface") as MeshInstance3D
	if leaf!=null:
		var b:=landing.global_transform.affine_inverse()*leaf.global_transform*leaf.get_aabb()
		width=clampf(b.size.x+.14,.90,1.65)
	var z:=.10
	# Two flush paving flags, a recessed ribbed mat, no new step or blocking body.
	for depth:float in [.52,.46]:
		var mid:=z+depth*.5
		var center:=landing.to_global(Vector3(0,0,mid))
		var ray:=PhysicsRayQueryParameters3D.create(center+Vector3.UP*.13,center-Vector3.UP*.85,1)
		var hit:=building.get_world_3d().direct_space_state.intersect_ray(ray)
		if hit.is_empty() or (hit.normal as Vector3).y<.75:return
		var y:=landing.to_local(hit.position).y+.006
		_tile(landing,concrete,Vector3(0,y-.012,mid),Vector3(width,.024,depth-.014))
		if z==.10:
			_tile(landing,rubber,Vector3(0,y+.005,mid),Vector3(width*.79,.010,depth*.80))
			for i in 6:
				_tile(landing,tread,Vector3(0,y+.011,mid+(.5-i/5.)*.31),Vector3(width*.74,.004,.014))
		z+=depth

static func _finish(tint:Color) -> StandardMaterial3D:
	var mat:=StandardMaterial3D.new()
	mat.albedo_color=tint
	mat.roughness=.96
	return mat

static func _tile(parent:Node3D, mat:Material, at:Vector3, size:Vector3) -> void:
	var slab:=BoxMesh.new()
	slab.size=size
	slab.material=mat
	var surface:=MeshInstance3D.new()
	surface.mesh=slab
	surface.position=at
	parent.add_child(surface)
