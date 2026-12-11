extends Node3D
## Field presentation only. The avatar, weapon timer, inventory and hit boxes stay authoritative.
const Pose := preload("res://games/duckov/data/visuals/arma_rig_pilot/m4_bench_art/field_pose.scn")
const Slots := preload("res://games/duckov/scripts/weapon_defs.gd")
const Exterior := preload("res://games/duckov/data/visuals/arma_rig_pilot/m4_bench_art/m4_workbench.tres")
const PartArt := preload("res://games/duckov/scripts/attachment_exterior.gd")
const MountFit := preload("res://games/duckov/scripts/gunsmith_fit_catalog.gd")
const Aligner := preload("res://games/duckov/scripts/weapon_aim_aligner.gd")
const PropDrop := preload("res://games/duckov/scripts/character/field_prop_drop.gd")
const Handoff := preload("res://games/duckov/scripts/character/field_prop_handoff.gd")
var handoff
var outgoing_drop := PropDrop.new()
var aligner := Aligner.new()
var skeleton: Skeleton3D
var spine := -1
var wrist := -1
var shot_hold := 0.0
var shot_focus := Vector3.ZERO
var archived_seat := Transform3D.IDENTITY
var avatar
var weapon
var original: Node3D
var pose: Node3D
var motion: AnimationPlayer
var shells: Array[MeshInstance3D] = []
var bound_build: RefCounted
var dirty := true
var supported := false
var walking_clock := 0.0
var was_reloading := false
var before_mag := 0
var seated := 0
var loaded_path := ""
var loaded_actor_skin := ""
var port: Marker3D

func bind(unit) -> void:
	avatar = unit
	weapon = unit.get_weapon()
	weapon.presented_pose = self
	original = unit.get_node("ModelPivot")
	weapon.weapon_changed.connect(_changed)
	weapon.build_changed.connect(_changed)
	process_priority = 10

func _changed(_build) -> void:
	dirty = true
	if is_instance_valid(weapon):
		weapon.set_presented_muzzle(null)

func _prepare(path: String, actor_skin: String) -> bool:
	var base: Node3D = Pose.instantiate()
	if path != "":
		var scene := load(path) as PackedScene
		if scene == null:
			base.free()
			return false
		pose = scene.instantiate()
		base.get_node("Traveler").reparent(pose,false)
		base.free()
	else:
		pose = base
	add_child(pose)
	motion = pose.get_node("Motion")
	motion.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	skeleton = pose.find_children("*","Skeleton3D",true,false)[0]
	if not actor_skin.is_empty():
		var body := skeleton.get_node_or_null("Traveler") as MeshInstance3D
		var variant := load(actor_skin) as ArrayMesh
		if body == null or variant == null or body.mesh.get_surface_count() != variant.get_surface_count():
			push_error("Incompatible Traveler skin: " + actor_skin)
			_release_pose()
			return false
		# The baked variant contains geometry only. Keep the actor's own materials
		# and existing Skin on its original Skeleton3D; never mutate the shared mesh.
		for surface in body.mesh.get_surface_count():
			body.set_surface_override_material(surface,body.get_active_material(surface))
		body.mesh = variant
	loaded_actor_skin = actor_skin
	spine = skeleton.find_bone("spine1")
	wrist = skeleton.find_bone("righthand")
	if pose.has_node("Fresh/Prop"):
		# The clip keys the holders. A copy taken from the hidden reserve at
		# phase zero must never keep a second, unanimated visibility gate.
		pose.get_node("Old/Prop").show()
		pose.get_node("Fresh/Prop").show()
		motion.play("idle")
		motion.seek(0.0,true)
		archived_seat = pose.get_node("Gun").global_transform.affine_inverse() * pose.get_node("Old").global_transform
		if pose.has_meta("display_source"):
			archived_seat=pose.get_meta("rest_feed")
	if path == "":
		for i in 2:
			var mesh := MeshInstance3D.new()
			shells.append(mesh)
			pose.add_child(mesh)
	loaded_path = path
	return true

