extends RefCounted
## In-memory equipment and stock for the isolated Arma art acceptance scene.
## Each command goes through the ordinary inventory/workbench authority entry.
const Registry := preload("res://games/duckov/scripts/weapon_registry.gd")
const Items := preload("res://games/duckov/scripts/item_registry.gd")
const Store := preload("res://games/duckov/scripts/weapon_build_store.gd")
const Inv := preload("res://games/duckov/scripts/inventory_component.gd")
const Stack := preload("res://games/duckov/scripts/item_stack.gd")
const Profile := preload("res://games/duckov/scripts/assembly_profile.gd")
const Socket := preload("res://games/duckov/scripts/assembly_node.gd")
const AD := preload("res://games/duckov/scripts/assembly_defs.gd")
const WD := preload("res://games/duckov/scripts/weapon_defs.gd")
const ID := preload("res://games/duckov/scripts/item_defs.gd")
const WScene := preload("res://games/duckov/scenes/weapon.tscn")
const DOT:="scope_reddot"
const SUPPORT:="grip_all_rec_2"
const GUARD:="hg_ar_quad_10"
const BRIDGE:="adapter_ak_side_to_picatinny"
const SYNTH_IDS:=[DOT,SUPPORT,GUARD,BRIDGE,"mag_ar_20","mag_ar_30","mag_ak_30","mag_ak_drum"]
var inv
var w
var builds:Dictionary={}
var stacks:Dictionary={}
var receipts:Array=[]
var failed:=""
func _slot(id:String,parent:String,kind:int,legacy:int,interfaces:Array=[],text:=""):
	var n=Socket.new();n.id=id;n.display_name=id;n.parent_id=parent;n.part_kind=kind;n.legacy_slot=legacy
	n.required_interfaces.assign(interfaces);n.empty_hint=text
	return n
func _profile(ak:bool):
	var p=Profile.new();p.platform_id="ak" if ak else "ar15";p.validate_dependencies=true;p.apply_missing_part_penalties=false
	p.receiver_interfaces.assign(["AK_SIDE_RAIL","AK_MAGWELL"] if ak else ["PICATINNY_TOP","AR15_MAGWELL"])
	if ak:
		p.nodes.append(_slot("optic_mount","",AD.PartKind.ADAPTER,WD.SlotType.SPECIAL,["AK_SIDE_RAIL"]))
	else:
		p.nodes.append(_slot("handguard","",AD.PartKind.HANDGUARD,WD.SlotType.SPECIAL))
		p.nodes.append(_slot("foregrip","handguard",AD.PartKind.GRIP,WD.SlotType.GRIP,["PICATINNY_TOP"],"需要兼容护木"))
	p.nodes.append(_slot("optic","optic_mount" if ak else "",AD.PartKind.OPTIC,WD.SlotType.SCOPE,["PICATINNY_TOP"],"该枪尚未安装瞄具支座"))
	var mag=_slot("magazine","",AD.PartKind.MAGAZINE,WD.SlotType.MAGAZINE);mag.required=true;p.nodes.append(mag)
	p.default_parts["magazine"]=Registry.attachment_by_id("mag_ak_30" if ak else "mag_ar_30")
	return p
func setup(parent:Node)->bool:
	Registry.ensure_loaded();Items.ensure_loaded()
	inv=Inv.new();parent.add_child(inv)
	for k in ["M4A1","AK47"]:
		var ak:bool=k=="AK47";var base=Registry.weapon_by_id("ak47" if ak else "m4")
		var weapon=base.duplicate(false);weapon.assembly_profile=_profile(ak);weapon.platform_id=weapon.assembly_profile.platform_id
		# The legacy dual-gun study checks native Warducks rules independently of EFT.
		weapon.reference_policy=""
		if ak:weapon.caliber=Registry.caliber_by_id("ak762");weapon.default_ammo=Registry.ammo_by_id("ak762_1")
		var idata=Items.item_for_weapon(base).duplicate(false);idata.weapon=weapon
		var st=Stack.new(idata,1)
		var b=Store.from_stack(st);b.magazine=3;Store.write_stack(st,b)
		inv.equipment.equip(ID.EquipSlot.SECONDARY if ak else ID.EquipSlot.PRIMARY,st)
		stacks[k]=st;builds[k]=b
		if inv.equipment.get_stack(ID.EquipSlot.SECONDARY if ak else ID.EquipSlot.PRIMARY)!=st:return _bad("试点装备槽位未绑定")
	inv.backpack.resize(110)
	for id in [DOT,SUPPORT,GUARD,BRIDGE,"mag_ar_20","mag_ak_drum"]:
		var item=Items.item_for_attachment(Registry.attachment_by_id(id))
		if item==null or inv.backpack.add(item,1)!=0:return _bad("缺少试点物品 "+id)
	for k in builds:
		var ammo=Items.item_for_ammo(builds[k].ammo)
		if ammo==null or inv.backpack.add(ammo,100)!=0:return _bad("备弹未入库 "+str(k))
	w=WScene.instantiate();w.defer_loadout=true;parent.add_child(w);w.visible=false
	w.setup_from_equipment(inv.equipment);w.set_inventory(inv)
	return count(DOT)==1 and builds.M4A1!=builds.AK47 and Store.from_stack(stacks.AK47)==builds.AK47
