class_name LogiHaul
extends RefCounted
## 背包 <-> 站点 的搬运层。三个能存货的站点（精炼厂 / 仓库 / 据点）走同一套。
##
## 为什么要单独一层：三处各写一遍就会出现"仓库夹了单笔上限、据点忘了夹"
## 这种只在某一处生效的 bug。搬运的**三道夹子**必须只有一个实现：
##   1. 手上有没有（背包里实际有几个）；
##   2. 单笔上限 `stockpile.per_tx_max`（防一个人一趟搬空）；
##   3. 对面装不装得下（库容）—— 取货时换成"徒步还能背多少"。
## 夹完剩下的留在原地，**不吞、不掉地上**：宁可少搬一趟，也不能凭空蒸发。


## 背包 → 站点（存）。返回实际存进去的个数。
static func store(svc: LogiService, site_id: String, pack: Inventory,
		kind: String, amount: int, who := "") -> int:
	if svc == null or pack == null or amount <= 0:
		return 0
	var held := mini(amount, LogiItems.count_of(pack, kind))
	if held <= 0:
		return 0
	var want := mini(held, per_tx())
	want = mini(want, int(floorf(svc.room_of(site_id, kind))))
	if want <= 0:
		return 0
	var ok := int(floorf(svc.submit(site_id, kind, float(want), who)))
	if ok <= 0:
		return 0
	var used := LogiItems.consume(pack, kind, ok)
	# 服务收下的比吃掉的少（不该发生）：把多的塞回去
	if used > ok:
		LogiItems.add_to(pack, kind, used - ok)
	return ok


## 站点 → 背包（取）。返回实际拿到手的个数。
## 取货要过**徒步上限**（`LogiTransport.foot_room`）：这是"一趟搬多少"的
## 规则生效的地方。没它，多跑几趟永远最优，车队就没意义了。
static func fetch(svc: LogiService, site_id: String, pack: Inventory,
		kind: String, amount: int, who := "") -> int:
	if svc == null or pack == null or amount <= 0:
		return 0
	var room := mini(amount, LogiTransport.foot_room(pack))
	room = mini(room, LogiItems.room_for(pack, kind))
	if room <= 0:
		return 0
	var want := mini(room, per_tx())
	var got := int(floorf(svc.withdraw(site_id, kind, float(want), who)))
	if got <= 0:
		return 0
	var left := LogiItems.add_to(pack, kind, got)
	if left > 0:
		# 背包没能全装下：退回去，别变成"取了但掉了"
		svc.submit(site_id, kind, float(left), who)
		return got - left
	return got


## 单笔上限。存取共用同一个数，改一处两边一起动。
static func per_tx() -> int:
	return maxi(int(floorf(LogiDefs.num("stockpile", "per_tx_max", 40.0))), 0)
