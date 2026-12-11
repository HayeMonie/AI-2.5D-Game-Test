extends Node
## Bind the authored assembly once. Only presentation transforms are written here.
## Radii are taken from the fitted tyres (metres), not gameplay collision boxes.
const RADII := {
	"moto": .291, "sedan": .327, "van": .3686, "pickup": .4173,
	"buggy": .5115, "apc": .6834, "multigunner": .5, "tanker": .55,
}
var counts := 0
var distance_m := 0.0
var signed_roll := 0.0
var max_split := 0.0
var local_steer := 0.0
var turret_pivot: Node3D
var turret_tip: Node3D
var main_rotor: Node3D
var tail_rotor: Node3D
var _car: CharacterBody3D
var _shell: Node3D
var _lean: Node3D
var _kind := ""
var _rows: Array[Dictionary] = []
var _last := Vector3.ZERO
var _last_yaw := 0.0
var _sampled := false
var _speed_prev := 0.0
var _last_front := 0.0
var _last_rear := 0.0
var _wheelbase := 1.0
var _track := 1.0
var _park_time := 0.0
var _park_check := 0.0
var _remote_pose := Vector4.ZERO
var _has_remote_pose := false
var _last_rotor := 0.0
var _rotor_phase := 0.0
var _rotor_rate := 0.0
var _jet_rest_y := 0.0
var _jet_airborne := false
var _jet_sink_speed := 0.0
var _jet_heave := 0.0
var _jet_heave_speed := 0.0


func _pivot(parent: Node3D, id: String, pos: Vector3) -> Node3D:
	var node := Node3D.new()
	node.name = id
	parent.add_child(node)
	node.position = pos
	return node


## Wheel parts use a floor-centred modelling pivot. Read each instanced tyre's
## bound in the common body frame before moving it, including nested mesh transforms.
func _tyre_bounds(tyre: Node3D, frame: Node3D) -> AABB:
	var meshes := tyre.find_children("*", "MeshInstance3D", true, false)
	if tyre is MeshInstance3D: meshes.append(tyre)
	var relative_to := frame.global_transform.affine_inverse()
	var bounds := AABB()
	for node in meshes:
		var mi := node as MeshInstance3D
		if mi.mesh == null: continue
		var box: AABB = (relative_to * mi.global_transform) * mi.get_aabb()
		bounds = bounds.merge(box) if bounds.has_volume() else box
	return bounds


