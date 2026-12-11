extends RefCounted
## Local to one shaft. The complete shell and its optical cuts are independent of door physics.
const Geo:=preload("res://games/duckov/scripts/level/qijuan_stair_geometry.gd")
const SHAFT:=preload("res://games/duckov/scripts/level/lift/building_lift_shaft.gdshader")
const STEEL:=Color("#7f9490")
const CABINET:=Color("#b5c0b8")
const DARK:=Color("#354a49")
const BRASS:=Color("#c6a36d")
const WARM:=Color("#f3e5bd")
const SHELL_ALPHA:=0.22
const DETAIL_ALPHA:=0.14
enum Optical {NORMAL, GHOST, OPEN_CUT, FOCUSED_LEAF}
var g:Geo
var track:Node3D
var track_meshes:Array[MeshInstance3D]=[]
var cab_parts:Array[MeshInstance3D]=[]
var landing_parts:Array=[]
var cuts:Dictionary={}
var attachments:Dictionary={}
var roofs:Dictionary={}
var outward:Dictionary={}
var _ghost_materials:Dictionary={}
var _originals:Dictionary={}
var _accent:StandardMaterial3D

func _init(geometry:Geo)->void:g=geometry

func _part(where:Node3D,parts:Array,title:String,at:Vector3,size:Vector3,color:Color)->MeshInstance3D:
	var m:=g.one(where,title,at,size,color)
	parts.append(m)
	return m

func _attach(parts:Array,start:int,is_roof:=false)->void:
	var master:MeshInstance3D=parts[start]
	if is_roof:roofs[master]=true
	var detail:Array=[]
	while parts.size()>start+1:detail.append(parts.pop_back())
	attachments[master]=detail

func mount(master:GeometryInstance3D,detail:GeometryInstance3D)->void:
	if not attachments.has(master):attachments[master]=[]
	attachments[master].append(detail)

func wall(where:Node3D,parts:Array,title:String,at:Vector3,size:Vector3,col:Color)->void:
	# Leave a physical-looking plinth even when the upper wall is cut by the camera.
	var foot:=.15
	g.one(where,title+"Skirt",Vector3(at.x,at.y-size.y*.5+foot*.5,at.z),Vector3(size.x,foot,size.z),DARK)
	_part(where,parts,title,at+Vector3.UP*foot*.5,Vector3(size.x,size.y-foot,size.z),col)

func sliding_leaf(where:Node3D,parts:Array,title:String,w:float,inner:bool,left:bool)->Node3D:
	var group:=g.group(where,title)
	var start:=parts.size()
	var depth:=.042
	_part(group,parts,"FoldedSteel",Vector3.ZERO,Vector3(w,2.24,depth),CABINET if inner else STEEL)
	var edge:=w*(.5 if left else -.5)
	_part(group,parts,"MeetingSeal",Vector3(edge-signf(edge)*.014,0,0),Vector3(.021,2.23,depth+.008),DARK)
	_part(group,parts,"RecessedKickPlate",Vector3(0,-.96,0),Vector3(w-.042,.19,depth+.007),DARK if inner else STEEL.darkened(.18))
	_part(group,parts,"SatinInlay",Vector3(0,.32,0),Vector3(w-.035,.018,depth+.009),BRASS)
	_attach(parts,start)
	return group

