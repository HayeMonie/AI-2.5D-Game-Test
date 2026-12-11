shader_type spatial;
// 碎石 / 枯枝这类小道具：和草丛同一套路子，颜色 = 基色 x 实例色。
render_mode specular_disabled;

uniform vec3 u_albedo : source_color = vec3(0.34, 0.32, 0.29);
uniform float u_brightness : hint_range(0.1, 2.0) = 0.38;

varying vec3 v_tint;


void vertex() {
	v_tint = COLOR.rgb;
}


void fragment() {
	ALBEDO = u_albedo * v_tint * u_brightness;
	ROUGHNESS = 1.0;
}
