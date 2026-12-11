extends CanvasLayer
const Plan:=preload("res://games/duckov/data/visuals/uni01_campus/site_plan.json")
const Grounds:=preload("res://games/duckov/scripts/level/lanjiang_site/campus_grounds.gd")
const Guard:=preload("res://games/duckov/scripts/ui_guard.gd")
class Sheet extends Control:
	signal chose(index:int)
	var point:=Vector2.ZERO
	var selected:=0
	var metre:=.4
	var origin:=Vector2.ZERO
	var state:Callable
	func xy(p:Vector2)->Vector2:return origin+p*metre
	func path(points:Array,color:Color,width:float)->void:
		var poly:=PackedVector2Array()
		for pair:Array in points:poly.append(xy(Grounds.v2(pair)))
		draw_polyline(poly,color,width,true)
	func poly(points:Array,color:Color)->void:
		var v:=PackedVector2Array()
		for pair:Array in points:v.append(xy(Grounds.v2(pair)))
		draw_colored_polygon(v,color)
	func _draw()->void:
		var data:Dictionary=Plan.data
		metre=maxf(.001,minf((size.x-36.)/1600.,(size.y-24.)/1000.))
		origin=(size-Vector2(1600,1000)*metre)*.5
		draw_rect(Rect2(Vector2.ZERO,size),Color("#233632"))
		draw_rect(Rect2(origin,Vector2(1600,1000)*metre),Color("#e1e5d5"))
		for z:Dictionary in data.districts:poly(z.polygon,Color(z.color).lightened(.58))
		var water:Array=data.shore.duplicate();water.append_array([[1600,1000],[1600,0]]);poly(water,Color("#8ab7ba"))
		path(data.road,Color("#717e74"),maxf(2.,metre*9.))
		for way:Array in data.walks:path(way,Color("#f2ecda"),maxf(1.,metre*4.))
		for way:Array in data.links:path(way,Color("#f2ecda"),maxf(1.,metre*4.))
		for way:Array in data.frontage_links.values():path(way,Color("#f2ecda"),maxf(.7,metre*2.))
		var side_exit:Dictionary=Grounds.TeachingSideFrontage.data
		if state.call(side_exit.instance) in ["工程试走","开放"]:
			for branch:Dictionary in side_exit.exits:
				path([branch.threshold,branch.connection],Color("#f2ecda"),maxf(1.,metre*float(side_exit.path_width_m)))
		path(data.green,Color("#688568"),maxf(2.,metre*8.))
		path(data.axis,Color("#fdf7df"),maxf(3.,metre*27.))
		var chosen:Dictionary=data.sites[selected]
		for i in data.sites.size():
			var s:Dictionary=data.sites[i];var pos:=xy(Grounds.v2(s.center));var dim:=Grounds.v2(s.dimensions)*metre
			var box:=Rect2(pos-dim*.5,dim)
			var result:=str(state.call(s.id))
			draw_rect(box,Color("#426c60") if result in ["六层开放","开放"] else (Color("#91714b") if result=="工程试走" else Color("#88938b")))
			if i==selected:draw_rect(box.grow(2),Color("#783f2d"),false,2.)
			if box.size.x>=17 and box.size.y>9:draw_string(ThemeDB.fallback_font,pos+Vector2(-dim.x*.5,4),s.proto,HORIZONTAL_ALIGNMENT_CENTER,dim.x,clampi(int(dim.y*.75),9,14),Color.WHITE)
		var start:=xy(point);var end:=xy(Grounds.door(chosen))
		if chosen.id==side_exit.instance and state.call(side_exit.instance) in ["工程试走","开放"]:
			for branch:Dictionary in side_exit.exits:
				var gate:=xy(Grounds.v2(branch.threshold))
				draw_circle(gate,3.5,Color("#245548"))
				draw_circle(gate,1.8,Color("#fff9de"))
		draw_dashed_line(start,end,Color("#864c2d"),1.8,5.,true)
		draw_arc(end,6.,0.,TAU,24,Color("#8b452d"),2.,true)
		draw_circle(start,6.,Color("#fff9de"));draw_circle(start,3.8,Color("#a33729"))
		draw_string(ThemeDB.fallback_font,origin+Vector2(6,16),"N ↑",HORIZONTAL_ALIGNMENT_LEFT,-1,14,Color("#23463f"))
	func _gui_input(e:InputEvent)->void:
		if not (e is InputEventMouseButton) or not e.pressed or e.button_index!=MOUSE_BUTTON_LEFT:return
		var best:=-1;var best_d:=INF
		for i in Plan.data.sites.size():
			var s:Dictionary=Plan.data.sites[i];var center:=xy(Grounds.v2(s.center))
			var dim:=Grounds.v2(s.dimensions)*metre;var box:=Rect2(center-dim*.5,dim).grow(5.)
			if box.has_point(e.position) and center.distance_to(e.position)<best_d:
				best=i;best_d=center.distance_to(e.position)
		if best>=0:chose.emit(best);accept_event()
var panel:=PanelContainer.new()
var sheet:=Sheet.new()
var picker:=OptionButton.new()
var travel_button:=Button.new()
signal travel_requested(site_id:String)
signal travel_cancelled
var _travelling:=false
var _travel_note:=""
var strip:=Label.new()
var legend:=Label.new()
var status_line:=Label.new()
var selected:=0
var _sites:Array=Plan.data.sites
var _state:Callable
var _district:=""
var _feedback:=""
var subject:Node3D
var interlock:Callable
var clock:=0.
func _style(bg:Color,margin:float)->StyleBoxFlat:
	var b:=StyleBoxFlat.new();b.bg_color=bg
	for edge in [SIDE_LEFT,SIDE_TOP,SIDE_RIGHT,SIDE_BOTTOM]:b.set_content_margin(edge,margin)
	b.set_corner_radius_all(6)
	return b
