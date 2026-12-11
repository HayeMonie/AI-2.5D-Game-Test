class_name VehicleTurretVisual
extends Node3D
## V-44 ｜ 车载挂点的炮塔 / 枪架视觉与后坐表现。
##
## `vehicle.gd` 里挂点现在还只是个空 Node3D（`Muzzle`）：开火时它按射向转
## （`try_fire_hardpoint()` 里那行 `_muzzle.rotation.y = ...`），但没人看得见。
## 这一层给它补上程序化网格（回转座圈 / 防盾 / 观瞄 / 枪管 / 炮口），并在
## `hardpoint_fired` 时让枪管沿射向反方向短促后移再回位。
##
## 为什么挂到 `Muzzle` 下面而不是自己每帧追射向：父节点的旋转是白拿的 ——
## 枪管朝哪、子弹就朝哪（子弹起点就是 `_muzzle.global_position`），
## 表现和弹道天然一致，不需要再同步一遍角度。
##
## 网格是程序化 Box / Cylinder（跟 `vehicle.gd` 的 `_box` / `_cyl` 同一套写法），
## 真模型档位（`def["turret_model"]`）直接挂 GLB；后坐 / 炮口闪光 / 损坏下坠
## 仍然作用在同一个 `_slide` 上，程序化与真模型共用一套表现逻辑。
##
## 挂点症状（V-18）从 `vehicle_damage.gd` 现读：warn 档后坐更大更飘（枪架松了），
## dead 档枪管耷拉 —— 只读不写，不碰那两个文件。
const VehicleDamage := preload("res://games/duckov/scripts/vehicle/vehicle_damage.gd")
const VehicleBody := preload("res://games/duckov/scripts/vehicle/vehicle_body.gd")

## ⚠ 这个文件不改 `vehicle.gd` / `vehicle_damage.gd` 一行：挂点节点按名字找
## （`Muzzle`），开火事件走现成的 `hardpoint_fired` 信号。

## 挂在 `Muzzle` 下的节点名（一台车只挂一个）
const NODE_NAME := "TurretVisual"

# ---------------------------------------------------------------- 后坐参数

## 后坐位移（米）：枪管沿射向反方向（-Z）后移多少。
## 0.12 m ≈ 一拳深，俯视 25 m 镜头下看得见、又不至于像整门炮在滑。
const RECOIL_DIST := 0.12
## 后坐上仰（度）：枪管后移时顺带抬一点，看着像"顶"了一下。
const RECOIL_PITCH_DEG := 3.5
## 回位速度（1/秒）：`RECOIL_RECOVER` 秒走完全程的倒数 —— 1/6 ≈ 0.17 s 复位。
## 比射速间隔短得多（`interval_for()` 里 RPM 600 的间隔是 0.1 s 量级），
## 所以连发时是"一下一下"的，不会糊成一条。
const RECOIL_RECOVER := 6.0
## 回位速度的参考射速（RPM）。真实射速越快的枪，后坐回位越快：
## `rate = RECOIL_RECOVER × clamp(rpm / RECOIL_RPM_REF, 0.25, 3.0)`
const RECOIL_RPM_REF := 600.0
## 炮口闪光时长（秒）：一闪就灭，不给连发留重影
const FLASH_TIME := 0.05
## 枪管轴心比 `Muzzle` 锚点低多少（Muzzle 在车体上方 0.55 m，
## 座圈要落回车顶那块，不然整门炮浮在半空）
const DROP := 0.10
## V-18 warn 档（挂点受损但还能打）：后坐幅度 ×1.35 —— 枪架松了，顶得更狠
const WARN_RECOIL_MUL := 1.35
## warn 档每发的随机抖动（±15%）：同一把枪一下重一下轻，看着就是"卡涩不顺畅"
const WARN_JITTER := 0.15
## V-18 dead 档（硬点被打废）：枪管耷拉多少度。dead 档根本打不响
## （`vehicle.gd` 在发 `hardpoint_fired` 之前就 return false 了），
## 所以这是"硬点废了"唯一能被看见的样子。
const DEAD_DROOP_DEG := 12.0

