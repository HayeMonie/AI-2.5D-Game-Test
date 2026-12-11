shader_type spatial;
// 近景草丛：几何本身是叶形多边形（底宽顶尖），所以不需要透明和排序，
// 正好合低多边形的美术方向。颜色根部深、尖部亮，实例色负责每株的色差。
// 注意：4.7 的 shader 里没有 INSTANCE_COLOR，MultiMesh 的实例色是并进 COLOR 的，
// 所以几何必须带一份白色顶点色，否则读不到。
render_mode cull_disabled, specular_disabled;

uniform vec3 u_root : source_color = vec3(0.10, 0.19, 0.05);
uniform vec3 u_tip : source_color = vec3(0.34, 0.56, 0.15);
// 跟地面 shader 的 u_brightness 保持一致：草丛比地面略亮一点点，但不能脱节
uniform float u_brightness : hint_range(0.1, 2.0) = 0.38;
uniform float u_sway : hint_range(0.0, 0.4) = 0.055;
uniform float u_sway_speed : hint_range(0.0, 6.0) = 1.7;

varying vec3 v_tint;


void vertex() {
	// 每株按自己的世界位置错开相位，风才是一层层推过去而不是整片齐刷
	float phase = dot(MODEL_MATRIX[3].xz, vec2(0.71, 0.93));
	float amp = u_sway * UV.y * UV.y;
	float s = sin(TIME * u_sway_speed + phase) * amp;
	VERTEX.x += s;
	VERTEX.z += s * 0.6;
	// COLOR 带着实例色，但只在 vertex 阶段能读，得自己带到 fragment
	v_tint = COLOR.rgb;
}


void fragment() {
	vec3 c = mix(u_root, u_tip, clamp(UV.y, 0.0, 1.0));
	ALBEDO = c * v_tint * u_brightness;
	ROUGHNESS = 1.0;
	// 叶片是双面的：背面不翻法线会黑掉一半
	NORMAL = normalize(NORMAL);
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
}
