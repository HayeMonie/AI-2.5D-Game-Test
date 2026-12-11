extends RefCounted
## Local architectural section for the fixed gallery camera. Original meshes drive
## optical/occlusion queries even while their visual representations are cut.
const Body := preload("res://games/duckov/scripts/level/building_body_sight.gd")
const Field := preload("res://games/duckov/scripts/level/building_facing_sight.gd")
const Glass := preload("res://games/duckov/scripts/level/building_glazing.gd")
const BuildingFocus:=preload("res://games/duckov/scripts/level/building_interaction_focus.gd")
const SECTION := preload("res://games/duckov/scripts/level/preview_storey_section.gdshader")
# A building is one roof group. Only the walls depend on the camera and occupied room.
const WALL_TOP := 2.52
const SILL := .24
const FOOTING := .12 # Shared or neighbouring walls keep a footing for orientation.
const LINK_HEIGHT := 1.0 # Probe height for an opening between two rooms.
const SWEEP := 40.0
const REAR_EDGE_INSET := .12 # Ignore a sightline that only grazes a facade corner.
# Seven of the fifteen animated body samples: react by about half a body.
const ENTER_COVER := .45
const KEEP_COVER := .16
enum Section { FULL, RIGHT_SILL, HIDDEN, MIXED, ORIGINAL, DOOR_FADE, OUTER_WALL, OUTER_ROOF, LOW_SILL }

class Part:
	var mesh: MeshInstance3D
	var role := ""
	var bounds: AABB
	var section_bounds: AABB
	var internal := false
	var outward := Vector3.ZERO # Exterior normal of the supporting room boundary.
	var canopy := ""
	var exterior_shell := false
	var caster: Body.Surface
	var bodies: Array[RID] = []
	var visible_before := true
	var override_before: Material
	var slots: Array[Dictionary] = []
	var mode := -1

class Site:
	var root: Node3D
	var zones := {}
	var bounds: AABB
	var footprint: Rect2
	var room_volumes: Array[AABB] = []
	var household := {} # room key -> rooms reachable through doors or open passages
	var shell_edges: Rect2
	var level := 0.
	var room := ""
	var in_open_zone := false
	var open_key := ""
	var has_canopy := false
	var canopy_group := {} # Shared source roof modules connect authored canopy zones.
	var canopy_cut := {} # Only the parts changed by the outdoor cut.
	var private_screened := false
	var label := ""
	var active := false
	var exterior := false
	var private_roots: Array[Node3D] = []
	var hidden_roots: Array[Node3D] = []
	var ready := false
	var clear_time := 0.
	var parts: Array[Part] = []
	var props: Array[Dictionary] = []
	var geometry: Array[MeshInstance3D] = []
	var bodies: Array[RID] = []
	var field: Field
	var mats := {}
	var edges := Vector4.ONE * WALL_TOP # mixed-shell cut height at -X, -Z, +X, +Z

var sites: Array[Site] = []
var occupied: Node3D
var zone_label := ""
var exclusions: Array[RID] = []
var current_field: Field
var visibility_filters: Array[Callable] = []
var _actor: Node3D
var _body := Body.new()
var _shaders := {}
var _clock := 0.
var _nearby: Array[Site] = []
var _reference: Node3D
var _hidden_live: Dictionary = {}

func setup(actor: Node3D, reference: Node3D) -> void:
	_actor=actor
	_body.bind(actor)
	_reference=reference

func register(building: Node3D) -> void:
	var s:=Site.new()
	s.root=building
	if building.has_meta(&"batch_interior_zones"):
		s.zones=building.get_meta(&"batch_interior_zones")
	elif building.has_meta(&"zone_rect"):
		s.zones={"Z01":{"kind":"room","label":"便利店营业厅","floor_y":float(building.get_meta(&"entry_spawn").y)-.03,"rects":[building.get_meta(&"zone_rect")]}}
	else: return
	var size:Vector3=building.get_meta(&"preview_size",Vector3(8,5,8))
	s.bounds=building.global_transform*AABB(Vector3(-size.x*.5,0,-size.z*.5),size).grow(.6)
	for key:String in s.zones:
		var z:Dictionary=s.zones[key]
		if z.kind=="canopy":
			s.has_canopy=true
			s.canopy_group[key]=key
		for rect:Rect2 in z.rects:
			s.shell_edges=s.shell_edges.merge(rect) if s.shell_edges.has_area() else rect
			if z.kind=="room":
				s.level=z.floor_y
				s.footprint=s.footprint.merge(rect) if s.footprint.has_area() else rect
				# Keep the rooms separate: the space between two wings can be open air.
				var core:=rect.grow(-minf(REAR_EDGE_INSET,minf(rect.size.x,rect.size.y)*.2))
				s.room_volumes.append(AABB(Vector3(core.position.x,z.floor_y,core.position.y),
						Vector3(core.size.x,maxf(.01,size.y-float(z.floor_y)),core.size.y)))
	if s.footprint.has_area():s.shell_edges=s.footprint
	sites.append(s)

