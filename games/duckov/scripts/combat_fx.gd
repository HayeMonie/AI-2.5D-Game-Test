class_name CombatFX
extends RefCounted
## 射击特效工厂：弹着火花、羽毛、抛壳、飘字。全部程序化生成，不依赖外部资源。
## 所有特效都挂在当前主场景下，主场景销毁时自动一起清理。

const FX_ITEM := preload("res://games/duckov/scripts/fx_item.gd")
## 测试与诊断计数：远端弹道生成次数、最近一次飘字的实际数值。
## 正式逻辑不依赖它们，但联机回归可以据此判断"另一端真的看到了"。
static var tracer_count := 0
static var last_damage_number := 0.0


## ---------- 公共入口 ----------


## 命中硬表面：星芒闪光 + 火花 + 烟尘 + 冲击环 + 弹孔。
##
## 分五层，每层都要过 `FxLib.spend()` 的令牌桶；画质档会把烟 / 弹孔 / 环 / 点光
## 整层关掉，低配机器上仍保留"闪一下 + 几颗火星"的可读性。
## `collider` 只用来判断"是不是静态关卡"——人物和可击物不贴弹孔。
static func impact(pos: Vector3, normal: Vector3, color: Color,
		material_kind := "default", collider: Node = null) -> void:
	var parent := _root()
	if parent == null:
		return
	var up := normal.normalized() if normal.length_squared() > 0.0001 else Vector3.UP
	var prof := _surface_profile(material_kind, color)
	var tint: Color = prof["color"]

	# ① 星芒闪光：0.09 s 的极短亮斑，负责"打中了"的第一眼
	if FxLib.spend(1.0):
		# 载体活 IMPACT_LIFE（F-29 的"弹着存活"口径），但画面只在头 0.09 s 亮，
		# 之后是透明空壳 —— 这样手感表改了时长，整组弹着的生命周期跟着走。
		var life_i := maxf(FeelTuning.IMPACT_LIFE, 0.02)
		var flash := _spawn(parent, pos + up * 0.02, life_i)
		var quad := MeshInstance3D.new()
		var qm := QuadMesh.new()
		qm.size = Vector2(0.72, 0.72) * float(prof["flash"])
		quad.mesh = qm
		var fm := FxLib.sprite_material(FxLib.TEX_STAR, tint, 3.4)
		quad.material_override = fm
		flash.add_child(quad)
		_face_normal(quad, up)
		flash.setup(life_i, func(t: float, _d: float) -> void:
			var k := clampf(t * life_i / 0.09, 0.0, 1.0)
			quad.scale = Vector3.ONE * lerpf(1.35, 0.45, k)
			fm.albedo_color = Color(tint.r, tint.g, tint.b, 1.0 - k)
		)

	# ①b 光晕：拿一张大柔光贴片假装"照亮了周围一圈"，替掉原来那盏一次性点光 ——
	# 每发都新建 OmniLight3D 会改光源数量，触发着色器变体切换，实测最大帧飙到 241 ms。
	if FxLib.spend(0.5):
		var halo := _spawn(parent, pos + up * 0.012, 0.12)
		var hq := MeshInstance3D.new()
		var hm_mesh := QuadMesh.new()
		hm_mesh.size = Vector2(1.35, 1.35) * float(prof["flash"])
		hq.mesh = hm_mesh
		var hm := FxLib.sprite_material(FxLib.TEX_GLOW, tint, 0.9)
		hq.material_override = hm
		halo.add_child(hq)
		halo.setup(0.12, func(t: float, _d: float) -> void:
			hq.scale = Vector3.ONE * lerpf(0.8, 1.5, t)
			hm.albedo_color = Color(tint.r, tint.g, tint.b, 0.55 * (1.0 - t))
		)

	# ② 冲击环：只有极高画质开，一眼能看出"打在硬东西上"
	if bool(FxLib.param("ring", false)) and FxLib.spend(1.0):
		var ring := _spawn(parent, pos + up * 0.015, 0.18)
		var rq := MeshInstance3D.new()
		var rm_mesh := QuadMesh.new()
		rm_mesh.size = Vector2(0.40, 0.40) * float(prof["flash"])
		rq.mesh = rm_mesh
		var rm := FxLib.sprite_material(FxLib.TEX_RING, tint, 2.2)
		rq.material_override = rm
		ring.add_child(rq)
		_face_normal(rq, up)
		ring.setup(0.18, func(t: float, _d: float) -> void:
			rq.scale = Vector3.ONE * lerpf(0.7, 1.6, t)
			rm.albedo_color = Color(tint.r, tint.g, tint.b, (1.0 - t) * 0.45)
		)

	# ③ 火花：按材质给速度和颜色，金属最炸
	var sparks := int(FxLib.param("sparks", 6))
	if sparks > 0 and FxLib.spend(1.0):
		_spark_burst(parent, pos, up, tint, sparks, prof)

	# ④ 烟尘：高画质才有
	if bool(FxLib.param("smoke", false)) and bool(prof["smoke"]) and FxLib.spend(1.0):
		_dust_puff(parent, pos, up, prof["smoke_color"] as Color,
			float(prof["smoke_size"]), up)

	# ⑤ 弹孔：只贴静态关卡，上限由画质档决定
	if float(prof["hole"]) > 0.0 and collider is StaticBody3D and FxLib.spend(0.5):
		_bullet_hole(pos, up, float(prof["hole"]))

