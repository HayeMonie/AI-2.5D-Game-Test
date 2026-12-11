extends Node3D
class_name Weapon
## 角色手里的枪：射速、散布、后坐、弹匣、换弹、切枪、开火模式、改枪都在这里。
##
## 手感照搬逃离鸭科夫的俯视射击模型：
## 1) 命中点落在一个以准星为顶点、水平张开的圆锥里，圆锥半角就是"散布"；
##    腰射和瞄准各有自己的一套 基础散布 / 上限 / 每发累积 / 回收速度；
## 2) 每开一枪 bloom 撑大一点，停火 scatter_recover_delay 之后按角度/秒收回；
## 3) 移动中开枪加 `move_scatter`，站着不动最准；右键瞄准收紧并放慢移速；
## 4) 后坐只做枪身回弹 + 镜头轻抖，不顶准星 —— 打不准靠散布而不是视角被抬起来；
##    后坐分两路：垂直量（recoil_v）放大每发的散布增长，水平量（recoil_h）
##    带符号攒成弹道偏移，停火后按 recoil_recover 度/秒回中 —— 准星全程不动；
## 5) 弹种是独立维度：穿甲越高伤害倍率越低，肉伤弹打无甲目标最疼；
## 6) 配件是另一层：全部加成都是一串 StatMod，先加后乘，最后夹一遍区间。
## 7) 枪口在角色右手边，所以弹道要从枪口收敛到准星那一点，而不是平行于
##    准星方向飞出去 —— 否则准星压在谁身上都打不中（实测差 0.4 m）。

signal fired(stats: WeaponStats)
signal weapon_changed(build: GunBuild)
signal build_changed(build: GunBuild)
signal ammo_changed(mag: int, reserve: int)
## 卡壳（S3 §3.1）：锈蚀咬住的枪机没打出去。不耗弹，但硬直比空仓长。
signal jammed()

const BULLET_SCENE := preload("res://games/duckov/scenes/bullet.tscn")
const FieldAppearance := preload("res://games/duckov/scripts/m4_field_visual.gd")
const Exterior := preload("res://games/duckov/scripts/attachment_exterior.gd")
const FeedPresentation := preload("res://games/duckov/scripts/character/warducks_feed_exchange.gd")
var feed_exchange := FeedPresentation.new()

func field_reload_props() -> Array:
	return feed_exchange.props
## 弹丸脚本直接预载，静态伤害打包和实例类型都用它，不再依赖全局类名
## `Bullet` 的注册顺序：`bullet.gd` 的依赖链里任一环编译失败时，用类名会在
## 这里报「Identifier "Bullet" not declared」，把真正的出错点藏到别的文件里。
const BulletScript := preload("res://games/duckov/scripts/bullet.gd")
## 切枪 / 挥砍时长改在 `FeelTuning.SWITCH_TIME` / `SWING_TIME`（F-26 / F-27），
## 手感表里有值时以表为准。
const DEFAULT_LOADOUT := ["m4", "vector9", "toz66"]
## 准星比枪口还近时（贴脸瞄）就不收敛了，直接用朝向，免得方向抖（F-14，
## 距离阈值在 `FeelTuning.CONVERGE_MIN`）。
## 命中盒吸附：默认瞄准点只是"准星打在水平面上"那一点，本身没有高度信息，
## 贴地的敌人会被水平枪线整齐飞过头顶。鸭科夫的解法（InputManager.
## SetAimInputUsingMouse）是从枪口往敌人身上扫一个**竖直扇形**，扫到就把瞄准点
## 换成命中盒表面那一点 —— 高度信息是这么补进来的，不是靠对世界打射线。
## 层：bit0 = 关卡静态碰撞（当遮挡用），bit3 = layer4 可击目标（伤害盒）
const AIM_SNAP_MASK := 1 << 3
const AIM_BLOCK_MASK := 1 << 0
const BattleTestRulesScript := preload("res://games/duckov/scripts/battle_test_rules.gd")
## 扫描步长（度）。0° 起步，先往上抬到 AIM_FAN_UP，再回头往下压到 AIM_FAN_DOWN。
## 覆盖 ±46°，2 m 处能压到 10° 俯角，贴地的虫也吃得到。
## 三个数值在 `FeelTuning.AIM_FAN_STEP / AIM_FAN_UP / AIM_FAN_DOWN`。
## 扫描射线从枪口前方多远处起步：贴着枪口出发会打到自己身上
## （`FeelTuning.AIM_SNAP_START`）。
## 结算后的枪声距离掉到空枪的这个比例以下，就算这把枪装了消音器。
## SIL 配件的倍率是 0.30~0.40，其它枪口件基本不动枪声，0.6 足够分开两边
## （F-28，`FeelTuning.SILENCED_RATIO`）。
## 开镜过渡的基准时间（等于 WeaponStats 里 ads_time 的默认值）。
## 配件改的是 ads_time，这里按"基准 / 当前"缩放过渡速度：空枪手感不变，
## 快速瞄具（×0.7）开镜更快，8 倍镜（+0.22 s）明显更慢 —— 和鸭科夫一致。
## 瞄具能把镜头拉多远 / 收多近（F-12，
## `FeelTuning.ADS_ZOOM_MIN` / `ADS_ZOOM_MAX`）。

@export var loadout_ids: Array[String] = []
## 联机替身：先不要用场景默认三件套建枪，等权威装备行 / 开局套件落地。
@export var defer_loadout := false
@export var hip_position := Vector3(0.24, -0.06, 0.16)
@export var ads_position := Vector3(0.07, -0.03, 0.34)
@export var pose_blend_rate := 12.0
@export var kick_blend_rate := 14.0
## 骨骼挂枪时 Model 变换由角色 rig 唯一控制；保留弹道/镜头后坐力计算，
## 不再把鸭子持枪的平移/旋转叠到人形手部挂点上。
var skeletal_model_pose := false
var skeletal_visual: Node = null
var _pending_skeletal_fire := false
var _pending_fire_delta := 0.0
var _pending_fire_held := false
var _pending_fire_pressed := false
var _skeletal_shot_target := Vector3.ZERO
var _skeletal_target_cached := false
@export var shell_side := Vector3(1.0, 0.0, 0.0)
## 每把枪给其它弹种准备多少备弹（默认弹种吃满额）
@export var alt_ammo_ratio := 0.34

var _builds: Array[GunBuild] = []
var _index := 0
var _build: GunBuild = null
var _data: WeaponData = null
var _stats: WeaponStats = null
var _fire_mode: int = WeaponDefs.FireMode.AUTO
## 背包组件：换弹从这里吃子弹，装备/配件改动也从这里来
var inventory: InventoryComponent = null
## GM 开关：打枪不扣弹匣里的子弹，也不触发空仓换弹。
var infinite_ammo := false

var _mag := 0
var _pools: Dictionary = {}
var _fire_timer := 0.0
var _cycle_timer := 0.0
var _reload_timer := 0.0
var _loose_total := 0
var _loose_loaded := 0
var _loose_interval := 0.0

func loose_round_count()->int:return _loose_total
func loose_round_index()->int:return _loose_loaded
func loose_round_progress()->float:
	return clampf(1.0-_reload_timer/maxf(_loose_interval,.001),0.,1.) if _reloading else 0.0
var _reloading := false
var _switch_timer := 0.0
var _jam_timer := 0.0
var _holstered := false
var _throw_armed := false
var _throw_hold := 0.0
var _throw_power := 1.0
var _bloom := 0.0
var _since_shot := 99.0
var _ads := false
var _pose := 0.0
var _kick := 0.0
var _kick_pitch := 0.0
var _flash_time := 0.0
var _aim_dir := Vector3(0.0, 0.0, 1.0)
## 准星在世界里的落点（鼠标射线打到瞄准平面那一点）。没有就退回 _aim_dir。
var _aim_point := Vector3.ZERO
var _move_ratio := 0.0
var _shots := 0
var _burst_left := 0
var _swing_timer := 0.0
## 首发延迟倒计时（F-18）：扣下扳机到出膛之间的那一下机械延迟。
var _first_delay := 0.0
## 首发延迟只在"扣下扳机的那一刻"上膛一次，按住不放不会每发都等。
var _first_armed := false
## 横向后坐攒出来的弹道偏移（度，正 = 往右偏）。只加在弹丸上，准星不动。
var _recoil_drift := 0.0
## 最近一发的垂直后坐强度（1 = 基准值，用来抬枪口和放大散布增长）
var _recoil_pulse := 1.0

@onready var _model: Node3D = $Model
@onready var _gun: MeshInstance3D = $Model/Gun
var field_visual: Node3D
var _presented_muzzle: Node3D
var presented_pose: Node

func set_presented_muzzle(marker: Node3D) -> void:
	if _presented_muzzle == marker:
		return
	_presented_muzzle = marker
	_sync_field_flash()

