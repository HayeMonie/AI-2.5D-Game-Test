shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, depth_draw_never;
uniform sampler2D color_sheet : source_color, filter_linear, repeat_disable;
uniform sampler2D layer_sheet : filter_linear, repeat_disable;
uniform float atlas_row = 0.0;
uniform float frame_a = 0.0;
uniform float frame_b = 0.0;
uniform float dissolve : hint_range(0,1) = 0.0;
uniform float opacity : hint_range(0,1) = 1.0;
uniform float dust_level : hint_range(0,1) = 1.0;
uniform float smoke_level : hint_range(0,1) = 1.0;
void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0],INV_VIEW_MATRIX[1],INV_VIEW_MATRIX[2],MODEL_MATRIX[3]);
}
vec4 layer_color(float frame, vec2 uv) {
	vec2 ij = vec2(mod(frame,3.0),floor(frame/3.0)+atlas_row);
	vec2 p=(ij+clamp(uv,vec2(0.002),vec2(0.998)))/vec2(3.,4.);
	vec4 src=texture(color_sheet,p);
	vec2 masks=texture(layer_sheet,p).rg;
	float hot=masks.r;
	float dust=min(masks.g,1.0-hot);
	float smoke=max(0.,1.-hot-dust);
	float alpha=src.a*(hot+smoke*smoke_level+dust*dust_level);
	// Only the amber core is boosted; translucent smoke must still show the scene behind it.
	return vec4(src.rgb*(1.0+0.85*hot)*alpha,alpha);
}
void fragment() {
	vec4 c=mix(layer_color(frame_a,UV),layer_color(frame_b,UV),dissolve);
	ALBEDO=c.rgb/max(c.a,0.0001);
	ALPHA=c.a*opacity;
}