# ---------------------------------------------------------------- 状态

## 后坐进度 1 → 0（1 = 刚击发，0 = 已回位）
var _kick := 0.0
var _flash_left := 0.0
var _rpm := RECOIL_RPM_REF

var _slide: Node3D = null      # 会动的那一截：枪管 + 炮口
var _flash: MeshInstance3D = null
var _host: Node = null         # 那台 Vehicle（只用来接信号 / 取档位）
## V-18：0 = 正常 / 1 = warn / 2 = dead（每次开火 / 每次同步时现读）
var _mount := 0
## 本发后坐的幅度倍率（warn 档被放大并带抖动）
var _amp := 1.0
## dead 档枪管的下坠角（弧度），叠在 `_apply()` 上
var _droop := 0.0

# ---------------------------------------------------------------- V-28 全回转炮塔
##
## E3（射界 ≥ 180°，现表只有装甲运兵车）的挂点不再是"开火那一下才转过去"的枪架，
## 而是一座**和车身解耦的炮塔**：
##   * 状态是**世界朝向** `turret_yaw`（弧度，yaw = atan2(x, z)，和 `Vehicle.heading()`
##     同一个口径）。车身转弯时它不动 —— 每个物理帧把 `Muzzle` 的局部转角重算成
##     `turret_yaw - heading`，看起来就是炮塔"钉"在世界方向上，车在底下转；
##   * 瞄准只改 `target_yaw`，炮塔按 `slew_deg()`（度/秒）的回转上限追过去；
##   * 弹道一致：射手（`player.gd`）和自动副驾都按 `fire_dir()` 开火 —— 炮管现在
##     指哪就打哪，不是准星指哪就打哪。`try_fire_hardpoint()` 里那行
##     `_muzzle.rotation.y = ...` 写进去的正好是同一个角，两边天然对得上。
## 只在本节点上存状态，不往 `vehicle.gd` 加字段；非 E3 档位（皮卡 E2 / 越野 E1）
## `_turret` 为 false，这一整段不生效，行为与 V-27 完全一致。

## 回转速度上限（度/秒）。90°/s ≈ 2 秒转半圈：比人转身慢、比车掉头快，
## 车身急转时炮塔跟得住，敌人从背后冒出来时要等一下 —— "炮塔有分量"的手感来源。
## 可被 `data/tuning/vehicle_crew.tres` 的 `turret_slew_deg` 覆盖（走 `VehicleCrew.crew_num`）。
const TURRET_SLEW_DEG := 90.0
## 自动副驾"对准了才开火"的容差（度）：炮管离目标方向这么近以内才扣扳机
const TURRET_FIRE_TOL_DEG := 4.0
## C4 ｜ 炮塔 GLB 轮廓钳制：按车体 AABB 把炮塔包围盒收进车体轮廓，
## 免得全回转 90° 附近导弹舱越出车体。`turret_fit_ratio` 可按档位配，
## 1.0 = 完全贴边（不留越出），放大它才允许放宽。
const TURRET_FIT_RATIO := 1.0
## 缩放上限：1.0 = 只缩不放；档位可用 `turret_scale_max` 覆盖。
const TURRET_SCALE_MAX := 1.0

const VehicleCrewX := preload("res://games/duckov/scripts/vehicle/vehicle_crew.gd")

## 这一座是不是全回转炮塔（setup 时按射界定）
var _turret := false
## 炮塔当前世界朝向 / 目标世界朝向（弧度）
var turret_yaw := 0.0
var target_yaw := 0.0

## C4 ｜ 真模型炮塔的 GLB 实例与局部包围盒（相对 Muzzle 枢轴）。
var _model_inst: Node3D = null
var _model_box := AABB()
## 炮塔枢轴在车体局部的 (x, z)：算"会不会越出车体轮廓"要把它加回去。
var _model_pivot := Vector2.ZERO
## 车体水平半尺寸 (width/2, length/2)
var _body_half := Vector2.ZERO
var _flash_base := Vector3.ZERO
## V-49：整车 GLB 自带炮塔时，直接驱动模型里的偏航节点与枪管顶端锚点。
var _glb_yaw_node: Node3D = null
var _barrel_tip: Node3D = null
var _fit_ratio := TURRET_FIT_RATIO
var _scale_max := TURRET_SCALE_MAX