## 枪口余烟：开火后从枪口飘出的一小团，寿命与流速按画质档走。
static func muzzle_smoke(pos: Vector3, dir: Vector3, color: Color) -> void:
	if not bool(FxLib.param("smoke", false)):
		return
	var parent := _root()
	if parent == null or not FxLib.spend(0.5):
		return
	var fwd := dir.normalized() if dir.length_squared() > 0.0001 else Vector3.FORWARD
	_dust_puff(parent, pos + fwd * 0.06, fwd,
		Color(color.r * 0.85 + 0.12, color.g * 0.85 + 0.12, color.b * 0.85 + 0.12, 0.42),
		0.26, fwd)


## 受击血花：红色液滴在固定寿命内下落、淡出。独立于鸭羽毛特效。
static func blood(pos: Vector3, normal: Vector3) -> void:
	var parent := _root()
	if parent == null:
		return
	var life := maxf(FeelTuning.BLOOD_LIFE, 0.05)
	for i in 7:
		var body := FX_ITEM.new() as FxItem
		parent.add_child(body)
		body.global_position = pos
		var bit := MeshInstance3D.new()
		var mesh := SphereMesh.new()
		mesh.radius = randf_range(0.025, 0.052)
		mesh.height = mesh.radius * 2.0
		mesh.radial_segments = 5
		mesh.rings = 3
		bit.mesh = mesh
		bit.material_override = _solid_material(Color(0.78, 0.06, 0.055))
		body.add_child(bit)
		var velocity := (normal + Vector3(randf_range(-0.9, 0.9),
			randf_range(0.2, 1.2), randf_range(-0.9, 0.9))).normalized() \
			* randf_range(1.3, 3.5)
		body.setup(life, func(t: float, d: float) -> void:
			velocity.y -= 8.0 * d
			body.global_position += velocity * d
			var mat := bit.material_override as StandardMaterial3D
			if mat != null:
				mat.albedo_color.a = 1.0 - t
		)


## 局部受击顿帧：只冻结被命中的角色，不暂停整个世界或联机模拟。
## WeakRef 避免目标在计时结束前死亡时留下失效 lambda 捕获。
static func hitstop(target: Node, duration: float) -> void:
	if target == null or not is_instance_valid(target) or duration <= 0.0:
		return
	var host := target
	while host != null and not (host is Node3D):
		host = host.get_parent()
	if host == null:
		return
	var tree := host.get_tree()
	if tree == null:
		return
	var old_mode := int(host.get_meta(&"hitstop_mode", host.process_mode))
	var ticket := int(host.get_meta(&"hitstop_ticket", 0)) + 1
	host.set_meta(&"hitstop_mode", old_mode)
	host.set_meta(&"hitstop_ticket", ticket)
	host.process_mode = Node.PROCESS_MODE_DISABLED
	var weak: WeakRef = weakref(host)
	tree.create_timer(duration, true).timeout.connect(func() -> void:
		var n := weak.get_ref() as Node
		if n == null or not is_instance_valid(n) or int(n.get_meta(&"hitstop_ticket", 0)) != ticket:
			return
		n.process_mode = int(n.get_meta(&"hitstop_mode", Node.PROCESS_MODE_INHERIT))
		n.remove_meta(&"hitstop_mode")
		n.remove_meta(&"hitstop_ticket")
	)