func _build(s: Site) -> void:
	if s.ready:return
	s.ready=true
	var shop:=s.root.has_meta(&"zone_rect")
	var inv:=s.root.global_transform.affine_inverse()
	var roof_modules:={}
	for visual:MeshInstance3D in s.root.find_children("*","MeshInstance3D",true,false):
		if visual.mesh==null or visual.has_meta(&"building_focus_decoration") or not visual.is_visible_in_tree():continue
		var owner:Node=visual
		var role:=""
		var zone_key:=""
		var fixture:Node3D
		while owner!=s.root:
			if owner.has_meta(&"cutaway_role"):role=owner.get_meta(&"cutaway_role")
			if owner.has_meta(&"cutaway_owner"):zone_key=str(owner.get_meta(&"cutaway_owner"))
			if owner.has_meta(&"batch_room_owner"):fixture=owner as Node3D
			owner=owner.get_parent()
		var path:=str(s.root.get_path_to(visual))
		var section:=path.get_slice("/",0)
		var casing:=section in ["Doors","Door"] and visual.get_parent().name==&"FittedFrame"
		var structure:=section in ["Structure","Doors"]
		if shop:
			structure=section in ["Shell","Front","East","Door","Fascia","Roof"] or visual.name==&"StoreTrim"
			if section in ["Fascia","Roof"]:role="roof"
		if structure and role!="roof" and fixture==null and visual.name!=&"StoreTrim" and not casing:
			s.geometry.append(visual)
		if not structure and role!="roof":continue
		var part:=Part.new()
		part.mesh=visual
		part.visible_before=visual.visible
		part.override_before=visual.material_override
		var box: AABB=(inv*visual.global_transform)*visual.get_aabb()
		part.bounds=box
		part.section_bounds=box
		var id:=str(visual.name)
		if role=="roof":part.role="roof"
		elif casing:part.role="casing"
		elif section in ["Doors","Door"]:part.role="door"
		elif id.get_slice("_",1).begins_with("P") or visual.get_meta(&"cutaway_partition",false):part.role="partition"
		elif role=="near_wall" or (shop and section in ["Front","East"]):part.role="wall"
		else:part.role="fixed"
		if role=="roof" and s.zones.get(zone_key,{}).get("kind","")=="canopy":
			part.canopy=zone_key
			# The exporter splits one source module e.g. M02_roof_C01/C02 at
			# zone boundaries. A nearby awning with another source stays separate.
			var module:=str(visual.get_meta(&"canopy_group",id.trim_suffix("_roof_"+zone_key)))
			if roof_modules.has(module):
				s.canopy_group[_root(s.canopy_group,zone_key)]=_root(s.canopy_group,roof_modules[module])
			else:roof_modules[module]=zone_key
		if fixture==null and not casing:part.caster=Body.Surface.new(visual)
		for body:PhysicsBody3D in visual.find_children("*","PhysicsBody3D",true,false):
			part.bodies.append(body.get_rid())
		for i in visual.mesh.get_surface_count():
			var src:=visual.get_active_material(i) as BaseMaterial3D
			if src==null:continue
			var slab:=false
			if part.role!="roof":
				var verts:PackedVector3Array=visual.mesh.surface_get_arrays(i)[Mesh.ARRAY_VERTEX]
				if not verts.is_empty() and minf(box.size.x,box.size.z)>1.05:
					var local_box:=AABB(verts[0],Vector3.ZERO)
					for v in verts:local_box=local_box.expand(v)
					var ext:Vector3=((inv*visual.global_transform)*local_box).size
					slab=ext.y<.55 and minf(ext.x,ext.z)>1.05
			part.slots.append({"i":i,"source":src,"before":visual.get_surface_override_material(i),"glass":Glass.is_clear(visual,i),"slab":slab})
		s.parts.append(part)
	_bind_wall_segments(s)
	_link_rooms(s)
	for p in s.parts:
		if p.role=="partition":
			p.internal=true
			if _freestanding(s,p.bounds.get_center()):p.role="screen"
		elif p.role in ["wall","door"]:
			# A wall/door with indoor floor on both sides belongs to the interior.
			var b:=p.section_bounds
			var point:=Vector2(b.get_center().x,b.get_center().z)
			var normal:=Vector2.RIGHT if b.size.z>b.size.x else Vector2.DOWN
			var minus:=_in_room(s,point-normal*.45)
			var plus:=_in_room(s,point+normal*.45)
			p.internal=minus and plus
			if minus!=plus and maxf(b.size.x,b.size.z)>minf(b.size.x,b.size.z)*2.:
				p.outward=Vector3(normal.x,0,normal.y)*(1. if minus else -1.)
		# A facade mesh can also contain a return inside the room. Its triangles
		# still occlude from outside; internal is a drawing rule, not a ray filter.
		p.exterior_shell=p.role=="wall" or (p.role=="roof" and p.canopy.is_empty()) or (shop and s.root.get_path_to(p.mesh).get_name(0)==&"Shell")
	var private_mounts:={}
	for p in s.parts:
		if p.role=="door" and p.internal:
			private_mounts[p.mesh.get_parent().get_parent()]=true
	for p in s.parts:
		if p.role=="casing":p.internal=private_mounts.has(p.mesh.get_parent().get_parent())
	# SHOP01 installs stock, search markers and racks beneath this parent after
	# registration. Preserve their individual states while the shop is screened.
	var interior:=s.root.get_node_or_null("Interior") as Node3D
	if interior!=null:s.private_roots.append(interior)
	var fixtures:=s.root.get_node_or_null("Fixtures")
	if fixtures!=null:
		for n in fixtures.get_children():
			if n is Node3D and not n.has_meta(&"batch_room_owner") and _in_room(s,Vector2(n.position.x,n.position.z)):
				s.private_roots.append(n)
	for n:Node3D in s.root.find_children("*","Node3D",true,false):
		# SHOP01's assembled racks and their merchandise are permanent scenery.
		if not n.visible or not n.has_meta(&"batch_room_owner"):continue
		var bounds:=AABB()
		if n is VisualInstance3D:
			bounds=(inv*n.global_transform)*n.get_aabb()
		else:
			var first:=true
			for m:MeshInstance3D in n.find_children("*","MeshInstance3D",true,false):
				if m.mesh==null:continue
				var box:AABB=(inv*m.global_transform)*m.get_aabb()
				bounds=box if first else bounds.merge(box)
				first=false
		var r:=Rect2(Vector2(bounds.position.x,bounds.position.z),Vector2(bounds.size.x,bounds.size.z))
		var key:=str(n.get_meta(&"batch_room_owner"))
		s.props.append({"node":n,"zone":key,"bounds":r,"before":n.visible})
	for b:PhysicsBody3D in s.root.find_children("*","PhysicsBody3D",true,false):s.bodies.append(b.get_rid())