# ---------------------------------------------------------------- 对外

## 给这台车补上（或找回）挂点视觉。条件不满足（没挂点 / 找不到 Muzzle / 车已毁）
## 返回 null —— 调用方不用自己判。**重复调用是幂等的**：已经有就直接返回旧的。
static func ensure(v: Node) -> VehicleTurretVisual:
	if v == null or not is_instance_valid(v):
		return null
	if not v.has_method("has_hardpoint") or not bool(v.call("has_hardpoint")):
		return null
	if bool(v.get("destroyed")):
		return null
	var m := muzzle_of(v)
	if m == null:
		return null
	var old := m.get_node_or_null(NODE_NAME) as VehicleTurretVisual
	if old != null and is_instance_valid(old):
		return old
	var vis := VehicleTurretVisual.new()
	vis.name = NODE_NAME
	m.add_child(vis)
	vis.setup(v)
	return vis


## 挂点锚点（那台车的 `Muzzle`）。按名字找，不碰 `vehicle.gd` 的私有字段。
static func muzzle_of(v: Node) -> Node3D:
	if v == null or not is_instance_valid(v):
		return null
	var m := v.get_node_or_null("Muzzle") as Node3D
	if m != null and is_instance_valid(m):
		return m
	# 兜底：万一以后挂点挪进子节点（`find_child` 的 owned 传 false ——
	# 运行期 add_child 出来的节点没有 owner，用默认 true 会找不到）
	return v.find_child("Muzzle", true, false) as Node3D


## 让后坐节奏跟上这把枪的射速（RPM）。没调就按 `RECOIL_RPM_REF` 走。
func set_rpm(rpm: float) -> void:
	_rpm = maxf(rpm, 1.0)


## 建网格 + 接开火信号。通常由 `ensure()` 调，不用手动调。
func setup(v: Node) -> void:
	_host = v
	var def := {}
	if v != null and "def" in v:
		def = v.get("def") as Dictionary
	_prepare_glb_turret(v)
	_build(def)
	# 开火事件走现成信号：手动开火 / 自动副驾开火都覆盖得到
	if v != null and v.has_signal("hardpoint_fired") \
			and not v.is_connected("hardpoint_fired", _on_fired):
		v.connect("hardpoint_fired", _on_fired)
	# 没人开火时不占每帧的处理预算，击发时再打开（回位后自己关掉）
	set_process(false)
	refresh_mount()
	# V-28：全回转炮塔出厂朝车头，之后就和车身各走各的
	_turret = is_full_turret(v)
	if _turret:
		turret_yaw = wrapf(float(v.call("heading")), -PI, PI)
		target_yaw = turret_yaw
	set_physics_process(_turret)


# ---------------------------------------------------------------- V-28 炮塔 · 对外

## 这台车的挂点是不是全回转炮塔（射界 ≥ 180°）
static func is_full_turret(v: Node) -> bool:
	if v == null or not is_instance_valid(v):
		return false
	if not v.has_method("has_hardpoint") or not bool(v.call("has_hardpoint")):
		return false
	return v.has_method("hardpoint_arc_deg") and float(v.call("hardpoint_arc_deg")) >= 180.0


## 这台车的炮塔（不是全回转 / 视觉还没挂上 → null）
static func turret_of(v: Node) -> VehicleTurretVisual:
	var m := muzzle_of(v)
	if m == null:
		return null
	var t := m.get_node_or_null(NODE_NAME) as VehicleTurretVisual
	if t == null or not is_instance_valid(t) or not t._turret:
		return null
	return t


