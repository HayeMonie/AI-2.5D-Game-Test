extends RefCounted
## One local E selection. Only its authored geometry gets a depth-tested second pass.
const PASS:=preload("res://games/duckov/scripts/level/building_interaction_focus.gdshader")
const SELECTED:=&"building_selected_interaction"
var current:Node3D
var _actor:Node3D
var _saved:Dictionary={}
var _frames:Array[MeshInstance3D]=[]
var _keys:Array[Label3D]=[]
var _trim:StandardMaterial3D

static func selected(actor:Node3D)->Node3D:
	if actor!=null and actor.has_meta(SELECTED):
		return (actor.get_meta(SELECTED) as WeakRef).get_ref() as Node3D
	return null

func clear()->void:
	if is_instance_valid(current) and current.has_method(&"set_building_focus"):
		current.call(&"set_building_focus",false)
	for frame in _frames:
		if is_instance_valid(frame):
			frame.hide();frame.queue_free()
	_frames.clear()
	for key in _keys:
		if is_instance_valid(key):
			key.hide();key.queue_free()
	_keys.clear()
	for mesh in _saved:
		if is_instance_valid(mesh) and mesh.material_overlay==_saved[mesh][1]:mesh.material_overlay=_saved[mesh][0]
	_saved.clear()
	if is_instance_valid(_actor):_actor.remove_meta(SELECTED)
	_actor=null;current=null

func show_target(actor:Node3D,target:Node3D)->void:
	if target!=null and target.is_in_group(&"search_states"):
		var crate:=target.get_parent() as Node3D
		if crate!=null and crate.is_in_group(&"loot_containers") and crate.has_meta(&"forkland_site_id"):
			var q:=PhysicsRayQueryParameters3D.create(actor.global_position+Vector3.UP*.94,crate.global_position+Vector3.UP*.24,1)
			if actor is CollisionObject3D:q.exclude=[actor.get_rid()]
			q.hit_from_inside=true
			var h:=actor.get_world_3d().direct_space_state.intersect_ray(q)
			target=crate if h.is_empty() or crate.is_ancestor_of(h.collider) else null
	if target!=null and (not target.is_visible_in_tree() or not target.has_method(&"building_focus_roots")):target=null
	if target!=null and target.has_method(&"prompt_is_status") and target.call(&"prompt_is_status"):target=null
	if current==target and _saved.is_empty()==(target==null):return
	clear()
	if target==null:return
	var materials:Dictionary={}
	for branch:Node3D in target.call(&"building_focus_roots"):
		if branch==null or not branch.is_visible_in_tree():continue
		var bounds:=AABB();var seen:=false
		var inv:=branch.global_transform.affine_inverse()
		var stack:Array[Node]=[branch]
		while not stack.is_empty():
			var node:Node=stack.pop_back()
			if node==target or node.has_meta(&"building_focus_decoration"):continue
			if node is Node3D and not node.is_visible_in_tree():continue
			if node is MeshInstance3D and node.mesh!=null and not _saved.has(node):
				var mesh:MeshInstance3D=node
				var box:AABB=inv*mesh.global_transform*mesh.get_aabb()
				bounds=bounds.merge(box) if seen else box;seen=true
				if not materials.has(mesh.mesh):
					var local_bounds:=mesh.get_aabb()
					var mat:=ShaderMaterial.new();mat.shader=PASS;mat.render_priority=2
					mat.set_shader_parameter("lo",local_bounds.position);mat.set_shader_parameter("hi",local_bounds.end)
					materials[mesh.mesh]=mat
				_saved[mesh]=[mesh.material_overlay,materials[mesh.mesh]]
				mesh.material_overlay=materials[mesh.mesh]
			for child in node.get_children():stack.append(child)
		if seen and target.has_method(&"building_focus_anchor"):
			_frame_leaf(branch,bounds)
			if _keys.is_empty() and target.has_method(&"building_focus_key"):
				_mount_key(branch,_panel_face(branch,bounds),str(target.call(&"building_focus_key")))
	if not _saved.is_empty():
		current=target;_actor=actor;actor.set_meta(SELECTED,weakref(target))
		if target.has_method(&"set_building_focus"):target.call(&"set_building_focus",true)

func _panel_face(branch:Node3D,fallback:AABB)->AABB:
	# Mount the lettering to the slab surface, not the furthest tip of a lever
	# or panic bar. Panel format differs between swings, sliders and native rigs.
	for path in ["Leaf","Glass","DoorFace"]:
		var panel:=branch.get_node_or_null(NodePath(path)) as MeshInstance3D
		if panel!=null and panel.mesh!=null:return panel.transform*panel.get_aabb()
	return fallback

func _mount_key(leaf:Node3D,b:AABB,key_name:String)->void:
	# Authored hinge axes vary. Put one readable mark on the first actual panel
	# and a reversed copy on its back; both follow the panel and respect wall depth.
	var across:=0 if b.size.x>b.size.z else 2
	var depth:=2-across
	if b.size[across]<.12:return
	for side:float in [1.,-1.]:
		var badge:=Label3D.new()
		badge.name="ActiveDoorKey" if side>0. else "ActiveDoorKeyReverse"
		badge.set_meta(&"building_focus_decoration",true)
		badge.text="〔%s〕"%key_name
		badge.double_sided=false;badge.no_depth_test=false
		badge.font_size=60;badge.pixel_size=.0055
		badge.modulate=Color("#fff4ba");badge.outline_modulate=Color("#182b32");badge.outline_size=13
		var at:=b.get_center()
		at.y=b.position.y+b.size.y*.744
		at[depth]+=side*(b.size[depth]*.5+.022)
		badge.position=at
		badge.rotation.y=(PI*.5 if depth==0 else 0.)+(PI if side<0. else 0.)
		leaf.add_child(badge);_keys.append(badge)

func _frame_leaf(leaf:Node3D,b:AABB)->void:
	# Trim follows the hinge, slide or roll-up curtain, including while it moves.
	var across:=0 if b.size.x>b.size.z else 2
	var depth:=2-across
	if b.size.y<.18 or b.size[across]<.12:return
	if _trim==null:
		_trim=StandardMaterial3D.new();_trim.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
		_trim.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
		_trim.albedo_color=Color(.99,.73,.38,.94);_trim.render_priority=2
	var lines:=SurfaceTool.new();lines.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cube:=BoxMesh.new();var mid:=b.get_center()
	var t:=minf(.031,b.size[across]*.045)
	for side:float in [-1.,1.]:
		var pos:=mid;var extent:=Vector3.ONE*t
		pos[across]+=side*b.size[across]*.5
		extent[depth]=minf(b.size[depth]+.028,.24);extent.y=b.size.y+t
		lines.append_from(cube,0,Transform3D(Basis.from_scale(extent),pos))
		pos=mid;pos.y+=side*b.size.y*.5
		extent[across]=b.size[across];extent.y=t
		lines.append_from(cube,0,Transform3D(Basis.from_scale(extent),pos))
	var frame:=MeshInstance3D.new();frame.mesh=lines.commit();frame.material_override=_trim
	frame.set_meta(&"building_focus_decoration",true);frame.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	leaf.add_child(frame);_frames.append(frame)
