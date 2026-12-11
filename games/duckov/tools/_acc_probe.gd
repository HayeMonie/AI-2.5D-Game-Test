extends SceneTree
## 一次性诊断：把几个典型配件装到 M4 上，看结算后的属性 / 模型到底变没变。
## 用法: godot --headless --path <proj> --script res://games/duckov/tools/_acc_probe.gd

func _initialize() -> void:
	var w := WeaponRegistry.weapon_by_id("m4")
	var build := WeaponRegistry.build_weapon(w)
	var bare := build.resolve()
	print("[acc] 空枪 sound=%.1f scatter_factor=%.2f scatter_hip=%.2f move=%.2f dist=%.0f" % [
		bare.sound_range, bare.scatter_factor, bare.scatter_hip,
		bare.move_speed_multiplier, bare.bullet_distance])
	_try(build, "muzzle_ar_sil_1", bare)
	_try(build, "muzzle_ar_rec_1", bare)
	_try(build, "muzzle_sht_sil_1", bare)
	_visual_check()
	quit(0)


func _try(build: GunBuild, id: String, bare: WeaponStats) -> void:
	var att := WeaponRegistry.attachment_by_id(id)
	if att == null:
		print("[acc] %s: 注册表里没有" % id)
		return
	var ok := build.attach(att)
	var s := build.resolve()
	var line := "%s fits=%s mesh=%s sound %.1f->%.1f sca_f %.2f->%.2f recoil_v %.2f->%.2f recoil_h %.2f->%.2f move %.2f->%.2f"
	print("[acc] " + line % [
		id, str(ok), str(att.mesh != null), bare.sound_range, s.sound_range,
		bare.scatter_factor, s.scatter_factor, bare.recoil_v, s.recoil_v,
		bare.recoil_h, s.recoil_h, bare.move_speed_multiplier, s.move_speed_multiplier])
	build.detach(int(att.slot))


## 装上去之后枪身上到底有没有多出网格。
func _visual_check() -> void:
	var packed := load("res://games/duckov/scenes/weapon.tscn") as PackedScene
	var w := packed.instantiate() as Weapon
	root.add_child(w)
	var attach_root := w.get_node_or_null("Model/Attach")
	print("[acc] 初始挂点子节点=%d" % attach_root.get_child_count())
	var att := WeaponRegistry.attachment_by_id("muzzle_ar_sil_1")
	w.attach(att)
	print("[acc] 装消音器后挂点子节点=%d 名字=%s 网格=%s" % [
		attach_root.get_child_count(),
		str(attach_root.get_children().map(func(n: Node) -> String: return n.name)),
		str((attach_root.get_child(0) as MeshInstance3D).mesh != null)])
	w.detach(int(att.slot))
	print("[acc] 拆掉后挂点子节点=%d" % attach_root.get_child_count())