## 命中目标：一小撮飞散的绒毛。
static func feathers(pos: Vector3, normal: Vector3, color: Color, count: int) -> void:
	var parent := _root()
	if parent == null:
		return
	for i in count:
		var dir := (normal + Vector3(randf_range(-0.8, 0.8), randf_range(0.4, 1.1), randf_range(-0.8, 0.8))).normalized()
		var speed := randf_range(1.6, 3.4)
		var bit := MeshInstance3D.new()
		var m := SphereMesh.new()
		m.radius = randf_range(0.035, 0.06)
		m.height = m.radius * 3.0
		m.radial_segments = 4
		m.rings = 2
		bit.mesh = m
		bit.material_override = _solid_material(color)
		var vel := dir * speed
		var spin := Vector3(randf_range(-8.0, 8.0), randf_range(-8.0, 8.0), randf_range(-8.0, 8.0))
		var body := FX_ITEM.new() as FxItem
		parent.add_child(body)
		body.global_position = pos
		body.add_child(bit)
		body.setup(randf_range(0.6, 1.0), func(t: float, d: float) -> void:
			vel.y -= 9.0 * d
			body.global_position += vel * d
			body.rotate_x(spin.x * d)
			body.rotate_y(spin.y * d)
			var mat := bit.material_override as StandardMaterial3D
			if mat != null:
				mat.albedo_color = Color(color.r, color.g, color.b, 1.0 - t * t)
		)


## 抛壳：从枪机侧向弹出，落地后淡出。
static func casing(pos: Vector3, side: Vector3, color: Color) -> void:
	var parent := _root()
	if parent == null:
		return
	var body := FX_ITEM.new() as FxItem
	parent.add_child(body)
	body.global_position = pos
	var shell := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(0.022, 0.022, 0.05)
	shell.mesh = box
	shell.material_override = _solid_material(color)
	body.add_child(shell)
	var vel := side * randf_range(1.4, 2.4) + Vector3(0.0, randf_range(1.4, 2.2), 0.0)
	var spin := Vector3(randf_range(-12.0, 12.0), randf_range(-12.0, 12.0), randf_range(-12.0, 12.0))
	# F-29：弹壳寿命走手感表（默认 1.1 s），表里改了这里跟着改。
	body.setup(maxf(FeelTuning.CASING_LIFE, 0.05), func(t: float, d: float) -> void:
		vel.y -= 12.0 * d
		body.global_position += vel * d
		body.rotate_x(spin.x * d)
		body.rotate_z(spin.z * d)
		if t > 0.7:
			var mat := shell.material_override as StandardMaterial3D
			if mat != null:
				mat.albedo_color = Color(color.r, color.g, color.b, 1.0 - (t - 0.7) / 0.3)
	)
	# 抛壳口补一缕短烟：高画质档才有，弹壳"刚蹦出来"那一下更实
	if bool(FxLib.param("casing_smoke", false)) and FxLib.spend(0.25):
		var puff := _spawn(parent, pos, 0.18)
		var pq := MeshInstance3D.new()
		var pmesh := QuadMesh.new()
		pmesh.size = Vector2(0.10, 0.10)
		pq.mesh = pmesh
		var pm := FxLib.smoke_material(FxLib.TEX_SMOKE, Color(0.78, 0.78, 0.78, 0.30))
		pq.material_override = pm
		puff.add_child(pq)
		var drift := side * 0.25 + Vector3.UP * 0.30
		puff.setup(0.18, func(t: float, d: float) -> void:
			puff.global_position += drift * d
			pq.scale = Vector3.ONE * lerpf(0.6, 1.7, t)
			pm.albedo_color = Color(0.78, 0.78, 0.78, 0.30 * (1.0 - t))
		)


