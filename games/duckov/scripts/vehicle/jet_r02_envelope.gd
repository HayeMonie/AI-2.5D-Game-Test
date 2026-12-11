extends RefCounted
## Collision proxies for the R02 game artwork. The main box follows the cabin/body;
## thin swept wings obstruct only their actual band, never a full-span box at the nose.
const HULL_SIZE := Vector3(2.10, 2.32, 12.0)
const WIDTH := 7.014
const HEIGHT := 3.208
const PILOT_FEET := Vector3(0.0, .51, 2.46)


static func append_surfaces(root: CollisionObject3D) -> void:
	for side: int in [-1, 1]:
		var suffix := "L" if side < 0 else "R"
		_outline(root, "WingContact" + suffix, side, 1.10, 1.48, [
			Vector2(.64,.20),Vector2(1.26,.70),Vector2(3.48,-1.75),
			Vector2(3.48,-2.35),Vector2(.72,-2.05)])
		_outline(root, "TailContact" + suffix, side, 1.67, 1.93, [
			Vector2(.35,-3.53),Vector2(2.09,-5.15),Vector2(2.09,-5.54),
			Vector2(.36,-5.30)])


static func _outline(root: CollisionObject3D, label: String, side: int, low: float, high: float, outline: Array) -> void:
	if root.get_node_or_null(label) != null: return
	var pts := PackedVector3Array()
	for y: float in [low,high]:
		for p: Vector2 in outline:
			pts.append(Vector3(p.x*side,y,p.y))
	var shape := ConvexPolygonShape3D.new()
	shape.points = pts
	var instance := CollisionShape3D.new()
	instance.name = label
	instance.shape = shape
	root.add_child(instance)
