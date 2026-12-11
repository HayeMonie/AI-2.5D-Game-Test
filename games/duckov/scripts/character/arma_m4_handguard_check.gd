extends Node3D
## Offline visual regression, using the actual candidate preview, inventory and character rig.
const Session := preload("res://games/duckov/scripts/character/arma_bench_session.gd")
const Visual := preload("res://games/duckov/scripts/character/arma_bench_visual.gd")
const Bench := preload("res://games/duckov/scenes/gunsmith.tscn")
const RhsArt := preload("res://games/duckov/data/visuals/arma_rig_pilot/m4_bench_art/m4_workbench.tres")
var session := Session.new()
var art := Visual.new()
var panel
var checks := 0
var failed := false

func _ready() -> void:
	call_deferred("_run")

func _test(ok: bool, context: String) -> bool:
	checks += 1
	if not ok:
		failed = true
		push_error("[m4-handguard] " + context)
	return ok

func _faces(mesh: Mesh) -> int:
	var n := 0
	for i in mesh.get_surface_count():
		n += mesh.surface_get_array_index_len(i) / 3
	return n

func _state(committed: Resource, displayed: Resource, hover: bool, optic: bool) -> bool:
	var actual := []  # Count meshes actually visible; ignoring names would miss the fallback renderer.
	for child in panel._preview_model.get_children():
		if child is MeshInstance3D and child.is_visible_in_tree() and (child.get_meta("preview_mount","") == "handguard" or child == panel._ghost):
			actual.append(child.mesh)
	var label := str(displayed.id) if displayed != null else "factory"
	if displayed!=null and str(displayed.id)!=Session.GUARD:
		var ref: AABB=RhsArt.factory_handguard.pose * RhsArt.factory_handguard.mesh.get_aabb()
		var fitted: Dictionary=RhsArt.handguard_row(displayed)
		var part: AABB=fitted.pose * fitted.mesh.get_aabb()
		if not _test(absf(part.position.z-ref.position.z)<0.015 and part.size.z<ref.size.z*1.8, "source scale or rear edge "+label):return false
	var expected_mesh: Mesh = RhsArt.handguard_row(displayed).get("mesh")
	if not _test(actual.size() == 1 and actual[0] == expected_mesh, "workbench " + label):return false
	if not _test((panel._ghost != null) == hover, "candidate lifecycle " + label):return false
	var rig = art.rigs.M4A1
	var core: MeshInstance3D = rig.weapon.find_child("RHS_RF01",true,false)
	var flat: MeshInstance3D = art.attachments.m4_plastic_flat
	if not _test(core.visible == (not optic) and flat.visible == optic, "core selection"):return false
	for phase in [0.0, 0.36, 1.0]:
		art.actor("M4A1",phase)
		var factory: MeshInstance3D = rig.weapon.find_child("RHS_A32",true,false)
		var fitted: MeshInstance3D = art.attachments.guard
		var mesh: Mesh = RhsArt.handguard_row(committed).get("mesh")
		if not _test(factory.is_visible_in_tree() != fitted.is_visible_in_tree() and factory.is_visible_in_tree() == (committed == null), "character shell count " + label):return false
		var shown: Mesh = factory.mesh if committed == null else fitted.mesh
		if not _test(shown == mesh or (committed == null and _faces(shown) == _faces(mesh)), "character uses selected shell " + label):return false
	return true

func _run() -> void:
	var lab := ProjectSettings.globalize_path("res://").path_join("../WarducksAnimationLab").simplify_path()
	if not _test(session.setup(self), "session") or not _test(art.setup(self,session,lab.path_join("collection/items"),lab.path_join("armory_validation/assets")), "art"):get_tree().quit(2);return
	var layer = Bench.instantiate()
	add_child(layer)
	panel = layer.get_node("Panel")
	panel.setup(session.w,session.inv)
	if not _test(panel.open_data(session.builds.M4A1.data,session.inv,session.stacks.M4A1), "open build"):get_tree().quit(2);return
	# Counts from the source triangle difference. Also catches cover geometry rebaked inside the core.
	if not _test(_faces(RhsArt.body_mesh_named(false,"RHS_RF01")) == 7311 and _faces(RhsArt.body_mesh_named(true,"m4_plastic_flat")) == 5169 and _faces(RhsArt.candidate(Session.GUARD).mesh) == 6248, "factory and rail separation"):get_tree().quit(2);return
	var ids := ["hg_ar_quad_10","hg_ar_quad_13","hg_ar_quad_15","hg_ar_mlok_10","hg_ar_mlok_13","hg_ar_mlok_15"]
	for optic in [false,true]:
		if optic:
			if not _test(session.mount("M4A1","optic",Session.DOT,true,"test optic").ok,"equip optic"):break
		art.sync()
		panel._rebuild_preview()
		panel._choose_slot(Session.WD.SlotType.SPECIAL,"handguard")
		if not _state(null,null,false,optic):break
		var previous: Resource=null
		for id: String in ids:
			var item: Resource=Session.Registry.attachment_by_id(id)
			if not _test(item != null,"registered "+id):break
			if session.count(id)==0:session.inv.backpack.add(Session.Items.item_for_attachment(item),1)
			var before: Dictionary=session.view()
			panel._show_node_ghost(item,panel._current_node())
			if not _state(previous,item,true,optic):break
			panel._clear_preview()
			if not _state(previous,previous,false,optic) or not _test(before==session.view(),"hover mutated inventory"):break
			if not _test(panel._attach_node(item),"install "+id):break
			art.sync()
			if not _state(item,item,false,optic):break
			previous=item
		if failed:break
		if not _test(panel._detach_node(),"remove handguard"):break
		art.sync()
		if not _state(null,null,false,optic):break
	if not failed:
		_flat_preview()
	if not failed:print("[m4-handguard] PASS candidates=6 optic_states=2 phases=3 checks=",checks)
	get_tree().quit(2 if failed else 0)

func _flat_preview() -> void:
	var slots:=Session.WD.SlotType.SPECIAL
	var package: Resource=Session.Registry.weapon_by_id("m4")
	var item: Resource=Session.Registry.attachment_by_id(Session.GUARD)
	# The regular registry M4 uses legacy slots; this path has no modular node ID.
	if not _test(package.assembly_profile==null and panel.open_data(package,session.inv), "regular M4 flat UI"):return
	var before: Dictionary=session.view()
	panel._show_ghost(item,slots)
	var count:=0
	for child in panel._preview_model.get_children():
		if child is MeshInstance3D and child.is_visible_in_tree() and (child==panel._ghost or child.get_meta("preview_mount","")=="handguard"):
			count+=1
	if not _test(count==1 and panel._ghost!=null and panel._ghost.mesh==RhsArt.candidate(Session.GUARD).mesh,"flat UI single preview shell"):return
	panel._clear_preview()
	var stock=panel._preview_model.get_node_or_null("RHS_A32")
	_test(stock!=null and stock.is_visible_in_tree() and session.view()==before,"flat UI cancel preserves factory/inventory")
