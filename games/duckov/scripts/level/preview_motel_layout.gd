extends RefCounted
## Ground-floor fit-out of the three narrow motel bays. Coordinates are measured
## from the left room boundary, with the service end on the common rear wall.
static func install(building:Node3D) -> void:
	var fixtures:=building.get_node("Fixtures")
	var zones:Dictionary=building.get_meta(&"batch_interior_zones")
	for i in range(1,4):
		var room:Rect2=zones["R0"+str(i+1)].rects[0]
		var left:=room.position.x
		var rear:=room.position.y
		var right:=room.end.x
		# The bath's authored opening is +Z. Turn it into the aisle (-X).
		_place(fixtures,"P03_"+str(i),right-.70,rear+.64,-90.)
		# Put the bed against the opposite side from the door hinge. Carry the
		# travel bag with the bed, preserving the authored contact height.
		_place(fixtures,"P01_"+str(i),right-.53,room.end.y-1.19,90.,["P02_"+str(i)])
		match i:
			1:
				_place(fixtures,"P11_1",left+.68,rear+.24,0.)
				_place(fixtures,"P12_1",left+.24,rear+1.55,0.,["P13_1"])
			2:
				_place(fixtures,"P14_1",left+.62,rear+.26,0.,["P16_1"])
				_place(fixtures,"P15_1",left+.39,rear+.82,0.)
			3:
				_place(fixtures,"P17_1",left+.73,rear+.27,0.)
				_place(fixtures,"P18_1",left+.21,rear+1.32,0.)
				_place(fixtures,"P19_1",right-.035,rear+2.64,90.)

static func _place(fixtures:Node, key:String, x:float, z:float, yaw:float, carried:Array=[]) -> void:
	var n:=fixtures.get_node(key) as Node3D
	var before:=n.transform
	n.position=Vector3(x,n.position.y,z)
	n.rotation.y=deg_to_rad(yaw)
	var change:=n.transform*before.affine_inverse()
	for child_key:String in carried:
		var item:=fixtures.get_node(child_key) as Node3D
		item.transform=change*item.transform