func _bind_wall_segments(s:Site) -> void:
	# Frames, glass and lintels may be exported separately from the facade. Use
	# the same section decision for pieces on the same physical stretch of wall.
	for piece in s.parts:
		# Several door thresholds are separate low "fixed" meshes. Bind just
		# narrow trim resting on the floor, never the floor slab itself.
		var size:=piece.bounds.size
		var trim:=piece.role=="fixed" and size.y<=.18 and minf(size.x,size.z)<.45 and maxf(size.x,size.z)>.45 and absf(piece.bounds.position.y-s.level)<.10
		if piece.role not in ["wall","door"] and not trim:continue
		var best:=0.
		for wall in s.parts:
			if wall.role!="wall":continue
			var w:=wall.bounds
			var b:=piece.bounds
			var along:=0 if w.size.x>w.size.z else 2
			var across:=2-along
			if w.size[along]<1.05 or w.size[across]>.55 or w.size.y<1.25 or w.position.y>s.level+.45:continue
			if w.size[along]<=best or b.size[across]>.60:continue
			if absf(w.get_center()[across]-b.get_center()[across])>.32:continue
			if b.position[along]<w.position[along]-.15 or b.end[along]>w.end[along]+.15:continue
			best=w.size[along]
			piece.section_bounds=w
		if trim and best>0.:piece.role="wall"

## Rooms are one household when a probe at waist height crosses their shared
## edge without hitting structure. Door leaves count as open; a party wall does not.
func _link_rooms(s:Site) -> void:
	var keys:Array[String]=[]
	for key:String in s.zones:
		if s.zones[key].kind=="room":keys.append(key)
	var group:={}
	for key in keys:group[key]=key
	var inv:=s.root.global_transform.affine_inverse()
	var solids:Array[Array]=[]
	for p in s.parts:
		if p.role in ["door","roof"] or p.bounds.position.y>s.level+LINK_HEIGHT or p.bounds.end.y<s.level+LINK_HEIGHT:continue
		var tri:=p.mesh.mesh.generate_triangle_mesh()
		if tri!=null:solids.append([tri,(inv*p.mesh.global_transform).affine_inverse(),p.bounds.grow(.02)])
	for i in keys.size():
		for j in range(i+1,keys.size()):
			if _root(group,keys[i])!=_root(group,keys[j]) and _open_between(s,s.zones[keys[i]].rects,s.zones[keys[j]].rects,solids):
				group[_root(group,keys[i])]=_root(group,keys[j])
	for key in keys:s.household[key]=_root(group,key)

func _root(group:Dictionary, key:String) -> String:
	while group[key]!=key:key=group[key]
	return key

