extends Node3D
## Playable, offline extension of the static showroom. The real Player occupies a real Vehicle seat.

const Car := preload("res://games/duckov/scripts/vehicle/fleet_trial_vehicle.gd")
const Course := preload("res://games/duckov/scripts/vehicle/fleet_trial_course.gd")
const Frame := preload("res://games/duckov/scripts/net/player_net_input.gd")
const Rules := preload("res://games/duckov/scripts/net/net_defs.gd")
const Feel := preload("res://games/duckov/scripts/feel_tuning.gd")
const Actor := preload("res://games/duckov/scripts/player.gd")
const AmberDemo := preload("res://games/duckov/scripts/vehicle/amber_trial.gd")
const GALLERY := "res://games/duckov/scenes/VehicleAssetsPreview.tscn"
const IDS := ["multigunner","apc","moto","sedan","van","pickup","buggy","tanker","heli_transport","jet"]
const TITLES := ["多功能战车","装甲运兵车","摩托","轿车","面包车","皮卡","黄色全地形车","油罐车","运输直升机","喷气式战斗机"]
const VIEWS := ["追车","侧面","车头"]
@onready var player: Actor = $Player
@onready var cam: Camera3D = $Camera
var car: Car
var selected := 0
var camera_mode := 0
var frame := Frame.new()
var _picker := OptionButton.new()
var _speed := Label.new()
var _status := Label.new()
var _hint := Label.new()
var _seat_button := Button.new()
var _view_button := Button.new()
var _notice := ""
var _notice_time := 0.0
var _snap_camera := true
var _aim := Vector3.ZERO
var _cam_yaw := 0.0
var _art_row := HBoxContainer.new()
var _slow_art := CheckButton.new()
var _amber_demo: AmberDemo


func _enter_tree() -> void:
	Feel.boot()
	process_physics_priority = -1010


func _ready() -> void:
	get_window().title = "Warducks · 载具试驾场"
	get_viewport().msaa_3d = Viewport.MSAA_2X
	player.add_to_group(Rules.GROUP_LOCAL)
	player.add_to_group(Rules.GROUP_AVATAR)
	player.keep_equipment_on_death = true
	player.net_id = 1
	player.set_net_input(frame)
	player.set_process_unhandled_input(false)
	_build_ui()
	var chosen := str(get_tree().get_meta("fleet_trial_id","multigunner"))
	switch_car(maxi(0,IDS.find(chosen)))
	print("[fleet_trial] READY vehicle=",IDS[selected]," wheels=",car.rig.counts," seated=",player.is_riding())


func switch_car(index: int) -> void:
	if index < 0 or index >= IDS.size(): return
	if is_instance_valid(_amber_demo): _amber_demo.free()
	if car != null:
		if player.is_riding(): car.release_for_reset(player)
		if player.is_riding(): return
		# The one-shot sound pool belongs to the old vehicle. Dispose the parked
		# instance before seating the driver in its replacement in the same frame.
		car.free()
	selected=index
	_art_row.visible=IDS[selected]=="multigunner"
	car=Car.new()
	car.name="TrialCar"
	car.def_id="vehicle_"+str(IDS[selected])
	car.position=Course.AIR_START if IDS[index] in ["heli_transport","jet"] else Course.START
	add_child(car)
	frame.apply(Vector2.ZERO,player.global_position,0)
	player.global_position=car.to_global(Vector3(-2.4,.1,0))
	player.set_spawn(player.global_position)
	player.set_manual_lock(false)
	var seat:=car.enter(player,0)
	player.visible=seat<0
	_picker.select(index)
	get_tree().set_meta("fleet_trial_id",IDS[index])
	_snap_camera=true
	_notice=""
	_notice_time=0.0
	_refresh()


func toggle_seat() -> void:
	if player.is_riding():
		if car.is_aircraft() and not car.flight_grounded():
			_message("降落并停稳后再下车")
		elif absf(car.speed()) > .8:
			_message("请先刹停，再下车")
		elif car.exit(player):
			player.show()
			player.reset_physics_interpolation()
		else: _message("此侧空间不足，请把车停到开阔处")
	elif player.global_position.distance_to(car.global_position) > float(car.def.get("interact_range",4.5)):
		_message("靠近车身后再上车")
	elif car.enter(player,0) >= 0:
		player.hide()
	_refresh()