func shot_origin() -> Vector3:
	if is_instance_valid(_presented_muzzle) and _presented_muzzle.is_visible_in_tree():
		return _presented_muzzle.global_position
	return _muzzle.global_position

func inspection_center() -> Vector3:
	if is_instance_valid(_gun) and _gun.mesh != null:
		return _gun.to_global(_gun.get_aabb().get_center())
	return _muzzle.global_position
var _field_source: PackedScene
@onready var _attach_root: Node3D = $Model/Attach
@onready var _muzzle: Marker3D = $Model/Muzzle
var _flash_anchor: Node3D
@onready var _flash: MeshInstance3D = $Model/Muzzle/MuzzleFlash
@onready var _flash_light: OmniLight3D = $Model/Muzzle/MuzzleLight
## 枪口焰的柔光晕与余烟，`_build_flash()` 里现做，场景文件不用改。
var _flash_glow: MeshInstance3D = null
var _flash_smoke: MeshInstance3D = null
## 这一发的焰形尺寸 / 颜色（每发按弹种重新抽）
var _flash_size := 1.0
var _flash_color := Color(1.0, 0.92, 0.72)


func _ready() -> void:
	_build_flash()
	if _builds.is_empty() and not defer_loadout:
		_setup_loadout()
	if _builds.is_empty():
		# 联机替身等权威装备行，空槽是预期状态，不该刷警告。
		if defer_loadout:
			return
		push_warning("[weapon] 没配到任何武器数据")
		return
	_apply_weapon(0)


## 按 id 从 WeaponRegistry 取枪；没配 loadout 就用默认三件套。
func _setup_loadout() -> void:
	var ids := loadout_ids
	if ids.is_empty():
		ids.assign(DEFAULT_LOADOUT)
	for id in ids:
		var w := WeaponRegistry.weapon_by_id(id)
		if w == null:
			push_warning("[weapon] 找不到武器 id=%s" % id)
			continue
		_builds.append(WeaponRegistry.build_weapon(w))


# ---------- 背包 / 装备联动 ----------

## 接上背包：换弹吃背包里的子弹，装备槽变了就重建三把枪。
func set_inventory(comp: InventoryComponent) -> void:
	inventory = comp
	if comp != null:
		if not comp.changed.is_connected(_on_inventory_changed):
			comp.changed.connect(_on_inventory_changed)
		if not comp.equipment.changed.is_connected(_on_equipment_changed):
			comp.equipment.changed.connect(_on_equipment_changed)
	_refresh_stats()


func _on_inventory_changed() -> void:
	ammo_changed.emit(_mag, _reserve_of_current())


func _on_equipment_changed() -> void:
	if inventory == null:
		return
	setup_from_equipment(inventory.equipment)


## 按装备槽重建主 / 副 / 近战三把枪。
## `active_slot` >= 0 时同时落到权威生效槽；留 -999 表示沿用当前槽。
## 装备槽为空就清空构建（联机客户端在权威装备行到达前不再保留默认三件套）。
var _built_slots: Array[int] = []


func setup_from_equipment(equipment: Equipment, active_slot := -999) -> void:
	if equipment == null:
		return
	var keep_slot := current_slot()
	var before := WeaponBuildStore.serialize_parts(_build)
	var before_ammo := _build.ammo if _build != null else null
	var slot_order: Array[int] = []
	var builds: Array[GunBuild] = []
	for slot in equipment.weapon_slots():
		var stack := equipment.get_stack(slot)
		if stack == null or stack.data == null or stack.data.weapon == null:
			continue
		var build := WeaponBuildStore.from_stack(stack)
		if build == null:
			continue
		slot_order.append(slot)
		builds.append(build)
	_built_slots = slot_order
	if builds.is_empty():
		if _builds.is_empty() and _build == null:
			return
		_builds.clear()
		_build = null
		_data = null
		_stats = null
		_model.visible = false
		ammo_changed.emit(0, 0)
		return
	_save_active_ammo()
	# 同型号不同实例不能承接上一把的弹匣。仅在引用完全没变时保留表现。
	if builds == _builds and not builds.is_empty():
		if active_slot >= 0:
			select_slot(active_slot)
		if _build != null and (before != WeaponBuildStore.serialize_parts(_build) or before_ammo != _build.ammo):
			notify_build_changed(_index)
		return
	var keep := mini(_index, builds.size() - 1)
	if active_slot >= 0:
		var wanted := build_index_for_slot(active_slot)
		if wanted >= 0 and wanted < builds.size():
			keep = wanted
	elif keep_slot >= 0:
		var preserved := build_index_for_slot(keep_slot)
		if preserved >= 0 and preserved < builds.size():
			keep = preserved
	_builds = builds
	_apply_weapon(keep)


## 装备槽 -> 这把枪在 _builds 里的下标。
func build_index_for_slot(slot: int) -> int:
	if not _built_slots.is_empty():
		return _built_slots.find(slot)
	match slot:
		ItemDefs.EquipSlot.PRIMARY:
			return 0
		ItemDefs.EquipSlot.SECONDARY:
			return 1
		ItemDefs.EquipSlot.MELEE:
			return 2
	return -1


func build_name(index: int) -> String:
	if index < 0 or index >= _builds.size() or _builds[index] == null:
		return ""
	return (_builds[index] as GunBuild).data.display_name


## BUG.65：只读查询——指定 build 上「这件配件要落的槽 / 节点」是否已装配件。
## 不改 can_attach_to_build() 的兼容性语义（改枪台替换旧件仍依赖它），
## 供 attach_to_weapon 在装配前拦截「已装同类」的重复拖入。
func build_slot_occupied(index: int, att: AttachmentData) -> bool:
	if index < 0 or index >= _builds.size() or att == null:
		return false
	var b := _builds[index] as GunBuild
	return b != null and b.attachment_occupied(att)


func can_attach_to_build(index: int, att: AttachmentData) -> bool:
	if index < 0 or index >= _builds.size() or att == null:
		return false
	var b := _builds[index] as GunBuild
	if b == null or b.data == null:
		return false
	return att.fits(b.data.weapon_type, b.data.get_slots(), b.data.gun_tag)


## 把配件装到指定槽位那把枪上（背包里右键配件 -> 装到主武器）。
func attach_to_build(index: int, att: AttachmentData) -> bool:
	if not can_attach_to_build(index, att):
		return false
	var b := _builds[index] as GunBuild
	if not b.attach(att):
		return false
	_sync_index_to_stack(index, b)
	if index == _index:
		_refresh_stats()
		_rebuild_attachments()
		build_changed.emit(_build)
	return true


func detach_from_build(index: int, slot: int) -> AttachmentData:
	if index < 0 or index >= _builds.size():
		return null
	var b := _builds[index] as GunBuild
	if b == null:
		return null
	var old := b.detach(slot)
	if old == null:
		return null
	_sync_index_to_stack(index, b)
	if index == _index:
		_refresh_stats()
		_rebuild_attachments()
		build_changed.emit(_build)
	return old


## 装配树版本：按节点安装 / 卸下（改枪台用）。
func can_install_to_build(index: int, node_id: String, att: AttachmentData) -> Dictionary:
	if index < 0 or index >= _builds.size() or att == null:
		return {"ok": false, "reason": "NO_BUILD", "text": "没有可用枪械"}
	var b := _builds[index] as GunBuild
	if b == null or b.assembly == null:
		return {"ok": false, "reason": "NOT_MODULAR", "text": "不是模块化枪械"}
	return b.can_install_node(node_id, att)


func install_to_build(index: int, node_id: String, att: AttachmentData) -> bool:
	var fit := can_install_to_build(index, node_id, att)
	if not bool(fit.get("ok", false)):
		return false
	var b := _builds[index] as GunBuild
	if not b.install_node(node_id, att):
		return false
	_sync_index_to_stack(index, b)
	if index == _index:
		_refresh_stats()
		_rebuild_attachments()
		_muzzle.position = _modular_muzzle_point()
		build_changed.emit(_build)
	return true


func remove_from_build(index: int, node_id: String) -> AttachmentData:
	if index < 0 or index >= _builds.size():
		return null
	var b := _builds[index] as GunBuild
	if b == null:
		return null
	var old := b.remove_node(node_id)
	if old == null:
		return null
	_sync_index_to_stack(index, b)
	if index == _index:
		_refresh_stats()
		_rebuild_attachments()
		_muzzle.position = _modular_muzzle_point()
		build_changed.emit(_build)
	return old


func notify_build_changed(index: int) -> void:
	if index == _index:
		if _build.assembly != null:
			_muzzle.position = _modular_muzzle_point()
		_refresh_stats()
		_rebuild_attachments()
		build_changed.emit(_build)


# ---------- 对外接口（由 Player 每帧驱动） ----------