## 飘字伤害数字：普通白、暴击黄、头部暴击橙红。
static func damage_number(pos: Vector3, amount: float, crit: bool, head: bool) -> void:
	# U-12 辅助项：设置里关掉伤害数字就整条不生成
	if not SettingsStore.damage_numbers:
		return
	# 客户端本地命中远端玩家时还没有权威结算值，先不发 0；
	# 服务器 `_cli_pvp_hit_result` 会用真实 `final_damage` 再生成一次。
	if amount <= 0.0:
		return
	var parent := _root()
	if parent == null:
		return
	last_damage_number = amount
	var body := FX_ITEM.new() as FxItem
	parent.add_child(body)
	body.global_position = pos + Vector3(randf_range(-0.18, 0.18), 0.0, randf_range(-0.18, 0.18))
	var label := Label3D.new()
	label.text = "%d" % maxi(1, int(round(amount)))
	label.font_size = 72
	label.pixel_size = 0.004
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.modulate = Color(1.0, 0.32, 0.22) if (crit and head) else (Color(1.0, 0.86, 0.24) if crit else Color(1.0, 1.0, 1.0))
	if head and not crit:
		label.modulate = Color(1.0, 0.66, 0.42)
	body.add_child(label)
	# F-30：飘字时长 / 上升高度走手感表。上升按 delta 累加而不是按帧，
	# 这样 30 fps 和 144 fps 飘一样高（原来 `* 0.016` 是"每帧固定抬一点"）。
	var life := maxf(FeelTuning.DAMAGE_NUMBER_LIFE, 0.05)
	var rise := FeelTuning.DAMAGE_NUMBER_RISE / life
	body.setup(life, func(t: float, d: float) -> void:
		body.global_position += Vector3(0.0, rise * d, 0.0)
		label.modulate = Color(label.modulate.r, label.modulate.g, label.modulate.b, 1.0 - t * t)
		var s := lerpf(1.25, 0.85, clampf(t * 4.0, 0.0, 1.0))
		label.scale = Vector3.ONE * s
	)


## 远端玩家开火的弹道：从枪口到命中点的一条短光带。
## 只做表现，不参与物理 / 伤害；服务器只广播方向，落点由各客户端自己射线求。
static func tracer_line(from: Vector3, to: Vector3, color: Color,
		width := 0.06, life := 0.18) -> void:
	if not FeelTuning.FX_TRACER_ON:
		return
	var parent := _root()
	if parent == null:
		return
	var delta := to - from
	var length := delta.length()
	if length < 0.05:
		return
	var dir := delta / length
	var body := _spawn(parent, (from + to) * 0.5, life)
	body.add_to_group(&"net_tracer")
	var line := MeshInstance3D.new()
	line.mesh = FxLib.trail_mesh()
	line.material_override = FxLib.trail_material(color)
	# 网格头部在 -Z：反向朝向让亮头落在命中点，透明尾回到枪口。
	line.transform = Transform3D(
		FxLib.basis_toward(-dir) * Basis.from_scale(Vector3(width, width, length)),
		Vector3.ZERO)
	body.add_child(line)
	body.setup(life, func(t: float, _d: float) -> void:
		line.transparency = clampf(t, 0.0, 1.0)
	)
	tracer_count += 1


## 爆炸：一圈快速膨胀的亮球 + 冲击环 + 一瞬点光 + 飞散的火花。
static func explosion(pos: Vector3, radius: float, color: Color) -> void:
	var parent := _root()
	if parent == null:
		return
	var item := _spawn(parent, pos, 0.55)
	var ball := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.5
	sphere.height = 1.0
	sphere.radial_segments = 10
	sphere.rings = 6
	ball.mesh = sphere
	ball.material_override = _additive_material(color, 2.5)
	item.add_child(ball)

	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.42
	torus.outer_radius = 0.5
	torus.rings = 24
	torus.ring_segments = 6
	ring.mesh = torus
	ring.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	ring.material_override = _additive_material(color, 1.8)
	item.add_child(ring)
	_spark_light(item, pos, color, 0.22, 14.0)

	for i in 12:
		var bit := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.05, 0.05, 0.05)
		bit.mesh = box
		bit.material_override = _solid_material(color)
		item.add_child(bit)
		var dir := Vector3(randf_range(-1.0, 1.0), randf_range(0.2, 1.0), randf_range(-1.0, 1.0)).normalized()
		var speed := randf_range(3.0, 8.0)
		bit.global_position = pos
		item.setup(0.55, func(t: float, d: float) -> void:
			bit.global_position += dir * speed * (1.0 - t) * d * 12.0
			bit.global_position.y -= 9.0 * t * d * 6.0
			var mat := bit.material_override as StandardMaterial3D
			if mat != null:
				mat.albedo_color = Color(color.r, color.g, color.b, 1.0 - t)
		)

	item.setup(0.55, func(t: float, _d: float) -> void:
		var grow := lerpf(0.5, radius * 2.2, clampf(t * 1.6, 0.0, 1.0))
		ball.scale = Vector3.ONE * grow
		ring.scale = Vector3.ONE * lerpf(0.6, radius * 2.0, clampf(t * 1.3, 0.0, 1.0))
		var m := ball.material_override as StandardMaterial3D
		if m != null:
			m.albedo_color = Color(color.r, color.g, color.b, 1.0 - t * t)
		var r := ring.material_override as StandardMaterial3D
		if r != null:
			r.albedo_color = Color(r.albedo_color.r, r.albedo_color.g, r.albedo_color.b, 1.0 - t)
	)