func _release_pose() -> void:
	weapon.set_presented_muzzle(null)
	if is_instance_valid(pose):
		pose.hide()
		pose.queue_free()
	pose = null
	motion = null
	port = null
	shells.clear()
	original.show()
	was_reloading = false
	seated = 0
	shot_hold = 0.0
	outgoing_drop.reset()
	handoff=null

func _add_port(gun: Node3D, at: Vector3) -> void:
	port = Marker3D.new()
	port.name = "FieldPort"
	port.position = at
	gun.add_child(port)

func _tip(part: MeshInstance3D) -> Vector3:
	var box := part.get_aabb()
	var point := box.get_center()
	point.z = box.end.z
	return part.transform * point

func _rebuild_archived(build, gun: Node3D) -> void:
	var old := gun.get_node_or_null("EquippedParts")
	if old != null:
		gun.remove_child(old)
		old.queue_free()
	var mounted := Node3D.new()
	mounted.name = "EquippedParts"
	gun.add_child(mounted)
	var art: Resource = build.data.workbench_visual
	if art != null and art.has_method("part_view"):
		var at: Vector3 = build.data.muzzle_offset
		for slot: int in build.data.get_slots():
			var part: Resource = build.get_attachment(slot)
			var node: MeshInstance3D = art.part_view(build.data,slot,part,null,build)
			if slot == Slots.SlotType.MAGAZINE:
				if not pose.has_node("Old/Prop") or node == null:
					if node != null: node.free()
					continue
				for path: String in ["Old/Prop","Fresh/Prop"]:
					var prop := pose.get_node(path) as MeshInstance3D
					prop.mesh = node.mesh
					prop.transform = archived_seat.affine_inverse() * node.transform
				node.free()
			elif node != null:
				mounted.add_child(node)
				if slot == Slots.SlotType.MUZZLE:
					at = _tip(node)
		_add_port(mounted,at)
		return
	if build.data.field_without_mag != null:
		for name_ in ["Old/Prop","Fresh/Prop"]:
			var prop := pose.get_node(name_) as MeshInstance3D
			if not prop.has_meta("stock_mesh"):
				prop.set_meta("stock_mesh",prop.mesh)
			prop.mesh = prop.get_meta("stock_mesh")
			var skin := prop.get_node_or_null("EquippedMagazine")
			if skin != null:
				prop.remove_child(skin)
				skin.queue_free()
	var at: Vector3 = build.data.muzzle_offset
	for slot in build.attachments:
		var att = build.attachments[slot]
		if att == null:
			continue
		var socket: Transform3D = build.data.get_socket(slot)
		var managed := MountFit.managed(build)
		var model := MountFit.part_view(build,att) if managed else PartArt.part(att,build.data,socket)
		if not managed and model == null and att.mesh != null:
			model = MeshInstance3D.new()
			model.name = att.id
			model.mesh = att.mesh
			model.transform = att.mount_transform(socket)
		if model != null:
			if slot == Slots.SlotType.MAGAZINE and build.data.field_without_mag != null:
				var seat: Transform3D = pose.get_meta("rest_feed")
				model.transform = seat.affine_inverse() * model.transform
				model.name = "EquippedMagazine"
				for name_ in ["Old/Prop","Fresh/Prop"]:
					var prop := pose.get_node(name_) as MeshInstance3D
					prop.mesh = null
					prop.add_child(model.duplicate() if name_ == "Old/Prop" else model)
				continue
			mounted.add_child(model)
			if slot == Slots.SlotType.MUZZLE:
				at = _tip(model)
	_add_port(mounted,at)

func _rebuild(build) -> void:
	bound_build = build
	dirty = false
	var gun: Node3D = pose.get_node("Gun")
	if not loaded_path.is_empty():
		_rebuild_archived(build,gun)
		return
	for n in gun.get_children():
		gun.remove_child(n)
		n.queue_free()
	Exterior.draw(gun, build, null)
	for node in gun.get_children():
		if str(node.get_meta("preview_mount","")) in [str(Slots.SlotType.MAGAZINE),"magazine"]:
			gun.remove_child(node)
			node.queue_free()
	var mag = build.get_attachment(Slots.SlotType.MAGAZINE)
	var row: Dictionary = Exterior.candidate(mag.id if mag != null else Exterior.default_magazine)
	for shell in shells:
		shell.mesh = row.get("mesh")
	var tip_mesh := gun.get_node_or_null("RHS_A16") as MeshInstance3D
	var at: Vector3 = _tip(tip_mesh) if tip_mesh != null else Exterior.marker_for_slot(Slots.SlotType.MUZZLE,build.data.muzzle_offset)
	_add_port(gun,at)

