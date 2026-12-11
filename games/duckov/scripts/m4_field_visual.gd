extends Node3D
## Warducks Field M4: cosmetic meshes only. All placements are asset-local.
## Bind to the stable item root; never attach an inventory mesh to a character bone.
const Defs := preload("res://games/duckov/scripts/weapon_defs.gd")
const MagHand := preload("res://games/duckov/scripts/m4_mag_hand_pose.gd")
const Exterior := preload("res://games/duckov/scripts/attachment_exterior.gd")
const StockMag := preload("res://games/duckov/data/visuals/m4_field/A06.res")
const ShortMag := preload("res://games/duckov/data/visuals/m4_field/A06B.res")
const Stock := Defs.SlotType.STOCK
const Mag := Defs.SlotType.MAGAZINE
const BaseBySlot := {Defs.SlotType.SCOPE: "A07", Defs.SlotType.MUZZLE: "A08F", Defs.SlotType.TACTICAL: "A08S"}

## This M4-specific skin replaces the generic mesh for one already obtainable stock.
static func owns_attachment_mesh(slot: int, item: Variant) -> bool:
	return slot == Stock and item != null and item.id == "stock_all_mov_1"

static func preview_variant_id(slot: int, item: Variant) -> String:
	if owns_attachment_mesh(slot, item) or (slot == Stock and item != null and item.mesh == null):
		return "A03B"
	return "A06B" if slot == Mag and item != null and item.mesh == null else ""
var _style: MeshInstance3D
var _clip: MeshInstance3D       # Installed at the start of this take.
var _reserve: MeshInstance3D    # Incoming; this same node becomes _clip on completion.
var _extra: MeshInstance3D      # Second physical prop; created once per equipped M4.
var _mag_enabled := true
var _seat_pose := Transform3D.IDENTITY
var _released := false
var _exit_world := Transform3D.IDENTITY
var _exit_side := Vector3.ZERO
var _ch_neutral := Vector3.ZERO
var _ch_tween: Tween
var _skel: Skeleton3D
var _grip := MagHand.new()
var _pelvis := -1
var _thigh := -1
var _reload_last := false
var _last_phase := 0.0
var _exterior_mag: Mesh
var _exterior_path := ""

func _ready() -> void:
	_ch_neutral = $A09.position
	_choose_mag(false)
	set_process(false)

func _choose_mag(alt: bool, enabled: bool = true) -> void:
	var style := ($A06B if alt else $A06) as MeshInstance3D
	if _style == style and _mag_enabled == enabled:
		return
	_style = style
	_mag_enabled = enabled
	_seat_pose = $A01/MagSeat.transform
	$A06.hide()
	$A06B.hide()
	_clip = _style
	_reserve = _extra
	if _extra != null:
		_prepare_extra()
	_reset_mag()

func _prepare_extra() -> void:
	_extra.mesh = _style.mesh
	(_extra.get_node("MagGrip") as Node3D).transform = (_style.get_node("MagGrip") as Node3D).transform
	if _exterior_mag != null:
		_apply_mag_skin(_extra)
		return
	# Only this instance gets the khaki shell; the underlying mesh and shared materials stay intact.
	var shell := _style.mesh.surface_get_material(0).duplicate() as StandardMaterial3D
	shell.albedo_color = Color("#bbab72")
	_extra.set_surface_override_material(0, shell)

func _apply_mag_skin(carrier: MeshInstance3D) -> void:
	var shell := carrier.get_node_or_null("Exterior") as MeshInstance3D
	if _exterior_mag == null:
		if shell != null:
			carrier.remove_child(shell)
			shell.queue_free()
		return
	if carrier.mesh != null and carrier.get_surface_override_material_count() > 0:
		carrier.set_surface_override_material(0, null)
	carrier.mesh = null
	if shell == null:
		shell = MeshInstance3D.new()
		shell.name = "Exterior"
		carrier.add_child(shell)
	shell.mesh = _exterior_mag
	var fit: Dictionary = get_meta(&"visual_mag_fit") if has_meta(&"visual_mag_fit") else {}
	shell.transform = Exterior.fitted_magazine_local(_exterior_mag, fit)
	shell.set_meta("exterior_path", _exterior_path)

func apply_build(build: Variant, moving := true) -> void:
	var stock: Variant = build.get_attachment(Stock) if build != null else null
	var mag: Variant = build.get_attachment(Mag) if build != null else null
	var stock_shell := Exterior.display_mesh(stock, "m4")
	var show_stock_b: bool = stock != null and stock_shell == null and (stock.mesh == null or owns_attachment_mesh(Stock, stock))
	var new_mesh := Exterior.display_mesh(mag, "m4")
	var next_shell: Mesh = new_mesh if moving else null
	var changed := next_shell != _exterior_mag
	_exterior_mag = next_shell
	_exterior_path = Exterior.path_for(mag.id,"m4") if mag != null else ""
	if changed:
		$A06.mesh = StockMag
		$A06B.mesh = ShortMag
		_apply_mag_skin($A06)
		if _extra != null:
			_apply_mag_skin(_extra)
	var show_mag_b: bool = mag != null and new_mesh == null and mag.mesh == null
	_choose_mag(show_mag_b, mag == null or show_mag_b or _exterior_mag != null)
	if changed:
		if _extra != null: _prepare_extra()
		_reset_mag()
	$A03.visible = stock == null
	$A03B.visible = show_stock_b
	for slot in BaseBySlot:
		var item: Variant = build.get_attachment(slot) if build != null else null
		get_node(NodePath(BaseBySlot[slot])).visible = item == null or (item.mesh == null and Exterior.display_mesh(item, "m4") == null)

