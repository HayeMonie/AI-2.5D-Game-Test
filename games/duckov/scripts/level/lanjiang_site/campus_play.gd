extends Node3D
const Feel:=preload("res://games/duckov/scripts/feel_tuning.gd")
const Settings:=preload("res://games/duckov/scripts/settings.gd")
const NetRules:=preload("res://games/duckov/scripts/net/net_defs.gd")
const Net:=preload("res://games/duckov/scripts/net/net_service.gd")
const InputFrame:=preload("res://games/duckov/scripts/net/player_net_input.gd")
const Kit:=preload("res://games/duckov/scripts/starting_kit.gd")
const Guard:=preload("res://games/duckov/scripts/ui_guard.gd")
const CampusSkin:=preload("res://games/duckov/scripts/ui/duckov_skin.gd")
const CollisionOverlay:=preload("res://games/duckov/scripts/level/preview_collision_overlay.gd")
const Player:=preload("res://games/duckov/scripts/level/preview_floor_traversal.gd")
const Camera:=preload("res://games/duckov/scripts/top_down_camera.gd")
const Grounds:=preload("res://games/duckov/scripts/level/lanjiang_site/campus_grounds.gd")
const Stream:=preload("res://games/duckov/scripts/level/lanjiang_site/campus_stream.gd")
const Atlas:=preload("res://games/duckov/scripts/level/lanjiang_site/campus_atlas.gd")
const HudScene:=preload("res://games/duckov/scenes/hud.tscn")
const Vitals:=preload("res://games/duckov/scenes/vitals_hud.tscn")
const Inventory:=preload("res://games/duckov/scenes/inventory.tscn")
const Gunsmith:=preload("res://games/duckov/scenes/gunsmith.tscn")
@onready var actor:Player=$Player
@onready var camera:Camera=$CampusCamera
@onready var stream:Stream=$Buildings
var atlas:=Atlas.new()
var input_frame:=InputFrame.new()
var _active:=false
var _arrival:=CanvasLayer.new()
var _notice:=Label.new()
var _collision_overlay:CollisionOverlay
var _travel_id:=""
var _travel_deadline:=0
var _ready_tick:=-1
var _hud_before_map:=false
var _street_signs:Array[Label3D]=[]
var _sign_clock:=0.

func _shortcut_input(event:InputEvent)->void:
	var key:=event as InputEventKey
	if not _active or key==null or not key.pressed or key.echo or not key.ctrl_pressed or (key.keycode!=KEY_P and key.physical_keycode!=KEY_P):
		return
	if is_instance_valid(_collision_overlay):
		remove_child(_collision_overlay)
		_collision_overlay.queue_free()
		_collision_overlay=null
	else:
		_collision_overlay=CollisionOverlay.new()
		_collision_overlay.name="NearbyCollisionWires"
		add_child(_collision_overlay)
		_collision_overlay.watch_near(self,actor)
	get_viewport().set_input_as_handled()
func _enter_tree()->void:
	Feel.boot();process_physics_priority=-1010;process_priority=1
func _ready()->void:
	var window:=get_window()
	if DisplayServer.get_name()!="headless":
		window.title="Warducks · 澜江大学 · 水岸主校区";window.mode=Window.MODE_WINDOWED
		window.set_flag(Window.FLAG_BORDERLESS,false);window.set_flag(Window.FLAG_RESIZE_DISABLED,false)
	if not Net.simulates(get_tree()):
		actor.set_manual_lock(true);push_error("LanjiangCampus is a local preview, not a network client world.");return
	CampusSkin.install_cursor()
	var settings:=Settings.new();settings.apply_saved_window_mode=false;add_child(settings)
	actor.add_to_group(NetRules.GROUP_LOCAL);actor.add_to_group(NetRules.GROUP_AVATAR)
	actor.net_id=1;actor.keep_equipment_on_death=true;actor.set_net_input(input_frame)
	camera.pitch_degrees=-35.;camera.yaw_degrees=45.;camera.orthographic=true
	# Back the orthographic near plane above the hall roofs without changing screen scale.
	camera.ortho_size=2.*19.*tan(deg_to_rad(35.)*.5);camera.avoid_clipping=false;camera.set_distance(88.)
	camera.target=actor;actor.set_view_yaw(camera.yaw_rad());camera.cutaway_exclusions=stream.exclusions
	actor.get_node("Silhouette").cutaway_exclusions=stream.exclusions
	var start:Array=Grounds.Plan.data.gate if "--campus-south" in OS.get_cmdline_user_args() else Grounds.Plan.data.default_position
	var origin:=Grounds.world(start,.07)
	actor.position=origin;actor.set_spawn(origin);actor.set_aim_point(origin+Vector3.FORWARD*3.)
	camera.set_aim_point(actor.get_aim_point());camera.snap_follow(origin)
	var inv:=actor.get_inventory();var weapon:=actor.get_weapon()
	Kit.ensure(inv,"AssetsPreview");weapon.setup_from_equipment(inv.equipment)
	var hud:=_ui(HudScene);hud.setup(actor,weapon,camera);actor.set_hud(hud)
	hud.keep_projected_prompt_clear_of_player=true
	_ui(Vitals).setup(actor.get_attributes());_ui(Inventory).setup(inv);_ui(Gunsmith).setup(weapon,inv)
	weapon.fired.connect(func(stats)->void:camera.add_shake(stats.camera_shake))
	actor.zone_hint_provider=func()->String:return "澜江大学　·　室外" if stream.zone.is_empty() else stream.zone
	stream.instance_support_changed.connect(($Grounds as Grounds).building_grade_ready)
	stream.instance_visibility_changed.connect(($Grounds as Grounds).building_finish_visible)
	stream.bind(actor,camera)
	atlas.name="CampusAtlas";add_child(atlas);atlas.setup(actor,stream.status,stream.directory_open)
	# Closing the HUD while the full-screen map owns input also releases its current door focus.
	atlas.panel.visibility_changed.connect(_sync_map_hud.bind(hud))
	atlas.travel_requested.connect(_request_travel)
	atlas.travel_cancelled.connect(_clear_travel)
	_arrival.name="Arrival";_arrival.layer=96;add_child(_arrival)
	var shade:=ColorRect.new();shade.color=Color("#21372f");_arrival.add_child(shade);shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_notice.text="澜江大学　/　水岸主校区\n正在准备步行地图与图书馆…"
	_notice.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER;_notice.vertical_alignment=VERTICAL_ALIGNMENT_CENTER;_notice.add_theme_font_size_override("font_size",22)
	shade.add_child(_notice);_notice.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_add_signs();_active=true
