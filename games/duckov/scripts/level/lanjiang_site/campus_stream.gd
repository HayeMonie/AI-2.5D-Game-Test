extends Node3D
## Hysteresis uses distance to the footprint, not its centre. World state is not erased by visibility.
const Plan:=preload("res://games/duckov/data/visuals/uni01_campus/site_plan.json")
const Access:=preload("res://games/duckov/data/visuals/uni01_campus/campus_access.json")
const Grounds:=preload("res://games/duckov/scripts/level/lanjiang_site/campus_grounds.gd")
const LIBRARY:="res://games/duckov/data/visuals/uni01_library/QijuanLibrary.tscn"
const PROTO_DIR:="res://games/duckov/data/visuals/uni01_campus/prototypes/"
const APPROACH:=115.0
const RELEASE:=155.0
var subject:Node3D
var eye:Camera3D
var render_cover_obstructs:=false
var slots:Dictionary={}
var live:Dictionary={}
var paths:Dictionary={}
var cache:Dictionary={}
var snapshots:Dictionary={}
var failed:Dictionary={}
var pending:Dictionary={}
var near_ids:Array[String]=[]
var exclusions:Array[RID]=[]
var zone:=""
## One local player, one storey for the entire campus, including adjacent sites.
## Being outside has no building owner and uses the ground-floor section.
var play_storey:=1
var play_building:=""
var scan_clock:=0.
var max_attach_ms:=0.
var attach_history:Dictionary={}
var staging:Dictionary={}
var build_profile:Dictionary={}
const WORK_US:=3500
signal instance_support_changed(id:String,is_ready:bool)
signal instance_visibility_changed(id:String,shown:bool)
var baseline_ready:=false
var _travel_site:=""

# Keep the destination loaded while the actor is still at the departure point.
func prepare_travel(site_id:String)->void:
	_travel_site=site_id
	scan_clock=0.

func _loading_gap(id:String,point:Vector2)->float:
	return -1.0 if id==_travel_site else _gap(slots[id],point)

func bind(who:Node3D,camera:Camera3D)->void:
	subject=who;eye=camera
	for s:Dictionary in Plan.data.sites:
		var id:=str(s.id);slots[id]=s
		var url:=LIBRARY if id=="UNI01-01-A" else PROTO_DIR+str(s.proto)+".tscn"
		# No unapproved prototype may silently fan out over all repeated instances.
		if not Access.data.instances.has(id):continue
		var record:Dictionary=Access.data.instances[id]
		if str(record.get("state","")) not in ["existing","pilot","released"] or record.get("floors",[]).is_empty():
			failed[id]="invalid campus access record";push_error("Campus access: "+id);continue
		if not ResourceLoader.exists(url,"PackedScene"):
			failed[id]="missing instance scene";push_error("Campus scene missing: "+id);continue
		paths[id]=url
	# Prepare the existing six-storey baseline behind the entry curtain. Its large ready()
	# touches both Vulkan and Jolt; paying this here avoids pausing a player walking up the avenue.
	var err:=ResourceLoader.load_threaded_request(LIBRARY,"PackedScene",false)
	if err==OK:pending[LIBRARY]=true
	else:failed["UNI01-01-A"]=error_string(err)
	_scan()
func status(id:String)->String:
	if failed.has(id):return "资源加载失败"
	if id=="UNI01-01-A":return "六层开放"
	if paths.has(id):
		if str(Access.data.instances[id].state)=="released":return "开放"
		return "工程试走"
	if str(slots[id].proto)=="08":return "研究塔建设中"
	return "规划楼址"
func _gap(s:Dictionary,p:Vector2)->float:
	var dim:=Grounds.v2(s.dimensions);var c:=Grounds.v2(s.center)
	return (p-p.clamp(c-dim*.5,c+dim*.5)).length()