## V-49：整车 GLB 自带炮塔 —— 找到模型里的偏航节点，按网格 AABB 在枪管
## 顶端建一个 BarrelTip 锚点（子弹 / 枪口特效共用）。无 GLB 炮塔时全部为 null。
func _prepare_glb_turret(v: Node) -> void:
	_glb_yaw_node = null
	_barrel_tip = null
	if v == null or not is_instance_valid(v):
		return
	# The fitted fleet owns its pivot (including suspension and network interpolation).
	if "rig" in v and v.get("rig") != null:
		_barrel_tip = v.get("rig").turret_tip as Node3D
		return
	var mesh := v.find_child("APC_Turret", true, false) as MeshInstance3D
	if mesh == null or mesh.mesh == null:
		return
	var yaw := mesh.get_parent() as Node3D
	if yaw != null and yaw.name == "Turret_Yaw":
		_glb_yaw_node = yaw
	var box := mesh.mesh.get_aabb()
	var tip := Node3D.new()
	tip.name = "BarrelTip"
	mesh.add_child(tip)
	# 炮塔网格在自身局部沿 -Z 伸出炮管（父节点已烘焙 180° 朝车头）；
	# 取 -Z 端点、AABB 中心高，得到枪管顶端。
	tip.position = Vector3(box.position.x + box.size.x * 0.5,
		box.position.y + box.size.y * 0.5, box.position.z)
	_barrel_tip = tip


## 枪管顶端世界坐标；没有整车 GLB 炮塔时返回 null（旧档位保持原逻辑）。
static func barrel_tip_position(v: Node) -> Variant:
	var t := turret_of(v)
	if t == null or t._barrel_tip == null \
			or not is_instance_valid(t._barrel_tip):
		return null
	return t._barrel_tip.global_position


## 射手 / 自动副驾的瞄准输入：只改目标朝向，炮塔自己按回转上限追。没有炮塔的车无操作。
static func aim_turret(v: Node, dir: Vector3) -> void:
	var t := turret_of(v)
	if t != null:
		t.aim_at(dir)


## 实际开火方向：有炮塔 → 炮管此刻的世界方向；没有 → 原样返回（E1 / E2 走 V-27 钳制）
static func fire_dir(v: Node, wanted: Vector3) -> Vector3:
	var t := turret_of(v)
	return t.world_dir() if t != null else wanted


## 炮管对准目标朝向没有（没有炮塔的车恒 true，不挡 E1 / E2 的开火）
static func turret_ready(v: Node, tol_deg := TURRET_FIRE_TOL_DEG) -> bool:
	var t := turret_of(v)
	return t == null or t.aim_error_deg() <= tol_deg


func aim_at(dir: Vector3) -> void:
	var flat := Vector3(dir.x, 0.0, dir.z)
	if flat.length_squared() < 0.000001:
		return
	target_yaw = atan2(flat.x, flat.z)


## 回转上限（度/秒）：tuning 表优先，没配回出厂值
func slew_deg() -> float:
	var did := str(_host.get("def_id")) if _host != null and is_instance_valid(_host) else ""
	return VehicleCrewX.crew_num("turret_slew_deg", did, TURRET_SLEW_DEG)


## 炮管此刻的世界方向（水平）
func world_dir() -> Vector3:
	return Vector3(sin(turret_yaw), 0.0, cos(turret_yaw))


## 炮管离目标朝向还差几度
func aim_error_deg() -> float:
	return absf(rad_to_deg(wrapf(target_yaw - turret_yaw, -PI, PI)))


## 推进一步：按回转上限追目标，再把 `Muzzle` 的局部转角摆成"世界朝向 - 车头"。
## 由 `_physics_process` 每帧调（跑在车体之后：父节点先处理，heading 已是本帧的值）。
func step_turret(delta: float) -> void:
	if not _turret or _host == null or not is_instance_valid(_host):
		return
	if bool(_host.get("destroyed")):
		set_physics_process(false)
		return
	var max_step := deg_to_rad(slew_deg()) * maxf(delta, 0.0)
	var diff := wrapf(target_yaw - turret_yaw, -PI, PI)
	turret_yaw = wrapf(turret_yaw + clampf(diff, -max_step, max_step), -PI, PI)
	var m := get_parent() as Node3D
	if m != null:
		m.rotation.y = wrapf(turret_yaw - float(_host.call("heading")), -PI, PI)
		# V-49：整车 GLB 自带的炮塔网格也跟着准星转（它不在 Muzzle 子树里）。
		if _glb_yaw_node != null and is_instance_valid(_glb_yaw_node):
			_glb_yaw_node.rotation.y = m.rotation.y
		# C4：转到当前角度后按车体轮廓收一次缩放（朝车头时通常正好 1.0，
		# 侧向才需要缩；所以静态包围盒断言不受影响）。
		_fit_turret(m.rotation.y)


