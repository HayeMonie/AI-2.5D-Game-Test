extends Node3D
## An art replay, separate from combat. Use the real mount offsets and the in-game art.
const Amber := preload("res://games/duckov/scripts/fx/amber_round.gd")
const Defs := preload("res://games/duckov/scripts/vehicle/vehicle_defs.gd")
var focus := Vector3.ZERO
var start := Vector3.ZERO
var finish := Vector3.ZERO
var grounded := false
var rate := 1.0
var clock := 0.0
var hit := false
var body: Node3D
var car: Node3D
var flight_time := 0.48

func set_up(vehicle: Node3D, ground: bool, slow: bool) -> void:
	car=vehicle
	grounded=ground
	rate=0.25 if slow else 1.0
	var mount: Dictionary=Defs.get_def("vehicle_multigunner")["hardpoint"]
	start=vehicle.to_global(Vector3(mount["muzzle"])+Vector3(mount["tip"]))
	finish=vehicle.to_global(Vector3(0,0 if ground else 3.75,6.4))
	focus=start.lerp(finish,0.55)

func _physics_process(dt: float) -> void:
	if not is_instance_valid(car): queue_free(); return
	if body==null and not hit:
		if grounded:
			var q:=PhysicsRayQueryParameters3D.create(finish+Vector3.UP*3,finish-Vector3.UP*6,1)
			var floor_hit:=get_world_3d().direct_space_state.intersect_ray(q)
			if floor_hit.is_empty(): queue_free(); return
			finish=floor_hit["position"]
		focus=start.lerp(finish,0.55)
		body=Amber.flight(self,start,start.direction_to(finish))
		if body==null: queue_free(); return
	clock+=dt*rate
	if not hit:
		body.global_position=start.lerp(finish,clampf(clock/flight_time,0,1))
		if clock>=flight_time:
			body.hide()
			body.queue_free()
			hit=true
			Amber.burst(self,finish,grounded,rate)
	elif clock>=flight_time+Amber.Impact.LIFETIME+0.06:
		queue_free()
