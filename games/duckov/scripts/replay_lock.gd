class_name ReplayLock
## 回放/抓帧期间置 true：`main.gd` 不再用「真实鼠标位置」改写瞄准点，
## 瞄准完全交给输入脚本的 aim 事件。
## 不锁的话真窗口下两次同种子回放会分叉——`vp.get_mouse_position()` 取的是
## 操作系统光标，跑批时它在哪、动没动都不受控，实测两次回放 yaw 差到 5.68 rad，
## 逐帧图 SSIM 只有 0.53。headless 下光标恒为 (0,0) 才会「看起来」可复现。
static var active := false