func _open_between(s:Site, first:Array, second:Array, solids:Array[Array]) -> bool:
	for a:Rect2 in first:
		for b:Rect2 in second:
			for axis in 2:
				var along:=1-axis
				var edge:=0.
				var sign:=1.
				if absf(a.end[axis]-b.position[axis])<.6:edge=(a.end[axis]+b.position[axis])*.5
				elif absf(b.end[axis]-a.position[axis])<.6:
					edge=(b.end[axis]+a.position[axis])*.5
					sign=-1.
				else:continue
				var lo:=maxf(a.position[along],b.position[along])+.15
				var hi:=minf(a.end[along],b.end[along])-.15
				var t:=lo
				while t<=hi:
					var start:=Vector3(0,s.level+LINK_HEIGHT,0)
					var end:=start
					start[axis*2]=edge-sign*.45
					end[axis*2]=edge+sign*.45
					start[along*2]=t
					end[along*2]=t
					var clear:=true
					for solid in solids:
						var box:AABB=solid[2]
						if box.intersects_segment(start,end)==null:continue
						var to_mesh:Transform3D=solid[1]
						if not (solid[0] as TriangleMesh).intersect_segment(to_mesh*start,to_mesh*end).is_empty():
							clear=false
							break
					if clear:return true
					t+=.2
	return false

func _material(s: Site, slot: Dictionary, mode: int) -> ShaderMaterial:
	var src:BaseMaterial3D=slot.source
	var key:=str(src.get_instance_id(),":",mode,":",int(slot.slab)+2*int(slot.glass))
	if s.mats.has(key):return s.mats[key]
	var mat:=ShaderMaterial.new()
	var variant:=2 if slot.glass else (1 if src.transparency!=BaseMaterial3D.TRANSPARENCY_DISABLED else 0)
	if not _shaders.has(variant):
		var sh:=Shader.new()
		var alpha:=["","ALPHA=base.a;","ALPHA=base.a*.19;"][variant] as String
		sh.code=SECTION.code.replace("// SOURCE_ALPHA",alpha)
		_shaders[variant]=sh
	mat.shader=_shaders[variant]
	mat.set_shader_parameter("base_map",src.albedo_texture)
	mat.set_shader_parameter("tint",src.albedo_color)
	mat.set_shader_parameter("tex_scale",Vector2(src.uv1_scale.x,src.uv1_scale.y))
	mat.set_shader_parameter("tex_offset",Vector2(src.uv1_offset.x,src.uv1_offset.y))
	mat.set_shader_parameter("vertex_tint",src.vertex_color_use_as_albedo)
	mat.set_shader_parameter("rough",src.roughness)
	mat.set_shader_parameter("metal",src.metallic)
	mat.set_shader_parameter("floor_y",s.root.to_global(Vector3.UP*s.level).y)
	mat.set_shader_parameter("cut_height",SILL if mode==Section.RIGHT_SILL else (FOOTING if mode==Section.LOW_SILL else WALL_TOP))
	mat.set_shader_parameter("mixed_shell",mode==Section.MIXED)
	mat.set_shader_parameter("ceiling_surface",slot.slab)
	mat.set_shader_parameter("world_to_site",s.root.global_transform.affine_inverse())
	mat.set_shader_parameter("footprint",Vector4(s.shell_edges.position.x,s.shell_edges.position.y,s.shell_edges.end.x,s.shell_edges.end.y))
	mat.set_shader_parameter("edge_heights",s.edges)
	s.mats[key]=mat
	return mat

func _restore_part(p:Part) -> void:
	if p.mode<0:return
	p.mesh.visible=p.visible_before
	p.mesh.material_override=p.override_before
	for slot in p.slots:p.mesh.set_surface_override_material(slot.i,slot.before)
	p.mode=-1

func _in_room(s:Site, point:Vector2) -> bool:
	for zone:Dictionary in s.zones.values():
		if zone.kind!="room":continue
		for rect:Rect2 in zone.rects:
			if rect.has_point(point):return true
	return false

func _screen_private(s:Site, enabled:bool) -> void:
	if s.private_screened==enabled:return
	s.private_screened=enabled
	for prop in s.props:
		if s.zones.get(prop.zone,{}).get("kind","")=="room":
			prop.node.visible=prop.before and not enabled
	if enabled:
		for node in s.private_roots:
			if node.visible:
				s.hidden_roots.append(node)
				node.hide()
	else:
		for node in s.hidden_roots:node.show()
		s.hidden_roots.clear()

func _fade_material(s:Site, slot:Dictionary, mode:Section) -> BaseMaterial3D:
	var src:BaseMaterial3D=slot.source
	var key:=str("fade:",src.get_instance_id(),":",mode)
	if not s.mats.has(key):
		var mat:=src.duplicate() as BaseMaterial3D
		mat.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.cull_mode=BaseMaterial3D.CULL_BACK
		var tint:=mat.albedo_color
		tint.a*=.55 if mode==Section.DOOR_FADE else (.20 if mode==Section.OUTER_ROOF else .29)
		mat.albedo_color=tint
		s.mats[key]=mat
	return s.mats[key]