func _covered(build) -> bool:
	if build != null and not build.data.field_motion_asset.is_empty():
		return true
	if build == null or build.data.workbench_visual != Exterior:
		return false
	# Never silently hide an attachment for which this appearance has no matching visual.
	for part in build.mounted_list():
		if MountFit.managed(build):
			continue
		if not Exterior.options.has(part.id) and not Exterior.is_handguard(part):
			return false
	return true

func _process(delta: float) -> void:
	if not is_instance_valid(weapon):
		return
	var build = weapon.get_build()
	var refresh: bool = dirty or bound_build != build
	if refresh:
		supported = _covered(build)
		bound_build = build
		dirty = false
		if supported:
			if pose != null and (loaded_path != build.data.field_motion_asset or loaded_actor_skin != build.data.field_actor_skin):
				_release_pose()
			if pose == null:
				supported = _prepare(build.data.field_motion_asset,build.data.field_actor_skin)
			if supported:
				_rebuild(build)
				# A fitted magazine can replace Old/Prop's mesh with a mesh below
				# EquippedMagazine. Refresh its geometry and costume pocket together.
				var prior_deep:=false
				if handoff!=null and not handoff.is_tube:
					prior_deep=handoff.deep_reserve
					if is_instance_valid(handoff.socket):handoff.socket.hide();handoff.socket.queue_free()
					handoff=null
				var packet:=str(build.data.id) if str(build.data.id) in ["a3_kozlice","a3_zubr"] else ""
				if handoff==null and (loaded_path=="" or pose.has_node("Fresh/Prop") or build.data.loose_shell_reload or not packet.is_empty()):
					var is_tube:bool=build.data.loose_shell_reload or not packet.is_empty()
					var skin:MeshInstance3D=null if is_tube else shells[0] if loaded_path=="" else pose.get_node("Old/Prop")
					var seat:=archived_seat
					motion.play("idle");motion.seek(0,true)
					if loaded_path=="":
						seat=pose.get_node("Gun").global_transform.affine_inverse()*pose.get_node("Old").global_transform
					handoff=Handoff.new()
					if handoff.attach(pose,skeleton,skin,seat,aligner,is_tube,pose.get_meta("display_contact",Vector3.ZERO),packet,str(build.data.id)):
						handoff.deep_reserve=prior_deep
					else:handoff=null
	var use: bool = supported and not (weapon.is_holstered() or avatar.is_dead() or avatar.is_downed() or avatar.is_riding() or avatar.is_dodging())
	if not use:
		if pose != null and pose.visible:
			weapon.set_presented_muzzle(null)
			pose.hide()
			original.show()
		was_reloading = false
		outgoing_drop.reset()
		return
	pose.show()
	original.hide()
	weapon.set_presented_muzzle(port)
	rotation.y = avatar.get_facing_yaw()
	var moving: bool = avatar.get_speed() > 0.15
	var reload_: bool = weapon.is_reloading()
	if handoff!=null:handoff.sync_reserve(weapon.get_reserve())
	if reload_ and not was_reloading:
		before_mag = weapon.get_ammo()
		outgoing_drop.reset()
	if was_reloading and not reload_ and weapon.get_ammo() > before_mag:
		seated = 1 - seated
		if handoff!=null and not handoff.is_tube:
			handoff.deep_reserve=true
		if loaded_path.is_empty():
			var prev:=shells[1-seated]
			prev.hide()
			var spare:=shells[seated].duplicate(0) as MeshInstance3D
			pose.add_child(spare)
			shells[1-seated]=spare
			prev.queue_free()
		elif pose.has_node("Old/Prop"):
			# The accepted mesh becomes the incumbent; keep the discarded object
			# off the belt. Subsequent reserves originate inside the costume pouch.
			var old_skin := pose.get_node("Old/Prop")
			var new_skin := pose.get_node("Fresh/Prop")
			var spare:=new_skin.duplicate(0) as Node3D
			old_skin.get_parent().remove_child(old_skin)
			old_skin.queue_free()
			new_skin.reparent(pose.get_node("Old"),false)
			pose.get_node("Fresh").add_child(spare)
			motion.clear_caches()
	was_reloading = reload_
	if not reload_:outgoing_drop.reset()
	shot_hold = maxf(0.0, shot_hold - delta)
	walking_clock = fposmod(walking_clock + delta * clampf(avatar.get_speed() / 1.8, 0.4, 3.0), 1.0)
	var clip := ("walk_reload" if moving else "reload") if reload_ else ("walk" if moving else "idle")
	var phase: float = weapon.reload_progress() if reload_ else (walking_clock if moving else 0.0)
	if bound_build.data.loose_shell_reload and handoff!=null:
		# The base posture stays stable; the support arm cycles once per shell.
		clip="walk" if moving else "idle"
		phase=walking_clock if moving else 0.0
	if motion.current_animation!=clip:motion.play(clip)
	motion.seek(phase * motion.current_animation_length, true)
	var camera := get_viewport().get_camera_3d()
	var inspecting:bool=camera != null and camera.get_meta(&"inspect_unit",0)==avatar.get_instance_id()
	if is_instance_valid(port) and (shot_hold>0. or avatar.is_aiming() or inspecting):
		var correction:=1.0
		if reload_ and not bound_build.data.loose_shell_reload:
			correction=1.-smoothstep(0.,.12,phase)+smoothstep(.88,1.,phase)
		if correction>.0001:
			_align_visible(shot_focus if shot_hold>0. else weapon.presentation_target(port.global_position),correction)
	if handoff!=null and handoff.is_tube:
		handoff.present_rounds(reload_,phase if handoff.native_packet else weapon.loose_round_progress())
	elif handoff!=null and loaded_path=="":
		var seat:Transform3D=pose.get_node("Gun").global_transform*handoff.seated_local
		handoff.present_pair(shells[seated],shells[1-seated],seat,reload_,phase,weapon.reload_duration(),outgoing_drop,avatar.global_position.y)
	elif pose.has_node("Fresh/Prop"):
		if handoff!=null:
			handoff.present_pair(pose.get_node("Old"),pose.get_node("Fresh"),pose.get_node("Gun").global_transform*archived_seat,reload_,phase,weapon.reload_duration(),outgoing_drop,avatar.global_position.y)