func update(delta: float, fire_held: bool, fire_pressed: bool) -> void:
	_pending_skeletal_fire = false
	_skeletal_target_cached = false
	if _build == null:
		return
	_fire_timer = maxf(_fire_timer - delta, 0.0)
	_cycle_timer = maxf(_cycle_timer - delta, 0.0)
	_swing_timer = maxf(_swing_timer - delta, 0.0)
	_since_shot += delta
	if _reloading:
		_reload_timer -= delta
		if _reload_timer <= 0.0:
			_finish_reload()
	if _switch_timer > 0.0:
		_switch_timer -= delta
	if _jam_timer > 0.0:
		_jam_timer = maxf(_jam_timer - delta, 0.0)
	_update_recovery(delta)
	_update_recoil(delta)
	_update_pose(delta)
	_update_flash(delta)
	if _reloading or _switch_timer > 0.0 or _jam_timer > 0.0 or _holstered:
		return
	if skeletal_model_pose and is_instance_valid(skeletal_visual):
		# 状态/计时仍在原 Player 输入阶段更新；只有出膛延到同一步移动、动画之后。
		_pending_skeletal_fire = true
		_pending_fire_delta = delta
		_pending_fire_held = fire_held
		_pending_fire_pressed = fire_pressed
		return
	_consume_fire(delta, fire_held, fire_pressed)

func commit_skeletal_fire() -> void:
	if not _pending_skeletal_fire:
		return
	_pending_skeletal_fire = false
	_consume_fire(_pending_fire_delta, _pending_fire_held, _pending_fire_pressed)
	_update_flash(0.0)

func _consume_fire(delta: float, fire_held: bool, fire_pressed: bool) -> void:
	if _fire_mode == WeaponDefs.FireMode.THROW:
		# 投掷在松键沿发射；按住越久初速度越高。UI / 翻滚打断时由
		# cancel_burst() 清除 _throw_armed，不会借松键意外丢一颗雷。
		if fire_held or fire_pressed:
			_throw_armed = true
			_throw_hold = minf(_throw_hold + delta, FeelTuning.THROW_CHARGE_TIME)
			return
		if _throw_armed:
			_throw_armed = false
			var charge := _throw_hold / maxf(FeelTuning.THROW_CHARGE_TIME, 0.001)
			_throw_power = lerpf(FeelTuning.THROW_MIN_POWER,
				FeelTuning.THROW_MAX_POWER, clampf(charge, 0.0, 1.0))
			_throw_hold = 0.0
			if _fire_timer <= 0.0:
				_fire()
		return
	if _burst_left > 0 and _fire_timer <= 0.0 and _cycle_timer <= 0.0:
		_fire()
		return
	var want := _wants_fire(fire_held, fire_pressed)
	if want and _fire_timer <= 0.0 and _cycle_timer <= 0.0:
		# F-18 首发延迟：一次扣扳机只上膛一次，连发里剩下的几发不再等。
		if not _first_armed:
			_first_armed = true
			_first_delay = maxf(FeelTuning.FIRST_SHOT_DELAY, 0.0)
		if _first_delay > 0.0:
			_first_delay = maxf(_first_delay - delta, 0.0)
			return
		_fire()
	else:
		_first_armed = false
		_first_delay = 0.0


## 理论射速间隔（秒，不含抖动）：F-18 回归用例直接读它比对 rpm。
func fire_interval() -> float:
	if _stats == null:
		return 0.1
	return 60.0 / maxf(_stats.rpm, 1.0)


## 首发延迟剩多少秒（F-18，测试用）。
func first_shot_delay_left() -> float:
	return _first_delay


func _wants_fire(fire_held: bool, fire_pressed: bool) -> bool:
	match _fire_mode:
		WeaponDefs.FireMode.AUTO, WeaponDefs.FireMode.BEAM:
			return fire_held
		WeaponDefs.FireMode.BURST:
			return fire_pressed
		_:
			return fire_pressed


## 打断未打完的点射（开背包 / 翻滚时调用）：
## 连发是按"还剩几发"自己往下走的，不掐掉的话松手了枪还会响。
func cancel_burst() -> void:
	_burst_left = 0
	_throw_armed = false
	_throw_hold = 0.0


func set_aim_direction(dir: Vector3) -> void:
	var flat := Vector3(dir.x, 0.0, dir.z)
	if flat.length_squared() > 0.000001:
		_aim_dir = flat.normalized()


## 准星落点：弹道从这里收敛，保证"准星压在谁身上就打谁"。
func set_aim_point(p: Vector3) -> void:
	_aim_point = p


func set_move_ratio(ratio: float) -> void:
	_move_ratio = clampf(ratio, 0.0, 1.0)


func set_ads(enabled: bool) -> void:
	_ads = enabled and not _holstered


func is_ads() -> bool:
	return _ads


## 这把枪现在算不算消音：结算后的枪声距离比空枪低得多就算。
## 按数值判定而不是加 `silenced` 开关，以后新做的消音配件只要压 `sound_range`
## （鸭科夫的 noiseRadiusMul）就自动接上 AI 听觉和枪声，不用改代码。
func is_silenced() -> bool:
	if _stats == null or _data == null:
		return false
	var bare := maxf(_data.get_base_stats().sound_range, 1.0)
	return _stats.sound_range <= bare * FeelTuning.SILENCED_RATIO


## 瞄准时的镜头倍率：高倍镜拉远、快速瞄具收近，腰射恒为 1。
## 主场景拿它乘在相机距离上（见 main.gd `_update_camera_focus`）。
func ads_zoom() -> float:
	if not _ads or _stats == null:
		return 1.0
	return clampf(_stats.ads_aim_distance, FeelTuning.ADS_ZOOM_MIN, FeelTuning.ADS_ZOOM_MAX)


func select(index: int) -> void:
	if index < 0 or index >= _builds.size():
		return
	if index == _index:
		if _holstered:
			set_holstered(false)
		return
	_apply_weapon(index)
	_switch_timer = FeelTuning.SWITCH_TIME
	_reloading = false
	_jam_timer = 0.0
	set_holstered(false)


## C 键收枪 / 掏枪。收枪中无法开火或换弹，但移动拿到固定倍率加成。
func toggle_holster() -> void:
	set_holstered(not _holstered)


func set_holstered(on: bool) -> void:
	if _holstered == on:
		return
	_holstered = on
	_ads = false
	cancel_burst()
	if on:
		_reloading = false
		_reload_timer = 0.0
	_model.visible = not on
	_switch_timer = FeelTuning.SWITCH_TIME


func is_holstered() -> bool:
	return _holstered


## 一份互斥的外部状态视图，供 HUD 与回归用例读。
func state_name() -> String:
	if _holstered:
		return "holstered"
	if _jam_timer > 0.0:
		return "jammed"
	if _switch_timer > 0.0:
		return "switching"
	if _reloading:
		return "reloading"
	if uses_ammo() and _mag <= 0:
		return "empty"
	return "ready"


func start_reload() -> void:
	if _build == null or _reloading or _holstered or _jam_timer > 0.0 or not uses_ammo():
		return
	var cap := int(_stats.capacity)
	if _mag >= cap or _reserve_of_current() <= 0:
		return
	_reloading = true
	_reload_timer = _effective_reload_time()
	if _data.loose_shell_reload:
		_loose_total=mini(cap-_mag,_reserve_of_current())
		_loose_loaded=0
		_loose_interval=_reload_timer


func cycle_fire_mode(step := 1) -> void:
	if _data == null:
		return
	var modes := _available_fire_modes()
	if modes.size() < 2:
		return
	var idx := modes.find(_fire_mode)
	if idx < 0:
		idx = 0
	_fire_mode = int(modes[(idx + step) % modes.size()])
	build_changed.emit(_build)


func set_fire_mode(mode: int) -> void:
	if mode in _available_fire_modes():
		_fire_mode = mode
		build_changed.emit(_build)


## 切换到下一个可用弹种（对应鸭科夫的"切换弹种"）。
func cycle_ammo(step := 1) -> void:
	if _build == null or not uses_ammo():
		return
	var list := _available_ammo()
	if list.size() < 2:
		return
	var idx := list.find(_build.ammo)
	if idx < 0:
		idx = 0
	var next := list[(idx + step) % list.size()] as AmmoData
	# 弹膛里还有弹时先退掉，换弹种等于重新压弹
	_mag = 0
	_build.set_ammo(next)
	_refresh_stats()
	_reloading = true
	_reload_timer = _effective_reload_time()
	weapon_changed.emit(_build)
	ammo_changed.emit(_mag, _reserve_of_current())


# ---------- 改枪 ----------

func attach(att: AttachmentData) -> bool:
	if _build == null or not _build.attach(att):
		return false
	WeaponBuildStore.save(_build)
	sync_build_to_stack()
	_refresh_stats()
	_rebuild_attachments()
	build_changed.emit(_build)
	return true


