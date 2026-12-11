extends Node
## Replays a bounded reference rule in the actual Main scene. Only capture cosmetics and
## the controlled starting loadout are staged. The bench, Player, inventory and Weapon
## are Main's own nodes. No recorded action writes a build or its cartridge count.
const Session := preload("res://games/duckov/scripts/character/arma_bench_session.gd")
const Art := preload("res://games/duckov/scripts/character/arma_bench_visual.gd")
const Tx := preload("res://games/duckov/scripts/gunsmith_transaction.gd")
const Gate := preload("res://games/duckov/scripts/gunsmith_reference_rule.gd")
const MAIN := "res://games/duckov/scenes/main.tscn"
const SIZE := Vector2i(1440,810)
const FPS := 30
const FRAMES := 930
var sess := Session.new()
var art := Art.new()
var game
var player
var panel
var weapon
var inv
var target
var build
var rig
var vp: SubViewport
var cam: Camera3D
var header: Label
var detail: Label
var tally: Label
var strip: ColorRect
var main_id: String
var actor_optic_id: int
var old_id: int
var spare_id: int
var target_artist: String
var outcomes: Array = []
var snapshots: Array = []
var txn_signals := 0
var checks := 0
var tick := 0
var shots := false
var check_only := false
var directory := ""
var tag := "take"
var failed := ""
var clip_data := {}
var last_reply := {}
var max_prop_drift := 0.0

func _ready() -> void:
	call_deferred("_film")

func _test(ok: bool, message: String) -> bool:
	checks += 1
	if not ok and failed.is_empty():
		failed=message
		push_error("[hybrid] " + message)
	return ok

func _item(id: String):
	return Session.Items.item_for_attachment(Session.Registry.attachment_by_id(id))

func _pack_one(id: String) -> void:
	var item=_item(id)
	if not _test(item!=null,"missing registered inventory item "+id):return
	var n:int=inv.backpack.count_of(item)
	if n>1:inv.backpack.consume(item,n-1)
	elif n==0:inv.backpack.add(item,1)
	_test(inv.backpack.count_of(item)==1,"cannot stage exactly one "+id)

func _label(parent: Control, pos: Vector2, size_: Vector2, px: int, color: Color) -> Label:
	var font:=SystemFont.new();font.font_names=PackedStringArray(["Microsoft YaHei","Microsoft YaHei UI"]);font.font_weight=600
	var l:=Label.new();l.position=pos;l.size=size_;l.mouse_filter=Control.MOUSE_FILTER_IGNORE;l.vertical_alignment=VERTICAL_ALIGNMENT_CENTER
	l.add_theme_font_override("font",font);l.add_theme_font_size_override("font_size",px);l.add_theme_color_override("font_color",color);parent.add_child(l);return l

func _hud() -> void:
	var layer:=CanvasLayer.new();layer.layer=221;vp.add_child(layer)
	strip=ColorRect.new();strip.color=Color("14282bf8");strip.size=Vector2(1440,94);strip.position=Vector2(0,716);strip.mouse_filter=Control.MOUSE_FILTER_IGNORE;layer.add_child(strip)
	header=_label(strip,Vector2(24,1),Vector2(900,46),29,Color("dbefb1"))
	detail=_label(strip,Vector2(25,48),Vector2(1100,38),19,Color("ebeee3"))
	tally=_label(strip,Vector2(1010,0),Vector2(404,47),23,Color("d5e6d1"));tally.horizontal_alignment=HORIZONTAL_ALIGNMENT_RIGHT

func _count_signal() -> void:txn_signals+=1
func _reply(cmd: Dictionary, result: Dictionary) -> void:
	last_reply=result.duplicate(true)
	outcomes.append({"tick":tick,"command":cmd.duplicate(true),"result":last_reply})

func _snapshot() -> Dictionary:
	return {"build":weapon.get_build().build_id,"stack":str(target.get_instance_id()),
		"serialized":Session.Store.serialize_parts(build).duplicate(true),
		"scope_stock":inv.backpack.count_of(_item(Gate.CANDIDATE)),"base_stock":inv.backpack.count_of(_item(Gate.SUPPORT)),
		"base":sess.part("M4A1","optic_mount"),"sight":sess.part("M4A1","optic"),
		"actor_scope_visible":art.aim.is_visible_in_tree(),"actor_base_visible":art.attachments.reference_base.is_visible_in_tree(),
		"ammo":weapon.get_ammo(),"reserve":weapon.get_reserve(),"signals":txn_signals}

