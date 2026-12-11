shader_type spatial;
// 湿地表现（S-60 再接进关卡地面材质）：雨天地面的高光变亮、漫反射变暗。
//
// 只是**调制层**，不替换关卡自己的地面材质 —— 真正的关卡地面走
// `level_material_spec.gd` 那条链，这里先给预览和一个可直接抄的公式。
// u_wetness 由 S-60 按天气档位插值推进来（Rainy 0.5 / Storm_I 0.8 / Storm_II 1.0）。

uniform sampler2D u_wet_noise : filter_linear, repeat_enable;
uniform vec3 u_albedo : source_color = vec3(0.32, 0.30, 0.27);
// 噪声平铺密度（次/米）
uniform float u_noise_scale : hint_range(0.001, 1.0) = 0.05;
uniform float u_wetness : hint_range(0.0, 1.0) = 0.0;

varying vec3 v_world;


void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}


void fragment() {
	float n = texture(u_wet_noise, v_world.xz * u_noise_scale).r;
	// 噪声只决定"哪块先湿"，整体湿度由 u_wetness 决定
	float w = clamp(u_wetness * (0.55 + 0.75 * n), 0.0, 1.0);
	ALBEDO = mix(u_albedo, u_albedo * 0.55, w);
	ROUGHNESS = mix(0.9, 0.18, w);
	SPECULAR = mix(0.15, 0.75, w);
	METALLIC = 0.0;
}