func detach(slot: int) -> AttachmentData:
	if _build == null:
		return null
	var old := _build.detach(slot)
	if old == null:
		return null
	WeaponBuildStore.save(_build)
	sync_build_to_stack()
	_refresh_stats()
	_rebuild_attachments()
	build_changed.emit(_build)
	return old


func get_build() -> GunBuild:
	return _build


func get_builds() -> Array[GunBuild]:
	return _builds


## 当前生效的构建下标（0 主武器 / 1 副武器 / 2 近战）。
## 联机权威侧与客户端用它对齐「现在拿的是哪一把」，不再各自猜本地下标。
func current_index() -> int:
	return _index


## 当前生效的武器槽号；没建出任何枪时返回 -1。
func current_slot() -> int:
	if _build == null:
		return -1
	if not _built_slots.is_empty():
		return _built_slots[_index] if _index >= 0 and _index < _built_slots.size() else -1
	var slots := [ItemDefs.EquipSlot.PRIMARY, ItemDefs.EquipSlot.SECONDARY,
		ItemDefs.EquipSlot.MELEE]
	if _index < 0 or _index >= slots.size():
		return -1
	return int(slots[_index])


## 只允许切到「已经建出来」的武器。`select()` 对空槽位返回 false，
## 同一下标重复按只负责掏枪，不会把别的构建追加进列表。
func select_slot(slot: int) -> bool:
	var idx := build_index_for_slot(slot)
	if idx < 0 or idx >= _builds.size():
		return false
	select(idx)
	return _index == idx


# ---------- 查询 ----------

func uses_ammo() -> bool:
	return _data != null and _data.caliber != null and not _data.is_melee()


func get_spread_degrees() -> float:
	if _stats == null:
		return 0.0
	var base := _stats.scatter_ads if _ads else _stats.scatter_hip
	var factor := _stats.scatter_factor_ads if _ads else _stats.scatter_factor
	return (base + _bloom) * factor + _stats.move_scatter * _move_ratio


## 当前横向后坐偏移（度）：连打时枪口往一侧飘的量，只作用于弹丸。
func get_recoil_drift_degrees() -> float:
	return _recoil_drift


## 连打攒下来的散布增量（度，不含基础散布与移动惩罚）。
func get_bloom_degrees() -> float:
	return _bloom


func get_weapon_name() -> String:
	return "" if _data == null else _data.display_name


func get_weapon_type_name() -> String:
	return "" if _data == null else _data.type_name()


func get_fire_mode_name() -> String:
	return WeaponDefs.fire_mode_name(_fire_mode)


func get_ammo_name() -> String:
	return "" if _build == null or _build.ammo == null else _build.ammo.full_name()


func get_ammo() -> int:
	return _mag


func get_reserve() -> int:
	return _reserve_of_current()


func get_magazine_size() -> int:
	return 0 if _stats == null else int(_stats.capacity)


func is_reloading() -> bool:
	return _reloading


## 打断换弹（锈行者 §5 纠缠：取消换弹 / 拆解 / 救人）。只清状态，弹药不动，
## 玩家得重新按一次 R —— 被抢走的是"这几秒的操作"，不是子弹。
func cancel_reload() -> bool:
	if not _reloading:
		return false
	_reloading = false
	_reload_timer = 0.0
	return true


func reload_progress() -> float:
	if not _reloading:
		return 1.0
	if _data.loose_shell_reload and _loose_total>0:
		return clampf((float(_loose_loaded)+loose_round_progress())/float(_loose_total),0.,1.)
	return clampf(1.0 - _reload_timer / maxf(_effective_reload_time(), 0.001), 0.0, 1.0)


## 与补弹计时同源，供角色表现把动画重定时到当前配装的换弹时长。
func reload_duration() -> float:
	if _reloading and _data!=null and _data.loose_shell_reload:
		return _loose_total*_loose_interval
	return _effective_reload_time() if _stats != null else 0.0


func get_move_multiplier() -> float:
	if _holstered:
		return maxf(FeelTuning.HOLSTER_MOVE_MULT, 1.0)
	if _stats == null:
		return 1.0
	return _stats.move_speed_multiplier * (_stats.ads_move_multiplier if _ads else 1.0)


func get_shot_count() -> int:
	return _shots


func get_stats() -> WeaponStats:
	return _stats


func _available_fire_modes() -> Array[int]:
	var modes := (_data.get_fire_modes() as Array).duplicate()
	for slot in _build.attachments:
		var a := _build.attachments[slot] as AttachmentData
		if a != null and a.grants_fire_mode >= 0 and int(a.grants_fire_mode) not in modes:
			modes.append(int(a.grants_fire_mode))
	return modes


func _available_ammo() -> Array[AmmoData]:
	return WeaponRegistry.ammo_for_weapon(_data)


# ---------- 内部 ----------

func _apply_weapon(index: int) -> void:
	_save_active_ammo()
	_index = index
	_build = _builds[index]
	_data = _build.data
	_stats = _build.resolve()
	_fire_mode = int(_data.default_fire_mode)
	_burst_left = 0
	_bloom = 0.0
	_recoil_drift = 0.0
	_recoil_pulse = 1.0
	_since_shot = 99.0
	_fire_timer = 0.0
	_cycle_timer = 0.0
	_mag = mini(_build.magazine, int(_stats.capacity)) if _build.magazine >= 0 \
		else (int(_stats.capacity) if uses_ammo() else 1)
	_pools = _build.reserve_pools.duplicate() if not _build.reserve_pools.is_empty() \
		else _make_pools()
	_gun.mesh = _data.weapon_mesh
	_gun.position = _data.mesh_position
	_gun.rotation_degrees = _data.mesh_rotation_degrees
	_gun.scale = Vector3.ONE * _data.mesh_scale
	_gun.material_override = null if not _data.field_motion_asset.is_empty() else _gun_material()
	_apply_base_detail()
	_muzzle.position = _modular_muzzle_point() if _build.assembly != null \
		else (_data.get_socket(WeaponDefs.SlotType.MUZZLE).origin if skeletal_model_pose else _data.muzzle_offset)
	_rebuild_attachments()
	_model.visible = not _holstered
	weapon_changed.emit(_build)
	ammo_changed.emit(_mag, _reserve_of_current())


func _save_active_ammo() -> void:
	if _build == null:
		return
	_build.magazine = _mag
	_build.reserve_pools = _pools.duplicate()


## 默认弹种吃满备弹，其它弹种给一部分，省得一切过去就没子弹。
func _make_pools() -> Dictionary:
	var pools := {}
	if not uses_ammo():
		return pools
	# 接了背包就不自己记账了，备弹直接看背包里有多少这种弹
	if inventory != null:
		return pools
	var full := maxi(_data.reserve_ammo, 0)
	for a in _available_ammo():
		var ammo := a as AmmoData
		pools[ammo.resource_path] = full if ammo.resource_path == _build.ammo.resource_path \
			else int(round(float(full) * alt_ammo_ratio))
	return pools


func _reserve_of_current() -> int:
	if _build == null or _build.ammo == null:
		return 0
	if inventory != null:
		return inventory.ammo_count(_build.ammo)
	return int(_pools.get(_build.ammo.resource_path, 0))


func _set_reserve_of_current(v: int) -> void:
	if _build == null or _build.ammo == null:
		return
	if inventory != null:
		return
	_pools[_build.ammo.resource_path] = maxi(v, 0)


func _effective_reload_time() -> float:
	return _stats.reload_time / maxf(1.0 + _stats.reload_speed_gain, 0.1)


func _refresh_stats() -> void:
	if _build == null:
		return
	_stats = _build.resolve()
	_mag = mini(_mag, int(_stats.capacity))


func _gun_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.19, 0.20, 0.22)
	m.metallic = 0.65
	m.roughness = 0.42
	return m


## 模块件按各自 `icon_color` 上色：木托、聚合物、金属能一眼分开。
## 材质本身是共享缓存，改枪时不会每次 new 一堆。
static var _part_materials: Dictionary = {}


static func part_material(att: AttachmentData) -> StandardMaterial3D:
	if att == null:
		return null
	var key := att.icon_color.to_html()
	if _part_materials.has(key):
		return _part_materials[key] as StandardMaterial3D
	var m := StandardMaterial3D.new()
	m.albedo_color = att.icon_color
	var warm := att.icon_color.r > att.icon_color.g + 0.05
	m.metallic = 0.15 if warm else 0.62
	m.roughness = 0.72 if warm else 0.40
	_part_materials[key] = m
	return m


## 模块枪的枪口点：枪口插座再往前一个枪口件的长度。
func _modular_muzzle_point() -> Vector3:
	var socket := _build.get_node_socket("muzzle")
	var point := socket.origin
	var device := _build.get_node_part("muzzle")
	if device != null and device.mesh != null:
		var front := device.mesh.get_aabb().end.z
		point.z += maxf(front, 0.0)
	return point