func _visible_bench() -> Dictionary:
	var rows:={}
	for n in panel._preview_model.get_children():
		if n is MeshInstance3D and n.visible and n!=panel._ghost:rows[str(n.name)]=str(n.mesh.get_instance_id())
	return rows

func _prepare() -> void:
	vp=SubViewport.new();vp.size=SIZE;vp.own_world_3d=true;vp.render_target_update_mode=SubViewport.UPDATE_ALWAYS;vp.msaa_3d=Viewport.MSAA_DISABLED;add_child(vp)
	game=load(MAIN).instantiate();vp.add_child(game)
	for i in 16:await get_tree().process_frame
	player=game.get_node("Player");weapon=player.get_weapon();inv=player.get_inventory();panel=game.get_node("Gunsmith/Panel")
	if not _test(game.scene_file_path==MAIN and game.get("_raid_service")!=null and game.get_node("NetService").role==0 and not player.is_dead(),"Main/offline authority not ready"):return
	if not _test(inv.weapon_node()==weapon and panel._inventory==inv,"Main Player and bench do not share the same inventory"):return
	# Keep the recording isolated from user saves. Scenario supplies one real, registered M4 stack.
	var data=Session.Registry.weapon_by_id("m4");var data_item=Session.Items.item_for_weapon(data)
	target=Session.Stack.new(data_item,1);build=Session.Store.from_stack(target);build.magazine=3;Session.Store.write_stack(target,build)
	inv.equipment.equip(Session.ID.EquipSlot.PRIMARY,target)
	weapon.setup_from_equipment(inv.equipment,Session.ID.EquipSlot.PRIMARY);weapon.select_slot(Session.ID.EquipSlot.PRIMARY);weapon.set_holstered(false)
	main_id=build.build_id
	if not _test(data.reference_policy=="eft_m4_optic_v1" and data.workbench_visual.source_id=="Arma3/RHS/M4A1" and weapon.get_build()==build and build.assembly==null and weapon.get_ammo()==3,"registered M4 build or start ammo mismatch"):return
	_pack_one(Gate.CANDIDATE);_pack_one(Gate.SUPPORT)
	var ammo_item=Session.Items.item_for_ammo(build.ammo);var n:int=inv.backpack.count_of(ammo_item)
	if n!=100:
		if n>100:inv.backpack.consume(ammo_item,n-100)
		else:inv.backpack.add(ammo_item,100-n)
	if not _test(weapon.get_reserve()==100,"real player ammo setup"):return
	sess.inv=inv;sess.w=weapon;sess.builds={"M4A1":build,"AK47":Session.Store.from_stack(Session.Stack.new(Session.Items.item_for_weapon(Session.Registry.weapon_by_id("ak47")),1))}
	var lab:=ProjectSettings.globalize_path("res://").path_join("../WarducksAnimationLab").simplify_path()
	# Replace the visual in this session, leave the actual scene weapon and player simulation alive.
	var pivot=player.get_node("ModelPivot")
	for c in pivot.get_children():
		if c is Node3D:c.hide()
	var host:=Node3D.new();host.name="RhsPresentation";player.add_child(host)
	if not _test(art.setup(host,sess,lab.path_join("collection/items"),lab.path_join("armory_validation/assets")),art.failed):return
	rig=art.rigs.M4A1;art.actor("M4A1",0.);rig.spare.visible=false;actor_optic_id=art.aim.get_instance_id()
	target_artist=data.workbench_visual.source_id
	cam=Camera3D.new();cam.projection=Camera3D.PROJECTION_ORTHOGONAL;vp.add_child(cam);cam.current=true
	# The normal HUD occupies this camera's lower band. Keep only the original workbench
	# and the film's ledger there; world, raid and Player are still running.
	for node in game.find_children("*","CanvasLayer",true,false):
		if node!=panel.get_parent():node.visible=false
	_hud()
	inv.backpack.changed.connect(_count_signal)
	inv.backpack.changed.connect(art.sync)
	panel.edit_resolved.connect(_reply)
	if not _test(panel.open_data(data,inv,target) and panel.current_build()==weapon.get_build(),"opening the real in-match workbench failed"):return
	print("[hybrid-stage] main=",game.scene_file_path," player=",player.get_path()," gun=",main_id)

