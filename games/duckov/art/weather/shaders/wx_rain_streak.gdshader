shader_type spatial;
// 雨丝的 quad 着色器（`particles/wx_rain.tscn` 的 draw pass，S-60）。
//
// 只做两件事：
//   1) 固定 Y 轴 billboard：绕 Y 轴转向相机，但**不跟着俯仰翻转** —— 俯角 62° 的
//      锁视角机位下，完全朝向相机的 billboard 会让竖直雨丝躺下去，看起来像下雪。
//   2) 头尾淡出 + UV 旋转：源图的拉丝是斜的（彗星形），用 u_angle 转到竖直方向。
render_mode unshaded, cull_disabled, depth_draw_never, specular_disabled;

uniform sampler2D u_albedo : filter_linear;
uniform vec3 u_color : source_color = vec3(0.72, 0.82, 0.95);
uniform float u_alpha : hint_range(0.0, 1.0) = 0.6;
// 源图拉丝的朝向修正（弧度）。**取值由贴图实测决定**：
// `wx_rain_streak_C.png` 用 alpha 加权重心算出来主轴是 0.1°（水平拉丝），
// 所以这里取 -90° 把它转到竖直；换贴图就得重算，别照抄。
uniform float u_angle : hint_range(-3.15, 3.15) = -1.5708;
// 头尾淡出占 UV 的比例，避免粒子边界出现硬边
uniform float u_head_fade : hint_range(0.0, 0.4) = 0.16;
uniform float u_tail_fade : hint_range(0.0, 0.6) = 0.28;
// 源图的形状画在 RGB 上还是画在 alpha 上：两批源图两种都有，
// 用一个 0/1 开关选，省得为每种贴图单写一个着色器。
uniform float u_rgb_shape : hint_range(0.0, 1.0) = 0.0;


void vertex() {
	mat4 mv = MODELVIEW_MATRIX;
	// 实例原点（世界坐标）：粒子系统的每个粒子都是一次带变换的实例绘制
	vec3 inst_pos = (INV_VIEW_MATRIX * (mv * vec4(0.0, 0.0, 0.0, 1.0))).xyz;
	// 粒子自身带 scale（scale_min/scale_max），billboard 重建时要把它带上
	float sx = length(mv[0].xyz);
	float sy = length(mv[1].xyz);

	vec3 to_cam = INV_VIEW_MATRIX[3].xyz - inst_pos;
	to_cam.y = 0.0;
	if (length(to_cam) < 0.0001) {
		to_cam = vec3(0.0, 0.0, 1.0);
	}
	to_cam = normalize(to_cam);
	vec3 right = normalize(cross(vec3(0.0, 1.0, 0.0), to_cam));
	vec3 fwd = cross(right, vec3(0.0, 1.0, 0.0));

	// 注意 vec4 必须给满四个分量：Godot 的着色器解析器不接受
	// vec3 + 一个 float 的写法，也不接受三参数的 vec4。
	mat4 m = mat4(vec4(right * sx, 0.0), vec4(0.0, sy, 0.0, 0.0),
		vec4(fwd, 0.0), vec4(inst_pos, 1.0));
	MODELVIEW_MATRIX = VIEW_MATRIX * m;
}


void fragment() {
	vec2 c = UV - 0.5;
	float s = sin(u_angle);
	float cs = cos(u_angle);
	vec2 uv = vec2(cs * c.x + s * c.y, -s * c.x + cs * c.y) + 0.5;
	if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) {
		discard;
	}
	// 旋转只用来采样，淡出按 **quad 自己的** UV.y 算 ——
	// 这样不管贴图里的拉丝朝哪边，淡出的始终是雨丝的两端。
	float fade = smoothstep(0.0, u_head_fade, UV.y)
		* (1.0 - smoothstep(1.0 - u_tail_fade, 1.0, UV.y));
	vec4 t = texture(u_albedo, uv);
	float shape = mix(t.a, dot(t.rgb, vec3(0.299, 0.587, 0.114)), u_rgb_shape);
	float a = shape * u_alpha * fade;
	if (a < 0.004) {
		discard;
	}
	ALBEDO = u_color;
	ALPHA = a;
}
