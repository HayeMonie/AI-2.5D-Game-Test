extends "res://games/duckov/scripts/level/shop_search_fixture.gd"
## Preserve the original cells, rotation, stable loot tags, stack data and discovered state on streaming.
const STACK_FIELDS:=["durability","durability_loss","generation","weapon_build_id","weapon_part_ids","weapon_parts_weight","weapon_ammo_id"]

func campus_snapshot()->Dictionary:
	var cells:Array=[]
	for i in _storage.cells.size():
		var stack:Stack=_storage.cells[i]
		if stack==null:continue
		var state:Dictionary={}
		for key:String in STACK_FIELDS:state[key]=stack.get(key)
		cells.append([i,stack.data.id,stack.count,_stock_tags[stack].duplicate(),_storage.is_rotated(i),state])
	return {"id":fixture_id,"session":session,"known":known_done,"touched":touched,"next_key":_next_key,"cells":cells}

func campus_restore(d:Dictionary)->void:
	if d.get("id","")!=fixture_id or not authority():return
	var grid:=_grid_size()
	_storage=GridInventory.new(grid.x*grid.y,grid.x)
	_stock_tags={};_next_key=int(d.next_key)
	for row:Array in d.cells:
		var idx:=int(row[0]);var item:=Items.item_by_id(str(row[1]))
		if item==null or idx<0 or idx>=_storage.cells.size():continue
		var s:=Stack.new(item,int(row[2]));var fields:Dictionary=row[5]
		for key:String in STACK_FIELDS:
			if fields.has(key):s.set(key,fields[key])
		_storage.cells[idx]=s;_storage.set_rotated(idx,bool(row[4]))
		_stock_tags[s]=(row[3] as Array).duplicate()
	_sync_storage_rows();remaining=_rows.size()
	session=int(d.session);known_done=bool(d.known);touched=bool(d.touched)
	# The next begin() rebuilds displayed cells from authoritative slot anchors.
	# An unoccupied building has no active lease or live search-view session.
	search.searched=known_done
	search.progress=1.0 if known_done else 0.0
	search.active=false