func _scan()->void:
	if not is_instance_valid(subject):return
	var p:=Grounds.map_point(subject.global_position)
	near_ids.clear()
	var next_url:=""
	var next_id:=""
	var closest:=INF
	for id:String in paths:
		var gap:=_loading_gap(id,p)
		if gap<APPROACH:near_ids.append(id)
		var n:=live.get(id) as Node3D
		if n:
			if gap<APPROACH and not n.visible:
				n.show()
				instance_visibility_changed.emit(id,true)
			elif gap>RELEASE:
				# The six-storey baseline stays resident. Use its real, filtered
				# facade at a distance as well; an unsliced proxy reintroduces its roof.
				if id=="UNI01-01-A":continue
				if n.visible and n.has_method(&"update_exterior_review"):n.call(&"update_exterior_review",subject,eye,false)
				if n.visible and n.has_method(&"campus_view"):n.call(&"campus_view",subject,eye)
				if n.visible:
					n.hide()
					instance_visibility_changed.emit(id,false)
				if n.has_method(&"campus_can_unload") and n.has_method(&"campus_save") and n.has_method(&"campus_restore") and n.call(&"campus_can_unload"):
					snapshots[id]=n.call(&"campus_save")
					instance_support_changed.emit(id,false)
					live.erase(id);remove_child(n);n.queue_free()
		elif gap<APPROACH and not failed.has(id):
			var url:=str(paths[id])
			if gap<closest and not cache.has(url) and not pending.has(url):
				closest=gap;next_url=url;next_id=id
	# These scenes use the same scripts and native mesh catalogue. Finish compiling the
	# library before another background request can observe its partially loaded GDScript.
	if baseline_ready and pending.is_empty() and not next_url.is_empty():
		var err:=ResourceLoader.load_threaded_request(next_url,"PackedScene",false)
		if err==OK:pending[next_url]=true
		else:failed[next_id]=error_string(err);push_error("Campus scene request: "+next_id+" "+error_string(err))
func step(dt:float)->void:
	if not is_instance_valid(subject):return
	scan_clock-=dt
	if scan_clock<=0.:
		scan_clock=.26;_scan()
	for url:String in pending.keys():
		var result:=ResourceLoader.load_threaded_get_status(url)
		if result==ResourceLoader.THREAD_LOAD_LOADED:
			cache[url]=ResourceLoader.load_threaded_get(url);pending.erase(url)
		elif result==ResourceLoader.THREAD_LOAD_FAILED or result==ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			pending.erase(url)
			for id:String in paths:
				if paths[id]==url:failed[id]="cannot load";push_error("Campus scene: "+id+" failed "+url)
	if not baseline_ready and not failed.has("UNI01-01-A") and cache.has(LIBRARY):
		_attach("UNI01-01-A")
		baseline_ready=live.has("UNI01-01-A")
		if baseline_ready:_scan()
	for id:String in near_ids:
		if not live.has(id) and not staging.has(id) and cache.has(paths[id]) and not failed.has(id):
			_attach(id);break
	_step_staged()
	refresh_play_view()

func refresh_play_view()->void:
	if not is_instance_valid(subject) or not is_instance_valid(eye):return
	var previous:=play_building
	var nearest:=INF
	zone="";exclusions.clear();render_cover_obstructs=false;play_storey=1;play_building=""
	# First locate the actor using each building's movement/occupancy logic.
	# In particular, neither the F6 destination nor camera height is a floor.
	for id:String in live:
		var n:Node3D=live[id]
		if not n.visible:continue
		if n.has_method(&"update_exterior_review"):n.call(&"update_exterior_review",subject,eye,true)
		else:n.call(&"campus_view",subject,eye)
		var current:=int(n.call(&"campus_current_storey"))
		if current<1:continue
		var distance:=n.global_position.distance_squared_to(subject.global_position)
		if distance>=nearest and id!=previous:continue
		if play_building!="" and play_building==previous:continue
		nearest=distance;play_building=id;play_storey=current
	# Apply to every visible instance, including those retained between the
	# approach and unload radii. Gather camera exclusions AFTER hiding geometry.
	for id:String in live:
		var n:Node3D=live[id]
		if not n.visible:continue
		var own:=id==play_building
		n.call(&"campus_set_play_storey",play_storey,own)
		if n.has_method(&"library_sight_exclusions"):
			exclusions.append_array(n.call(&"library_sight_exclusions",subject,eye))
			if own:zone=str(n.call(&"review_room_label",subject))
		else:
			exclusions.append_array(n.call(&"campus_sight_exclusions",subject,eye))
			if n.has_method(&"campus_render_obstructed") and n.call(&"campus_render_obstructed"):render_cover_obstructs=true
			if own:zone=str(n.call(&"campus_label",subject))