## 喷火器的一团火：短命的加色球，边飘边散。
static func flame_puff(pos: Vector3, color: Color) -> void:
	var parent := _root()
	if parent == null:
		return
	var item := _spawn(parent, pos, 0.30)
	var ball := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.28
	sphere.height = 0.56
	sphere.radial_segments = 6
	sphere.rings = 4
	ball.mesh = sphere
	ball.material_override = _additive_material(color, 2.0)
	item.add_child(ball)
	_spark_light(item, pos, color, 0.12, 3.0)
	var drift := Vector3(randf_range(-0.3, 0.3), randf_range(0.4, 0.9), randf_range(-0.3, 0.3))
	item.setup(0.30, func(t: float, d: float) -> void:
		item.global_position += drift * d
		ball.scale = Vector3.ONE * lerpf(0.7, 1.9, t)
		var m := ball.material_override as StandardMaterial3D
		if m != null:
			m.albedo_color = Color(color.r, color.g, color.b, 1.0 - t)
	)


## ---------- 内部工具 ----------


## 按碰撞体材质给一套弹着参数：颜色 / 闪光倍数 / 是否出烟 / 火花速度 / 弹孔大小。
static func _surface_profile(kind: String, base: Color) -> Dictionary:
	match kind:
		"metal":
			return {"color": Color(0.95, 0.97, 1.0), "flash": 1.0, "smoke": false,
				"smoke_color": Color(0.70, 0.72, 0.75, 0.42), "smoke_size": 0.46,
				"spark_speed": 8.6, "hole": 0.09}
		"wood":
			return {"color": Color(1.0, 0.74, 0.36), "flash": 1.0, "smoke": true,
				"smoke_color": Color(0.55, 0.42, 0.28, 0.45), "smoke_size": 0.52,
				"spark_speed": 5.6, "hole": 0.095}
		"stone":
			return {"color": Color(0.92, 0.88, 0.78), "flash": 1.15, "smoke": true,
				"smoke_color": Color(0.62, 0.60, 0.56, 0.50), "smoke_size": 0.62,
				"spark_speed": 6.8, "hole": 0.10}
		"soil", "dirt":
			return {"color": Color(0.86, 0.68, 0.44), "flash": 0.85, "smoke": true,
				"smoke_color": Color(0.50, 0.42, 0.32, 0.55), "smoke_size": 0.66,
				"spark_speed": 4.6, "hole": 0.11}
		"water":
			return {"color": Color(0.55, 0.82, 1.0), "flash": 0.9, "smoke": false,
				"smoke_color": Color(0.60, 0.80, 1.0, 0.40), "smoke_size": 0.46,
				"spark_speed": 3.8, "hole": 0.0}
	var c := base if base.a > 0.0 else Color(1.0, 0.86, 0.42)
	return {"color": c, "flash": 1.0, "smoke": true,
		"smoke_color": Color(c.r * 0.6, c.g * 0.6, c.b * 0.6, 0.42), "smoke_size": 0.52,
		"spark_speed": 6.2, "hole": 0.09}


## 火花：沿法线散开的细长加色条，受重力下落。朝向用"速度 + 世界上方"定死，
## 不用 billboard —— 方向性的条状物一旦 billboard 就会永远竖着，看着像漏雨。
static func _spark_burst(parent: Node, pos: Vector3, normal: Vector3, tint: Color,
		count: int, prof: Dictionary) -> void:
	var speed := float(prof["spark_speed"])
	for i in count:
		var body := FX_ITEM.new() as FxItem
		parent.add_child(body)
		body.global_position = pos
		var bit := MeshInstance3D.new()
		var q := QuadMesh.new()
		var w := FxLib.randf_range(0.06, 0.11)
		q.size = Vector2(w, w * FxLib.randf_range(2.2, 3.6))
		bit.mesh = q
		var m := FxLib.sprite_material(FxLib.TEX_SPARK, tint, 3.0, false)
		bit.material_override = m
		body.add_child(bit)
		var dir := (normal * 0.85 + Vector3(FxLib.randf_range(-0.9, 0.9),
			FxLib.randf_range(0.1, 1.1), FxLib.randf_range(-0.9, 0.9))).normalized()
		var vel := dir * speed * FxLib.randf_range(0.55, 1.25)
		bit.global_transform.basis = FxLib.basis_along(vel)
		var life := maxf(FeelTuning.IMPACT_LIFE, 0.05) * FxLib.randf_range(0.6, 1.15)
		body.setup(life, func(t: float, d: float) -> void:
			vel.y -= 16.0 * d
			body.global_position += vel * d
			m.albedo_color = Color(tint.r, tint.g, tint.b, 1.0 - t * t)
		)


