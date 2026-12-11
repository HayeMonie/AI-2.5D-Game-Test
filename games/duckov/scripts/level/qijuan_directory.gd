extends CanvasLayer
const Guard:=preload("res://games/duckov/scripts/ui_guard.gd")
## Optional visitor map. F8 opens it; it never teleports the player or exposes container contents.
class MapSheet extends Control:
	var floor:Dictionary={}
	var current_floor:=1
	var point:=Vector2.ZERO
	var selected_room:Dictionary={}
	var scale_m:=1.
	var origin:=Vector2.ZERO
	signal selected_room_changed(text:String)
	func _xy(x:float,z:float)->Vector2:return origin+Vector2(x,z)*scale_m
	func _box(r:Dictionary)->Rect2:return Rect2(_xy(r.x,r.z),Vector2(r.w,r.d)*scale_m)
	func _gui_input(event:InputEvent)->void:
		if event is InputEventMouseButton and event.pressed and event.button_index==MOUSE_BUTTON_LEFT and not floor.is_empty():
			selected_room={}
			for r:Dictionary in floor.rooms:
				if _box(r).has_point(event.position):selected_room=r;break
			selected_room_changed.emit("F%d · %s　%s"%[floor.number,selected_room.id,selected_room.name] if not selected_room.is_empty() else "点房间查看名称")
			queue_redraw();accept_event()
	func _draw()->void:
		if floor.is_empty():return
		draw_rect(Rect2(Vector2.ZERO,size),Color("#f1f2e7"))
		scale_m=minf((size.x-32.)/148.,(size.y-26.)/88.)
		origin=size*.5
		var envelope:=Rect2(_xy(-floor.width*.5,-floor.depth*.5),Vector2(floor.width,floor.depth)*scale_m)
		draw_rect(envelope,Color("#ccd4be"))
		for r:Dictionary in floor.rooms:
			var b:=_box(r)
			draw_rect(b,Color("#ebeadb") if selected_room.get("id","")!=r.id else Color("#d7ab72"))
			draw_rect(b,Color("#7c8d7c"),false,1.)
			if b.size.x>28 and b.size.y>17:
				draw_string(ThemeDB.fallback_font,b.get_center()+Vector2(-10,3),r.id,HORIZONTAL_ALIGNMENT_LEFT,-1,10,Color("#354b43"))
		for h:Dictionary in floor.voids:
			var b:=_box(h);draw_rect(b,Color("#9bbdb6"));draw_rect(b,Color("#587a73"),false,1.)
		for c:Dictionary in floor.cores:
			var b:=_box(c);draw_rect(b,Color("#357268") if c.kind=="stair" else Color("#7b776b"))
			if c.kind=="stair":
				for i in range(1,6):
					var zz:=lerpf(b.position.y,b.end.y,i/6.);draw_line(Vector2(b.position.x+1,zz),Vector2(b.end.x-1,zz),Color("#a3c7b4"))
		for door:Dictionary in floor.doors:
			var v:=_xy(door.x,door.z)
			var span:=Vector2(1,0) if door.side in ["N","S"] else Vector2(0,1)
			draw_line(v-span*door.width*scale_m*.5,v+span*door.width*scale_m*.5,Color("#bb763d"),2.0)
		if current_floor==int(floor.number):
			var dot:=_xy(point.x,point.y);draw_circle(dot,6.,Color("#fff8cf"));draw_circle(dot,4.,Color("#b83d25"))
		draw_string(ThemeDB.fallback_font,Vector2(7,16),"N ↑",HORIZONTAL_ALIGNMENT_LEFT,-1,12,Color("#405950"))
var _plans:Array
var _panel:=PanelContainer.new()
var _sheet:=MapSheet.new()
var _buttons:Array[Button]=[]
var _title:=Label.new()
var _info:=Label.new()
var _allowed:=false
var _number:=1
var _chosen:=1
func setup(plans:Array)->void:
	_plans=plans;layer=70;add_child(_panel)
	_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_panel.anchor_left=.10;_panel.anchor_right=.90;_panel.anchor_top=.09;_panel.anchor_bottom=.89
	_panel.offset_left=0;_panel.offset_right=0;_panel.offset_top=0;_panel.offset_bottom=0
	var style:=StyleBoxFlat.new();style.bg_color=Color("#233e38");style.content_margin_left=14;style.content_margin_top=10;style.content_margin_right=14;style.content_margin_bottom=12
	_panel.add_theme_stylebox_override("panel",style)
	var column:=VBoxContainer.new();_panel.add_child(column)
	_title.add_theme_font_size_override("font_size",20);column.add_child(_title)
	var row:=HBoxContainer.new();column.add_child(row)
	for i in 6:
		var b:=Button.new();b.text="F%d"%(i+1);b.focus_mode=Control.FOCUS_NONE;b.toggle_mode=true;b.pressed.connect(_show_floor.bind(i+1));row.add_child(b);_buttons.append(b)
	var spacer:=Control.new();spacer.size_flags_horizontal=Control.SIZE_EXPAND_FILL;row.add_child(spacer)
	var close:=Button.new();close.text="关闭 F8";close.focus_mode=Control.FOCUS_NONE;close.pressed.connect(_close);row.add_child(close)
	_sheet.size_flags_vertical=Control.SIZE_EXPAND_FILL;column.add_child(_sheet);column.add_child(_info)
	_sheet.selected_room_changed.connect(func(value:String)->void:_info.text=value)
	_panel.hide()
func _close()->void:_panel.hide()
func _show_floor(n:int)->void:
	_chosen=n;_sheet.floor=_plans[n-1];_sheet.selected_room={}
	_title.text="启卷图书与学习中心　/　F%d　%s"%[n,str(_plans[n-1].title)]
	_info.text="红点：你的位置　　绿色梯纹：楼梯　　灰色：电梯　　橙线：门　　点房间查名称"
	for i in 6:_buttons[i].set_pressed_no_signal(i==n-1)
	_sheet.queue_redraw()
func set_available(enabled:bool)->void:
	_allowed=enabled
	if not enabled and _panel.visible:_close()
func locate(point:Vector2,n:int)->void:
	var old:=_number;_number=n
	if _sheet.point.is_equal_approx(point) and old==n:return
	_sheet.point=point;_sheet.current_floor=n
	if _panel.visible:
		if old!=n and _chosen==old:_show_floor(n)
		else:_sheet.queue_redraw()
func _shortcut_input(event:InputEvent)->void:
	if not _allowed or not (event is InputEventKey) or not event.pressed or event.echo:return
	if event.keycode==KEY_F8:
		if not _panel.visible and Guard.mouse_taken():return
		if _panel.visible:_close()
		else:_panel.show();_show_floor(_number)
		get_viewport().set_input_as_handled()
	elif _panel.visible and event.keycode==KEY_ESCAPE:
		_close();get_viewport().set_input_as_handled()

func is_reading()->bool:
	return _panel.visible
