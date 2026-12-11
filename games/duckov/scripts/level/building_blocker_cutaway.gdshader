shader_type spatial;
render_mode cull_disabled, depth_prepass_alpha;

uniform sampler2D base_map : source_color, hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec4 tint : source_color = vec4(1.0);
uniform bool vertex_tint;
uniform vec2 tex_scale = vec2(1.0);
uniform vec2 tex_offset;
uniform float rough = .8;
uniform float metal = 0.0;
uniform float floor_height;
uniform vec3 subject_feet;
uniform vec3 mesh_min;
uniform vec3 mesh_max;
varying vec3 mesh_point;
varying vec3 world_point;

void vertex() {
	mesh_point = VERTEX;
	world_point = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 base = texture(base_map, UV * tex_scale + tex_offset).rgb * tint.rgb;
	ALBEDO = base * (vertex_tint ? COLOR.rgb : vec3(1.0));
	ROUGHNESS = rough;
	METALLIC = metal;
	float h = world_point.y - floor_height;
	// Distance from this pixel's camera ray to the player's upright silhouette.
	// World units keep the reveal stable across resolutions, projection modes and zoom.
	vec3 ray = PROJECTION_MATRIX[3][3] > .5 ? INV_VIEW_MATRIX[2].xyz : normalize(CAMERA_POSITION_WORLD - world_point);
	vec3 from_foot = world_point - (subject_feet + vec3(0.0,.18,0.0));
	vec3 spine = vec3(0.0,1.52,0.0);
	vec3 lateral = from_foot - ray * dot(from_foot,ray);
	vec3 projected_spine = spine - ray * dot(spine,ray);
	float s = clamp(dot(lateral,projected_spine) / max(dot(projected_spine,projected_spine),.0001),0.0,1.0);
	float radius = length(lateral - s * projected_spine);
	float reveal = (1.0 - smoothstep(.38,.95,radius)) * smoothstep(-.06,.12,dot(from_foot-s*spine,ray));
	ALPHA = 1.0;
	if (h > .34) {
		// The screen's ends and top still read as an obstacle even inside the reveal.
		vec3 edge = min(mesh_point - mesh_min, mesh_max - mesh_point);
		float end_dist = mesh_max.x-mesh_min.x >= mesh_max.z-mesh_min.z ? edge.x : edge.z;
		float rim = 1.0 - smoothstep(.018,.042,min(end_dist,mesh_max.y-mesh_point.y));
		ALBEDO = mix(ALBEDO,vec3(.66,.62,.48),reveal*(.16+rim*.24));
		ALPHA = mix(1.0,.16 + rim*.32,reveal);
	} else if (h > .29) {
		ALBEDO = mix(ALBEDO,vec3(.72,.66,.48),reveal*.48);
	}
}