func _draw_part(s:Site, p:Part, mode:Section) -> void:
	if mode==p.mode:return
	p.mesh.visible=p.visible_before and mode!=Section.HIDDEN
	if p.mesh.visible:
		if p.override_before is BaseMaterial3D and mode in [Section.DOOR_FADE,Section.OUTER_WALL,Section.OUTER_ROOF]:
			p.mesh.material_override=_fade_material(s,{"source":p.override_before},mode)
		else:p.mesh.material_override=p.override_before
		for slot in p.slots:
			var mat:Material=slot.before
			if mode in [Section.DOOR_FADE,Section.OUTER_WALL,Section.OUTER_ROOF]:
				mat=_fade_material(s,slot,mode)
			elif mode!=Section.ORIGINAL:
				mat=_material(s,slot,mode)
			p.mesh.set_surface_override_material(slot.i,mat)
	p.mode=mode

func _restore(s:Site) -> void:
	s.exterior=false
	_screen_private(s,false)
	for p in s.parts:_restore_part(p)
	for prop in s.props:prop.node.visible=prop.before
	s.active=false
	s.clear_time=0.

# Under a canopy lift the connected roof. Behind it, preserve its translucent silhouette.
func _outdoor_cover(s:Site, cam:Camera3D, behind:bool) -> Dictionary:
	var groups:={}
	var blockers:={}
	var masks:={}
	if not s.open_key.is_empty():
		groups[_root(s.canopy_group,s.open_key)]=true
	for p in s.parts:
		if p.canopy.is_empty() or p.caster==null:continue
		var group:=_root(s.canopy_group,p.canopy)
		if groups.has(group):continue
		masks[group]=int(masks.get(group,0))|p.caster.blocked_mask(_body.points,cam)
	for group:String in masks:
		if Body.fraction(masks[group],_body.points.size())>=ENTER_COVER and (not s.open_key.is_empty() or behind):groups[group]=true
	if groups.is_empty():return {}
	for p in s.parts:
		if not p.canopy.is_empty():
			if groups.has(_root(s.canopy_group,p.canopy)):
				var overhead:=not s.open_key.is_empty() and _root(s.canopy_group,p.canopy)==_root(s.canopy_group,s.open_key)
				blockers[p]=Section.HIDDEN if overhead else Section.OUTER_ROOF
			continue
		if p.caster==null or p.bounds.end.y<s.level+.6:continue
		if p.role=="roof" and not behind:continue
		var hit:=p.caster.blocked_mask(_body.points,cam)
		if hit:
			blockers[p]=_outer_mode(p) if behind else Section.DOOR_FADE
	return blockers

func _outer_mode(p:Part) -> Section:
	if p.role in ["door","screen"]:return Section.DOOR_FADE
	return Section.OUTER_ROOF if p.role=="roof" else Section.OUTER_WALL

func _set_canopy_cut(s:Site, cuts:Dictionary) -> void:
	for p:Part in s.canopy_cut:
		if not cuts.has(p):_restore_part(p)
	for p:Part in cuts:_draw_part(s,p,cuts[p])
	s.canopy_cut=cuts

func _membership(s:Site, at:Vector3, snap:bool) -> void:
	var old:=s.room
	s.room=""
	s.label=""
	s.in_open_zone=false
	s.open_key=""
	var xy:=Vector2(at.x,at.z)
	for key:String in s.zones:
		var z:Dictionary=s.zones[key]
		if absf(at.y-float(z.floor_y))>1.9:continue
		for rect:Rect2 in z.rects:
			if rect.has_point(xy):
				if z.kind=="room":
					s.room=key
				else:
					s.in_open_zone=true
					if z.kind=="canopy":s.open_key=key
				s.label=z.label
				break
		if not s.room.is_empty():break
	if s.room.is_empty() and not s.in_open_zone and old!="" and not snap and absf(at.y-s.level)<1.9:
		for rect:Rect2 in s.zones[old].rects:
			if rect.grow(.09).has_point(xy):
				s.room=old
				s.label=s.zones[old].label
				break

# An overhang, sign or open door can hide the body from the camera even on
# the approach. The camera ray must also pass through an enclosed room.
func _behind_room(s:Site, local_feet:Vector3, middle:Vector3, eye:Vector3) -> bool:
	if _in_room(s,Vector2(local_feet.x,local_feet.z)):return false
	var start:=s.root.to_local(middle)
	var end:=s.root.to_local(eye)
	for volume in s.room_volumes:
		if volume.intersects_segment(start,end)!=null:return true
	return false

# An authored room describes walkable floor, not the silhouette of its outer
# walls. At a corner the centre ray can miss every room while the real facade
# covers the entire character. Union hits across the original modules.
func _body_covered(s:Site, cam:Camera3D, threshold:float, shell_only:bool) -> bool:
	var mask:=0
	for p in s.parts:
		if p.caster==null or (shell_only and not p.exterior_shell):continue
		mask|=p.caster.blocked_mask(_body.points,cam)
		if Body.fraction(mask,_body.points.size())>=threshold:return true
	return false