func _message(s: String) -> void:
	_notice=s
	_notice_time=2.5


func _cycle_view() -> void:
	camera_mode=(camera_mode+1)%3
	_snap_camera=true
	_refresh()


func _gallery() -> void:
	get_tree().set_meta("fleet_trial_return",IDS[selected])
	get_tree().change_scene_to_file(GALLERY)


func _unhandled_key_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo: return
	if event.is_action_pressed("vehicle_interact"): toggle_seat()
	elif event.physical_keycode==KEY_R: switch_car(selected)
	elif event.physical_keycode==KEY_V or (event.physical_keycode==KEY_C and not car.is_aircraft()): _cycle_view()
	elif event.physical_keycode==KEY_TAB: switch_car((selected+1)%IDS.size())
	elif event.physical_keycode==KEY_ESCAPE: _gallery()
	else: return
	get_viewport().set_input_as_handled()


func _physics_process(_dt: float) -> void:
	if car==null: return
	# Active play over the UI never forwards combat action bits into the sandbox.
	var mv := Vector2(Input.get_axis("move_left","move_right"),Input.get_axis("move_forward","move_back")) if player.is_riding() else Rules.poll_move()
	player.set_view_yaw(cam.global_rotation.y)
	var buttons := 0
	if player.is_riding() and car.is_aircraft():
		if Input.is_action_pressed("heli_lift_up"): buttons |= Rules.BTN_HELI_UP
		if Input.is_action_pressed("heli_lift_down"): buttons |= Rules.BTN_HELI_DOWN
	frame.apply(mv,player.global_position+Vector3.UP,buttons)
	if car.position.y < -4: switch_car(selected)


func _process(dt: float) -> void:
	if car==null: return
	_notice_time=maxf(_notice_time-dt,0)
	_refresh()
	var riding:=player.is_riding()
	var anchor:Vector3=car.global_position if riding else player.global_position
	var h:=car.rotation.y
	_cam_yaw=h if _snap_camera else lerp_angle(_cam_yaw,h,1.0-exp(-dt*5.5))
	var mult:=clampf(float(car.def.get("length",4.0))/4.8,.84,2.6)
	var offset:=Vector3(4.9,6.4,-8.8)
	if camera_mode==1: offset=Vector3(9.6,3.6,-.6)
	elif camera_mode==2: offset=Vector3(6.6,4.7,8.1)
	if not riding: offset=Vector3(5.0,6.7,-7.8)
	var local_offset:=offset.rotated(Vector3.UP,_cam_yaw)*mult
	var look:=anchor+Vector3.UP*(float(car.def.get("height",2.0))*.43)
	if is_instance_valid(_amber_demo):
		look=look.lerp(_amber_demo.focus,0.72)
	if riding and camera_mode==0: look+=car.global_transform.basis.z*clampf(absf(car.speed())*.12,0,1.4)
	if _snap_camera:
		cam.global_position=anchor+local_offset
		_aim=look
	else:
		cam.global_position=cam.global_position.lerp(anchor+local_offset,1.0-exp(-dt*12.0))
		_aim=_aim.lerp(look,1.0-exp(-dt*16.0))
	cam.look_at(_aim,Vector3.UP)
	_snap_camera=false


func _refresh() -> void:
	var v:=car.speed_kmh()
	_speed.text="%02d  km/h" % roundi(absf(v))
	var mode:="步行"
	if player.is_riding(): mode="倒车" if v<-.1 else ("行驶" if v>.1 else "已就座")
	_status.text="%s  ·  %d 轮  ·  本次 %.0f m" % [mode,car.rig.counts,car.rig.distance_m]
	_hint.text=_notice if _notice_time>0 else ("W 加速   S 制动／倒车   A / D 转向" if player.is_riding() else "WASD 走动   ·   靠近车身按 E 上车")
	if car.is_aircraft() and player.is_riding():
		_status.text="飞行试驾  ·  离地 %.1f m" % car.altitude()
		if _notice_time<=0:
			_hint.text="W / S 油门   A / D 压坡度   空格抬头   C 压低" if IDS[selected]=="jet" else "WASD 平移   空格升空   C 下降"
	_seat_button.text="E  下车" if player.is_riding() else "E  上车"
	_view_button.text="V  视角："+str(VIEWS[camera_mode])


