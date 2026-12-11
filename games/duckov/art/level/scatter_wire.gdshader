shader_type spatial;
// 导线草（锈潮 S2b / 设定 §4.2）：只长在锈雾走过的地方，是"雾的航迹"的可见形态。
// 和 scatter_grass 同构（叶形多边形、实例色带色差），区别只有三处：
//   1. 颜色是锈色不是绿色 —— 玩家要能一眼看出"这块地是雾养出来的"；
//   2. 几乎不摆 —— 导线草是硬铁丝，不是草叶，跟风会露馅；
//   3. 比地面亮一档 —— 它是危险提示，不是背景装饰。
render_mode cull_disabled, specular_disabled;

uniform vec3 u_root : source_color = vec3(0.26, 0.12, 0.05);
uniform vec3 u_tip : source_color = vec3(0.72, 0.40, 0.13);
uniform float u_brightness : hint_range(0.1, 2.0) = 0.52;
uniform float u_sway : hint_range(0.0, 0.4) = 0.012;
uniform float u_sway_speed : hint_range(0.0, 6.0) = 0.9;

varying vec3 v_tint;


void vertex() {
	float phase = dot(MODEL_MATRIX[3].xz, vec2(0.71, 0.93));
	float amp = u_sway * UV.y * UV.y;
	float s = sin(TIME * u_sway_speed + phase) * amp;
	VERTEX.x += s;
	VERTEX.z += s * 0.6;
	v_tint = COLOR.rgb;
}


void fragment() {
	vec3 c = mix(u_root, u_tip, clamp(UV.y, 0.0, 1.0));
	ALBEDO = c * v_tint * u_brightness;
	ROUGHNESS = 1.0;
	NORMAL = normalize(NORMAL);
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
}