func _update_recovery(delta: float) -> void:
	if _since_shot < _stats.scatter_recover_delay:
		return
	var rec := _stats.scatter_ads_recover if _ads else _stats.scatter_hip_recover
	_bloom = maxf(0.0, _bloom - rec * delta)


## 后坐回复：`recoil_recover_time` 之后横向偏移按 `recoil_recover` 度/秒回中，
## 抬枪口的视觉角度在 `recoil_time` 之后按同一速度放下（准星全程不参与）。
func _update_recoil(delta: float) -> void:
	if _since_shot >= _stats.recoil_recover_time:
		_recoil_drift = move_toward(_recoil_drift, 0.0, _stats.recoil_recover * delta)
	if _since_shot >= _stats.recoil_time:
		_kick_pitch = move_toward(_kick_pitch, 0.0, deg_to_rad(_stats.recoil_recover) * delta)


func _update_pose(delta: float) -> void:
	var want := 1.0 if _ads else 0.0
	# 开镜快慢跟着结算后的 ads_time 走：倍率 = 基准 / 当前，空枪仍是 pose_blend_rate
	var t := 1.0 - exp(-_pose_rate() * delta)
	_pose = lerpf(_pose, want, t)
	var base := hip_position.lerp(ads_position, _pose)
	var kt := 1.0 - exp(-kick_blend_rate * delta)
	_kick = lerpf(_kick, 0.0, kt)
	if skeletal_model_pose:
		return
	_model.position = base - Vector3(0.0, 0.0, _kick)
	_model.rotation.x = -_kick_pitch
	_model.rotation.z = _kick_pitch * 0.25


func _pose_rate() -> float:
	if _stats == null:
		return pose_blend_rate
	return pose_blend_rate * (FeelTuning.ADS_TIME_BASE / maxf(_stats.ads_time, 0.02))


func _update_flash(delta: float) -> void:
	if _flash_time <= 0.0:
		_flash.visible = false
		if _flash_glow != null:
			_flash_glow.visible = false
		_flash_light.visible = false
		return
	_flash_time -= delta
	_flash.visible = true
	if _flash_glow != null:
		_flash_glow.visible = true
	_flash_light.visible = true
	var k := clampf(_flash_time / maxf(_flash_duration(), 0.001), 0.0, 1.0)
	# 星芒：收得快，负责"啪"的那一下
	var star := pow(clampf(k / 0.45, 0.0, 1.0), 0.7)
	_flash.scale = Vector3.ONE * _flash_size * lerpf(1.0, 0.72, 1.0 - k)
	_set_flash_tint(_flash, _flash_color, star)
	# 柔光晕：慢一拍，把枪口整片糊亮
	if _flash_glow != null:
		var glow := pow(clampf((k - 0.06) / 0.7, 0.0, 1.0), 0.8)
		_flash_glow.scale = Vector3.ONE * _flash_size * lerpf(1.15, 0.85, 1.0 - k)
		_set_flash_tint(_flash_glow,
			Color(_flash_color.r * 0.94, _flash_color.g * 0.94, _flash_color.b * 0.98), glow)
	var lit := bool(FxLib.param("light", true))
	_flash_light.light_energy = (4.0 if lit else 0.0) * pow(k, 0.6)


func _set_flash_tint(node: MeshInstance3D, color: Color, alpha: float) -> void:
	var m := node.material_override as StandardMaterial3D
	if m != null:
		m.albedo_color = Color(color.r, color.g, color.b, clampf(alpha, 0.0, 1.0))


func _fire() -> void:
	if uses_ammo() and not infinite_ammo and _mag <= 0:
		_dry_fire()
		return
	# 卡壳（S3 §3.1）：挂在所有前置判定之后、扣弹之前 —— 空仓优先走空仓
	# （那是玩家自己该知道的事），卡壳只在"本来能打出去"的时候才发生。
	# 近战没有枪机，不卡。
	if not _data.is_melee() and _rust_jam_check():
		_jam_fire()
		return
	if uses_ammo() and not infinite_ammo:
		_mag -= 1
	_shots += 1
	_since_shot = 0.0
	var interval := fire_interval()
	# F-18 连发间隔抖动：表里给 0 就是严格按射速，给 0.05 就是 ±5%。
	var jitter := clampf(FeelTuning.RPM_JITTER, 0.0, 0.5)
	if jitter > 0.0:
		interval *= 1.0 + randf_range(-jitter, jitter)
	_fire_timer = interval
	_first_delay = 0.0

	if _fire_mode == WeaponDefs.FireMode.SWING or _data.is_melee():
		_swing()
		return

	if _fire_mode == WeaponDefs.FireMode.BURST and _burst_left == 0:
		_burst_left = maxi(int(_stats.burst_count) - 1, 0)
	elif _burst_left > 0:
		_burst_left -= 1

	if skeletal_model_pose and is_instance_valid(skeletal_visual):
		skeletal_visual.call("prepare_for_shot")
	if is_instance_valid(_presented_muzzle) and _presented_muzzle.is_visible_in_tree() and is_instance_valid(presented_pose):
		cache_skeletal_shot_target(shot_origin())
		presented_pose.call("prepare_visible_shot")
	var pellets := maxi(int(_stats.pellets), 1)
	var half := deg_to_rad(_stats.shot_angle)
	# 弹着点落在以准星为顶点、半角 = 当前散布的圆锥里；连打时再叠一层横向后坐偏移
	var cone := deg_to_rad(get_spread_degrees())
	var drift := deg_to_rad(_recoil_drift)
	var shot_dirs := PackedVector3Array()
	for i in pellets:
		var spread := drift
		if pellets > 1:
			# 霰弹：弹丸按扇形均匀铺开，再叠一层随机
			spread += -half + (2.0 * half) * (float(i) / float(maxi(pellets - 1, 1)))
			spread += randf_range(-half * 0.25, half * 0.25)
		spread += randf_range(-cone, cone)
		var b := _spawn_projectile(spread)
		if b != null:
			shot_dirs.append(b.get_direction())
	_report_net_shot(shot_dirs)

	# 后坐在这一发打完之后才结算：第一发吃的是干净的散布
	_apply_recoil()
	_add_bloom(_recoil_pulse)
	var climb := maxf(_recoil_pulse, 0.25)
	_kick += _stats.recoil_kick * climb
	_kick_pitch += deg_to_rad(_stats.recoil_pitch_degrees * climb)
	_flash_time = _flash_duration()
	# 焰形每发抽一点尺寸抖动；随机源走 FxLib，别动玩法用的全局流
	_flash_size = _flash_scale() * FxLib.randf_range(0.85, 1.22)
	_flash_color = _flash_tint()
	# 枪口余烟：高画质档才有，寿命比焰长，飘出去再散
	var flash_origin := _flash_anchor.global_position if is_instance_valid(_flash_anchor) else _muzzle.global_position
	CombatFX.muzzle_smoke(flash_origin, _aim_dir + Vector3.UP * 0.15, _flash_color)
	if _stats.eject_shell > 0.5:
		var casing_fx := field_visual.get_node_or_null("A01/CasingFX") as Node3D if field_visual != null else null
		var fx_origin := casing_fx.global_position if casing_fx != null else _muzzle.global_position
		CombatFX.casing(fx_origin, global_transform.basis * shell_side, Color(0.85, 0.68, 0.28))
	var silenced := is_silenced()
	Sfx.play_shot(_stats, silenced)
	# 开一枪 = 一组坐标（文档 §2 / 约束 C）：写进 NoiseBus 的是一个会衰减的 POI，
	# 不是仇恨。你开枪 → 锈潮拿到一个位置 → 你移动 → 那个位置过期 → 它扑空。
	# 装了消音件就走 `rifle_silenced`：半径 150 m -> 45 m，锈潮基本只听见很近的一圈。
	var noise_behavior := RustDefs.gun_noise(_data.weapon_type, silenced)
	if noise_behavior != "":
		# 锈住了的枪更吵（S3 §3.2）：只放大强度，不放大半径 —— 更响 ≠ 传更远
		NoiseBus.emit(noise_behavior, _muzzle.global_position, str(get_instance_id()),
			RustRepair.noise_scale(rust_ratio()))
	fired.emit(_stats)
	ammo_changed.emit(_mag, _reserve_of_current())

	# 栓动 / 泵动：打完要拉一次栓，间隔比射速表上的更长
	if _fire_mode == WeaponDefs.FireMode.BOLT:
		_cycle_timer = interval * 1.35
	elif _fire_mode == WeaponDefs.FireMode.PUMP:
		_cycle_timer = interval * 1.20

	if uses_ammo() and not infinite_ammo and _mag <= 0 and _burst_left <= 0:
		start_reload()


