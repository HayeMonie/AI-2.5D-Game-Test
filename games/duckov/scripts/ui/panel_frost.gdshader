shader_type canvas_item;
render_mode unshaded;

uniform sampler2D scene : hint_screen_texture, repeat_disable, filter_linear_mipmap;
uniform vec4 shade : source_color = vec4(0.030, 0.046, 0.034, 1.0);
uniform float shade_strength : hint_range(0.0, 1.0) = 0.52;
uniform float blur_level : hint_range(0.0, 6.0) = 3.2;

void fragment() {
	vec3 soft = textureLod(scene, SCREEN_UV, blur_level).rgb;
	float light = dot(soft, vec3(0.2126, 0.7152, 0.0722));
	soft = mix(soft, vec3(light), 0.16);
	float distance_from_center = clamp(length((UV - vec2(0.5)) * vec2(1.05, 0.9)), 0.0, 1.0);
	COLOR = vec4(mix(soft, shade.rgb, min(shade_strength + distance_from_center * 0.14, 0.95)), 1.0);
}