func bind(car: CharacterBody3D, assembly: Node3D, kind: String) -> void:
	_car = car
	_kind = kind
	if kind == "heli_transport":
		var primary := assembly.get_node("Main_Rotor") as Node3D
		var tail := assembly.get_node("Tail_Rotor") as Node3D
		main_rotor = _pivot(assembly.get_parent(), "Rotor", Vector3(0,3.57,1.06))
		tail_rotor = _pivot(assembly,"TailRotorHub", Vector3(.317,3.04,-3.74))
		primary.reparent(main_rotor)
		tail.reparent(tail_rotor)
		return

	var parts := assembly.get_children()
	var plane := kind == "jet"
	# The aircraft controller already pitches and banks Body. Its wings, canopy and
	# landing gear inherit that same frame instead of following road suspension.
	_lean = assembly.get_parent() as Node3D if plane else _pivot(assembly,"FrameLean",Vector3.ZERO)
	if plane: _jet_rest_y = _lean.position.y
	if not plane: _shell = _pivot(_lean,"SprungBody",Vector3.ZERO)
	var max_x := -INF
	var min_x := INF
	_last_front = -INF
	_last_rear = INF
	var fork: Node3D
	var front_knuckle: Node3D
	for part: Node3D in parts:
		var id := str(part.name).to_lower()
		if not id.contains("wheel"):
			if plane:
				if id!="fuselage": part.reparent(_lean)
				if id=="canopy":
					var panes:=part.find_children("*","MeshInstance3D",true,false)
					if part is MeshInstance3D: panes.push_front(part)
					if not panes.is_empty(): car.set("_glass",panes[0])
				continue
			part.reparent(_shell)
			if kind == "moto" and id == "front_group": fork = part
			if (kind == "apc" and id == "turret") or (kind == "multigunner" and id == "roof_unit"):
				var seat := Vector3(0,2.87,-.04) if kind == "apc" else Vector3(0,1.916,-.84)
				turret_pivot = _pivot(_shell,"TurretYaw",seat)
				part.reparent(turret_pivot)
				var tip := Vector3(0,3.30,2.67) if kind == "apc" else Vector3(0,2.426,.03)
				turret_tip = _pivot(turret_pivot,"ArtTip",tip-seat)
			continue
		var front := id.contains("front") or id.ends_with("_fr") or id.ends_with("_fl") or id == "nose_wheel"
		var radius := float(RADII.get(kind,0.0))
		var hub := Vector3(part.position.x,radius,part.position.z)
		var tyre := part
		if plane:
			# A combined gear module may contain separate Tyre and Strut nodes.
			# Only the actual tyre spins; the fork can steer and compress.
			var split := part.find_child("Tyre",true,false) as Node3D
			if split != null: tyre = split
		if plane or radius<=0.0:
			var box := _tyre_bounds(tyre,_lean)
			if not box.has_volume():
				push_error("[fleet_motion] wheel has no mesh: "+id)
				continue
			radius = box.size.y * .5
			hub = box.get_center()
		var knuckle := _pivot(_lean,"Steer_"+id,hub)
		var axle := _pivot(knuckle,"Axle",Vector3.ZERO)
		if tyre != part: part.reparent(knuckle)
		tyre.reparent(axle)
		if front: front_knuckle = knuckle
		_rows.append({"hub":hub,"steering":knuckle,"axle":axle,"radius":radius,
			"front":front,"angle":0.0,"lift":0.0,"previous":Vector3.ZERO,"omega":0.0,
			"contact":false})
		max_x=maxf(max_x,hub.x)
		min_x=minf(min_x,hub.x)
		_last_front=maxf(_last_front,hub.z)
		_last_rear=minf(_last_rear,hub.z)
	counts = _rows.size()
	if fork != null and front_knuckle != null: fork.reparent(front_knuckle)
	if counts > 0:
		_track=maxf(.25,max_x-min_x)
		_wheelbase=maxf(.5,_last_front-_last_rear)


func accept_pose(pose: Vector4) -> void:
	if not pose.is_finite(): return
	_remote_pose = pose
	_has_remote_pose = true


func _rotors(dt: float) -> void:
	var source := float(_car.get("_rotor_angle"))
	var d := angle_difference(_last_rotor,source)
	if not bool(_car.call("flight_grounded")):
		_rotor_phase = wrapf(_rotor_phase+d,-PI,PI)
		_rotor_rate = clampf(d/dt,0.0,16.0)
	elif _rotor_rate > 0.0:
		_rotor_rate=move_toward(_rotor_rate,0,dt*8.0)
		_rotor_phase=wrapf(_rotor_phase+_rotor_rate*dt,-PI,PI)
	_last_rotor=source
	main_rotor.rotation.y=_rotor_phase
	tail_rotor.rotation.x=wrapf(-_rotor_phase*4.0,-PI,PI)


func _rebase(here: Vector3, yaw: float) -> void:
	_last=here
	_last_yaw=yaw
	_speed_prev=0
	_park_time=0
	if _kind=="jet":
		_jet_airborne=false
		_jet_heave=0.0
		_jet_heave_speed=0.0
		_jet_sink_speed=0.0
		_lean.position.y=_jet_rest_y
	for row in _rows:
		row.previous=_car.to_global(row.hub)
		row.omega=0.0
	_sampled=true


