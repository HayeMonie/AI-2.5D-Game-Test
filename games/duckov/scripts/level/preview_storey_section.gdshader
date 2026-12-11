shader_type spatial;
render_mode cull_disabled;

uniform sampler2D base_map : source_color, hint_default_white, repeat_enable;
uniform vec4 tint : source_color = vec4(1.);
uniform vec2 tex_scale = vec2(1.);
uniform vec2 tex_offset;
uniform bool vertex_tint;
uniform float rough;
uniform float metal;
uniform float floor_y;
uniform float cut_height = 2.48;
uniform bool ceiling_surface;
uniform mat4 world_to_site;
uniform vec4 footprint;
uniform vec4 edge_heights; // min X, min Z, max X, max Z
uniform bool mixed_shell;
varying float height;
varying float ny;
varying vec2 site_xz;

void vertex() {
	height = (MODEL_MATRIX * vec4(VERTEX,1.)).y - floor_y;
	site_xz=(world_to_site*MODEL_MATRIX*vec4(VERTEX,1.)).xz;
	ny = normalize(MODEL_NORMAL_MATRIX * NORMAL).y;
}
void fragment() {
	// A few facade exports also contain a thick ceiling slab or roof underside.
	if (height > cut_height || (height > 2.02 && (ceiling_surface || abs(ny) > .65))) { discard; }
	// Mixed shells (notably SHOP01) include floor, rear and side walls in one mesh.
	if (mixed_shell && height > .002) {
		float limit=cut_height;
		if(site_xz.x<footprint.x+.18) limit=min(limit,edge_heights.x);
		if(site_xz.y<footprint.y+.18) limit=min(limit,edge_heights.y);
		if(site_xz.x>footprint.z-.18) limit=min(limit,edge_heights.z);
		if(site_xz.y>footprint.w-.18) limit=min(limit,edge_heights.w);
		if(height>limit) {discard;}
	}
	vec4 base = texture(base_map, UV * tex_scale + tex_offset) * tint;
	ALBEDO = base.rgb * (vertex_tint ? COLOR.rgb : vec3(1.));
	ROUGHNESS = rough;
	METALLIC = metal;
	// SOURCE_ALPHA
}