func _pick(slot: int,id: String) -> void:
	var opt: OptionButton=panel._slot_option
	for i in opt.item_count:
		var m=opt.get_item_metadata(i)
		if m is Array and m[0]==slot:
			opt.select(i);opt.item_selected.emit(i);break
	var button=panel.find_child("Candidate_"+id,true,false) as Button
	if not _test(button!=null and not button.disabled,"real candidate unavailable "+id):return
	var par=button.get_parent()
	while par!=null and not par is ScrollContainer:par=par.get_parent()
	if par:par.ensure_control_visible(button)
	button.grab_focus();panel._clear_preview();panel._part_tip.hide()

func _click(id: String, expect: bool, context: String) -> void:
	var button=panel.find_child("Candidate_"+id,true,false) as Button
	if not _test(button!=null and not button.disabled,"button disappeared "+id):return
	var before:=_snapshot();var before_meshes:=_visible_bench();var old_count:=outcomes.size();last_reply={}
	button.pressed.emit()
	var after:=_snapshot();var meshes:=_visible_bench()
	if not _test(outcomes.size()==old_count+1 and last_reply.get("ok")==expect and not last_reply.get("pending",false),"UI reply mismatch "+id+" "+str(last_reply)):return
	if not context.is_empty() and not _test(last_reply.get("reference",{}).get("context","")==context,"unexpected source verdict "+str(last_reply)):return
	if not _test(after.signals-before.signals==int(expect) and target.weapon_build_id==main_id and weapon.get_build()==panel.current_build(),"commit count or build identity changed"):return
	if not expect:
		if not _test(before==after and before_meshes==meshes and panel._notice.text==last_reply.message,"rejection changed state or hid the reason"):return
	elif id==Gate.SUPPORT:
		var bench_base=panel._preview_model.get_node_or_null("HybridRefBase")
		if not _test(after.scope_stock==1 and after.base_stock==0 and after.actor_base_visible and not after.actor_scope_visible and bench_base!=null and bench_base.mesh==art.attachments.reference_base.mesh,"foundation display or stock"):return
	else:
		var bench_scope=panel._preview_model.get_node_or_null("SharedSight") as MeshInstance3D
		var bench_body=panel._preview_model.get_node_or_null("m4_plastic_flat") as MeshInstance3D
		if not _test(after.scope_stock==0 and after.sight==Gate.CANDIDATE and after.actor_scope_visible and bench_scope!=null and art.aim.get_parent()==rig.weapon,"scope transfer mismatch"):return
		if not _test(bench_body!=null and bench_body.mesh==art.attachments.m4_plastic_flat.mesh and art.attachments.m4_plastic_flat.visible and bench_scope.get_meta("appearance_source","")==target_artist and bench_scope.mesh.get_surface_count()==art.aim.mesh.get_surface_count(),"RHS core / scope asset proof"):return
		for surf in bench_scope.mesh.get_surface_count():
			if not _test(bench_scope.mesh.surface_get_array_index_len(surf)==art.aim.mesh.surface_get_array_index_len(surf),"RHS optic geometry mismatch"):return
		if not _test(Tx.find_stack(inv,main_id)==target and Session.Store.serialize_parts(build)==target.weapon_part_ids,"equipment stack not committed"):return
	snapshots.append({"tick":tick,"id":id,"before":before,"after":after,"mesh_names":meshes.keys(),"bench_same_on_denial":before_meshes==meshes if not expect else null})

