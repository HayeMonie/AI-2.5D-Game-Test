extends RefCounted
## 画布层级的唯一约定（`CanvasLayer.layer`，数值越大越靠前）。
##
## 0    默认画布：直接挂在 Node3D / 根窗口下的裸 Control
## 1    HUD：hud.tscn / vitals / 载具 HUD / 提示带
## 30   教程横幅（tutorial_ui.gd）
## 40   成就 toast
## 100  GM 调试面板（**故意低于地图**：GM 的"传送到这里"右键菜单画在 map_ui 上）
## 110  地图：小地图 + 大地图（map_ui.tscn）
## 130  全屏二级界面：背包 / 仓库 / 后勤 v2 / 商人 / 改枪 / 经济 / 结算 / 设置 / 手册
##
## 规则：二级界面一律高于 110。它们的整屏背板会把常驻小地图压在下面，
## 打开仓库 / 背包时小地图不会再盖住面板内容。`MapHud` 同时会在
## `UiGuard.fullscreen_panel_open()` 为真时停画小地图，免得背板半透明时
## 左上角还透出一块地图。
##
## `.tscn` 不能引用常量，场景里的 `layer = 130` 要和这里保持一致：
## inventory.tscn / logi.tscn / trader_panel.tscn / gunsmith.tscn /
## economy_panel.tscn / raid_panel.tscn。
## 代码里现建的 CanvasLayer 直接引用下面的常量。

const HUD := 1
const GM := 100
const MAP := 110
const MODAL := 130