func prepare_visible_shot() -> void:
	if pose == null or not pose.is_visible_in_tree() or port == null:
		return
	shot_focus = weapon.presentation_target(port.global_position)
	shot_hold = 0.26
	_process(0.0)

func _align_visible(target: Vector3, weight:=1.0) -> void:
	if spine < 0 or wrist < 0:
		return
	var gun: Node3D = pose.get_node("Gun")
	var dir := gun.global_basis.z
	var wish := target - port.global_position
	if wish.length_squared() < .000001:return
	target=port.global_position+dir.normalized().slerp(wish.normalized(),weight)*wish.length()
	wish=target-port.global_position
	var gap := angle_difference(atan2(dir.x,dir.z),atan2(wish.x,wish.z))
	if absf(gap)>PI/4.0:
		rotate_y(gap-clampf(gap,-PI/4.0,PI/4.0))
	skeleton.force_update_all_bone_transforms()
	var h := skeleton.global_transform * skeleton.get_bone_global_pose(wrist)
	var xf := h.affine_inverse() * gun.global_transform
	aligner.align_upper_body(skeleton,spine,wrist,xf,Basis.IDENTITY,gun.to_local(port.global_position),target)
	var change := (skeleton.global_transform * skeleton.get_bone_global_pose(wrist)) * h.affine_inverse()
	# Seats, clothing and hands are evaluated after the authored gun and chest.
	gun.global_transform = change * gun.global_transform