func _on_far_side(s:Site, feet:Vector3, cam:Camera3D, zone_kind:="room") -> bool:
	var at:=Vector2(feet.x,feet.z)
	var axis:Vector3=s.root.global_basis.inverse()*cam.get_camera_transform().basis.z
	var nearest:=INF
	var side:=0.
	for z:Dictionary in s.zones.values():
		if z.kind!=zone_kind:continue
		for r:Rect2 in z.rects:
			var offset:=at-at.clamp(r.position,r.end)
			var distance:=offset.length_squared()
			if distance<nearest:
				nearest=distance
				side=offset.dot(Vector2(axis.x,axis.z))
	return side<0.

# An orthographic ray bundle rises from the room floor towards the camera.
# Expand the wall bounds by the footprint of the bundle: one segment test
# then decides the WHOLE wall module, with no camera-space hole in the mesh.
func _in_front_of(box:AABB, focus:Rect2, floor_y:float, axis:Vector3) -> bool:
	var reach:=(WALL_TOP-.10)/maxf(axis.y,.001)
	var half:=focus.size*.5
	var base:=Vector3(focus.get_center().x,floor_y+.10,focus.get_center().y)
	var spread:=Vector3(half.x,0,half.y)
	return AABB(box.position-spread,box.size+2.*spread).intersects_segment(base,base+axis*reach)!=null

# Of the two near faces in the isometric view, only the one on screen-right
# keeps a sill. Classify the supporting wall, not a swinging leaf or a jamb.
# Plan-view sweep of a room rect toward the camera, without a height limit:
# a wall anywhere between the room and the bottom of the screen is in front.
func _swept(plan:Rect2, focus:Rect2, way:Vector2) -> bool:
	var grown:=plan.grow_individual(focus.size.x*.5,focus.size.y*.5,focus.size.x*.5,focus.size.y*.5)
	var c:=focus.get_center()
	var box:=AABB(Vector3(grown.position.x,-1,grown.position.y),Vector3(grown.size.x,2,grown.size.y))
	return box.intersects_segment(Vector3(c.x,0,c.y),Vector3(c.x+way.x*SWEEP,0,c.y+way.y*SWEEP))!=null

# The wall runs along an edge of these rects, not merely past a corner.
func _touches(plan:Rect2, rects:Array) -> bool:
	var length:=maxf(plan.size.x,plan.size.y)
	for r:Rect2 in rects:
		var shared:=r.grow(.3).intersection(plan)
		if shared.size.x>=0. and shared.size.y>=0. and r.grow(.3).intersects(plan,true) and maxf(shared.size.x,shared.size.y)>=minf(.6,length*.8):return true
	return false

func _freestanding(s:Site, center:Vector3) -> bool:
	for zone:Dictionary in s.zones.values():
		if zone.kind!="room":continue
		for r:Rect2 in zone.rects:
			if r.grow(-.2).has_point(Vector2(center.x,center.z)):return true
	return false

func _inset(r:Rect2) -> Rect2:
	# Keep the rear wall and both faces of the rear party wall intact.
	return r.grow(-minf(.25,minf(r.size.x,r.size.y)*.12))

func _right_sill(normal:Vector3, axis:Vector3, screen_right:Vector3) -> bool:
	if normal.dot(axis)<0.:normal=-normal
	return normal.dot(screen_right)>0.

