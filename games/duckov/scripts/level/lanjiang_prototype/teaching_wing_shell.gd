extends "res://games/duckov/scripts/level/lanjiang_prototype/campus_shell.gd"
## Preserve interior/exterior shell cutaway. Split only the occupied four F1 E47 bays.
var wing_openings:Array
func _panel(pos:Vector3,size:Vector3,col:Color)->void:
	if not (wing_openings.size()==4 and is_equal_approx(pos.y,2.4) and is_equal_approx(absf(pos.x),52.) and is_equal_approx(size.x,.23) and is_equal_approx(size.z,54.)):
		super._panel(pos,size,col);return
	var openings:Array=[]
	for rec:Dictionary in wing_openings:
		if is_equal_approx(float(rec.x),pos.x):openings.append(rec)
	openings.sort_custom(func(a,b):return a.z<b.z)
	var cursor:float=pos.z-size.z*.5
	for rec:Dictionary in openings:
		var lo:=float(rec.opening_z[0]);var hi:=float(rec.opening_z[1]);var top:=float(rec.finish_rise)+float(rec.upper_lite_top)+.06
		super._panel(Vector3(pos.x,pos.y,(cursor+lo)*.5),Vector3(size.x,size.y,lo-cursor),col)
		super._panel(Vector3(pos.x,(top+size.y)*.5,(lo+hi)*.5),Vector3(size.x,size.y-top,hi-lo),col)
		cursor=hi
	var end:=pos.z+size.z*.5
	super._panel(Vector3(pos.x,pos.y,(cursor+end)*.5),Vector3(size.x,size.y,end-cursor),col)
	super._panel(Vector3(pos.x-signf(pos.x)*.085,pos.y,0),Vector3(.17,size.y,.29),Color("#576963"))
	super._panel(Vector3(pos.x-signf(pos.x)*.25,4.25,0),Vector3(.50,.11,3.46),Color("#6b7873"))

