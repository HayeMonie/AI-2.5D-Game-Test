shader_type spatial;
render_mode cull_disabled;

uniform vec4 tint : source_color = vec4(1.0);
uniform vec3 subject_feet;
varying vec3 world_hit;

void vertex() {
	world_hit = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	ALBEDO = tint.rgb;
	ROUGHNESS = .81;
	vec3 eye_dir = PROJECTION_MATRIX[3][3] > .5 ? normalize(INV_VIEW_MATRIX[2].xyz) : normalize(CAMERA_POSITION_WORLD - world_hit);
	vec3 rel = world_hit - (subject_feet + vec3(0., .12, 0.));
	vec3 spine = vec3(0.,1.62,0.);
	vec3 screen_delta = rel-eye_dir*dot(rel,eye_dir);
	vec3 screen_spine = spine-eye_dir*dot(spine,eye_dir);
	float t = clamp(dot(screen_delta,screen_spine)/max(.0001,dot(screen_spine,screen_spine)),0.,1.);
	float distance_to_actor = length(screen_delta-t*screen_spine);
	if (dot(rel-t*spine,eye_dir) > .035 && world_hit.y > subject_feet.y+.06 && distance_to_actor < 1.0) {
		// A depth-writing translucent roof, plus two translucent wall rings, still veils
		// the character. Remove the actual centre fragments; dither only the soft rim.
		if (distance_to_actor < .64) { discard; }
		float transition = smoothstep(.64,1.0,distance_to_actor);
		float phase = fract(dot(mod(floor(FRAGCOORD.xy),vec2(4.0)),vec2(.25,.4375)));
		if (phase > transition) { discard; }
		ALBEDO = mix(tint.rgb,vec3(.59,.56,.43),.13*(1.0-transition));
	}
}