func setup(who:Node3D,provider:Callable,other_open:Callable)->void:
	subject=who;_state=provider;sheet.state=provider;interlock=other_open;layer=71
	var small:=PanelContainer.new();small.mouse_filter=Control.MOUSE_FILTER_IGNORE
	small.add_theme_stylebox_override("panel",_style(Color("#243a34ee"),10.))
	add_child(small);small.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT,Control.PRESET_MODE_MINSIZE)
	small.grow_horizontal=Control.GROW_DIRECTION_BEGIN;small.offset_right=-16;small.offset_left=-185;small.offset_top=14
	strip.mouse_filter=Control.MOUSE_FILTER_IGNORE;strip.add_theme_font_size_override("font_size",15);small.add_child(strip)
	add_child(panel);panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT);panel.anchor_left=.045;panel.anchor_top=.05;panel.anchor_right=.955;panel.anchor_bottom=.92
	panel.add_theme_stylebox_override("panel",_style(Color("#21352f"),16.))
	var col:=VBoxContainer.new();col.add_theme_constant_override("separation",8);panel.add_child(col)
	var title:=Label.new();title.text="澜江大学　/　校园步行图";title.add_theme_font_size_override("font_size",23);col.add_child(title)
	var controls:=HBoxContainer.new();col.add_child(controls);controls.add_child(picker);picker.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	for s:Dictionary in _sites:picker.add_item(str(s.id).trim_prefix("UNI01-")+"　"+str(s.title))
	picker.item_selected.connect(_choose)
	travel_button.custom_minimum_size=Vector2(148,44);controls.add_child(travel_button)
	travel_button.pressed.connect(_request_travel)
	var close:=Button.new();close.text="返回游玩　F6";controls.add_child(close);close.pressed.connect(_close)
	sheet.size_flags_vertical=Control.SIZE_EXPAND_FILL;col.add_child(sheet);sheet.chose.connect(_choose)
	legend.text="深绿 可进入　　褐色 工程试走　　灰色 规划楼址　　红点 你的位置";legend.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART;col.add_child(legend)
	status_line.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART;col.add_child(status_line)
	panel.hide();_choose(0)
func _choose(index:int)->void:
	if _travelling or index<0 or index>=_sites.size():return
	_travel_note=""
	selected=index;sheet.selected=index;picker.select(index);sheet.queue_redraw();_update_text()
func _request_travel()->void:
	if not panel.visible or _travelling:return
	_travelling=true;picker.disabled=true;travel_button.disabled=true
	_travel_note="正在准备目的地…　按 Esc 可取消。";_update_text()
	travel_requested.emit(str(_sites[selected].id))
func travel_finished(ok:bool,note:String="")->void:
	_travelling=false;picker.disabled=false;travel_button.disabled=false
	_travel_note=note
	if ok:_close()
	elif panel.visible:travel_button.grab_focus()
	_update_text()
func _close()->void:
	if _travelling:
		_travelling=false;picker.disabled=false;travel_button.disabled=false
		travel_cancelled.emit()
	_travel_note="";panel.hide()
func _shortcut_input(e:InputEvent)->void:
	if not(e is InputEventKey) or not e.pressed or e.echo:return
	if e.keycode==KEY_F6:
		if panel.visible:_close()
		elif not Guard.mouse_taken() and not bool(interlock.call()):
			panel.show();picker.grab_focus();sheet.queue_redraw()
		else:return
		get_viewport().set_input_as_handled()
	elif e.keycode==KEY_ESCAPE and panel.visible:_close();get_viewport().set_input_as_handled()
func _update_text()->void:
	if not is_instance_valid(subject):return
	var point:=Grounds.map_point(subject.global_position);var s:Dictionary=_sites[selected];var toward:=Grounds.door(s)-point
	var compass:=["东","东南","南","西南","西","西北","北","东北"]
	var direction:=str(compass[posmod(roundi(toward.angle()/(PI/4.)),8)])
	var way:="已到入口" if toward.length()<3.5 else "%s　%d m（直线）"%[direction,roundi(toward.length())]
	var id:=str(s.id).trim_prefix("UNI01-")
	var state:=str(_state.call(s.id))
	var planned:=state in ["规划楼址","研究塔建设中"]
	travel_button.text="传送到楼址" if planned else "传送到入口"
	travel_button.disabled=_travelling or state=="资源加载失败"
	var hint:="仅有规划楼址，传送至室外。" if planned else "传送至入口外。"
	if state=="资源加载失败":hint="该入口暂不可用。"
	status_line.text="目的地　%s %s　·　%s　｜　%s　　%s"%[id,s.title,state,way,_travel_note if not _travel_note.is_empty() else hint]
	strip.text="澜江大学　·　"+_district+"\n"+"F6 校园图　｜　"+id+"　"+way
	if not _feedback.is_empty():strip.text+="\n"+_feedback
	sheet.point=point
	if panel.visible:sheet.queue_redraw()
func step(delta:float,zone:String)->void:
	clock-=delta
	if clock>0.:return
	clock=.23
	var pos:=Grounds.map_point(subject.global_position)
	_district="公共步道"
	for z:Dictionary in Plan.data.districts:
		var pts:=PackedVector2Array()
		for v:Array in z.polygon:pts.append(Grounds.v2(v))
		if Geometry2D.is_point_in_polygon(pos,pts):_district=str(z.title);break
	_feedback=zone
	if zone.begins_with("启卷图书馆"):_feedback=zone+"　F8 馆内导览"
	_update_text()
