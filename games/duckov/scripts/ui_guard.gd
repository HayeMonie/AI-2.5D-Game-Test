extends RefCounted
class_name UiGuard
## 全屏面板（背包 / 改枪台 / 大地图 / 后备箱）开着的时候，鼠标归 UI 用。
## 世界那边凡是靠鼠标驱动的东西都要让位：开火、举枪瞄准、
## 以及"鼠标位置 → 瞄准点 → 角色转身 / 镜头偏移"这条链。
## 否则在背包里点格子、拖物品就会顺带打空一个弹匣。

const MedicalInputLock := preload("res://games/duckov/scripts/medical/player_medical_lock.gd")
const SupplyUIX := preload("res://games/duckov/scripts/ui/supply_ui.gd")


## true = 鼠标正在被某个面板使用，世界侧应当收手。
static func mouse_taken() -> bool:
	return TutorialHelp.is_open or InventoryPanel.is_open or GunsmithPanel.is_open \
		or MapHud.is_open or VehicleUI.trunk_open or LogiPanel.is_open \
		or TraderPanel.is_open or SettingsPanel.is_open or LogiV2Panel.is_open \
		or TeamLogiPanel.is_open or SupplyUIX.is_open


## P 键手册是否占着界面。玩家移动 / 载具输入只在手册打开时锁，
## 不把背包、地图等原有面板的行为一起改掉。
static func manual_open() -> bool:
	return TutorialHelp.is_open


## 鼠标不该开枪的场合 = 上面那些全屏面板 + GM 调试面板。
## GM 面板**不**在里面冻结瞄准点（它只占右边一列，而且"传送到准星"要靠
## 鼠标实时位置），所以开火和瞄准分成两个口径。
static func fire_blocked() -> bool:
	return mouse_taken() or GmPanel.is_open or MedicalInputLock.is_locked()


## 带整屏背板的二级界面是否占着屏幕。
##
## 这些面板的 CanvasLayer 是 130（见 `scripts/ui/ui_layers.gd`），小地图 /
## 大地图是 110，所以面板本来就在地图上面；这里再给 `MapHud` 一个口径，
## 让它在面板开着时**不画**小地图 —— 背板是半透明的（0.84~0.92），
## 只靠图层压的话左上角还会透出一块地图。
##
## 故意**不含** MapHud 自己：大地图归 `MapHud.is_open` 管，`MapHud` 用它
## 判断"别的界面是否把地图压在下面"。
static func fullscreen_panel_open() -> bool:
	return InventoryPanel.is_open or GunsmithPanel.is_open or LogiPanel.is_open \
		or TraderPanel.is_open or EconomyPanel.is_open or RaidPanel.is_open \
		or SettingsPanel.is_open or TutorialHelp.is_open or LogiV2Panel.is_open \
		or TeamLogiPanel.is_open or VehicleUI.trunk_open or SupplyUIX.is_open


## 鼠标此刻悬停在某个会接收点击的 Control 上（教程横幅的按钮、以及以后任何
## 悬停可点的小控件）。这一刻的左键归 UI 用：世界侧不该把"点按钮"当成
## "扣扳机"，否则点教程的"继续 / 跳过"会顺手开一枪。
## 悬停判定天然覆盖"点下去"那一刻（点按钮前鼠标必然已经悬在上面）。
static func mouse_over_ui(viewport: Viewport) -> bool:
	if viewport == null:
		return false
	return viewport.gui_get_hovered_control() != null
