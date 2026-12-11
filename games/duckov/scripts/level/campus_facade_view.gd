extends RefCounted
## Authored facade runs. One group owns its actual glazing, lintels and cladding;
## the separate boxes keep holes open when deciding whether a body is obscured.
const Faces := preload("res://games/duckov/scripts/level/building_wall_faces.gd")
var runs := {}
var active := {}

func add(key:String, draw:GeometryInstance3D, boxes:Array) -> void:
	if key.is_empty():return
	if not runs.has(key):runs[key]={"draws":[],"boxes":[],"bounds":AABB(),"base":[],"shadow":[]}
	var run:Dictionary=runs[key]
	run.draws.append(draw);run.base.append(draw.transparency);run.shadow.append(draw.cast_shadow)
	draw.set_meta(&"wall_face",key)
	for box:AABB in boxes:
		run.bounds=box if run.boxes.is_empty() else (run.bounds as AABB).merge(box)
		run.boxes.append(box)

func sample(feet:Vector3,eye:Vector3,enabled:bool=true)->bool:
	var found:={}
	if enabled:
		var direction:=(feet+Vector3.UP*.95).direction_to(eye)
		for key:String in runs:
			var run:Dictionary=runs[key]
			if run.boxes.is_empty() or not (run.draws[0] as GeometryInstance3D).is_visible_in_tree():continue
			for height:float in [.22,.92,1.60]:
				var start:=feet+Vector3.UP*height
				var end:=start+direction*eye.distance_to(start)
				if (run.bounds as AABB).intersects_segment(start,end)==null:continue
				for box:AABB in run.boxes:
					if box.intersects_segment(start,end)!=null:
						found[key]=true;break
				if found.has(key):break
	for key:String in active:
		if not found.has(key):_apply(key,false)
	for key:String in found:
		if not active.has(key):_apply(key,true)
	active=found
	return not active.is_empty()

func _apply(key:String,on:bool)->void:
	var run:Dictionary=runs[key]
	for i in run.draws.size():
		var draw:=run.draws[i] as GeometryInstance3D
		draw.transparency=1.-Faces.OPACITY if on else float(run.base[i])
		draw.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if on else run.shadow[i]
