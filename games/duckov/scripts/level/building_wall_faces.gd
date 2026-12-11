extends RefCounted
## One connected vertical face; axis is the constant local coordinate (0=X, 2=Z).
## Group independently for each building/storey. Doors with lintels belong to
## the containing span, a real passage breaks it, and parallel corridors stay apart.
const OPACITY := 0.28
const PLANE_SEAM := 0.25
const END_SEAM := 0.36
const BODY_RADIUS := 0.31

static func groups(spans:Array)->Array:
	var planes:Array=[]
	var indices:=range(spans.size())
	indices.sort_custom(func(a:int,b:int)->bool:
		return float(spans[a].line)<float(spans[b].line))
	for i:int in indices:
		var span:Dictionary=spans[i]
		var plane:Dictionary={}
		for j in range(planes.size()-1,-1,-1):
			var candidate:Dictionary=planes[j]
			if float(span.line)-float(candidate.line)>PLANE_SEAM:break
			if int(span.axis)==int(candidate.axis):plane=candidate;break
		if plane.is_empty():
			plane={"axis":span.axis,"line":span.line,"members":[]};planes.append(plane)
		plane.members.append(i)
	var result:Array=[]
	for plane:Dictionary in planes:
		var ordered:Array=plane.members
		ordered.sort_custom(func(a:int,b:int)->bool:return float(spans[a].lo)<float(spans[b].lo))
		var run:Array[int]=[]
		var end:=-INF
		for i:int in ordered:
			if not run.is_empty() and float(spans[i].lo)>end+END_SEAM:
				result.append(run);run=[];end=-INF
			run.append(i);end=maxf(end,float(spans[i].hi))
		if not run.is_empty():result.append(run)
	return result

static func blocks(axis:int,line:float,lo:float,hi:float,low:float,high:float,feet:Vector3,eye:Vector3)->bool:
	var base:=feet+Vector3.UP*.22
	var ray:=eye-base
	if absf(ray[axis])<.0001:return false
	var t:=(line-base[axis])/ray[axis]
	if t<=0.0 or t>=1.0:return false
	var p:=base+t*ray
	return p.y>=low and p.y<=high and p[2-axis]>=lo-BODY_RADIUS and p[2-axis]<=hi+BODY_RADIUS