# Local, depth-tested lighting on the actual doorway. The two seam marks slide with the doors.
func hall_highlight(where:Node3D,cx:float,z:float,opening:float,panel:Vector3)->Dictionary:
	if _accent==null:
		_accent=StandardMaterial3D.new();_accent.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
		_accent.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
		_accent.albedo_color=Color(.99,.73,.38,.92);_accent.render_priority=2
	var root:=g.group(where,"ReachableHallDoor");root.visible=false
	var w:=opening*.5
	var trim:Array=[g.box_xf(Vector3(cx,2.275,z),Vector3(opening+.068,.031,.055)),
		g.box_xf(panel+Vector3(0,.0,-.024),Vector3(.115,.25,.032))]
	for side:float in [-1.,1.]:
		trim.append(g.box_xf(Vector3(cx+side*(w+.012),1.15,z),Vector3(.029,2.25,.052)))
		trim.append(g.box_xf(Vector3(cx+side*(w-.09),.047,z),Vector3(.18,.022,.052)))
	var arch:=g.batches(root,"PortalLight",trim,WARM)
	arch.material_override=_accent;arch.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var seams:Array=[]
	for side:float in [-1.,1.]:
		var leaf:=g.group(root,"LeafLight")
		var edge:=g.one(leaf,"MeetingEdge",Vector3(-side*(w*.5-.010),0,0),Vector3(.017,2.11,.052),WARM)
		edge.material_override=_accent;edge.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		seams.append(leaf)
	return {"highlight":root,"seams":seams}

func landing_skin(where:Node3D,parts:Array,rect:Rect2,service:bool)->void:
	var center:=rect.get_center();var w:=rect.size.x;var d:=rect.size.y;var rear:=rect.end.y-.035
	var begin:=parts.size()
	wall(where,parts,"LiftRearEnclosure",Vector3(center.x,1.32,rear),Vector3(w,2.64,.07),STEEL.darkened(.18))
	outward[parts[begin]]=Vector3.BACK
	# The return face is the one seen from the gallery's fixed camera.
	for h:float in [.26,2.32]:
		_part(where,parts,"RearReveal",Vector3(center.x,h,rear+.041),Vector3(w-.07,.035,.018),DARK)
	for dx:float in [-.29,.29]:
		_part(where,parts,"CassetteJoint",Vector3(center.x+dx*w,1.3,rear+.043),Vector3(.018,1.96,.02),DARK)
	_part(where,parts,"ServiceCover",Vector3(center.x,1.37,rear+.052),Vector3(w*.47,1.12,.034),CABINET.darkened(.12))
	for i in 5:
		_part(where,parts,"Louver",Vector3(center.x,1.62+i*.05,rear+.078),Vector3(w*.35,.019,.022),DARK)
	_part(where,parts,"RecessedLatch",Vector3(center.x+w*.17,1.16,rear+.081),Vector3(.03,.12,.02),BRASS)
	_attach(parts,begin)
	begin=parts.size()
	_part(where,parts,"StoreyCap",Vector3(center.x,2.69,center.y),Vector3(w,.10,d),STEEL)
	_part(where,parts,"InspectionHatch",Vector3(center.x,2.753,center.y),Vector3(w*.66,.035,d*.65),CABINET if not service else STEEL.lightened(.12))
	for s:float in [-1.,1.]:
		_part(where,parts,"HatchHinge",Vector3(center.x-w*.31,2.782,center.y+s*d*.19),Vector3(.085,.026,.16),DARK)
	_attach(parts,begin,true)

