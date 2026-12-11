shader_type spatial;
// 地面溅水的平铺 quad（`particles/wx_ground_splash.tscn` 的 draw pass，S-60）。
//
// draw pass 用 PlaneMesh（默认躺在 XZ 平面上），粒子不带旋转，所以这些水花是
// **贴地的** —— 俯视机位下这才是水花的正确形态，billboard 反而会立起来穿帮。
// 生命周期的淡入淡出留给 S-60：那时用 INSTANCE_CUSTOM 拿粒子年龄更准，
// 现在只做径向遮罩（配合 ParticleProcessMaterial 的 scale_curve 长大即可）。
render_mode unshaded, cull_disabled, depth_draw_never, specular_disabled;

uniform sampler2D u_albedo : filter_linear;
uniform vec3 u_color : source_color = vec3(0.85, 0.92, 1.0);
uniform float u_alpha : hint_range(0.0, 1.0) = 0.5;
// 形状画在 RGB 上还是 alpha 上。**这两张溅水图都是 RGB**：
// wx_rain_splash_C.png 的 alpha 恒为 1.0（整张不透明），alpha 通道没有信息，
// 取 alpha 的话每颗水花会变成一个实心软圆盘 —— 必须取亮度。
uniform float u_rgb_shape : hint_range(0.0, 1.0) = 1.0;


void fragment() {
	float r = distance(UV, vec2(0.5)) * 2.0;
	if (r > 1.0) {
		discard;
	}
	float mask = 1.0 - smoothstep(0.55, 1.0, r);
	vec4 t = texture(u_albedo, UV);
	float shape = mix(t.a, dot(t.rgb, vec3(0.299, 0.587, 0.114)), u_rgb_shape);
	float a = shape * u_alpha * mask;
	if (a < 0.004) {
		discard;
	}
	ALBEDO = u_color;
	ALPHA = a;
}