func _expect_negative_authority() -> void:
	# Prove that the server-side method ignores caller-supplied context and bulk edits cannot bypass it.
	var before:=_snapshot()
	for op in ["mount","preset","drag"]:
		var args:={"op":op,"before":Session.Store.serialize_parts(build),"previous_ammo":build.ammo.id,"eft_context":"witnessed"}
		if op=="preset":args.attachment_ids=[Gate.CANDIDATE]
		else:
			args.part=Gate.CANDIDATE
			if op=="drag":
				for i in inv.backpack.cells.size():
					var cell=inv.backpack.get_stack(i)
					if cell!=null and cell.data==_item(Gate.CANDIDATE):args.source=i;break
		var reply=inv.authority_gunsmith(main_id,args)
		if not _test(not reply.ok and reply.get("reference",{}).get("context")=="default" and before==_snapshot(),"bulk/drag/context negative "+op+" "+str(reply)):return

func _framing() -> void:
	var close:=tick>=677
	var pivot: Vector3=player.global_position+Vector3(0,1.37 if close else 1.16,.28)
	var dir:=Vector3(2.8,.54,1.22).normalized()
	cam.global_position=pivot+dir*3.6;cam.look_at(pivot);cam.size=1.64 if close else 2.05;cam.current=true

func _frame() -> void:
	match tick:
		1:_pick(Session.WD.SlotType.SCOPE,Gate.CANDIDATE)
		88:_click(Gate.CANDIDATE,false,"default");_expect_negative_authority()
		218:_pick(Session.WD.SlotType.SPECIAL,Gate.SUPPORT)
		292:_click(Gate.SUPPORT,true,"")
		387:_pick(Session.WD.SlotType.SCOPE,Gate.CANDIDATE)
		454:_click(Gate.CANDIDATE,true,"witnessed")
		578:panel.close();art.actor("M4A1",0.);rig.spare.visible=false
		677:
			old_id=rig.old.get_instance_id();spare_id=rig.spare.get_instance_id()
			art.begin_cycle("M4A1")
			clip_data={"ammo_before":weapon.get_ammo(),"reserve_before":weapon.get_reserve(),"capacity":weapon.get_magazine_size(),"old_instance":str(old_id),"incoming_instance":str(spare_id),"samples":0,"both_visible":0}
			weapon.start_reload()
			if not _test(weapon.is_reloading() and clip_data.ammo_before==3,"actual player weapon refused reload"):return
	if not failed.is_empty():return
	if tick>=578:
		_framing()
		if tick>=677:
			var phase:float=weapon.reload_progress()
			art.actor("M4A1",phase)
			if weapon.is_reloading():
				clip_data.samples+=1
				if rig.old.is_visible_in_tree() and rig.spare.is_visible_in_tree():clip_data.both_visible+=1
			elif not clip_data.has("complete_frame"):
				clip_data.complete_frame=tick;clip_data.ammo_after=weapon.get_ammo();clip_data.reserve_after=weapon.get_reserve()
				clip_data.final_instance=str(rig.spare.get_instance_id())
				if not _test(clip_data.samples>20 and clip_data.both_visible>0 and old_id!=spare_id and int(clip_data.final_instance)==spare_id and rig.spare.is_visible_in_tree() and art.seat_error("M4A1",1.)<.002,"magazine lifecycle"):return
				if not _test(clip_data.ammo_after==clip_data.capacity and clip_data.ammo_after-3==100-clip_data.reserve_after,"real player ammo conservation"):return
				if not _test(art.aim.get_instance_id()==actor_optic_id and art.aim.is_visible_in_tree() and art.aim.get_parent()==rig.weapon and sess.part("M4A1","optic")==Gate.CANDIDATE and weapon.get_build().build_id==main_id,"reload lost attachment/build"):return
		else:art.actor("M4A1",0.);rig.spare.visible=false
		var core: MeshInstance3D=art.attachments.m4_plastic_flat
		var point: Vector3=core.to_global(core.get_aabb().get_center())
		max_prop_drift=maxf(max_prop_drift,point.distance_to(rig._bone("righthand").origin))
		var screen: Vector2=cam.unproject_position(point)
		if not _test(core.is_visible_in_tree() and cam.is_position_in_frustum(point) and Rect2(36,15,1368,680).has_point(screen) and max_prop_drift<0.85,"world-space RHS mesh must be in the actor's hand and inside the camera"):return
	var a:=_snapshot()
	if tick<88:header.text="01  /  先尝试装上瞄具";detail.text="默认配装   ·   背包里有一件瞄具，枪上没有底座"
	elif tick<218:header.text="02  /  默认配置被拒绝";detail.text=str(last_reply.get("message",""))+"   ·   没有扣件，枪身保持原样"
	elif tick<387:header.text="03  /  改变实际装备";detail.text="参考预设由当前装备决定   ·   "+("底座已装到枪上" if a.actor_base_visible else "选中背包里的共享瞄具底座")
	elif tick<578:header.text="04  /  再试同一件瞄具";detail.text="参考配置已有接纳节点   ·   "+("已提交，装备和外观同步" if a.actor_scope_visible else "尚未提交，瞄具仍在背包")
	elif tick<677:header.text="05  /  带着改装返回角色";detail.text="正式离线对局 · 同一个玩家、同一个装备实例 · RHS 枪身及角色动作"
	else:header.text="06  /  角色换弹";detail.text=("换弹完成，瞄具仍保留" if clip_data.has("complete_frame") else "角色正在更换弹匣")+"   ·   弹量 %d / %d    备弹 %d"%[weapon.get_ammo(),weapon.get_magazine_size(),weapon.get_reserve()]
	tally.text="瞄具   背包 ×%d     枪上 ×%d"%[a.scope_stock,int(a.actor_scope_visible)]

