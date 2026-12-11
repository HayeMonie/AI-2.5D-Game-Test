extends RefCounted
## Optical identity of the actual pane, independent of its collision shape and of
## the current cutaway override. The art exports even clear glass as opaque paint.

static func is_clear_glass(material: Material) -> bool:
	if material == null:
		return false
	return String(material.resource_name).to_lower() in ["glass", "greenhouse glazing"]


static func is_clear(node: MeshInstance3D, surface: int) -> bool:
	var material := node.mesh.surface_get_material(surface)
	if material == null:
		return false
	if node.has_meta(&"sight_opaque_surfaces") and surface in node.get_meta(&"sight_opaque_surfaces"):
		return false
	if node.has_meta(&"sight_clear_surfaces") and surface in node.get_meta(&"sight_clear_surfaces"):
		return true
	# The clinic's right privacy window is one unsplit pane; there is no separate
	# clear upper sash in this revision. Its exported material is also named "glass".
	if String(node.mesh.resource_path.get_file()).begins_with("CLINIC01_M04_"):
		return false
	return is_clear_glass(material)
