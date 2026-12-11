class_name AttachmentData
extends Resource
## 一个枪械配件：装在哪个槽位、改哪些属性、模型挂在哪。
##
## 槽位和加成体系照搬逃离鸭科夫：槽位是 枪口 / 握把 / 瞄具 / 枪托 / 弹匣 /
## 战术（激光）/ 特殊（武器专属模组）；配件命名里的后缀就是它的取向 ——
## REC 后坐、SCA 散布、ADS 瞄准速度、DAM 伤害、DIS 射程、SIL 消音、
## CAP 弹匣容量、REL 换弹/减重、MOV 机动、CIT 暴击、Lv1~4 品质分级。
##
## 想加新配件：在 `data/attachments/<槽位>/` 下丢一个 .tres 就行，
## `WeaponRegistry` 会自己扫出来，不需要改任何代码。

@export var id := ""
@export var display_name := "配件"
@export var description := ""
@export var slot: WeaponDefs.SlotType = WeaponDefs.SlotType.MUZZLE
@export var icon_color := Color(0.75, 0.78, 0.82)

@export_group("适配")
## 能装在哪几类枪上；空数组 = 所有类别都能装
@export var gun_types: Array[int] = []
## 模块化平台的专属限制；空 = 不限制。旧平铺枪不会接受填了平台的核心件。
@export var platform_ids: Array[String] = []
## 武器专属标签（对应鸭科夫的 Tag_Acc_Mosin / Tag_Acc_M700 这类"专用"标签）。
## 填了就只给挂同样 require_tag 的枪用。
@export var require_tag := ""
## 需要枪上有对应槽位；填 false 表示无视槽位表（调试 / 通用件用）
@export var require_slot := true

@export_group("属性")
@export var modifiers: Array[StatMod] = []
## 装上以后额外解锁一个开火模式（-1 = 不解锁）。
## 鸭科夫的"M14 全自动模组 / StG 77 半自动模组"就是这一类特殊配件。
@export var grants_fire_mode: int = -1

@export_group("外观")
@export var mesh: Mesh = null
## 装在枪身上的局部偏移（枪口朝 +Z）。不填就用槽位默认挂点。
@export var mount_offset := Vector3.ZERO
@export var mount_rotation_degrees := Vector3.ZERO
@export var mount_scale := 1.0
## 装在枪身上以后要不要隐藏枪的对应部位（消音器盖住枪口之类）
@export var hides_base_part := false

@export_group("装配树")
## 节点 ID；空 = 旧平铺配件。模块枪上的部件必须填。
@export var node_id := ""
## AssemblyDefs.PartKind；-1 = 按 slot 推断。
@export var part_kind: int = -1
## 安装时要求父级提供的接口。
@export var required_interfaces: Array[String] = []
## 安装后向子节点提供的接口。
@export var provided_interfaces: Array[String] = []
## 部件自身提供的子接口：socket 名 -> 相对本部件原点的 Transform3D。
@export var child_sockets: Dictionary = {}
## 枪管/弹匣等口径限制；空 = 不限制。
@export var caliber_id := ""
## 枪口螺纹标签，例如 THREAD_1_2X28。
@export var thread := ""
## 枪管长度（毫米）；0 = 不适用。
@export var barrel_length_mm := 0.0
## 护木类部件要求的最短枪管（毫米）；0 = 不限制。
@export var min_barrel_mm := 0.0
## 护木/导轨可提供的战术位数量。
@export var rail_slots := 0
## true = 模块枪的核心件；旧平铺枪会拒绝。
@export var core_part := false

@export_group("其他")
@export var base_value := 100
@export var weight := 0.4


func fits(gun_type: int, slots: Array, gun_tag: String, platform_id := "") -> bool:
	return fit_result(gun_type, slots, gun_tag, platform_id).ok


## 给 UI 用的结构化兼容结果。纯资源规则与背包事务原因分开：
## NOT_OWNED / INVENTORY_FULL 由改枪台在提交前补充。
func fit_result(gun_type: int, slots: Array, gun_tag: String, platform_id := "") -> Dictionary:
	if not platform_ids.is_empty() and platform_id != "" \
			and platform_id not in platform_ids:
		return _fit_fail(&"PLATFORM_MISMATCH", "平台不匹配：需要 %s" % ", ".join(platform_ids))
	if not platform_ids.is_empty() and platform_id == "":
		return _fit_fail(&"PLATFORM_ONLY", "这是模块化枪械专用件")
	if core_part:
		return _fit_fail(&"TREE_ONLY", "需要模块化枪械")
	if require_slot and int(slot) not in slots and slot not in slots:
		return _fit_fail(&"SLOT_MISSING", "这把枪没有该槽位")
	if not gun_types.is_empty() and int(gun_type) not in gun_types:
		return _fit_fail(&"GUN_TYPE_MISMATCH", "枪型不匹配")
	if require_tag != "" and require_tag != gun_tag:
		return _fit_fail(&"TAG_MISMATCH", "需要专属标签：%s" % require_tag)
	return {"ok": true, "reason_code": &"OK", "text": "可安装"}


func _fit_fail(code: StringName, text_value: String) -> Dictionary:
	return {"ok": false, "reason_code": code, "text": text_value}


func slot_name() -> String:
	return WeaponDefs.slot_name(slot)


func kind_name() -> String:
	if part_kind >= 0:
		return AssemblyDefs.kind_name(part_kind)
	return slot_name()


func is_tree_part() -> bool:
	return node_id != "" or core_part


func provides(interface: String) -> bool:
	return interface in provided_interfaces


func requires_all(interfaces: Array[String]) -> bool:
	for i in interfaces:
		if i not in required_interfaces:
			return false
	return true


## 配件的一句话摘要，改枪面板的列表里直接显示。
func summary() -> String:
	var parts: Array[String] = []
	for m in modifiers:
		parts.append((m as StatMod).describe())
	return "  ".join(parts) if not parts.is_empty() else description


## 挂到枪身上时的局部变换；自定义偏移/旋转是相对枪的槽位挂点，
## 不能把槽位位置本身丢掉（否则带自定义偏移的配件会掉回枪身原点）。
func mount_transform(slot_transform: Transform3D) -> Transform3D:
	var t := slot_transform
	if mount_offset != Vector3.ZERO or mount_rotation_degrees != Vector3.ZERO or not is_equal_approx(mount_scale, 1.0):
		var local := Transform3D(
			Basis.from_euler(Vector3(
				deg_to_rad(mount_rotation_degrees.x),
				deg_to_rad(mount_rotation_degrees.y),
				deg_to_rad(mount_rotation_degrees.z))).scaled(Vector3.ONE * mount_scale),
			mount_offset)
		t = t * local
	return t
