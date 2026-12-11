extends RefCounted
## AID.2 刷敌人的唯一入口（GM 面板 / aid_test / 主场景 `--aid-demo` 共用）。
## 正式的点位 / 密度 / 刷新规则是 AID.3 的 A-23，这里只负责"在某处摆一队"。

const SoldierScript := preload("res://games/duckov/scripts/ai/ai_soldier.gd")
const AiSquad := preload("res://games/duckov/scripts/ai/ai_squad.gd")
const NavServiceScript := preload("res://games/duckov/scripts/nav/nav_service.gd")

## 一队的默认编制：预设 + 武器（vector9 冲锋枪 / m4 步枪 / toz66 霰弹，都在 DEFAULT_LOADOUT 里）
const SQUAD_KIT := [
	["EnemyPreset_Scav_Elete", ["m4"], "Scav 头目"],
	["EnemyPreset_Scav", ["vector9"], "Scav"],
	["EnemyPreset_Scav", ["toz66"], "Scav"],
	["EnemyPreset_Scav_Farm", ["vector9"], "Scav"],
]

static var _serial := 0


## 在 center 周围 spread 米内摆 count 个，同一小队。返回成员数组
static func spawn_squad(parent: Node, center: Vector3, count := 3, spread := 5.0, face_yaw_deg := NAN) -> Array:
	var squad := AiSquad.new("squad_%d" % _serial)
	var out: Array = []
	for i in count:
		var kit: Array = SQUAD_KIT[i % SQUAD_KIT.size()]
		var p := _snap(center + Vector3(cos(TAU * i / count), 0.0, sin(TAU * i / count)) * (spread if i > 0 else 0.0))
		var s := spawn_one(parent, p, kit[0] as String, kit[1] as Array, false,
			face_yaw_deg if not is_nan(face_yaw_deg) else randf() * 360.0, kit[2] as String)
		s.call("join_squad", squad)
		out.append(s)
	return out


static func spawn_one(parent: Node, p: Vector3, preset := "EnemyPreset_Scav", loadout: Array = ["vector9"],
		guard := false, yaw_deg := 0.0, label := "") -> Node3D:
	_serial += 1
	# 安全区禁入从生成点开始：GM / AID 把哨兵刷在基地里时，落在边界外。
	p = RaidZone.keep_out(p, 0.35)
	var s: Node3D = SoldierScript.new()
	s.name = "AiSoldier_%d" % _serial
	s.set("preset", preset)
	var lo: Array[String] = []
	for l in loadout:
		lo.append(str(l))
	s.set("loadout", lo)
	s.set("guard", guard)
	s.set("guard_yaw_deg", yaw_deg)
	s.set("display_name", "%s-%d" % [label if label != "" else preset.replace("EnemyPreset_", ""), _serial])
	parent.add_child(s)
	s.call("place_at", p + Vector3(0.0, 0.2, 0.0))
	s.rotation.y = deg_to_rad(yaw_deg)
	return s


static func _snap(p: Vector3) -> Vector3:
	var svc := NavServiceScript.of()
	if svc != null and svc.call("is_ready", "duck"):
		var q: Vector3 = svc.call("closest_point", p, "duck")
		if Vector2(q.x - p.x, q.z - p.z).length() < 4.0:
			# 导航网顶点比地面高半米左右（Recast 的体素顶面），落在网点上让它掉下去贴地
			return q
	return p