func advance(dt: float, steer: float, authority: bool) -> void:
	if dt <= 0.0 or not _car.is_inside_tree() or bool(_car.get("destroyed")): return
	if not authority and _has_remote_pose and (_kind=="jet" or _kind=="heli_transport"):
		var body := _car.get("_body") as Node3D
		var k:=1.0-exp(-dt*14.0)
		body.rotation.x=lerp_angle(body.rotation.x,_remote_pose.y,k)
		body.rotation.z=lerp_angle(body.rotation.z,_remote_pose.z,k)
	if main_rotor != null:
		_rotors(dt)
		return
	if counts==0: return
	var here := _car.global_position
	var yaw := _car.rotation.y
	var displacement := here-_last
	if not _sampled or displacement.length_squared()>16.0:
		_rebase(here,yaw)
		return
	var signed_m := displacement.dot(_car.global_transform.basis.z)
	var speed := signed_m / dt
	var yaw_delta := angle_difference(_last_yaw,yaw)
	var target_steer := steer
	if not authority:
		if _has_remote_pose: target_steer = _remote_pose.x
		elif absf(signed_m)>.002: target_steer = -atan(_wheelbase*yaw_delta/signed_m)/deg_to_rad(29)
	local_steer=lerpf(local_steer,clampf(target_steer,-1,1),1.0-exp(-dt*24.0))
	if turret_pivot!=null:
		var mount:=_car.get_node_or_null("Muzzle") as Node3D
		if mount!=null:
			turret_pivot.rotation.y = lerp_angle(turret_pivot.rotation.y,_remote_pose.w,1.0-exp(-dt*18)) if not authority and _has_remote_pose else mount.rotation.y
	distance_m+=Vector2(displacement.x,displacement.z).length()
	var accel := clampf((speed-_speed_prev)/dt,-12,8)
	_speed_prev=speed
	_last=here
	_last_yaw=yaw
	var in_air := _kind=="jet" and bool(_car.call("is_airborne")) and float(_car.call("altitude"))>.42
	if _kind=="jet":
		_jet_suspension(dt,displacement.y / dt,in_air)
	if displacement.length_squared()<.00000001 and absf(yaw_delta)<.00001 and absf(target_steer-local_steer)<.001 and not in_air:
		_park_time+=dt
	else: _park_time=0.0
	_park_check+=dt
	if _park_time>1.5 and _park_check<.25: return
	var step:=_park_check
	_park_check=0.0
	if _kind=="jet":
		_jet_wheels(step,local_steer,in_air)
	else:
		_wheels(step,local_steer,speed,accel)


## Respond to the controller's actual touchdown. This one damped displacement
## belongs to the visual body; neither the flight state nor its collider moves.
func _jet_suspension(dt: float, vertical_speed: float, in_air: bool) -> void:
	if not in_air and not _jet_airborne and absf(_jet_heave_speed)+absf(_jet_heave)<.00005:
		return
	if in_air: _jet_airborne=true
	if _jet_airborne:
		_jet_sink_speed=maxf(-vertical_speed,_jet_sink_speed*exp(-dt*6.0))
		if not bool(_car.call("is_airborne")):
			_jet_heave_speed=-minf(_jet_sink_speed*.65,3.4)
			_jet_airborne=false
			_jet_sink_speed=0.0
	var hz:=12.0
	var b:=_jet_heave_speed+hz*_jet_heave
	var falloff:=exp(-hz*dt)
	_jet_heave=(_jet_heave+b*dt)*falloff
	_jet_heave_speed=(_jet_heave_speed-hz*b*dt)*falloff
	_lean.position.y=_jet_rest_y+_jet_heave


func _jet_wheels(dt: float, steer: float, in_air: bool) -> void:
	var state:=_car.get_world_3d().direct_space_state
	var excluded:Array[RID]=[_car.get_rid()]
	var high:=in_air and float(_car.call("altitude"))>2.0
	for i in counts:
		var row:=_rows[i]
		var pivot:Node3D=row.steering
		var axle:Node3D=row.axle
		var radius:float=row.radius
		var hub:Vector3=row.hub
		var anchor:=_lean.to_global(hub)
		var travel:=clampf(radius*.55,.08,.30)
		var target:=0.0
		var contact:=false
		if not high:
			var ray:=PhysicsRayQueryParameters3D.create(anchor+Vector3.UP*travel,
				anchor-Vector3.UP*(radius+travel+.02),1,excluded)
			var hit:=state.intersect_ray(ray)
			if not hit.is_empty():
				# Convert world vertical separation to movement on the strut's local Y.
				target=clampf((float(hit.position.y)+radius-anchor.y) /
					maxf(.5,_lean.global_transform.basis.y.y),-travel,travel)
				contact=true
		row.contact=contact
		var yaw:float=-steer*deg_to_rad(29.0) if row.front and contact else 0.0
		pivot.rotation.y=lerp_angle(pivot.rotation.y,yaw,1.0-exp(-dt*18.0))
		# Horizontal axle travel, including the different arcs in a turn. Pitch,
		# bank and touchdown recoil cannot wind a stationary tyre.
		var xz_hub:=_car.to_global(hub)
		var tangent:=_car.global_transform.basis*Vector3(sin(pivot.rotation.y),0,cos(pivot.rotation.y))
		var arc:=0.0
		if contact:
			arc=(xz_hub-(row.previous as Vector3)).dot(tangent)/radius
			row.omega=arc/dt
		else:
			var old:float=row.omega
			row.omega=move_toward(old,0.0,dt*12.0)
			arc=(old+float(row.omega))*.5*dt
		row.previous=xz_hub
		row.angle=wrapf(float(row.angle)+arc,-PI,PI)
		axle.rotation.x=row.angle
		if i==0: signed_roll+=arc
		row.lift=lerpf(row.lift,target,1.0-exp(-dt*42.0))
		pivot.position.y=hub.y+float(row.lift)


