class_name AssemblyDefs
extends RefCounted
## 模块化枪械的部件类型与接口标签。
##
## 节点用字符串 ID（barrel / handguard / muzzle ...），部件用 AttachmentData
## 承载；这样旧平铺槽位和新的装配树可以共用背包、商店和资源扫描。

enum PartKind {
	BARREL,
	GAS,
	HANDGUARD,
	STOCK,
	GRIP,
	MAGAZINE,
	MUZZLE,
	OPTIC,
	TACTICAL,
	ADAPTER,
}

const PART_KIND_NAMES := {
	PartKind.BARREL: "枪管",
	PartKind.GAS: "导气",
	PartKind.HANDGUARD: "护木",
	PartKind.STOCK: "枪托",
	PartKind.GRIP: "握把",
	PartKind.MAGAZINE: "弹匣",
	PartKind.MUZZLE: "枪口",
	PartKind.OPTIC: "瞄具",
	PartKind.TACTICAL: "战术",
	PartKind.ADAPTER: "转接",
}

const IF_AR15_BARREL_NUT := "AR15_BARREL_NUT"
const IF_AR15_STOCK := "AR15_STOCK"
const IF_AR15_GRIP := "AR15_GRIP"
const IF_AR15_MAGWELL := "AR15_MAGWELL"
const IF_PICATINNY_TOP := "PICATINNY_TOP"
const IF_MLOK := "MLOK"
const IF_AK_BARREL_TRUNNION := "AK_BARREL_TRUNNION"
const IF_AK_STOCK := "AK_STOCK"
const IF_AK_GRIP := "AK_GRIP"
const IF_AK_MAGWELL := "AK_MAGWELL"
const IF_AK_SIDE_RAIL := "AK_SIDE_RAIL"
const IF_AK_DUST_COVER_RAIL := "AK_DUST_COVER_RAIL"
const IF_THREAD_1_2X28 := "THREAD_1_2X28"
const IF_THREAD_5_8X24 := "THREAD_5_8X24"
const IF_THREAD_M13_5X1 := "THREAD_M13_5X1"

## 模型单位换算：1 mm = 0.00062 世界单位（和旧整枪网格同一比例）。
## 生成器 `tools/gen_modular_assets.py` 用同一个数，探针会核对枪口插座
## 是否落在枪管网格末端，防止两边改漂。
const MM := 0.00062

## 机匣几何基准（世界单位，枪口朝 +Z，上方 +Y，枪膛轴线 y=0）。
## AR：机匣前端 = 枪管螺母面；缓冲管从机匣后端伸到 stock_z。
const RECV_FRONT := 0.100
const AR_RECV_REAR := -0.055
const AR_STOCK_Z := -0.179
const AR_BUFFER_R := 0.0125
const AR_BUFFER_Y := 0.006
const AK_RECV_FRONT := 0.095
const AK_RECV_REAR := -0.078
## 瞄具导轨中心（AR 顶轨 / AK 防尘盖顶）。
const AR_OPTIC_Z := -0.010
const AR_OPTIC_Y := 0.032
const AK_OPTIC_Z := -0.020
const AK_OPTIC_Y := 0.030
## 握把 / 弹匣井基准。
const GRIP_Z := -0.038
const GRIP_Y := -0.030
const MAG_Z := 0.050
const MAG_Y := -0.045


static func kind_name(kind: int) -> String:
	return PART_KIND_NAMES.get(kind, "部件") as String


static func kind_of_node(node_id: String) -> int:
	match node_id:
		"barrel":
			return PartKind.BARREL
		"gas":
			return PartKind.GAS
		"handguard":
			return PartKind.HANDGUARD
		"stock":
			return PartKind.STOCK
		"grip":
			return PartKind.GRIP
		"magazine":
			return PartKind.MAGAZINE
		"muzzle":
			return PartKind.MUZZLE
		"optic":
			return PartKind.OPTIC
		"tactical_1", "tactical_2":
			return PartKind.TACTICAL
		"stock_mount", "optic_mount":
			return PartKind.ADAPTER
	return -1