func _physics_process(delta: float) -> void:
	step_turret(delta)


## V-18 挂点症状现读一遍（warn 后坐更大更飘 / dead 枪管耷拉）。
## 由 `ensure()` 与 `VehicleAutoGun._sync_visuals()` 每 0.5 s 调一次 ——
## 挂点是在开车途中被打坏的，得让它在半秒内看得出来。
func refresh_mount() -> void:
	_mount = 0
	# ⚠ 这里原来写成 `VehicleDamage.has_method(...) / .call(...)` —— 那俩是实例方法，
	# preload 出来的脚本（以及它注册的全局类名）上不能这么调，直接编译不过；
	# 而 vehicle.gd 会 preload 本文件，结果整个载具模块连带加载失败。
	# `mount_level()` 本来就是静态函数，直接调；没挂点的车它自己返回 0。
	if _host != null and is_instance_valid(_host):
		_mount = VehicleDamage.mount_level(_host)
	_droop = deg_to_rad(DEAD_DROOP_DEG) if _mount >= 2 else 0.0
	_apply(_kick)


# ---------------------------------------------------------------- 后坐

func _on_fired(_vehicle = null) -> void:
	_kick = 1.0
	# warn 档（枪架松了）：顶得更狠，而且每发轻重不一
	_amp = WARN_RECOIL_MUL * randf_range(1.0 - WARN_JITTER, 1.0 + WARN_JITTER) \
		if _mount == 1 else 1.0
	_flash_left = FLASH_TIME
	if _flash != null:
		_flash.visible = true
	set_process(true)


func _process(delta: float) -> void:
	if _slide == null:
		set_process(false)
		return
	if _flash_left > 0.0:
		_flash_left -= delta
		if _flash_left <= 0.0 and _flash != null:
			_flash.visible = false
	if _kick <= 0.0:
		_apply(0.0)
		set_process(false)
		return
	_kick = maxf(_kick - _recover_rate() * delta, 0.0)
	_apply(_kick)


## 射速越快回位越快：慢机枪是"咚——"，快机枪是"哒哒哒"
func _recover_rate() -> float:
	return RECOIL_RECOVER * clampf(_rpm / RECOIL_RPM_REF, 0.25, 3.0)


func _apply(k: float) -> void:
	# -Z 是枪口的反面（+Z 是射向，子弹就沿这条飞）
	_slide.position.z = -RECOIL_DIST * _amp * k
	# 后坐上仰 + dead 档的枪管下坠（`_droop` 为正），两件事叠在同一根轴上
	_slide.rotation.x = -deg_to_rad(RECOIL_PITCH_DEG) * _amp * k + _droop


func _exit_tree() -> void:
	if _host != null and is_instance_valid(_host) \
			and _host.is_connected("hardpoint_fired", _on_fired):
		_host.disconnect("hardpoint_fired", _on_fired)
	_host = null


# ---------------------------------------------------------------- 网格