func _wheels(dt: float, steer: float, speed: float, accel: float) -> void:
	var state:=_car.get_world_3d().direct_space_state
	var excluded:Array[RID]=[_car.get_rid()]
	var central:=-steer*deg_to_rad(29.0)
	var front:=0.0
	var rear:=0.0
	var left:=0.0
	var right:=0.0
	var nf:=0
	var nr:=0
	var nl:=0
	var nx:=0
	var lifts:=0.0
	var lo:=INF
	var hi:=-INF
	for i in counts:
		var row:=_rows[i]
		var hub:Vector3=row.hub
		var pivot:Node3D=row.steering
		var axle:Node3D=row.axle
		var radius:float=row.radius
		var angle:=0.0
		if row.front and absf(central)>.001:
			angle=atan(_wheelbase/(_wheelbase/tan(central)-hub.x))
		pivot.rotation.y=angle
		var world_hub:=_car.to_global(hub)
		var ray:=PhysicsRayQueryParameters3D.create(world_hub+Vector3.UP*.55,world_hub-Vector3.UP*(radius+.8),1,excluded)
		var hit:=state.intersect_ray(ray)
		var travel:=clampf(radius*.52,.12,.34)
		var lift:=clampf(float(hit.position.y)+radius-world_hub.y,-travel,travel) if not hit.is_empty() else -travel
		var tangent:=_car.global_transform.basis*Vector3(sin(angle),0,cos(angle))
		var arc:float=(world_hub-(row.previous as Vector3)).dot(tangent)/radius
		row.omega=arc/dt
		row.previous=world_hub
		row.angle=wrapf(float(row.angle)+arc,-PI,PI)
		axle.rotation.x=row.angle
		if i==0: signed_roll+=arc
		row.lift=lerpf(row.lift,lift,1.0-exp(-dt*29.0))
		pivot.position.y=hub.y+float(row.lift)
		var h:float=row.lift
		if row.front: front+=h; nf+=1
		if absf(hub.z-_last_rear)<.1: rear+=h; nr+=1
		if hub.x<-.01: left+=h; nl+=1
		if hub.x>.01: right+=h; nx+=1
		lifts+=h
		lo=minf(lo,h)
		hi=maxf(hi,h)
	max_split=maxf(max_split,hi-lo)
	if _shell==null: return
	var smooth:=1.0-exp(-dt*(5.4 if _kind=="tanker" else 8.0))
	_shell.position.y=lerpf(_shell.position.y,lifts/counts*.85,smooth)
	var slope:=(rear/maxi(nr,1)-front/maxi(nf,1))/_wheelbase
	var cross:=(right/maxi(nx,1)-left/maxi(nl,1))/_track
	var lean:=clampf(steer*absf(speed)*.006,-.07,.07)
	if _kind=="moto":
		_lean.rotation.z=lerpf(_lean.rotation.z,clampf(steer*absf(speed)*.045,-.35,.35),smooth)
		lean=0.0
	_shell.rotation.x=lerpf(_shell.rotation.x,clampf(slope-accel*.003,-.15,.15),smooth)
	_shell.rotation.z=lerpf(_shell.rotation.z,clampf(cross-lean,-.16,.16),smooth)