## 枪口焰时长（F-29）：武器表写了就用武器表的，没写退回手感表。
func _flash_duration() -> float:
	var t := 0.0 if _stats == null else _stats.muzzle_flash_time
	return t if t > 0.0 else FeelTuning.MUZZLE_FLASH_TIME


## 一发的后坐采样：垂直量放大散布增长（鸭科夫里 `Stat_ScatterGrow` 就叫"后坐力"），
## 水平量带符号攒成弹道偏移，两者都被 `recoil_control` 压着。
func _apply_recoil() -> void:
	var ctrl := clampf(_stats.recoil_control, 0.0, 0.95)
	var v := randf_range(_stats.recoil_v_min, _stats.recoil_v_max) \
		* _stats.recoil_v * (1.0 - ctrl)
	var h := randf_range(_stats.recoil_h_min, _stats.recoil_h_max) \
		* _stats.recoil_h * (1.0 - ctrl)
	if randf() < 0.5:
		h = -h
	_recoil_pulse = v
	# 偏移最多攒到最大散布的一半，免得连打时整组弹丸集体飞到一边
	var cap := maxf((_stats.scatter_ads_max if _ads else _stats.scatter_hip_max) * 0.5, 0.5)
	_recoil_drift = clampf(_recoil_drift + h, -cap, cap)


func _add_bloom(recoil_scale := 1.0) -> void:
	var grow := _stats.scatter_ads_grow if _ads else _stats.scatter_hip_grow
	var base := _stats.scatter_ads if _ads else _stats.scatter_hip
	var mx := _stats.scatter_ads_max if _ads else _stats.scatter_hip_max
	var extra := maxf(mx - base, 0.0)
	_bloom = minf(_bloom + grow * maxf(recoil_scale, 0.0) \
		* (1.0 - clampf(_stats.recoil_control, 0.0, 0.95)), extra)


func _dry_fire() -> void:
	_fire_timer = 0.25
	_burst_left = 0
	Sfx.play_click()
	start_reload()


# ---------------------------------------------------------------- 锈蚀下游（S3）

## 玩家的锈蚀比例 0~1。没有属性组件（单跑 weapon.tscn）就算 0 —— 好枪不卡。
func rust_ratio() -> float:
	var a := _attributes()
	return 0.0 if a == null else a.rust_ratio()


func _attributes() -> AttributesComponent:
	return null if inventory == null else inventory.attributes


## 当前这把枪在装备槽里的那一堆。默认 loadout 不经装备槽，这时返回 null。
func current_stack() -> ItemStack:
	if inventory == null or inventory.equipment == null:
		return null
	return inventory.equipment.get_stack(current_slot())


## 改枪后把当前构建写回装备槽里的 ItemStack，保证掉落 / 捡回时部件跟着枪走。
func _sync_index_to_stack(index: int, b: GunBuild) -> void:
	WeaponBuildStore.save(b)
	if index < 0 or index >= _built_slots.size() or inventory == null:
		return
	var stack := inventory.equipment.get_stack(_built_slots[index])
	if stack != null:
		WeaponBuildStore.write_stack(stack, b)


func sync_build_to_stack() -> void:
	if _build == null:
		return
	var stack := current_stack()
	if stack == null:
		return
	WeaponBuildStore.write_stack(stack, _build)


## 会不会卡（S3 §3.1）：锈蚀比例 + 枪口那一处的锈雾浓度（S2，没雾就是 0）。
func _rust_jam_check() -> bool:
	var rr := rust_ratio()
	var fog := RustRepair.fog_density_at(_muzzle.global_position)
	# S-58：天气那一项独立累加（WeatherDefs 的 weapon_jam），晴天是 0，
	# 所以晴天行为跟以前一字不差。没天气服务时 coeff_global 也返回晴天基线。
	var wx := WeatherService.coeff_global("weapon_jam", 0.0)
	if rr <= 0.0 and fog <= 0.0 and wx <= 0.0:
		return false
	return randf() < RustRepair.jam_chance(rr, fog, wx)


## 卡壳：播空仓那声 click，**不发射、不耗弹**，硬直比空仓长（卡壳要够烦），
## 并且啃一口武器耐久 —— 锈蚀咬的是枪机，不是弹匣。
func _jam_fire() -> void:
	_jam_timer = RustRepair.jam_cooldown()
	_fire_timer = _jam_timer
	_burst_left = 0
	Sfx.play_click()
	_apply_jam_wear()
	jammed.emit()
	ammo_changed.emit(_mag, _reserve_of_current())


func _apply_jam_wear() -> void:
	var s := current_stack()
	if s == null or s.data == null or s.data.max_durability <= 0.0:
		return
	s.durability = maxf(s.durability - RustRepair.jam_wear(), 0.0)
	if inventory != null:
		inventory.changed.emit()


## 近战：不用弹丸，直接在身前扫一个扇形。
func _swing() -> void:
	_swing_timer = FeelTuning.SWING_TIME
	_kick_pitch += deg_to_rad(_stats.recoil_pitch_degrees)
	Sfx.play_shot(_stats)
	fired.emit(_stats)
	ammo_changed.emit(_mag, _reserve_of_current())

	var origin := global_position
	var half := deg_to_rad(_stats.swing_arc_degrees) * 0.5
	var reach := _stats.attack_range
	var space := get_world_3d().direct_space_state
	var shape := SphereShape3D.new()
	shape.radius = reach
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.transform = Transform3D(Basis(), origin + _aim_dir * reach * 0.5)
	q.collision_mask = (1 << 3)
	q.collide_with_bodies = true
	q.collide_with_areas = true
	# F-33：近战扇形起点就在挥刀的玩家身上，自己的五块部位盒会被扫进来，
	# 不排除就会一刀砍到自己。
	var owner := _owner_player()
	var ex: Array[RID] = []
	if owner != null:
		ex.append_array(owner.hit_box_rids())
	q.exclude = ex
	var struck := {}
	for h in space.intersect_shape(q, 32):
		var node := h["collider"] as Node
		var target := _find_shootable(node)
		if target == null or struck.has(target):
			continue
		struck[target] = true
		var host := target as Node3D
		if host == null and target is AttributesComponent:
			host = target.get_parent() as Node3D
		if host == null:
			continue
		var to := host.global_position - origin
		to.y = 0.0
		if to.length() > reach:
			continue
		if _aim_dir.angle_to(to.normalized()) > half:
			continue
		var crit := not target.has_method("hurt") and randf() < _stats.crit_rate
		var weak := node != null and node.is_in_group("weak_point")
		# 和子弹同一条链路：先打包成 DamageInfo，护甲 / 元素抗性交给目标的
		# HealthComponent 算，飘字用算完的 final_damage。
		var info: DamageInfo = BulletScript.make_damage(_stats, to.length(), crit, weak)
		# F-23 部位：近战也走同一张部位表（命中盒 meta "part"）
		var part := DamageInfo.part_of(node)
		info.hit_part = part
		info.hit_head = part == DamageInfo.HitPart.HEAD
		var tp := host.global_position
		info.damage_point = tp
		info.damage_normal = -_aim_dir
		if _apply_to_target(target, info, tp, -_aim_dir, crit, weak):
			CombatFX.feathers(tp, Vector3.UP, Color(1.0, 0.87, 0.35), 6)
			CombatFX.blood(tp, -_aim_dir)
			CombatFX.hitstop(target, FeelTuning.HITSTOP_TIME)
			if target is Shootable or target is AttributesComponent:
				CombatFX.damage_number(tp, info.final_damage, info.crit > 0, info.hit_head)
			var shooter := _shooter_node()
			if shooter != null and shooter.has_method("on_attack_hit"):
				shooter.call("on_attack_hit", info,
					target.has_method("is_dead") and bool(target.call("is_dead")))


## 把伤害送到目标：优先走 `hurt(DamageInfo)`，老接口 take_damage 兜底。
func _apply_to_target(target: Node, info: DamageInfo, pos: Vector3, normal: Vector3,
		crit: bool, weak: bool) -> bool:
	if not BattleTestRulesScript.player_damage_enabled \
			and FactionDefs.faction_of(_shooter_node()) == FactionDefs.RUST:
		return false
	# 报上开枪的人（S-35）：近战 / 扫描命中和子弹走同一条阵营豁免规则
	if info.from_character == null:
		info.from_character = _shooter_node()
	if target.has_method("hurt"):
		return bool(target.call("hurt", info))
	if target is AttributesComponent:
		return (target as AttributesComponent).take_damage(info)
	if target.has_method("take_damage"):
		var element := int(_stats.element) if _stats.element_ratio > 0.0 else int(WeaponDefs.Element.NONE)
		target.take_damage(info.damage_value, pos, normal, crit, weak, element)
		info.final_damage = info.damage_value
		info.crit = 1 if crit else 0
		return true
	return false