func set_patrol_preview(on: bool) -> void:
	# Editor/display-only comparison; does not alter an equipped GunBuild.
	$A03.visible = not on
	$A03B.visible = on
	_choose_mag(on)

func animate_handle_visual() -> void:
	# Optional inspection/animation-channel test. Not triggered by firing.
	if _ch_tween != null:
		_ch_tween.kill()
	var handle := $A09 as Node3D
	handle.position = _ch_neutral
	_ch_tween = create_tween().set_trans(Tween.TRANS_SINE)
	_ch_tween.tween_property(handle, "position", _ch_neutral + Vector3(0,0,-0.028), 0.18)
	_ch_tween.tween_property(handle, "position", _ch_neutral, 0.22)

func _reset_mag() -> void:
	if _clip != null:
		_clip.transform = _seat_pose
		_clip.visible = _mag_enabled
	if _reserve != null:
		_reserve.hide()
	_released = false
	_reload_last = false

func bind_actor(skeleton: Skeleton3D) -> void:
	if _skel == skeleton:
		return
	_reset_mag()
	_skel = skeleton
	_grip.bind(skeleton)
	if _skel == null:
		return
	_pelvis = _skel.find_bone("pelvis")
	_thigh = _skel.find_bone("thigh_l")
	if _extra == null:
		_extra = _style.duplicate(0) as MeshInstance3D
		_extra.name = "MagazineTwin"
		_extra.hide()
		add_child(_extra)
		_reserve = _extra
		_prepare_extra()

func finish_reload_visual() -> void:
	# Called by the weapon's successful completion, never by a guessed last animation frame.
	if _reserve != null and _mag_enabled:
		var outgoing := _clip
		_clip = _reserve
		_reserve = outgoing
	_reset_mag()

func _hip_point() -> Vector3:
	return _skel.to_global(_skel.get_bone_global_pose(_pelvis).origin)

func _body_side(hip: Vector3) -> Vector3:
	var side := _skel.to_global(_skel.get_bone_global_pose(_thigh).origin) - hip
	side.y = 0.0
	return side.normalized()

func sample_reload(active: bool, phase: float, solver: Variant, bones: Array[int]) -> void:
	if not active or not _mag_enabled or not is_visible_in_tree() or _reserve == null or not is_instance_valid(_skel) or _pelvis < 0 or _thigh < 0:
		if _reload_last:
			_reset_mag()
		return
	if _reload_last and phase < _last_phase:
		_reset_mag()
	_reload_last = true
	_last_phase = phase
	var hip := _hip_point()
	var side := _body_side(hip)
	if side.is_zero_approx():
		return
	var installed := global_transform * _seat_pose
	var forward := side.cross(Vector3.UP)
	# The second mesh stays at the character's hip until the hand reaches it.
	var pocket := Transform3D(Basis(side, Vector3.UP, forward), hip + side * 0.185 + forward * 0.045 + Vector3.UP * 0.035)
	var carry := smoothstep(0.30, 0.70, phase)
	var pose := pocket.interpolate_with(installed, carry)
	pose.origin += (side * 0.065 + forward * 0.045) * sin(PI * carry)
	_reserve.global_transform = pose
	_reserve.show()

	_grip.apply(_skel, bones, solver, _reserve, _style == $A06B, phase)

	if phase < 0.37:
		_clip.transform = _seat_pose
		return
	if not _released:
		_exit_world = installed
		_exit_side = -side
		_released = true
	# Old prop departs in world space, independently of the incoming hand and of later weapon turns.
	var u := clampf((phase - 0.37) / 0.48, 0.0, 1.0)
	var falling := _exit_world
	falling.origin += Vector3.DOWN * (0.32 * u + 1.65 * u * u) + _exit_side * (0.18 * u)
	falling.basis = Basis(_exit_world.basis.x.normalized(), 1.3 * u) * _exit_world.basis
	_clip.global_transform = falling
	_clip.visible = u < 1.0

func appearance_anchor(path: NodePath) -> Vector3:
	var node := get_node(path) as Node3D
	return to_local(node.global_position)

static func append_workbench(preview: Node3D, packed: PackedScene, build: Variant, override_mat: Material) -> void:
	var art := packed.instantiate() as Node3D
	preview.add_child(art)
	art.call("apply_build", build, false)
	# The workbench fits directly to child MeshInstances; retain transforms and original PBR surfaces.
	for child in art.get_children():
		var mesh := child as MeshInstance3D
		if mesh == null:
			continue
		var tr := art.transform * mesh.transform
		art.remove_child(mesh)
		preview.add_child(mesh)
		mesh.transform = tr
		if mesh.name in [&"A03", &"A03B"]:
			mesh.set_meta("preview_mount", str(Stock))
		elif mesh.name in [&"A06", &"A06B"]:
			mesh.set_meta("preview_mount", str(Mag))
		else:
			for slot in BaseBySlot:
				if str(mesh.name) == BaseBySlot[slot]:
					mesh.set_meta("preview_mount", str(slot))
					break
		if override_mat != null:
			mesh.material_override = override_mat
	preview.remove_child(art)
	art.queue_free()

