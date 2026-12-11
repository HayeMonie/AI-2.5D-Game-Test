class_name TutorialBus
extends RefCounted
## TUT.1 教学事件总线（TU-02 触发器的底座）。
## 任何系统一行 `TutorialBus.fire("bullet_hit", {...})` 就能把"刚发生了什么"
## 报给教学系统，不需要拿到 TutorialManager 的引用，也不依赖场景结构；
## 没有听众时是纯空操作，工具场景 / headless 里零开销。
##
## 约定的事件名（steps.tres 的 done.kind 与 GM 强制触发都按这些名字）：
##   bullet_hit  {target, pos}  子弹命中了目标（靶子 / 敌人 / 玩家）
##   unit_died   {node}         有单位死亡（击杀统计；玩家自己死亡不算）
##   search      {box}          搜刮了一次容器
##   shop_buy    {item, n}      商店买入成交
##   shop_sell   {item, n}      商店卖出成交
##   core_deliver {}            能源核心被送回安全区（GM 强制 / RaidService）

static var _listeners: Array[Callable] = []


static func fire(kind: String, data: Dictionary = {}) -> void:
	for c in _listeners:
		c.call(kind, data)


static func listen(cb: Callable) -> void:
	if not _listeners.has(cb):
		_listeners.append(cb)


static func ignore(cb: Callable) -> void:
	_listeners.erase(cb)


static func clear() -> void:
	_listeners.clear()