func _film() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):directory=arg.trim_prefix("--out=")
		if arg.begins_with("--tag="):tag=arg.trim_prefix("--tag=")
		if arg=="--check":check_only=true
		if arg=="--photos":shots=true
	if directory.is_empty() or not directory.is_absolute_path() or not tag.is_valid_filename():push_error("Supply --out=<absolute output directory>");get_tree().quit(2);return
	await _prepare()
	if not failed.is_empty():get_tree().quit(2);return
	var stream: FileAccess
	if not check_only and not shots:stream=FileAccess.open(directory.path_join(tag+".mjpeg"),FileAccess.WRITE)
	if not check_only and not shots and stream==null:push_error("Cannot write film stream");get_tree().quit(2);return
	for i in FRAMES:
		tick=i;_frame()
		if not failed.is_empty():break
		await get_tree().process_frame
		if not check_only and (not shots or i in [50,173,330,520,640,703,720,775,870]):
			RenderingServer.force_draw(false,1./FPS)
			var image:=vp.get_texture().get_image()
			if not _test(image!=null and image.get_size()==SIZE,"render target missing"):break
			if shots:image.save_jpg(directory.path_join(tag+"_%03d.jpg"%i),.90)
			else:stream.store_buffer(image.save_jpg_to_buffer(.97))
	if stream:stream.close()
	var final:=_snapshot()
	_test(failed.is_empty() and clip_data.has("complete_frame") and outcomes.size()==3 and snapshots.size()==3 and final.scope_stock==0 and final.actor_scope_visible and Tx.find_stack(inv,main_id)==target and art.geometry_ok("M4A1"),"end of sequence")
	var receipt={"ok":failed.is_empty(),"reason":failed,"checks":checks,"main":game.scene_file_path,"authority":"offline Main/NetService","player":str(player.get_path()),"weapon":str(weapon.get_path()),"workbench":str(panel.get_path()),"build":main_id,"appearance":target_artist,"animation":"Arma 3/RHS","rules_sha256":Gate.POLICY_SHA,"frames":FRAMES,"fps":FPS,"attempts":outcomes,"snapshots":snapshots,"authority_negative_cases":["mount","preset","drag"],"reload":clip_data,"final":final,"world_view":{"max_body_to_hand":max_prop_drift,"checked_each_actor_frame":true}}
	var report:=FileAccess.open(directory.path_join(tag+".json"),FileAccess.WRITE)
	if report==null:push_error("Cannot write receipt");get_tree().quit(2);return
	report.store_string(JSON.stringify(receipt,"\t"));report.close()
	print("[hybrid] ", "PASS" if failed.is_empty() else "FAIL"," cases=",outcomes.size()," reload=",clip_data.has("complete_frame")," frames=",FRAMES," reason=",failed)
	if inv.backpack.changed.is_connected(art.sync):
		inv.backpack.changed.disconnect(art.sync)
	vp.queue_free()
	for i in 3:await get_tree().process_frame
	get_tree().quit(0 if failed.is_empty() else 2)
