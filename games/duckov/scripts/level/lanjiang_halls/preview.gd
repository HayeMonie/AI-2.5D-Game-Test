extends Node3D
const Feel:=preload("res://games/duckov/scripts/feel_tuning.gd")
const Rules:=preload("res://games/duckov/scripts/net/net_defs.gd")
const Net:=preload("res://games/duckov/scripts/net/net_service.gd")
const Frame:=preload("res://games/duckov/scripts/net/player_net_input.gd")
const Hall:=preload("res://games/duckov/scripts/level/lanjiang_halls/hall.gd")
const Door:=preload("res://games/duckov/scripts/level/building_swing_door.gd")
const Focus:=preload("res://games/duckov/scripts/level/building_interaction_focus.gd")
const BodyScene:=preload("res://games/duckov/scenes/player.tscn")
@export var building:PackedScene
var hall:Hall
var actor:CharacterBody3D
var camera:=Camera3D.new()
var frame:=Frame.new()
var caption:=Label.new()
var active:=false
var _focus:=Focus.new()

func _enter_tree()->void:Feel.boot();process_physics_priority=-1010
func _ready()->void:
	hall=building.instantiate() as Hall;add_child(hall)
	var env:=Environment.new();env.background_mode=Environment.BG_COLOR;env.background_color=Color("#bac9c5");env.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR;env.ambient_light_color=Color("#f1efdd");env.ambient_light_energy=.86
	var world:=WorldEnvironment.new();world.environment=env;add_child(world)
	var sun:=DirectionalLight3D.new();sun.rotation_degrees=Vector3(-58,-32,0);sun.light_energy=.86;sun.shadow_enabled=true;add_child(sun)
	if not Net.simulates(get_tree()):return
	actor=BodyScene.instantiate() as CharacterBody3D;add_child(actor);actor.add_to_group(Rules.GROUP_LOCAL);actor.add_to_group(Rules.GROUP_AVATAR);actor.call("set_net_input",frame);actor.call("set_view_yaw",0.)
	var spawn:=Vector3(-float(hall.plan.size[0])*.5-2.4,.06,12.)
	actor.position=spawn;actor.call("set_spawn",spawn)
	camera.projection=Camera3D.PROJECTION_ORTHOGONAL;camera.size=15.;camera.current=true;add_child(camera)
	var layer:=CanvasLayer.new();add_child(layer);caption.position=Vector2(20,16);caption.add_theme_color_override("font_outline_color",Color("#172523"));caption.add_theme_constant_override("outline_size",5);layer.add_child(caption)
	active=true;_update_view()

func _physics_process(_dt:float)->void:
	if not active:return
	# Native player input and camera yaw agree, so north is up on screen.
	frame.poll(actor.global_position+Vector3.FORWARD*3.,false,false,false)
	if Input.is_action_just_pressed(&"interact"):
		var choices:Array=[];Door.append_nearest(actor,choices)
		if not choices.is_empty():choices[0].node.request_use(actor)

func _process(_dt:float)->void:
	if active:_update_view()

func _update_view()->void:
	var target:=actor.global_position+Vector3.UP*.75
	camera.global_position=target+Vector3(0,16.25,12).normalized()*85.;camera.look_at(target)
	hall.campus_view(actor,camera)
	var choices:Array=[];Door.append_nearest(actor,choices)
	_focus.show_target(actor,choices[0].node if not choices.is_empty() else null)
	var silhouette:=actor.get_node_or_null("Silhouette")
	if silhouette!=null:
		silhouette.set("cutaway_exclusions",hall.campus_sight_exclusions(actor,camera))
		silhouette.set("render_cover_obstructs",hall.campus_render_obstructed())
	var hint: String=str(choices[0].label) if not choices.is_empty() else ""
	caption.text=("%s　｜　%s　 %s"%["映川大礼堂" if str(hall.plan.id)=="02" else "风帆综合体育馆",hall.campus_label(actor) if not hall.campus_label(actor).is_empty() else "室外",hint])

func _exit_tree()->void:_focus.clear()
