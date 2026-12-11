extends Node3D
## Single shared skin for the authoritative bullet, remote purely visual copy, and offline art demo.
const Fx := preload("res://games/duckov/scripts/fx/fx_lib.gd")
const Impact := preload("res://games/duckov/scripts/fx/amber_impact.gd")
const MODEL_PATH := "res://games/duckov/art/vehicle/fleet_lightai/amber_r01/amber.scn"
const Model := preload("res://games/duckov/art/vehicle/fleet_lightai/amber_r01/amber.scn")
const NetRules := preload("res://games/duckov/scripts/net/net_defs.gd")
const STYLE := &"multigunner_amber"
# Two cosmetic kinds on the existing reliable, sequenced world-event stream.
const EVENT_LAUNCH := 9210
const EVENT_IMPACT := 9211
const SPAN := 7.4 # Presentation envelope in metres; does not affect hit detection.
const LENGTH := 0.68
var origin := Vector3.ZERO
var velocity := Vector3.ZERO
var lifetime := -1.0
var tail: MeshInstance3D

static func flight(host: Node, start: Vector3, dir: Vector3, speed := 0.0, ttl := -1.0) -> Node3D:
	var f:=new()
	f.name="AmberRound"
	host.add_child(f,true)
	f.global_position=start
	f.global_basis=Fx.basis_toward(dir)
	f.origin=start
	f.velocity=dir.normalized()*speed
	f.lifetime=ttl
	f.add_child(Model.instantiate())
	f.tail=MeshInstance3D.new()
	f.tail.name="AmberTrail"
	f.tail.mesh=Fx.trail_mesh()
	f.tail.material_override=Fx.trail_material(Color("ffac42"))
	f.tail.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	f.tail.hide()
	f.add_child(f.tail)
	f.add_to_group(&"amber_round")
	return f

func _physics_process(dt: float) -> void:
	if lifetime>=0.0:
		lifetime-=dt
		if lifetime<=0.0:
			queue_free()
			return
		global_position+=velocity*dt
	if not is_instance_valid(tail): return
	var len:=clampf(global_position.distance_to(origin)-LENGTH*.5,0.0,0.78)
	tail.visible=len>0.015
	if tail.visible:
		tail.scale=Vector3(0.085,0.085,len)
		tail.position.z=LENGTH*.5+len*.5

static func burst(host: Node, pos: Vector3, grounded: bool, rate := 1.0) -> Node3D:
	if not Fx.spend(1.0): return null
	var f:=Impact.new()
	f.setup(grounded,SPAN)
	f.rate=rate
	host.add_child(f,true)
	f.global_position=pos
	return f

static func touches_floor(source: Node3D, pos: Vector3, hit: Dictionary) -> bool:
	if hit.is_empty(): return false
	var body:=hit.get("collider") as CollisionObject3D
	var normal:Vector3=hit.get("normal",Vector3.ZERO)
	if body is StaticBody3D and normal.y>0.58: return true
	# A wall, avatar or airborne vehicle must not project a dust ring to the map below.
	var q:=PhysicsRayQueryParameters3D.create(pos+Vector3.UP*.08,pos-Vector3.UP*.33,1)
	if body!=null: q.exclude=[body.get_rid()]
	var below:=source.get_world_3d().direct_space_state.intersect_ray(q)
	return below.get("collider") is StaticBody3D and Vector3(below.get("normal",Vector3.ZERO)).y>0.58

static func publish(net: Node, kind: int, args: Array) -> void:
	if net!=null and net.get("role") in [NetRules.Role.LISTEN,NetRules.Role.SERVER]:
		net.call("note_event",kind,args)

static func remote(host: Node, kind: int, args: Array) -> void:
	if args.is_empty() or not args[0] is int: return
	var node_name:="AmberRemote_%d"%int(args[0])
	if kind==EVENT_LAUNCH and args.size()==5 and host.get_node_or_null(node_name)==null:
		var f:=flight(host,args[1],args[2],float(args[3]),maxf(float(args[4])+1.0,1.0))
		if f!=null: f.name=node_name
	elif kind==EVENT_IMPACT and args.size()==3:
		var old:=host.get_node_or_null(node_name)
		if old!=null:
			(old as Node3D).hide()
			old.queue_free()
		burst(host,args[1],bool(args[2]))