## 烟尘团：面向相机的软烟，边飘边散。
static func _dust_puff(parent: Node, pos: Vector3, normal: Vector3, color: Color,
		size: float, drift: Vector3) -> void:
	var life := 0.42
	var item := _spawn(parent, pos + normal * 0.05, life)
	var puff := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2.ONE * size
	puff.mesh = q
	var m := FxLib.smoke_material(FxLib.TEX_SMOKE, color)
	puff.material_override = m
	item.add_child(puff)
	var dir := drift.normalized() if drift.length_squared() > 0.0001 else Vector3.UP
	var vel := dir * FxLib.randf_range(0.25, 0.6) + Vector3.UP * 0.35
	var base_a := color.a if color.a > 0.01 else 0.45
	item.setup(life, func(t: float, d: float) -> void:
		item.global_position += vel * d
		puff.scale = Vector3.ONE * lerpf(0.65, 2.0, t)
		m.albedo_color = Color(color.r, color.g, color.b, base_a * (1.0 - t * t))
	)


## 弹孔：贴在静态关卡表面，寿命与数量由 FeelTuning / 画质档决定。
static func _bullet_hole(pos: Vector3, normal: Vector3, size: float) -> void:
	var parent := _root()
	if parent == null:
		return
	var life := maxf(FeelTuning.FX_DECAL_LIFE, 0.5)
	var item := _spawn(parent, pos + normal * 0.012, life)
	var quad := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2.ONE * size
	quad.mesh = q
	# 贴图本身是"坑 + 亮边缘"，染太黑就成墨点了，压到中灰才看得出是个洞
	var m := FxLib.decal_material(FxLib.TEX_HOLE, Color(0.24, 0.23, 0.22, 0.72))
	quad.material_override = m
	item.add_child(quad)
	_face_normal(quad, normal, FxLib.randf_range(0.0, TAU))
	item.setup(life, func(t: float, _d: float) -> void:
		var k := clampf((t - 0.7) / 0.3, 0.0, 1.0)
		m.albedo_color = Color(0.24, 0.23, 0.22, 0.72 * (1.0 - k))
	)
	FxLib.register_decal(item)


## 让四边形（本地 +Z 为正面）朝向 `normal`，`roll` 是绕自身法线的滚转。
static func _face_normal(node: Node3D, normal: Vector3, roll := 0.0) -> void:
	var n := normal.normalized() if normal.length_squared() > 0.0001 else Vector3.UP
	var up := Vector3.UP if absf(n.dot(Vector3.UP)) < 0.98 else Vector3.FORWARD
	node.global_transform.basis = Basis.looking_at(-n, up) * Basis(Vector3(0.0, 0.0, 1.0), roll)


static func _root() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	return null if tree == null else tree.current_scene


static func _spawn(parent: Node, pos: Vector3, life: float) -> FxItem:
	var item := FX_ITEM.new() as FxItem
	# 统一挂组：预览工具与预算探针靠它数"当前有多少个特效在跑"
	item.add_to_group(&"vfx")
	parent.add_child(item)
	item.global_position = pos
	return item


static func _additive_material(color: Color, energy: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.albedo_color = color
	m.emission_enabled = true
	m.emission = color
	m.emission_energy = energy
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return m


static func _solid_material(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.roughness = 0.7
	return m


static func _spark_light(item: FxItem, pos: Vector3, color: Color, life: float, energy: float) -> void:
	var light := OmniLight3D.new()
	light.light_color = color
	light.light_energy = energy
	light.omni_range = 3.5
	light.position = Vector3.ZERO
	item.add_child(light)
	# 点光跟着 FxItem 一起被释放，这里只做亮度衰减
	var weak: WeakRef = weakref(light)
	item.get_tree().create_timer(life).timeout.connect(func() -> void:
		var live := weak.get_ref() as OmniLight3D
		if live != null and is_instance_valid(live):
			live.queue_free()
	)
