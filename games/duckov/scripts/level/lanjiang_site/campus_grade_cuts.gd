extends RefCounted
## Split a triangulated campus pavement against a convex surveyed footprint. Return both
## regions; the removable cap uses the SAME triangles as the exterior, including decals.
static func bounds(p:PackedVector2Array)->Rect2:
	var box:=Rect2(p[0],Vector2.ZERO)
	for i in range(1,p.size()):box=box.expand(p[i])
	return box

static func split(poly:PackedVector2Array,aperture:PackedVector2Array)->Dictionary:
	var outside:Array[PackedVector2Array]=[]
	var inside:=poly
	for i in aperture.size():
		if inside.size()<3:break
		var a:=aperture[i];var v:=aperture[(i+1)%aperture.size()]-a
		var positive:=PackedVector2Array();var negative:=PackedVector2Array()
		var prev:=inside[-1];var pd:=v.cross(prev-a)
		for pt:Vector2 in inside:
			var d:=v.cross(pt-a)
			if (pd>0. and d<0.) or (pd<0. and d>0.):
				var seam:=prev.lerp(pt,pd/(pd-d));positive.append(seam);negative.append(seam)
			if d>=0.:positive.append(pt)
			if d<=0.:negative.append(pt)
			prev=pt;pd=d
		if negative.size()>=3:outside.append(negative)
		inside=positive
	return {"outside":outside,"inside":inside}

static func site_polygon(site:Dictionary,local:Array)->PackedVector2Array:
	var pts:=PackedVector2Array()
	for row:Array in local:
		var centered:=Vector2(row[0],row[1]).rotated(-deg_to_rad(float(site.yaw)))
		pts.append(centered+Vector2(site.center[0],site.center[1]))
	var area:=0.
	for i in pts.size():area+=(pts[i]-pts[0]).cross(pts[(i+1)%pts.size()]-pts[0])
	if area<0.:pts.reverse()
	return pts