func cabin(c)->void:
	var body:Node3D=c.body;var r:Rect2=c.rect;var p:=r.position;var center:=r.get_center()
	var w:=r.size.x-.18;var d:=r.size.y-.25;var rear:=r.end.y-.105
	var accent:=Color("#788c91") if c.service else STEEL
	for side:float in [-1.,1.]:
		var x:=center.x+w*side*.5;var z:=center.y+.045
		var begin:=cab_parts.size()
		wall(body,cab_parts,"CabLining",Vector3(x,1.15,z),Vector3(.05,2.30,d),accent)
		outward[cab_parts[begin]]=Vector3.RIGHT*side
		for j in 3:
			_part(body,cab_parts,"CladdingJoint",Vector3(x-side*.030,1.2,z+(j-1)*d*.29),Vector3(.012,2.03,.016),DARK)
		_part(body,cab_parts,"SideGrabRail",Vector3(x-side*.080,.94,z+.05),Vector3(.043,.047,d*.69),BRASS)
		for end_sign:float in [-1.,1.]:
			_part(body,cab_parts,"RailBracket",Vector3(x-side*.048,.94,z+.05+end_sign*d*.29),Vector3(.075,.039,.041),DARK)
		_part(body,cab_parts,"LightValance",Vector3(center.x+side*(w*.5-.052),2.21,center.y+.03),Vector3(.07,.07,d*.83),WARM)
		_attach(cab_parts,begin)
	var rear_begin:=cab_parts.size()
	wall(body,cab_parts,"CabRear",Vector3(center.x,1.15,rear),Vector3(w,2.30,.055),accent)
	outward[cab_parts[rear_begin]]=Vector3.BACK
	_part(body,cab_parts,"RearAccentPanel",Vector3(center.x,1.49,rear-.038),Vector3(w*.69,.98,.027),CABINET)
	_part(body,cab_parts,"RearGrabRail",Vector3(center.x,.94,rear-.087),Vector3(w*.82,.052,.045),BRASS)
	_attach(cab_parts,rear_begin)
	var front:=p.y+.215;var cheek:=(w-float(c.opening))*.5
	for side:float in [-1.,1.]:
		var at:=Vector3(center.x+side*(w-cheek)*.5,1.14,front)
		wall(body,cab_parts,"EntranceReturn",at,Vector3(cheek,2.28,.062),accent)
		g.box_shape(body,at,Vector3(cheek,2.28,.062))
	_part(body,cab_parts,"CabHeader",Vector3(center.x,2.30,front),Vector3(w,.15,.09),DARK)
	var roof_begin:=cab_parts.size()
	_part(body,cab_parts,"CeilingTray",Vector3(center.x,2.42,center.y+.03),Vector3(w+.065,.13,d+.065),DARK)
	_part(body,cab_parts,"RoofCasing",Vector3(center.x,2.515,center.y+.03),Vector3(w-.14,.07,d-.16),accent)
	for j in 5:
		_part(body,cab_parts,"RoofVent",Vector3(center.x+w*.15,2.556,center.y+(j-2)*.085),Vector3(w*.36,.013,.032),DARK)
	_attach(cab_parts,roof_begin,true)
	for j in 3:
		g.one(body,"SillGroove",Vector3(center.x,.019,front-.056+.036*j),Vector3(float(c.opening),.009,.012),DARK)
	for j in 2:
		c.cab_leaves.append(sliding_leaf(body,cab_parts,"CabDoorL" if j==0 else "CabDoorR",float(c.opening)*.5,true,j==0))

func shaft(parent:Node3D,id:String,rect:Rect2,heights:Array)->void:
	track=g.group(parent,id+"_Guideway");track.visible=false
	var y0:=float(heights.front())-5.;var y1:=float(heights.back())+5.
	var mid:=(y0+y1)*.5;var h:=y1-y0
	var x:=rect.position.x-.085;var z:=rect.get_center().y
	var front:=rect.position.y-.14
	var backing:Array=[g.box_xf(Vector3(x-.06,mid,z),Vector3(.12,h,rect.size.y+.12)),
		g.box_xf(Vector3(rect.get_center().x,mid,front),Vector3(rect.size.x+.13,h,.12))]
	var rails:Array=[];var clips:Array=[];var markers:Array=[]
	for side:float in [-1.,1.]:
		var rz:=z+side*rect.size.y*.29
		rails.append(g.box_xf(Vector3(x+.04,mid,rz),Vector3(.06,h,.075)))
		for i in range(ceili(h/.72)):
			clips.append(g.box_xf(Vector3(x+.06,y0+i*.72,rz),Vector3(.055,.055,.17)))
	for i in heights.size():
		var y:=float(heights[i])
		markers.append(g.box_xf(Vector3(x+.065,y+.65,z),Vector3(.024,.12,rect.size.y*.9)))
		for j in i+1:markers.append(g.box_xf(Vector3(x+.065,y+.91,z-.45+j*.14),Vector3(.026,.28,.065)))
		rails.append(g.box_xf(Vector3(rect.get_center().x,y-.1,front+.068),Vector3(rect.size.x,.10,.04)))
		clips.append(g.box_xf(Vector3(rect.end.x-.22,y+1.4,front+.08),Vector3(.12,.43,.04)))
	for row:Array in [["ShaftLiner",backing,DARK],["GuideRails",rails,STEEL],["GuideClips",clips,CABINET],["LevelBands",markers,BRASS]]:
		var m:=g.batches(track,row[0],row[1],row[2])
		var mat:=ShaderMaterial.new();mat.shader=SHAFT;mat.set_shader_parameter("finish",row[2])
		m.material_override=mat;m.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF;track_meshes.append(m)