func _bad(msg:String)->bool:failed=msg;return false
func count(id:String)->int:
	var a=Registry.attachment_by_id(id);var item=Items.item_for_attachment(a);return inv.backpack.count_of(item) if item!=null else 0
func part(k:String,slot:String)->String:
	var b=builds[k]
	var a=b.get_node_part(slot)
	if b.assembly==null:
		var legacy={"optic":WD.SlotType.SCOPE,"magazine":WD.SlotType.MAGAZINE,"foregrip":WD.SlotType.GRIP,"optic_mount":WD.SlotType.SPECIAL,"muzzle":WD.SlotType.MUZZLE,"muzzle_link":WD.SlotType.MUZZLE_LINK}
		if legacy.has(slot):a=b.get_attachment(legacy[slot])
	return a.id if a!=null else ""
func view()->Dictionary:
	var x:Dictionary={"pack":{}}
	for k in builds:
		var v:Dictionary={}
		for n in builds[k].assembly.ordered_nodes():v[n.id]=part(k,n.id)
		x[k]=v
	for id in SYNTH_IDS:x.pack[id]=count(id)
	return x
func edit(k:String,cmd:Dictionary,expected:bool,tag:String)->Dictionary:
	var before:=view();var b=builds[k]
	var result:Dictionary=inv.submit_gunsmith(b,cmd)
	if result.get("pending",false) or bool(result.get("ok",false))!=expected:_bad(tag+" / "+str(result))
	if not bool(result.get("ok",false)) and before!=view():_bad("拒绝后的数据被修改: "+tag)
	if Store.serialize_parts(b)!=stacks[k].weapon_part_ids:_bad("枪实例记录不同步")
	# The scene is not parented to a Player. Refresh the same Weapon cache as the production notify path.
	if result.get("ok",false):w.notify_build_changed(w.get_builds().find(b))
	var after:=view()
	for id in SYNTH_IDS:
		var total_old:=int(before.pack[id]);var total_new:=int(after.pack[id])
		for gun in builds:
			total_old+=before[gun].values().count(id);total_new+=after[gun].values().count(id)
		if total_new!=total_old:_bad("物品不守恒: "+id)
	if count(DOT)+int(part("M4A1","optic")==DOT)+int(part("AK47","optic")==DOT)!=1:_bad("共享瞄具数量错误")
	var audit:Dictionary={"step":tag,"gun":k,"op":cmd,"reply":result,"before":before,"after":after,"expected":expected,"fixture_error":failed}
	receipts.append(audit);return result
func mount(k:String,node:String,id:String,expected:bool,tag:String)->Dictionary:
	return edit(k,{"op":"mount","node":node,"part":id},expected,tag)
func preset(k:String,add:Dictionary,tag:String,expected:=true)->Dictionary:
	var p:Dictionary={}
	for n in builds[k].assembly.ordered_nodes():
		var v:=part(k,n.id);if v!="":p[n.id]=v
	p.merge(add,true);return edit(k,{"op":"preset","node_parts":p},expected,tag)
func start(k:String)->Dictionary:
	w.select_slot(ID.EquipSlot.PRIMARY if k=="M4A1" else ID.EquipSlot.SECONDARY)
	w.notify_build_changed(w.current_index())
	var ammo:int=w.get_ammo();var reserve:int=w.get_reserve();w.start_reload()
	return {"gun":k,"began":w.is_reloading(),"ammo_before":ammo,"reserve_before":reserve,"capacity":w.get_magazine_size(),"seconds":w.reload_duration()}