## 程序化搭一门炮：座圈 / 防盾 / 观瞄 / 枪管。
## 尺寸按档位的 length / width 推（跟 `_build_visual()` 同一个口径）。
func _build(def: Dictionary) -> void:
	# V-48 ｜ 整车 GLB 已自带炮塔时不叠一层程序化枪架：只留空的 Slide 承接
	# 后坐 / 回位逻辑，Muzzle / 弹道 / 全回转火力链路全部不变。
	# 下游 _flash 与 _model_inst 的空值都有守卫，_apply() 只需要 _slide 存在。
	if not bool(def.get("turret_visual", true)):
		_slide = Node3D.new()
		_slide.name = "Slide"
		add_child(_slide)
		# V-49：枪口闪光挂在整车 GLB 的枪管顶端，随炮塔偏航一起走。
		if _barrel_tip != null and is_instance_valid(_barrel_tip):
			var flash := _box(Vector3(0.18, 0.18, 0.18),
				Color(1.0, 0.92, 0.62), Vector3.ZERO)
			flash.name = "MuzzleFlash"
			flash.visible = false
			_barrel_tip.add_child(flash)
			_flash = flash
			_flash_base = flash.position
		return
	# 真模型炮塔：GLB 的枢轴已经烘焙在炮塔座圈底部中心，直接挂到 Muzzle 下。
	# 模型加载失败时继续走下面的程序化炮塔 —— 火力不能因为美术缺失而消失。
	var model_path := str(def.get("turret_model", ""))
	if model_path != "":
		var ps := load(model_path) as PackedScene
		if ps == null:
			push_error("[vehicle] 炮塔模型加载失败，回退程序化炮塔: %s" % model_path)
		else:
			var inst := ps.instantiate()
			if inst != null:
				_slide = Node3D.new()
				_slide.name = "Slide"
				add_child(_slide)
				_slide.add_child(inst)
				# 导入器只给内嵌 StandardMaterial3D，把项目 shader 的外部材质按网格名绑回去。
				VehicleBody.apply_model_materials(inst, def)
				# C4：先量出 GLB 的局部包围盒、读好档位配置，再按当前朝向收一次缩放。
				# 缩放只作用在模型实例上，后坐 / 回转 / 弹道仍走原来那一套。
				_model_inst = inst as Node3D
				_model_box = _aabb_of_model(_model_inst)
				_fit_ratio = clampf(float(def.get("turret_fit_ratio", TURRET_FIT_RATIO)), 0.1, 4.0)
				_scale_max = clampf(float(def.get("turret_scale_max", TURRET_SCALE_MAX)), 0.1, 4.0)
				_body_half = Vector2(float(def.get("width", 1.8)) * 0.5,
					float(def.get("length", 3.2)) * 0.5)
				var hpd := def.get("hardpoint", {}) as Dictionary
				var pivot: Variant = hpd.get("muzzle", Vector3.ZERO)
				if pivot is Vector3:
					_model_pivot = Vector2((pivot as Vector3).x, (pivot as Vector3).z)
				var tip: Variant = hpd.get("tip", Vector3(0.0, 0.0, 1.0))
				var flash_pos := Vector3(0.0, 0.0, 1.0)
				if tip is Vector3:
					flash_pos = tip
				_flash = _box(Vector3(0.18, 0.18, 0.18), Color(1.0, 0.92, 0.62),
					flash_pos + Vector3(0.0, 0.0, 0.12))
				_flash.visible = false
				_slide.add_child(_flash)
				_flash_base = _flash.position
				_fit_turret(0.0)
				return

	var l := float(def.get("length", 3.2))
	var w := float(def.get("width", 1.8))
	var pal := def.get("palette", {}) as Dictionary
	var hi_c := pal.get("hi", Color(0.6, 0.7, 0.9)) as Color
	var lo_c := pal.get("lo", Color(0.2, 0.3, 0.5)) as Color
	var dark := Color(0.12, 0.12, 0.14)
	var ring_r := clampf(w * 0.16, 0.22, 0.42)
	var barrel_l := clampf(l * 0.22, 0.5, 1.2)

	# 回转座圈：不随后坐动（转的是整座，不是枪）
	add_child(_cyl_z(ring_r, 0.16, lo_c, Vector3(0.0, -DROP, 0.0)))
	# 防盾
	add_child(_box(Vector3(ring_r * 1.6, 0.24, 0.28), hi_c, Vector3(0.0, 0.02, 0.08)))
	# 观瞄盒（车长席标记的那双"眼睛"就长在这儿，朝射向）
	add_child(_box(Vector3(0.08, 0.10, 0.22), dark, Vector3(ring_r * 0.55, 0.22, 0.16)))

	_slide = Node3D.new()
	_slide.name = "Slide"
	add_child(_slide)
	_slide.add_child(_cyl_z(0.055, barrel_l, dark, Vector3(0.0, 0.0, barrel_l * 0.5)))
	_slide.add_child(_box(Vector3(0.11, 0.11, 0.14), dark,
		Vector3(0.0, 0.0, barrel_l + 0.07)))
	# 炮口闪光：平时藏起来，击发闪 FLASH_TIME 秒
	_flash = _box(Vector3(0.18, 0.18, 0.18), Color(1.0, 0.92, 0.62),
		Vector3(0.0, 0.0, barrel_l + 0.18))
	_flash.visible = false
	_slide.add_child(_flash)