func _apply(s:Site, feet:Vector3, cam:Camera3D, f:Field) -> void:
	if s.exterior:
		var door_points:=PackedVector3Array()
		var target:=BuildingFocus.selected(_actor)
		if target!=null and s.root.is_ancestor_of(target) and target.has_method(&"building_focus_anchor"):
			var point:Vector3=target.call(&"building_focus_anchor")
			for h in [.22,1.,1.85]:door_points.append(point+Vector3.UP*h)
		for p in s.parts:
			var mode:=Section.ORIGINAL
			if p.internal:mode=Section.HIDDEN
			elif p.caster!=null:
				var blocks:=p.caster.blocked_mask(_body.points,cam)!=0
				var hides_door:=p.role!="door" and not door_points.is_empty() and p.caster.blocked_mask(door_points,cam)!=0
				if blocks or hides_door:mode=_outer_mode(p)
			_draw_part(s,p,mode)
		for prop in s.props:
			prop.node.visible=prop.before and s.zones.get(prop.zone,{}).get("kind","")!="room"
		return
	var inv:=s.root.global_transform.affine_inverse()
	var local:=inv*feet
	var pos:=Vector2(local.x,local.z)
	var axis:Vector3=(inv.basis*cam.get_camera_transform().basis.z).normalized()
	var right:Vector3=(inv.basis*cam.get_camera_transform().basis.x).normalized()
	var focus:Array[Rect2]=[]
	var body_focus:=Rect2(pos-Vector2.ONE*.42,Vector2.ONE*.84)
	var way:=Vector2(axis.x,axis.z).normalized()
	# Other rooms of the same household that lie between this room and the
	# camera: [inset rect, room rects]. Their camera-side walls drop as well.
	var reveal:Array[Array]=[]
	if s.room!="":
		for r:Rect2 in s.zones[s.room].rects:focus.append(_inset(r))
		var home:=str(s.household.get(s.room,s.room))
		for key:String in s.zones:
			if key==s.room or s.zones[key].kind!="room" or str(s.household.get(key,key))!=home:continue
			var rects:Array=s.zones[key].rects
			for r:Rect2 in rects:
				for zone_rect in focus:
					if _swept(r,zone_rect,way):
						reveal.append([_inset(r),[r]])
						break
	else:
		focus.append(body_focus)
	var edges:=Vector4.ONE*WALL_TOP
	if s.shell_edges.has_area():
		var mn:=s.shell_edges.position
		var mx:=s.shell_edges.end
		var x_cut:=SILL if _right_sill(Vector3.RIGHT,axis,right) else 0.
		var z_cut:=SILL if _right_sill(Vector3.BACK,axis,right) else 0.
		if axis.x<-.10 or pos.x<mn.x:edges.x=x_cut
		if axis.z<-.10 or pos.y<mn.y:edges.y=z_cut
		if axis.x>.10 or pos.x>mx.x:edges.z=x_cut
		if axis.z>.10 or pos.y>mx.y:edges.w=z_cut
	if s.edges!=edges:
		s.edges=edges
		for mat in s.mats.values():
			if mat is ShaderMaterial:mat.set_shader_parameter("edge_heights",edges)
	for p in s.parts:
		var mode:=Section.FULL
		var mixed:=p.role=="fixed" and p.bounds.size.y>.5 and minf(p.bounds.size.x,p.bounds.size.z)>1.05
		if p.role=="roof":
			mode=Section.HIDDEN
		elif p.role=="casing":
			mode=Section.ORIGINAL
		elif p.role in ["door","screen"]:
			# The player must be able to read the whole obstacle and walk around
			# its edge, even when it stands between the camera and the player.
			mode=Section.DOOR_FADE if p.caster!=null and p.caster.blocked_mask(_body.points,cam)!=0 else Section.ORIGINAL
		elif p.role in ["wall","partition"]:
			# The outer skin facing away from the camera cannot be a foreground
			# wall. Its trim can protrude into a swept floor rectangle.
			if s.room!="" and p.outward.dot(axis)<-.05:
				_draw_part(s,p,Section.FULL)
				continue
			var b:=p.section_bounds
			var plan:=Rect2(Vector2(b.position.x,b.position.z),Vector2(b.size.x,b.size.z))
			var cut:=false
			for rect in focus:
				cut=_in_front_of(b,rect,s.level,axis)
				if not cut and s.room!="":
					cut=_swept(plan,rect,way) and _touches(plan,s.zones[s.room].rects)
				if cut:break
			if not cut:
				for seen in reveal:
					if _swept(plan,seen[0],way) and _touches(plan,seen[1]):
						cut=true
						break
			if cut:
				var normal:=Vector3.RIGHT if b.size.z>b.size.x else Vector3.BACK
				if _right_sill(normal,axis,right):mode=Section.RIGHT_SILL
				elif s.room!="" and not p.internal and p.role=="wall" and _touches(plan,s.zones[s.room].rects):
					mode=Section.HIDDEN # The occupied room's own street wall opens fully.
				else:
					mode=Section.LOW_SILL # Shared and neighbouring walls keep a footing.
		elif mixed:
			mode=Section.MIXED # Keep the actual floor in a combined shell.
		_draw_part(s,p,mode)
	for prop in s.props:
		# Known static furnishings in the occupied room don't blink on rotation.
		# Beyond it, cutting a wall/roof never grants sight through a closed wall.
		prop.node.visible=prop.before and ((s.room!="" and prop.zone==s.room) or (f!=null and f.sees_bounds(prop.bounds)))

func _restore_live() -> void:
	for n in _hidden_live:
		if is_instance_valid(n):n.visible=true
	_hidden_live.clear()

## Every nearby facade tests its own walls, regardless of which roof the camera cut.
func _can_observe(target:Vector3, feet:Vector3, facing:Vector2) -> bool:
	var delta:=Vector2(target.x-feet.x,target.z-feet.z)
	if not Field.in_cone(delta,facing):return false
	for s in _nearby:
		var at:=s.root.to_local(target)
		# Exterior fade is for locating oneself, never for seeing through the
		# house. Open doors and clear glass still work on an unobstructed approach.
		if s.private_screened and at.y>=s.level-.5 and at.y<=s.root.get_meta(&"preview_size",Vector3(8,5,8)).y+s.level and _in_room(s,Vector2(at.x,at.z)):
			return false
		if not s.field.sees(Vector2(at.x,at.z)):return false
	return true

