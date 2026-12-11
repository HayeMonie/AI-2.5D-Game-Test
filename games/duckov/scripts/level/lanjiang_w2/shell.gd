extends "res://games/duckov/scripts/level/lanjiang_prototype/campus_shell.gd"
## Frozen G1 study envelope, deliberately not a production Tripo shell.
var wall_sections:PackedScene
var northlight_study:Mesh
var northlight_release:Resource
func install(p:Dictionary)->void:
	var main:=wall_sections.instantiate();main.name="G1_ControlMesh";add_child(main)
	for piece:MeshInstance3D in main.find_children("*","MeshInstance3D",true,false):
		var bounds:=piece.transform*piece.get_aabb()
		_bounds=bounds if samples.is_empty() else _bounds.merge(bounds)
		samples.append(piece)
		if piece.has_meta(&"wall_face"):
			var key:=str(piece.get_meta(&"wall_face"))
			var base:=key.get_slice("_",1).to_float()
			piece.set_meta(&"storey",1 if base<.1 else (2 if base<9. else (3 if base<14. else 0)))
			faces.add(key,piece,piece.get_meta(&"face_boxes"))
		elif piece.name==&"DeckF1":
			# F1 uses the actually walkable deck; suppress its coplanar G1 control.
			piece.set_meta(&"storey",0)
	if northlight_study!=null and northlight_release==null:
		var study:=MeshInstance3D.new();study.name="NorthlightStudy";study.mesh=northlight_study;add_child(study);samples.append(study)
	for v:Array in p.optical_boxes:_pieces.append(AABB(Vector3(v[0],v[1],v[2]),Vector3(v[3],v[4],v[5])))