func track_view(active:bool,y:float,weight:=1.)->void:
	track.visible=active
	if active:
		for mesh in track_meshes:
			mesh.set_instance_shader_parameter("cab_world_y",y)
			mesh.set_instance_shader_parameter("shaft_visibility",weight)

func _appearance(m:GeometryInstance3D,mode:int,opacity:float)->void:
	if _originals.has(m):
		var saved:Array=_originals[m]
		m.cast_shadow=saved[1]
		if m is MeshInstance3D:m.material_override=saved[0]
		elif m is Label3D:m.modulate=saved[0]
		_originals.erase(m)
	m.visible=mode!=Optical.OPEN_CUT
	if mode not in [Optical.GHOST,Optical.FOCUSED_LEAF]:return
	if m is MeshInstance3D and m.material_override is StandardMaterial3D:
		var original:StandardMaterial3D=m.material_override
		_originals[m]=[original,m.cast_shadow]
		var key:=[original,opacity,mode]
		if not _ghost_materials.has(key):
			var mat:=original.duplicate() as StandardMaterial3D
			mat.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
			var tint:=original.albedo_color
			if mode==Optical.FOCUSED_LEAF:tint=tint.lerp(BRASS,.32)
			mat.albedo_color=Color(tint,opacity)
			_ghost_materials[key]=mat
		m.material_override=_ghost_materials[key]
	elif m is Label3D:
		_originals[m]=[m.modulate,m.cast_shadow]
		m.modulate=Color(m.modulate,opacity)
	else:return
	m.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func _set_cut(m:MeshInstance3D,mode:int)->void:
	if int(cuts.get(m,Optical.NORMAL))==mode:return
	_appearance(m,mode,.54 if mode==Optical.FOCUSED_LEAF else SHELL_ALPHA)
	for detail:GeometryInstance3D in attachments.get(m,[]):_appearance(detail,mode,.48 if mode==Optical.FOCUSED_LEAF else DETAIL_ALPHA)
	if mode==Optical.NORMAL:cuts.erase(m)
	else:cuts[m]=mode

func cut(parts:Array,feet:Vector3,ray:Vector3,force_roof:bool,in_hall:bool,door_sight:Array[Vector3],focus_faces:Array=[])->bool:
	var any:=false
	for m:MeshInstance3D in parts:
		var normal:Vector3=outward.get(m,Vector3.ZERO)
		var hit:=force_roof and (roofs.has(m) or (track.global_basis*normal).normalized().dot(ray)>.24)
		if not hit:
			var bounds: AABB=m.global_transform*m.get_aabb()
			bounds=bounds.grow(.19)
			for high:float in [.30,.85,1.46,1.73]:
				var body:=feet+Vector3.UP*high
				if bounds.intersects_segment(body,body+ray*11.)!=null:hit=true;break
			if not hit:
				for point in door_sight:
					if bounds.intersects_segment(point,point+ray*9.)!=null:hit=true;break
		if hit:
			any=true
		var optical:=Optical.NORMAL
		if hit:optical=Optical.GHOST if in_hall else Optical.OPEN_CUT
		if m in focus_faces:optical=Optical.FOCUSED_LEAF
		_set_cut(m,optical)
	return any

func restore()->void:
	for m:MeshInstance3D in cuts.keys():_set_cut(m,Optical.NORMAL)
