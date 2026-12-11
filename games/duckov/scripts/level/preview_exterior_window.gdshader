shader_type spatial;
render_mode cull_back;

uniform sampler2D base_map : source_color, hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec4 tint : source_color = vec4(1.0);
uniform vec2 tex_scale = vec2(1.0);
uniform vec2 tex_offset;
uniform float rough = .8;
uniform float metal;
uniform bool vertex_tint;
uniform vec4 focus_radius;
uniform vec3 eye;
uniform vec4 street_edge; // outward world XZ normal, followed by a point on the facade
varying vec3 wp;

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec4 base = texture(base_map, UV * tex_scale + tex_offset) * tint;
	ALBEDO = base.rgb * (vertex_tint ? COLOR.rgb : vec3(1.0));
	ROUGHNESS = rough;
	METALLIC = metal;
	// Only the play-camera pass cuts geometry. Lighting/shadow maps still see the
	// intact building, so a moving circle of artificial sunlight never follows the player.
	float ground = focus_radius.y - .8;
	if (distance(INV_VIEW_MATRIX[3].xyz, eye) < .06 && wp.y > ground + .16) {
		vec3 d = PROJECTION_MATRIX[3][3] > .5 ? -INV_VIEW_MATRIX[2].xyz : normalize(wp - eye);
		float t = dot(focus_radius.xyz - wp, d);
		float radial = length(wp + t*d - focus_radius.xyz);
		vec3 pavement = wp + (ground - wp.y) / min(d.y, -.001) * d;
		float outdoor = dot(pavement.xz - street_edge.zw, street_edge.xy);
		float hole = (1.0 - smoothstep(max(.0, focus_radius.w - .38), max(.001, focus_radius.w), radial))
			* smoothstep(-.30, .12, outdoor) * smoothstep(-1.6, -.7, t);
		// Stable, opaque ordered coverage: the normal depth buffer and transparent
		// glass behind the opening still compose correctly, regardless of render order.
		float grain = fract(52.9829189 * fract(dot(floor(FRAGCOORD.xy), vec2(.06711056,.00583715))));
		if (hole > grain) { discard; }
	}
}
