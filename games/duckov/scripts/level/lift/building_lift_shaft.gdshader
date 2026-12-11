shader_type spatial;
render_mode cull_back;
uniform vec4 finish : source_color = vec4(0.3,0.35,0.35,1.0);
instance uniform float cab_world_y = 0.0;
instance uniform float shaft_visibility = 1.0;
varying float world_y;
void vertex() { world_y=(MODEL_MATRIX*vec4(VERTEX,1.0)).y; }
void fragment() {
	float h=world_y-cab_world_y;
	float window=shaft_visibility*smoothstep(-5.0,-2.8,h)*(1.0-smoothstep(2.5,4.2,h));
	if(window<0.004) discard;
	ALBEDO=finish.rgb;
	ROUGHNESS=0.78;
	ALPHA=window;
}
