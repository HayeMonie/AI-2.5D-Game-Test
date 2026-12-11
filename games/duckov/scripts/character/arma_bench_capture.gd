extends Node
## Capture the actual research scene at the requested native size without changing the main game window or project settings.
const Review := preload("res://games/duckov/scripts/character/arma_bench_review.gd")
const SIZE:=Vector2i(1280,720)
func _ready()->void:
	call_deferred("_capture")
func _capture()->void:
	var path:=""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--frame-stream="):path=arg.trim_prefix("--frame-stream=")
	if path.is_empty() or not path.is_absolute_path():push_error("Capture requires --frame-stream=absolute_path");get_tree().quit(2);return
	var f:=FileAccess.open(path,FileAccess.WRITE)
	if f==null:push_error("Cannot open capture output");get_tree().quit(2);return
	var view:=SubViewport.new();view.size=SIZE;view.own_world_3d=true;view.render_target_update_mode=SubViewport.UPDATE_ALWAYS;view.msaa_3d=Viewport.MSAA_2X;add_child(view)
	var scene:=Review.new();view.add_child(scene);scene.set_process(false)
	if scene.stopped:return
	for idx:int in ceili(Review.FINISH*30.):
		scene._advance()
		if scene.stopped:return
		# A static workbench can stop emitting frame_post_draw on obscured desktop
		# windows. Flush the exact requested simulation step even in that case.
		await get_tree().process_frame
		RenderingServer.force_draw(false,1./30.)
		var im:=view.get_texture().get_image()
		if im==null or im.get_size()!=SIZE:push_error("Unexpected native framebuffer size");get_tree().quit(2);return
		var data:=im.save_jpg_to_buffer(.985)
		if data.is_empty():push_error("Cannot encode frame");get_tree().quit(2);return
		f.store_buffer(data)
		if idx%300==0:print("[bench-framebuffer] progress ",idx)
	f.close();print("[bench-framebuffer] 1280x720 native frames=",scene.tick)
	scene._end()