## 开枪的那个人是谁。**不能**直接拿 `get_parent()`：枪挂在 `$ModelPivot` 下，
## 父节点是骨骼挂点，`FactionDefs.faction_of()` 读它是空阵营，于是
## `HealthComponent._raid_blocked()` 的「来源分支」会判成
## `not nodes_hostile(挂点, 目标)` = 拦下 —— 玩家打任何有阵营的目标（锈潮、
## 敌方）都是 0 伤害。往上走到第一个有阵营的实体，正常就是 Player
## （`main.gd` 把它加进了 `player` 组，单机恒为己方）；找不到才退回父节点。
func _shooter_node() -> Node:
	var n := get_parent()
	while n != null:
		if FactionDefs.faction_of(n) != "":
			return n
		n = n.get_parent()
	return get_parent()


## F-33：拿持有这把武器的玩家（单机时 `_shooter_node()` 会退到 ModelPivot，
## 没有 hit_box_rids()）。
func _owner_player() -> Player:
	var n := get_parent()
	while n != null:
		if n is Player:
			return n as Player
		n = n.get_parent()
	return null


func _spawn_projectile(spread_angle: float) -> Bullet:
	var b := BULLET_SCENE.instantiate() as Bullet
	_scene_root().add_child(b)
	var origin := shot_origin()
	b.global_position = origin
	b.launch(_shot_direction(origin), _build, _shooter_node(), spread_angle, _throw_power)
	return b


## 联机：把这一发的最终方向广播给其它玩家，用来复现枪口到落点的光带。
## 只上报玩家本地自己的枪；服务器替身 / 远端木偶不开本地子弹，不参与上报。
func _report_net_shot(dirs: PackedVector3Array) -> void:
	if dirs.is_empty() or _data == null or _stats == null:
		return
	var kind := _data.get_projectile_kind()
	if kind != WeaponDefs.ProjectileKind.BULLET \
			and kind != WeaponDefs.ProjectileKind.ARROW:
		return
	var shooter := _shooter_node() as Player
	if shooter == null or shooter.net_role != NetDefs.Avatar.LOCAL:
		return
	var net := NetService.of(get_tree())
	if net == null or net.role == NetDefs.Role.OFFLINE or net.role == NetDefs.Role.SERVER:
		return
	var color := Color(1.0, 0.86, 0.42)
	if _build != null and _build.ammo != null:
		color = _build.ammo.trail_color()
	var width := clampf(0.075 * FeelTuning.FX_TRACER_WIDTH, 0.02, 0.20)
	net.report_shot(shot_origin(), dirs, color,
		clampf(_stats.bullet_distance, 2.0, 200.0), width,
		clampf(_stats.damage, 0.0, 200.0), str(_data.id))


## 出膛方向：从枪口指向瞄准点，**保留 y**，所以枪线自带俯仰。
## 贴脸瞄（准星落点比枪口还近）时收敛会把方向抖飞，退回朝向。
func cache_skeletal_shot_target(origin: Vector3) -> void:
	# 同一发的骨骼瞄准、弹丸、枪口效果共享一次命中盒吸附结果。
	# 转动上身会移动枪口，不能在出膛时重新吸附另一部位后让弹道换线。
	_skeletal_shot_target = _snap_aim_point(origin)
	_skeletal_target_cached = true

func get_skeletal_aim_target(origin: Vector3) -> Vector3:
	return _skeletal_shot_target if _skeletal_target_cached else _snap_aim_point(origin)

func _shot_direction(origin: Vector3) -> Vector3:
	if _aim_point == Vector3.ZERO:
		return _aim_dir
	var target := get_skeletal_aim_target(origin)
	var d := target - origin
	var flat := Vector3(d.x, 0.0, d.z)
	if flat.length() < FeelTuning.CONVERGE_MIN:
		return _aim_dir
	if d.length_squared() < 0.000001:
		return _aim_dir
	return d.normalized()

func presentation_target(origin: Vector3) -> Vector3:
	var target := get_skeletal_aim_target(origin)
	var offset := target - origin
	if _aim_point == Vector3.ZERO or Vector2(offset.x,offset.z).length() < FeelTuning.CONVERGE_MIN or offset.length_squared() < 0.000001:
		return origin + _aim_dir * 1000.0
	return target


## 把水平面上的瞄准点拉到敌人命中盒的真实表面上（对齐鸭科夫的扇形扫描）。
## 扫不到任何伤害盒就原样退回 —— 这时枪线就是"枪口 → 水平面交点"，
## 因为枪口比平面高约 0.28 m，近处自然下扎、远处渐近水平。
func _snap_aim_point(origin: Vector3) -> Vector3:
	if _stats == null:
		return _aim_point
	var space := get_world_3d().direct_space_state
	if space == null:
		return _aim_point
	var flat := Vector3(_aim_point.x - origin.x, 0.0, _aim_point.z - origin.z)
	if flat.length_squared() < 0.000001:
		return _aim_point
	flat = flat.normalized()
	# 绕这条水平轴转 = 纯俯仰扫，扫面就落在"枪口 + 准星方向"那个竖直平面里
	var axis := flat.cross(Vector3.UP)
	if axis.length_squared() < 0.000001:
		return _aim_point
	axis = axis.normalized()
	# 吸附射线只扫到武器自己的有效射程：短射程武器在 30m 外吸到目标时，
	# 子弹会先按 bullet_distance 销毁，表现为"自动命中却没伤害"。
	var reach := maxf(_stats.bullet_distance - FeelTuning.AIM_SNAP_START, 0.1)
	var steps := int(FeelTuning.AIM_FAN_UP / FeelTuning.AIM_FAN_STEP) \
		+ int(FeelTuning.AIM_FAN_DOWN / FeelTuning.AIM_FAN_STEP) + 1
	for i in steps:
		# 0° → 向上到 AIM_FAN_UP → 回头向下到 AIM_FAN_DOWN，和鸭科夫同一个顺序
		var n := i if i <= int(FeelTuning.AIM_FAN_UP / FeelTuning.AIM_FAN_STEP) \
		else -(i - int(FeelTuning.AIM_FAN_UP / FeelTuning.AIM_FAN_STEP))
		var dir := flat.rotated(axis, deg_to_rad(FeelTuning.AIM_FAN_STEP * float(n)))
		var from := origin + dir * FeelTuning.AIM_SNAP_START
		var box_q := PhysicsRayQueryParameters3D.create(from, from + dir * reach, AIM_SNAP_MASK)
		box_q.collide_with_bodies = true
		box_q.collide_with_areas = true
		var box_hit := space.intersect_ray(box_q)
		if box_hit.is_empty():
			continue
		var point := box_hit["position"] as Vector3
		if from.distance_to(point) <= 0.1:
			continue
		# 中间隔着墙 / 地面就不算数：鸭科夫在这里再打一条粗射线单独查障碍
		var block_q := PhysicsRayQueryParameters3D.create(
			from, point - dir * 0.02, AIM_BLOCK_MASK)
		block_q.collide_with_bodies = true
		block_q.collide_with_areas = true
		if not space.intersect_ray(block_q).is_empty():
			continue
		return point
	return _aim_point


func _finish_reload() -> void:
	var cap := int(_stats.capacity)
	var need := cap - _mag
	var reserve := _reserve_of_current()
	var take := mini(need, reserve)
	if _data.loose_shell_reload:take=mini(take,1)
	if take > 0:
		if inventory != null:
			inventory.consume_ammo(_build.ammo, take)
		else:
			_set_reserve_of_current(reserve - take)
	_mag += take
	if _data.loose_shell_reload and take>0:
		_loose_loaded+=1
		Sfx.play_click()
		ammo_changed.emit(_mag,_reserve_of_current())
		if _loose_loaded<_loose_total and _mag<cap and _reserve_of_current()>0:
			_reload_timer+=_loose_interval
			return
	_reloading = false
	if take > 0 and field_visual != null and field_visual.has_method("finish_reload_visual"):
		field_visual.call("finish_reload_visual")
	if not _data.loose_shell_reload:
		Sfx.play_click()
		ammo_changed.emit(_mag, _reserve_of_current())


