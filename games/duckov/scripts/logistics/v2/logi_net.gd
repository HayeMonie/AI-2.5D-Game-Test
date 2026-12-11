class_name LogiNet
extends RefCounted
const PURCHASE_GATEWAY := preload("res://games/duckov/scripts/shop/purchase_gateway.gd")
## 后勤 v2 账本的联机入口（NET-16）。
##
## 权威侧（单机 / 监听主机 / 专用服务器）直接执行本地实现，零改动、零延迟；
## 纯客户端把写操作翻译成意图发给服务器，结果与镜像走
## `NetService.request_logi` → `LogiServiceV2.net_apply` 回来。
##
## 铁律：客户端**不**改本地账本。`LogiServiceV2` 的写接口在非权威侧一律返回
## 中性值，就算某个 UI 忘了走这里，也造不出第二本账。


## 本进程是不是纯客户端（有联机服务且不做权威模拟）。
static func is_client(tree: SceneTree) -> bool:
	var ns := NetService.of(tree)
	return ns != null and not NetDefs.simulates(ns.role)


## 意图已经发出、结果还没回来。
static func is_pending(res: Variant) -> bool:
	return res is Dictionary and bool((res as Dictionary).get("pending", false))


## 发一笔写操作。
##
## `local_call` 是权威侧的本地实现（通常就是 `svc.xxx(...)` 的 Callable）；
## 客户端不会调用它，只拿到 `{"pending": true, "req": N}` 或 `null`（断线）。
static func op(tree: SceneTree, op_name: String, args: Array,
		local_call: Callable, player: Node = null) -> Variant:
	var ns := NetService.of(tree)
	if ns == null or NetDefs.simulates(ns.role):
		# BUG.40：单机 / 主机与服务器 RPC 共用同一个交易入口。保留 `local_call`
		# 只为兼容旧调用签名；真正的写操作由网关收口。
		var svc := LogiServiceV2.of(tree)
		var who_node: Node = player
		if who_node == null and tree != null:
			who_node = tree.get_first_node_in_group("player")
		var who := "" if who_node == null else str(who_node.name)
		var pack: Variant = null
		if who_node != null:
			pack = LogiItemsV2.pack_of(who_node)
		var res := PURCHASE_GATEWAY.logi_settle(svc, op_name, args, pack, who)
		return res.get("value", 0)
	return ns.request_logi(op_name, args)