func _sync_map_hud(hud:Control)->void:
	if atlas.panel.visible:
		_hud_before_map=hud.visible;hud.hide()
	else:
		hud.visible=_hud_before_map

func _ui(scene:PackedScene)->Control:
	var layer:=scene.instantiate() as CanvasLayer;add_child(layer);return layer.get_node("Panel") as Control
func _physics_process(_delta:float)->void:
	if not _active:return
	if not _travel_id.is_empty():
		input_frame.apply(Vector2.ZERO,actor.get_aim_point(),0)
		_finish_travel_when_ready()
		return
	if not stream.baseline_ready or stream.directory_open() or atlas.panel.visible:
		input_frame.apply(Vector2.ZERO,actor.get_aim_point(),0);return
	input_frame.poll(actor.get_aim_point(),Guard.mouse_over_ui(get_viewport()),false,actor.is_downed() or actor.is_dead())

func _request_travel(id:String)->void:
	if not stream.slots.has(id) or not stream.baseline_ready or not Net.simulates(get_tree()):
		atlas.travel_finished(false,"校园尚未就绪。");return
	if actor.is_dead() or actor.is_downed() or actor.is_manual_locked() or Guard.fire_blocked():
		atlas.travel_finished(false,"当前状态不能传送。");return
	_travel_id=id;_travel_deadline=Time.get_ticks_msec()+30000;_ready_tick=-1
	stream.prepare_travel(id)

func _clear_travel()->void:
	_travel_id="";stream.prepare_travel("")

func _finish_travel_when_ready()->void:
	if stream.failed.has(_travel_id) or Time.get_ticks_msec()>=_travel_deadline:
		_clear_travel();atlas.travel_finished(false,"目的地加载失败，可重新尝试。");return
	if actor.is_dead() or actor.is_downed() or actor.is_manual_locked() or Guard.fire_blocked():
		_clear_travel();atlas.travel_finished(false,"当前状态不能传送。");return
	if stream.paths.has(_travel_id) and not stream.live.has(_travel_id):return
	# Let the physics server register the completed building before checking the landing.
	if _ready_tick<0:
		_ready_tick=Engine.get_physics_frames();return
	if Engine.get_physics_frames()<=_ready_tick:return
	var site:Dictionary=stream.slots[_travel_id]
	var landing:=_safe_frontage(site)
	_clear_travel()
	if not landing.is_finite():
		atlas.travel_finished(false,"入口外没有安全落脚点，仍在原处。");return
	actor.travel_to_entrance(landing)
	var face:=Grounds.v2(site.get("frontage_normal",[0,1])).normalized()
	var aim:=landing+Vector3(-face.x*3.,Feel.AIM_PLANE_OFFSET,-face.y*3.)
	actor.set_aim_point(aim);input_frame.apply(Vector2.ZERO,aim,0)
	camera.set_aim_point(aim);camera.snap_follow(landing)
	stream.refresh_play_view()
	actor.get_node("Silhouette").render_cover_obstructs=stream.render_cover_obstructs
	atlas.travel_finished(true)

