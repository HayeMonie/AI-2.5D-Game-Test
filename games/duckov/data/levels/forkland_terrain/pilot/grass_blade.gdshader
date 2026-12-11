shader_type spatial;
render_mode cull_disabled;

// Opaque blades retain their shape in motion. No alpha dithering or billboards.
uniform int species = 0; // verge, wet sedge, broadleaf understory
uniform vec3 verge_green : source_color = vec3(.385,.442,.250);
uniform vec3 sedge_green : source_color = vec3(.372,.420,.245);
uniform vec3 herb_green : source_color = vec3(.336,.399,.236);
uniform vec3 straw : source_color = vec3(.53,.485,.315);
varying vec3 leaf_normal;
varying float foot_light;
varying float field_tone;
varying float age;
varying float blade_tone;

void vertex() {
	vec3 world = (MODEL_MATRIX * vec4(VERTEX,1.)).xyz;
	vec2 drift = normalize(vec2(.85,.38));
	float breeze = .54*sin(dot(world.xz,vec2(.31,.17))-TIME*1.43)
		+ .36*sin(dot(world.xz,vec2(.83,-.26))-TIME*1.96+1.64);
	vec3 bend = vec3(drift.x,0.,drift.y) * breeze * .068 * VERTEX.y*VERTEX.y;
	// Account for per-instance yaw and non-uniform scale so a gust has a
	// consistent world direction across neighbouring clumps.
	VERTEX.x += dot(bend,MODEL_MATRIX[0].xyz)/dot(MODEL_MATRIX[0].xyz,MODEL_MATRIX[0].xyz);
	VERTEX.z += dot(bend,MODEL_MATRIX[2].xyz)/dot(MODEL_MATRIX[2].xyz,MODEL_MATRIX[2].xyz);
	leaf_normal = normalize(MODEL_NORMAL_MATRIX*NORMAL);
	foot_light = smoothstep(.006, species == 1 ? .25 : .11, VERTEX.y);
	field_tone = .5+.27*sin(world.x*.33+world.z*.19)+.20*sin(world.z*.61-world.x*.17);
	age = UV2.x;
	blade_tone = UV2.y;
}

void fragment(){
	vec3 blade = species == 1 ? sedge_green : (species == 2 ? herb_green : verge_green);
	float dry = smoothstep(species == 1 ? .88 : .74,.99,age)
		* smoothstep(.28,1.,UV.y) * (species == 2 ? .28 : .72);
	float fold = (UV.x-.5)*.12 + .044*(1.-smoothstep(.03,.22,abs(UV.x-.5)));
	float tint = (.88+.20*blade_tone)*(.92+.16*field_tone);
	vec3 c = mix(blade,straw,dry) * tint * (.90+fold);
	// A restrained contact gradient, not a black foot or a luminous tip.
	ALBEDO = c * mix(.28,.77,foot_light);
	vec3 n = normalize(mix(vec3(0.,1.,0.),leaf_normal,.89));
	NORMAL = normalize((VIEW_MATRIX*vec4(n,0.)).xyz);
	ROUGHNESS = species == 1 ? .76 : .89;
	SPECULAR = species == 1 ? .20 : .13;
}