func _rebuild_attachments() -> void:
	if _attach_root == null or _build == null:
		return
	feed_exchange.clear()
	if _field_source != _data.field_visual:
		if is_instance_valid(field_visual):
			if is_instance_valid(_flash_anchor):
				_flash_anchor.reparent(_muzzle, false)
			_model.remove_child(field_visual)
			field_visual.queue_free()
		field_visual = null
		_field_source = _data.field_visual
		if _field_source != null:
			field_visual = _field_source.instantiate() as Node3D
			_model.add_child(field_visual)
	_gun.visible = field_visual == null
	if field_visual == null:
		_gun.mesh = Exterior.body_mesh(_data, _build)
	if field_visual != null:
		field_visual.call("apply_build", _build)
	for c in _attach_root.get_children():
		_attach_root.remove_child(c)
		c.queue_free()
	# 先把上次藏起来的枪身部件放出来，再按这一轮的配件重新藏
	_restore_base_parts()
	var archive_art: Resource = _data.workbench_visual
	if field_visual == null and archive_art != null and archive_art.has_method("part_view"):
		_gun.mesh = archive_art.base_model
		for slot: int in _data.get_slots():
			var display: MeshInstance3D = archive_art.part_view(_data,slot,_build.get_attachment(slot))
			if display != null:
				_attach_root.add_child(display)
		_sync_field_flash()
		return
	if _build.assembly != null:
		_rebuild_modular_parts()
		_sync_field_flash()
		return
	for slot in _build.attachments:
		var a := _build.attachments[slot] as AttachmentData
		if a == null:
			continue
		if a.hides_base_part:
			_hide_base_part(int(slot))
		# The Field animation owns both magazine instances (installed and spare).
		if field_visual != null and int(slot) == WeaponDefs.SlotType.MAGAZINE and Exterior.display_mesh(a,_data.id) != null:
			continue
		var view := Exterior.part(a,_data,_data.get_socket(int(slot)))
		if view != null:
			_attach_root.add_child(view)
			continue
		if not Exterior.entry(a.id).is_empty() or (field_visual != null and FieldAppearance.owns_attachment_mesh(int(slot), a)):
			continue
		if a == null or a.mesh == null:
			continue
		var mi := MeshInstance3D.new()
		mi.name = a.id
		mi.mesh = a.mesh
		mi.transform = a.mount_transform(_data.get_socket(int(slot)))
		mi.material_override = _gun_material()
		_attach_root.add_child(mi)
	var mag := _build.get_attachment(WeaponDefs.SlotType.MAGAZINE)
	var mounted := _attach_root.get_node_or_null(NodePath(mag.id)) as MeshInstance3D if mag != null else null
	feed_exchange.configure(_gun,_data,mounted)
	_sync_field_flash()


## 旧 Muzzle 仍供模拟与瞄准读取；视觉光焰可随美术端点，不改变弹道起点。
func _sync_field_flash() -> void:
	var target: Node3D = _muzzle
	if is_instance_valid(_presented_muzzle):
		target = _presented_muzzle
	elif field_visual != null:
		var front := field_visual.get_node("A08F") as Node3D
		target = field_visual.get_node("A08F/Muzzle" if front.visible else "A01/Muzzle_Base") as Node3D
	elif not is_instance_valid(_flash_anchor):
		return
	if not is_instance_valid(_flash_anchor):
		_flash_anchor = Node3D.new()
		_flash_anchor.name = "FieldFlashAnchor"
		_model.add_child(_flash_anchor)
		for effect in [_flash, _flash_light, _flash_glow, _flash_smoke]:
			if is_instance_valid(effect):
				effect.reparent(_flash_anchor, false)
	if _flash_anchor.get_parent() != target:
		_flash_anchor.reparent(target, false)
	_flash_anchor.transform = Transform3D.IDENTITY
	# Keep effect ownership stable when the displayed attachment is removed or replaced.
	if field_visual != null and _build != null:
		var part := _build.get_attachment(WeaponDefs.SlotType.MUZZLE)
		var tip := _attach_root.get_node_or_null(NodePath(part.id)) as MeshInstance3D if part != null else null
		if tip != null and tip.has_meta("exterior_path"):
			var bounds := tip.get_aabb()
			var point := bounds.get_center()
			point.z = bounds.end.z
			_flash_anchor.global_position = tip.to_global(point)

## 模块枪：每个装配节点一个 MeshInstance，变换来自装配树（父件带子插座）。
func _rebuild_modular_parts() -> void:
	for node in _build.assembly.ordered_nodes():
		var att := _build.get_node_part(node.id)
		if att == null:
			continue
		# The Field scene already draws the installed magazine and its animated twin.
		if field_visual != null and node.legacy_slot == WeaponDefs.SlotType.MAGAZINE \
				and Exterior.display_mesh(att, _data.id) != null:
			continue
		var view := Exterior.part(att,_data,_build.get_node_socket(node.id),node.id)
		if view != null:
			_attach_root.add_child(view)
			continue
		if not Exterior.entry(att.id).is_empty() or att.mesh == null:
			continue
		var mi := MeshInstance3D.new()
		mi.name = att.id
		mi.mesh = att.mesh
		mi.transform = _build.get_part_transform(node.id)
		mi.material_override = part_material(att)
		_attach_root.add_child(mi)


## 固定基础件与改装槽无关：例如 M4 的缓冲管必须始终存在，
## 否则空枪的机匣背面会直接截断，枪托也无处安装。
func _apply_base_detail() -> void:
	if _gun == null or _data == null:
		return
	var extra := _gun.get_node_or_null("BaseDetail") as MeshInstance3D
	if extra == null:
		extra = MeshInstance3D.new()
		extra.name = "BaseDetail"
		_gun.add_child(extra)
	extra.mesh = _data.base_detail_mesh
	extra.transform = _data.base_detail_transform
	extra.material_override = _gun.material_override
	extra.visible = _data.base_detail_mesh != null


## 枪身上所有 `Part<槽位>` 部件恢复显示。
func _restore_base_parts() -> void:
	if _gun == null:
		return
	for c in _gun.get_children():
		var n := c as Node3D
		if n != null:
			n.visible = true


## 消音器盖住枪口、枪托盖住原托：枪身按槽位拆成子节点时才看得出效果
## （约定命名 `PartMuzzle` / `PartStock` …，见 WeaponDefs.slot_key）。
## 现在枪械都是整块网格，没有可分部件，这里找不到就安静跳过。
func _hide_base_part(slot: int) -> void:
	if _gun == null:
		return
	var key := WeaponDefs.slot_key(slot)
	if key == "":
		return
	var part := _gun.get_node_or_null("Part" + key) as Node3D
	if part != null:
		part.visible = false


func _find_shootable(node: Node) -> Node:
	var n := node
	while n != null:
		if n is Player:
			return (n as Player).get_attributes()
		if n.has_method("hurt") or n.has_method("take_damage"):
			return n
		n = n.get_parent()
	return null


func _scene_root() -> Node:
	var tree := get_tree()
	if tree != null and tree.current_scene != null:
		return tree.current_scene
	return get_parent()


func _build_flash() -> void:
	# 三层：星芒核心 + 柔光晕 + 余烟。贴图是灰阶遮罩，颜色每发按弹种染色。
	var star := QuadMesh.new()
	star.size = Vector2(1.30, 1.30)
	_flash.mesh = star
	_flash.material_override = FxLib.sprite_material(FxLib.TEX_STAR,
		Color(1.0, 0.92, 0.72), 5.0)
	_flash.visible = false

	_flash_glow = MeshInstance3D.new()
	_flash_glow.name = "MuzzleGlow"
	var glow := QuadMesh.new()
	glow.size = Vector2(0.90, 0.90)
	_flash_glow.mesh = glow
	_flash_glow.material_override = FxLib.sprite_material(FxLib.TEX_GLOW,
		Color(1.0, 0.86, 0.62), 0.8)
	_flash_glow.visible = false
	_muzzle.add_child(_flash_glow)

	_flash_light.visible = false
	_flash_light.omni_range = 5.0
	_flash_light.light_energy = 0.0


## 枪口焰尺寸：武器表里的 `muzzle_flash_scale` × 枪型系数。
## 霰弹最炸、手枪最小 —— 光看焰形就能分出枪种。
func _flash_scale() -> float:
	var base := 1.0 if _stats == null else _stats.muzzle_flash_scale
	var wt := WeaponDefs.GunType.AR
	if _data != null:
		wt = _data.weapon_type
	var factor := 1.0
	match wt:
		WeaponDefs.GunType.SMG:
			factor = 0.85
		WeaponDefs.GunType.SHOTGUN:
			factor = 1.35
		WeaponDefs.GunType.BOLT_SNIPER:
			factor = 1.15
		WeaponDefs.GunType.DMR:
			factor = 1.10
		WeaponDefs.GunType.MAGNUM:
			factor = 0.95
		WeaponDefs.GunType.LMG:
			factor = 1.20
		WeaponDefs.GunType.PISTOL:
			factor = 0.80
		_:
			factor = 1.0
	return base * factor * FeelTuning.FX_FLASH_SCALE


## 枪口焰的颜色：弹种色（燃烧=橙红、EMP=蓝）向白混 35%。
## 焰心必须是白热的，弹种色只留在外圈，否则大火球会糊成一团纯色。
func _flash_tint() -> Color:
	var c := Color(1.0, 0.88, 0.55)
	if _build != null and _build.ammo != null:
		c = _build.ammo.trail_color()
	return c.lerp(Color(1.0, 0.97, 0.92), 0.35)