func _safe_frontage(site:Dictionary)->Vector3:
	var normal:=Grounds.v2(site.get("frontage_normal",[0,1])).normalized()
	var tangent:=Vector2(-normal.y,normal.x)
	var space:=actor.get_world_3d().direct_space_state
	var hull:=actor.get_node("CollisionShape3D") as CollisionShape3D
	var shape:=PhysicsShapeQueryParameters3D.new()
	shape.shape=hull.shape;shape.collision_mask=actor.collision_mask
	shape.exclude=[actor.get_rid()]
	# Only the forecourt of the requested entrance. No fallback to a roof, room or another site.
	for offset:float in [2.2,3.6,5.0]:
		for side:float in [0.,.8,-.8]:
			var xz:=Grounds.door(site)+normal*offset+tangent*side-Grounds.ORIGIN
			var high:=Vector3(xz.x,2.5,xz.y)
			var ray:=PhysicsRayQueryParameters3D.create(high,high-Vector3.UP*3.,1,[actor.get_rid()])
			var hit:=space.intersect_ray(ray)
			if hit.is_empty():continue
			var foot:Vector3=hit.position
			if absf(foot.y)>.22 or Vector3(hit.normal).y<.85:continue
			foot.y+=.035
			shape.transform=Transform3D(actor.global_basis,foot)*hull.transform
			if space.intersect_shape(shape,1).is_empty():return foot
	return Vector3.INF
func _process(delta:float)->void:
	if not _active:return
	stream.step(delta)
	actor.get_node("Silhouette").render_cover_obstructs=stream.render_cover_obstructs
	_sign_clock-=delta
	if _sign_clock<=0.:
		_sign_clock=.12
		var outdoors:=stream.play_building.is_empty()
		for sign_node:Label3D in _street_signs:
			sign_node.visible=outdoors and actor.global_position.distance_squared_to(sign_node.global_position)<24.*24.
	if not stream.baseline_ready:
		if stream.failed.has("UNI01-01-A"):_notice.text="图书馆资源载入失败："+str(stream.failed["UNI01-01-A"])
		return
	if is_instance_valid(_arrival) and _arrival.visible:_arrival.hide()
	atlas.step(delta,stream.zone)
	if DisplayServer.get_name()=="headless" or Guard.mouse_taken() or stream.directory_open() or atlas.panel.visible:return
	var mouse:=get_viewport().get_mouse_position()
	var ray:=camera.project_ray_origin(mouse);var dir:=camera.project_ray_normal(mouse)
	if absf(dir.y)<.0001:return
	var dist:=(actor.global_position.y+Feel.AIM_PLANE_OFFSET-ray.y)/dir.y
	if dist>0.:
		var target:=ray+dir*dist;actor.set_aim_point(target);camera.set_aim_point(target)
func _add_signs()->void:
	var group:=Node3D.new();group.name="Wayfinding";add_child(group)
	for s:Dictionary in Grounds.Plan.data.sites:
		var p:=Grounds.door(s)
		var caption:=str(s.id).trim_prefix("UNI01-")+"　"+str(s.title)
		var sub:=stream.status(s.id)
		# Keep the entrance itself entirely clear of signage.
		var normal:=Grounds.v2(s.get("frontage_normal",[0,1]))
		_text(group,p+normal*4.5+Vector2(normal.y,-normal.x)*5.2,caption+"\n"+sub)
	var frontage:Dictionary=Grounds.TeachingSideFrontage.data
	if stream.paths.has(frontage.instance):
		for branch:Dictionary in frontage.exits:
			var shift:=Grounds.v2(branch.out)*float(frontage.platform_depth_m)
			_text(group,Grounds.v2(branch.threshold)+shift+Vector2(0,3.6),str(branch.sign_text))
	for route:Array in [[[781,947],"澜江大学　南门\n北 ↑ 学术大道 · 图书馆"],[[786,497],"学术大道　×　大学绿廊\n← 通识教学中心　　　滨水展馆 →"],[[512,497],"文理教学区\n北 ↑ 通识教学中心　　南 ↓ 住宿书院"],[[638,647],"书院生活区\n← 围合式住宿书院"],[[1186,585],"体育文化区\n综合体育馆　·　田径场"],[[1455,478],"滨水步道\n校史展馆　·　生态教学馆"]]:
		_text(group,Grounds.v2(route[0]),str(route[1]))
func _text(group:Node3D,p:Vector2,content:String)->void:
	var label:=Label3D.new();label.text=content;label.font_size=36;label.pixel_size=.0048
	label.billboard=BaseMaterial3D.BILLBOARD_ENABLED
	label.modulate=Color("#f3eedb");label.outline_modulate=Color("#243930");label.outline_size=8
	# The orthographic camera sits high above the site. Distance to the player,
	# rather than distance to the camera, determines whether a sign can be read.
	label.visible=false;_street_signs.append(label)
	label.position=Vector3(p.x-800,2.4,p.y-500);group.add_child(label)
