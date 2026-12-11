extends RefCounted
const Fixture := preload("res://games/duckov/scripts/level/shop_search_fixture.gd")

static func transact(p: Node3D, op: String, args: Array) -> Dictionary:
	var result := {"ok":false, "fixture_action":true, "reason":"目标已失效", "id":"","token":0}
	if p == null or args.is_empty() or not args[0] is String: return result
	result.id = args[0]
	var f := Fixture.find(p.get_tree(), args[0]) as Fixture
	if f == null or not f.authority(): return result
	match op:
		"fixture_open":
			if args.size() != 2 or not args[1] is Vector3 or not args[1].is_finite(): return result
			# Aim belongs to this press; a newer unreliable movement packet may not have arrived.
			# Feet, body facing, hand reach, line of sight and ownership still come from the server.
			result.ok = f.acquire(p,args[1])
			result.reason = f.status_note() if not f.available() else "请靠近可操作的一面并对准家具"
		"fixture_transfer":
			if args.size() != 7 or not args[1] is int or not args[2] is bool \
					or not args[3] is int or not args[4] is int or not args[5] is Array or not args[6] is Array:
				return result
			result.token = args[1]
			result.reason = f.transfer_items(p, args[1], args[2], args[3], args[4], args[5], args[6])
			result.ok = result.reason.is_empty()
		"fixture_take", "fixture_close":
			if args.size() < 2 or not args[1] is int: return result
			result.token = args[1]
			if not f.holds(p,args[1]): return result
			if op == "fixture_close":
				p.call("finish_store_search")
				result.ok = true
			elif args.size() == 3 and args[2] is Array and args[2].size() <= 16:
				var got := f.take_keys(p,args[1],args[2])
				result.ok = got > 0
				result.reason = "未取到：背包放不下、尚未揭示或条目已被取走"
	return result

static func snapshot(tree: SceneTree) -> Array:
	var rows := []
	for f: Fixture in tree.get_nodes_in_group(Fixture.GROUP): rows.append(f.public_state())
	return rows
