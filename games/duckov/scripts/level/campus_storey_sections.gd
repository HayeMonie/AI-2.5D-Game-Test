extends RefCounted
## An unoccupied building keeps its current-storey walking surface, with the
## same apertures and finish as the actual deck. Only its render nodes are shared;
## physics remains on the original storey. No room contents become visible.
var deck_views:Array[Node3D]=[]

func install(building:Node3D,floors:Array)->void:
	var holder:=Node3D.new();holder.name="ExteriorStoreyDecks";building.add_child(holder)
	for level:Node3D in floors:
		var proxy:=Node3D.new();proxy.name=level.name;proxy.position=level.position;proxy.hide();holder.add_child(proxy)
		deck_views.append(proxy)
		var src:=level.get_node_or_null("WalkableFloor")
		if src==null:continue
		for draw:MeshInstance3D in src.find_children("FloorFinish*","MeshInstance3D",true,false):
			var n:=MeshInstance3D.new();n.transform=draw.transform
			n.mesh=draw.mesh;n.material_override=draw.material_override
			proxy.add_child(n)

func show_deck(number:int,exterior:bool)->void:
	for i in deck_views.size():deck_views[i].visible=exterior and i+1==number