func _attach(id:String)->void:
	var t:=Time.get_ticks_usec()
	var scene:=cache[paths[id]] as PackedScene
	if scene==null:failed[id]="not a PackedScene";return
	var n:=scene.instantiate() as Node3D
	if n==null:failed[id]="not Node3D";return
	if id!="UNI01-01-A" and not _floor_scope_matches(n,Access.data.instances[id].floors):
		failed[id]="scene floor set does not match its approved instance entry"
		push_error("Campus access mismatch: "+id);n.free();return
	var s:Dictionary=slots[id]
	n.name=id;n.set_meta(&"campus_instance_id",id)
	n.position=Grounds.world(s.center);n.rotation.y=deg_to_rad(float(s.yaw))
	if n.has_method(&"campus_build_slice"):
		n.set_meta(&"campus_stream_build",true);n.hide()
		add_child(n)
		if n.has_meta(&"campus_build_error"):
			failed[id]=str(n.get_meta(&"campus_build_error"));remove_child(n);n.queue_free();return
		var us:=Time.get_ticks_usec()-t
		staging[id]={"node":n,"start":t,"cpu_us":us,"peak_us":us,"slices":0}
		return
	add_child(n)
	if id=="UNI01-01-A" and not n.call(&"campus_baseline_complete"):
		failed[id]="图书馆六层场景未完整装配";push_error(str(failed[id]))
		remove_child(n);n.queue_free();return
	_publish(id,n)
	var elapsed:=(Time.get_ticks_usec()-t)/1000.
	max_attach_ms=maxf(max_attach_ms,elapsed)
	attach_history[id]=elapsed

func _step_staged()->void:
	if staging.is_empty():return
	# Nearest first. An interrupted approach must not publish a partly built
	# door or inventory, nor save an incomplete snapshot over a previous visit.
	var choice:=""
	var closest:=INF
	var pos:=Grounds.map_point(subject.global_position)
	for id:String in staging.keys():
		var range_m:=_loading_gap(id,pos)
		if range_m>RELEASE:
			var partial:Node3D=staging[id].node
			staging.erase(id);remove_child(partial);partial.queue_free();continue
		if range_m<closest:choice=id;closest=range_m
	if choice.is_empty():return
	var row:Dictionary=staging[choice];var n:Node3D=row.node
	var start:=Time.get_ticks_usec()
	var complete:=bool(n.call(&"campus_build_slice",WORK_US))
	if complete:
		n.show();_publish(choice,n)
	var time:=Time.get_ticks_usec()-start
	row.slices+=1;row.cpu_us+=time;row.peak_us=maxi(int(row.peak_us),time)
	if complete:
		var peak:=float(row.peak_us)/1000.
		max_attach_ms=maxf(max_attach_ms,peak);attach_history[choice]=peak
		build_profile[choice]={"slices":row.slices,"cpu_ms":float(row.cpu_us)/1000.,"peak_ms":peak,"elapsed_ms":(Time.get_ticks_usec()-int(row.start))/1000.,"largest_step":n.get("campus_costliest_step"),"largest_step_ms":float(n.get("campus_costliest_us"))/1000.}
		staging.erase(choice)

func _publish(id:String,n:Node3D)->void:
	if n.has_method(&"campus_bind"):n.call(&"campus_bind",subject,eye)
	if snapshots.has(id) and n.has_method(&"campus_restore"):n.call(&"campus_restore",snapshots[id])
	n.call(&"campus_set_play_storey",play_storey,id==play_building)
	live[id]=n
	instance_support_changed.emit(id,true)

func _floor_scope_matches(n:Node3D,expected:Array)->bool:
	var config:=n.get("plan_resource") as Resource
	if config==null or not config.has_meta(&"plan"):return false
	var found:Array[int]=[]
	for f:Dictionary in config.get_meta(&"plan").get("floors",[]):found.append(int(f.number))
	if found.size()!=expected.size():return false
	for i in expected.size():
		if found[i]!=int(expected[i]):return false
	return true
func directory_open()->bool:
	var n:=live.get("UNI01-01-A") as Node3D
	return n!=null and n.visible and bool(n.call(&"directory_is_open"))
