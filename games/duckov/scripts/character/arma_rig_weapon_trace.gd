extends Node
## Isolated recording fixture. Uses the normal weapon node and public select/update/reload calls.
const WeaponScene := preload("res://games/duckov/scenes/weapon.tscn")
func _ready()->void:
	call_deferred("_record")
func _record()->void:
	await get_tree().process_frame
	var w:=WeaponScene.instantiate()
	w.loadout_ids.assign(["m4","ak47"])
	add_child(w)
	if w.get_builds().size()!=2:
		push_error("M4/AK registry unavailable");get_tree().quit(2);return
	var ledger:Array=[]
	for slot:int in [0,1]:
		w.select(slot)
		# Start the offline fixture with a partial magazine; no project inventory or save is touched.
		w.set("_mag",4)
		var prior:int=w.get_reserve()
		w.start_reload()
		var checks:=0
		while w.is_reloading() and checks<480:
			w.update(1./60.,false,false);checks+=1
		if w.get_ammo()<=4 or (w.get_ammo()-4)!=prior-w.get_reserve() or w.is_reloading():
			push_error("Completion ledger mismatch");get_tree().quit(2);return
		ledger.append({"slot":slot,"after":w.get_ammo(),"reserve_spent":prior-w.get_reserve(),"ticks":checks})
	w.set("_mag",3)
	var before:int=w.get_reserve();var samples:Array=[];var started:=false;var canceled:=false;var interrupted_at:=0.
	for i:int in 140:
		if i==6:
			w.start_reload();started=w.is_reloading()
		if i==45:
			interrupted_at=w.reload_progress()
			w.select(0);canceled=not w.is_reloading() and interrupted_at>0. and interrupted_at<1.
		var k:="M4" if w.current_index()==0 else "AK"
		samples.append({"k":k,"ph":w.reload_progress() if w.is_reloading() else 0.,"cancelled":canceled})
		w.update(1./30.,false,false)
	w.select(1)
	if not started or not canceled or w.get_ammo()!=3 or w.get_reserve()!=before:
		push_error("Cancellation altered ammo or reserve");get_tree().quit(2);return
	var file:FileAccess
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):file=FileAccess.open(a.trim_prefix("--out="),FileAccess.WRITE)
	if file==null:
		push_error("Pass -- --out=absolute/path.json");get_tree().quit(2);return
	file.store_string(JSON.stringify({"origin":"Warducks weapon.tscn / real weapon.gd select, start_reload and update","hz":30,"full_reload":ledger,"cancel_ammo_before":3,"cancel_ammo_after":w.get_ammo(),"cancel_phase":interrupted_at,"samples":samples}));file.close()
	print("[pilot-weapon] 2 completed reloads; switch cancelled AK at ",interrupted_at,"; ammo 3 -> ",w.get_ammo(),", reserve unchanged; frames=",samples.size())
	w.queue_free();get_tree().quit()