func _style(bg: String, border: String, inset: int) -> StyleBoxFlat:
	var s:=StyleBoxFlat.new()
	s.bg_color=Color(bg)
	s.border_color=Color(border)
	s.set_border_width_all(1)
	s.set_corner_radius_all(8)
	s.content_margin_left=inset
	s.content_margin_right=inset
	s.content_margin_top=inset*.55
	s.content_margin_bottom=inset*.55
	return s


func _panel(at: Vector2, bottom:=false) -> VBoxContainer:
	var panel:=PanelContainer.new()
	$HUD.add_child(panel)
	panel.add_theme_stylebox_override("panel",_style("182d30f1","77928b",17))
	if bottom:
		panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
		panel.grow_vertical=Control.GROW_DIRECTION_BEGIN
	panel.position+=at
	var v:=VBoxContainer.new()
	v.add_theme_constant_override("separation",5)
	panel.add_child(v)
	return v


func _label(host: Control, thing: Label, value: String, size: int, color: String) -> void:
	host.add_child(thing)
	thing.text=value
	thing.add_theme_font_size_override("font_size",size)
	thing.add_theme_color_override("font_color",Color(color))


func _button(host: Control,b: Button,title: String,cb: Callable) -> void:
	host.add_child(b)
	b.text=title
	b.focus_mode=Control.FOCUS_NONE
	b.mouse_default_cursor_shape=Control.CURSOR_POINTING_HAND
	b.add_theme_font_size_override("font_size",15)
	b.add_theme_stylebox_override("normal",_style("31494a","546d68",10))
	b.add_theme_stylebox_override("hover",_style("486562","8da397",10))
	b.add_theme_stylebox_override("pressed",_style("866e4c","bfaa78",10))
	if cb.is_valid(): b.pressed.connect(cb)


func _build_ui() -> void:
	var v:=_panel(Vector2(20,18))
	_label(v,Label.new(),"WARDUCKS    /    试驾场",16,"e6c794")
	_button(v,_picker,"",Callable())
	for i in IDS.size(): _picker.add_item(TITLES[i])
	_picker.item_selected.connect(switch_car)
	_label(v,_speed,"",29,"f3f1df")
	_label(v,_status,"",14,"b7cccc")
	var bottom:=_panel(Vector2(20,-20),true)
	_label(bottom,_hint,"",17,"e7cc9e")
	var row:=HBoxContainer.new()
	bottom.add_child(row)
	_button(row,_seat_button,"",toggle_seat)
	_button(row,_view_button,"",_cycle_view)
	_button(row,Button.new(),"R  重置",func(): switch_car(selected))
	_button(row,Button.new(),"返回展厅",_gallery)
	bottom.add_child(_art_row)
	_button(_art_row,Button.new(),"琥珀标 · 地爆",_show_amber.bind(true))
	_button(_art_row,Button.new(),"空爆",_show_amber.bind(false))
	_slow_art.text="¼ 速"
	_slow_art.focus_mode=Control.FOCUS_NONE
	_art_row.add_child(_slow_art)


func _show_amber(grounded: bool) -> void:
	if car==null or IDS[selected]!="multigunner": return
	if absf(car.speed())>0.8: _message("请先停车，再观看弹体与爆炸"); return
	if is_instance_valid(_amber_demo): _amber_demo.free()
	_amber_demo=AmberDemo.new()
	add_child(_amber_demo)
	_amber_demo.set_up(car,grounded,_slow_art.button_pressed)
	_message("地面命中演示" if grounded else "空中命中演示")
