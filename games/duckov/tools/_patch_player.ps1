$p = "D:\GodotProject\warducks\games\duckov\scripts\player.gd"
$t = [System.IO.File]::ReadAllText($p)
$NL = "`n"
$T = "`t"

function Ins([string]$s) { $s.Replace("|", $T) }

# --- A: _try_interact 里加后勤分流 ---------------------------------
$oldA = Ins(@"
func _try_interact() -> void:
|if _search != null:
||# 面板已经开着，E 不再重复触发
||return
|var s := SearchState.nearest(global_position)
|if s != null:
||_begin_search(s)
||return
|_try_pickup()
"@)
$newA = Ins(@"
func _try_interact() -> void:
|if _search != null:
||# 面板已经开着，E 不再重复触发
||return
|if LogiPanel.is_open:
||# 后勤面板开着时 E = 关面板。不关就再按一次会把面板重开，
||# 而且这一下 E 会顺带捡起脚下的东西 —— 都不该发生。
||if LogiPanel.current != null:
|||LogiPanel.current.close()
||return
|var s := SearchState.nearest(global_position)
|if s != null:
||_begin_search(s)
||return
|var site := _nearest_logi()
|if site != null:
||_logi_interact(site)
||return
|_try_pickup()


## 够得着的最近一个后勤站点。够不着返回 null —— 站得远就不该看见面板。
func _nearest_logi() -> Node3D:
|var best: Node3D = null
|var bd := INF
|for n in get_tree().get_nodes_in_group("logi_site"):
||var n3 := n as Node3D
||if n3 == null or not is_instance_valid(n3):
|||continue
||var reach := 5.0
||if n3.has_method("reach"):
|||reach = float(n3.reach())
||var d := global_position.distance_to(n3.global_position)
||if d <= reach and d < bd:
|||bd = d
|||best = n3
|return best


## 站点交互：采集点站着读条（走开自动停，见 LogiNodeSite），
## 其余三种是"开个面板慢慢弄"。
func _logi_interact(site: Node3D) -> void:
|if site is LogiNodeSite:
||var n := site as LogiNodeSite
||if n.start(self):
|||return
||if _inventory == null:
|||return
||if n.depleted():
|||_inventory.notice.emit("%s 采空了，换一个点" % LogiDefs.kind_name(n.kind))
||else:
|||_inventory.notice.emit("背不动了，先卸货或者找辆车")
||return
|if LogiPanel.current != null:
||LogiPanel.current.open_for(site)
"@)

# --- B: _update_prompt 里加后勤提示 --------------------------------
$oldB = Ins(@"
|var wi := WorldItem.nearest(global_position)
|if wi != null and wi.stack != null and wi.stack.data != null:
||_hud.set_prompt("按 E 捡起 %s x%d" % [wi.stack.data.display_name, wi.stack.count])
||return
|_hud.set_prompt("")
"@)
$newB = Ins(@"
|var site := _nearest_logi()
|if site != null:
||_hud.set_prompt(_logi_prompt(site))
||return
|var wi := WorldItem.nearest(global_position)
|if wi != null and wi.stack != null and wi.stack.data != null:
||_hud.set_prompt("按 E 捡起 %s x%d" % [wi.stack.data.display_name, wi.stack.count])
||return
|_hud.set_prompt("")


## 站在一个后勤站点前时提示条写什么。采集点上正在读条就报进度 ——
## 玩家得知道这一下按下去有没有生效。
func _logi_prompt(site: Node3D) -> String:
|if site is LogiNodeSite:
||var n := site as LogiNodeSite
||if n.harvesting(self):
|||return "采集中 %.0f%%（走开就停）" % (n.progress() * 100.0)
|if site.has_method("logi_prompt"):
||return str(site.logi_prompt())
|return "按 E 交互"
"@)

foreach ($pair in @(@($oldA, $newA), @($oldB, $newB))) {
	if (-not $t.Contains($pair[0])) {
		Write-Output "MISS: $($pair[0].Substring(0, 40))"
		exit 1
	}
	$t = $t.Replace($pair[0], $pair[1])
}

# 改标题注释：E 的分流说明要带上后勤
$oldC = "## E 的分流：附近能搜（尸体 / 残骸 / 箱子）就进搜索，否则照旧捡地上的东西。"
$newC = "## E 的分流：先在搜索里（尸体 / 残骸 / 箱子），再是后勤站点（采集点读条 /`n## 精炼厂 / 仓库 / 据点开面板），都没有才照旧捡地上的东西。"
if ($t.Contains($oldC)) { $t = $t.Replace($oldC, $newC) }

[System.IO.File]::WriteAllText($p, $t)
Write-Output "player.gd patched"