func _gate_live(feet:Vector3, facing:Vector2) -> void:
	var tree:=_actor.get_tree()
	var live:Array=[]
	for group in [&"net_player",&"ai_soldier",&"loot_containers",&"preview_sight_live"]:
		live.append_array(tree.get_nodes_in_group(group))
	if _reference!=null:live.append(_reference)
	var hidden_now:={}
	for item in live:
		var n:=item as Node3D
		if n==null or n==_actor:continue
		var observed := _can_observe(n.global_position,feet,facing)
		for filter in visibility_filters:
			if observed and filter.is_valid() and not bool(filter.call(n)):
				observed = false
				break
		if not observed and (n.visible or _hidden_live.has(n)):
			hidden_now[n]=true
			n.visible=false
	for n in _hidden_live:
		if is_instance_valid(n) and not hidden_now.has(n):n.visible=true
	_hidden_live=hidden_now

func update(feet:Vector3, camera:Camera3D, playing:bool, dt:float, snap:=false) -> void:
	if not playing:
		for s in sites:
			if s.active:_restore(s)
			if not s.canopy_cut.is_empty():_set_canopy_cut(s,{})
			_screen_private(s,false)
			s.room=""
			s.label=""
		exclusions.clear()
		occupied=null
		zone_label=""
		current_field=null
		_nearby.clear()
		_restore_live()
		_clock=0.
		return
	_clock+=dt
	if not snap and _clock<1./30.:return
	var elapsed:=_clock
	_clock=0.
	_body.sample(feet)
	var middle:=feet+Vector3.UP*.90
	var from:=middle+camera.get_camera_transform().basis.z*camera.far
	var opened:Array[Site]=[]
	var primary:Site
	occupied=null
	zone_label=""
	for s in sites:
		var local_feet:=s.root.to_local(feet)
		_membership(s,local_feet,snap)
		if not s.label.is_empty():zone_label=s.label
		var covered:=s.room!=""
		var behind:=false
		var keep_cover:=false
		var canopy:={}
		if covered:
			occupied=s.root
			primary=s
			_build(s)
		elif not s.open_key.is_empty() or s.bounds.grow(1.6).intersects_segment(from,middle)!=null:
			var enclosed:=not s.room_volumes.is_empty()
			behind=enclosed and _behind_room(s,local_feet,middle,from)
			var rear_canopy:=s.has_canopy and not s.in_open_zone and _on_far_side(s,local_feet,camera,"canopy")
			if s.has_canopy:
				_build(s)
				canopy=_outdoor_cover(s,camera,behind or rear_canopy)
			if canopy.is_empty():
				_build(s)
				var continuing:=not snap and s.active and (not enclosed or s.exterior)
				var threshold:=KEEP_COVER if continuing else ENTER_COVER
				if behind or rear_canopy or (not enclosed and not s.has_canopy):
					keep_cover=continuing
					covered=_body_covered(s,camera,threshold,false)
					if rear_canopy and covered:behind=true
				elif enclosed and _on_far_side(s,local_feet,camera):
					# Doors, porch posts and fixtures alone cannot open a closed
					# building from the street. Real foreground walls/roof can.
					covered=_body_covered(s,camera,threshold,true)
					behind=covered
		s.clear_time=0. if covered else s.clear_time+elapsed
		if covered or (keep_cover and s.clear_time<.18):
			if not s.canopy_cut.is_empty():_set_canopy_cut(s,{})
			s.active=true
			s.exterior=behind
			_screen_private(s,behind)
			opened.append(s)
		else:
			if s.active:_restore(s)
			if not canopy.is_empty() or not s.canopy_cut.is_empty():_set_canopy_cut(s,canopy)
			# A rear view through an open workshop bay must not reveal stock in
			# its adjacent enclosed room, even when the ray only crosses the canopy.
			_screen_private(s,not canopy.is_empty() and (behind or s.open_key.is_empty()))
	if primary==null and not opened.is_empty():
		primary=opened[0]
		for s in opened:
			if s.root.global_position.distance_squared_to(feet)<primary.root.global_position.distance_squared_to(feet):primary=s
	current_field=null
	exclusions.clear()
	var yaw:=float(_actor.call("get_facing_yaw"))
	var way:=Vector3(sin(yaw),0,cos(yaw))
	_nearby.clear()
	for s in sites:
		if not s.bounds.grow(Field.REACH).has_point(feet) and s!=primary:continue
		_build(s)
		if s.field==null:
			s.field=Field.new()
			s.field.setup(s.root,s.geometry,s.level,true)
		s.field.sample(s.root.to_local(feet),s.root.global_basis.inverse()*way,elapsed,snap)
		_nearby.append(s)
	if primary!=null:current_field=primary.field
	for s in opened:
		_apply(s,feet,camera,s.field if s==primary else null)
		exclusions.append_array(s.bodies)
	for s in sites:
		for p:Part in s.canopy_cut:exclusions.append_array(p.bodies)
	_gate_live(feet,Vector2(way.x,way.z))