## C4 ｜ 量出 GLB 子树在自身局部空间的合并 AABB（不依赖进场景树 / 世界变换）。
static func _aabb_of_model(root: Node3D) -> AABB:
	if root == null:
		return AABB()
	var boxes: Array = []
	_collect_boxes(root, Transform3D.IDENTITY, boxes)
	var out := AABB()
	for i in boxes.size():
		out = (boxes[i] as AABB) if i == 0 else out.merge(boxes[i] as AABB)
	return out


static func _collect_boxes(node: Node, xform: Transform3D, out: Array) -> void:
	var t := xform
	if node is Node3D:
		t = xform * (node as Node3D).transform
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		out.append(t * (node as MeshInstance3D).mesh.get_aabb())
	for c in node.get_children():
		_collect_boxes(c, t, out)


## C4 ｜ 按车体 AABB 钳制炮塔缩放：把 GLB 的水平包围盒绕枢轴转到当前朝向，
## 求相对车体中心的最大 |x| / |z|，越出轮廓就整体缩小（只缩不放，上限可配）。
## 炮口闪光跟着缩，免得留在缩小后的炮管外面。
func _fit_turret(yaw: float) -> void:
	if _model_inst == null or _model_box.size == Vector3.ZERO:
		return
	var c := _model_box.get_center()
	var h := _model_box.size * 0.5
	var cs := cos(yaw)
	var sn := sin(yaw)
	# 绕 Y 轴转过 yaw 之后：中心 (cx, cz)、水平半尺寸 (hx, hz)
	var cx := c.x * cs + c.z * sn
	var cz := -c.x * sn + c.z * cs
	var hx := absf(h.x * cs) + absf(h.z * sn)
	var hz := absf(h.x * sn) + absf(h.z * cs)
	# `_model_pivot` 的 .y 存的是车体 z；枢轴不随炮塔旋转，只加一次。
	var max_x := absf(_model_pivot.x + cx) + hx
	var max_z := absf(_model_pivot.y + cz) + hz
	var s := minf(_scale_max, 1.0)
	if max_x > 0.001:
		s = minf(s, _body_half.x * _fit_ratio / max_x)
	if max_z > 0.001:
		s = minf(s, _body_half.y * _fit_ratio / max_z)
	s = clampf(s, 0.1, _scale_max)
	_model_inst.scale = Vector3(s, s, s)
	if _flash != null:
		_flash.position = _flash_base * s


func _mat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.75
	return m


## 跟 `vehicle.gd` 的 `_box()` 同一套写法
func _box(size: Vector3, color: Color, pos: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	mi.material_override = _mat(color)
	mi.position = pos
	return mi


## 圆柱默认沿 Y 轴，`rotation.x = PI/2` 把它放倒成沿 +Z（射向）。
## （`vehicle.gd` 的 `_cyl()` 转的是 Z 轴，那是给车轮当轴用的。）
func _cyl_z(radius: float, height: float, color: Color, pos: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var c := CylinderMesh.new()
	c.top_radius = radius
	c.bottom_radius = radius
	c.height = height
	mi.mesh = c
	mi.material_override = _mat(color)
	mi.position = pos
	mi.rotation.x = PI * 0.5
	return mi
