shader_type spatial;
// 锈雾的**世界空间**表现：一张贴地的粉尘云，跟着雾团在地图上飘（锈潮 S2 / 设定 §4.1）。
//
// 为什么是贴地雾毯而不是体积雾：相机是俯角 62°、距离 19 m 的锁视角俯视机位
// （top_down_camera.gd），屏幕上只装得下 30 米见方 —— 立起来的体积雾在这个角度
// 会被压成一条边，而贴地的那片"锈云"占满画面，一眼就能看出它在往哪走。
// 体积雾（FogVolume）还要开全局 volumetric fog，成本和观感都不可控，不做。
//
// 关键约束：这里的浓度公式必须和 RustFog.density_at() 是**同一条**。
// 视觉一旦和机制说谎（画到哪、痛到哪对不上），hot cue 就废了 ——
// 这条由 rust_test 的"世界雾毯与机制同形状"那一项守着。
render_mode unshaded, cull_disabled, depth_draw_never, specular_disabled;

// 地形高度图（R32F，由 RustFogView 从 Terrain.data.heights 一次做成）
uniform sampler2D u_height;
uniform vec2 u_h_origin = vec2(0.0);
// (width-1, depth-1)：世界 x = origin.x + cell * i，所以 uv = (x-origin)/(cell*size)
uniform vec2 u_h_size = vec2(1.0);
uniform float u_h_cell = 2.0;
uniform sampler2D u_noise;
uniform vec2 u_blob_xy[8];
uniform vec2 u_blob_vel[8];
uniform int u_blob_count = 0;
uniform float u_radius = 90.0;
uniform float u_time = 0.0;
// 抬离地面多少米：靠抬高 + depth_draw_never 躲开与地形的 z-fighting，
// 半透明的雾抬高 1.5 m 在俯视角下看不出来
uniform float u_lift = 1.5;
uniform float u_opacity : hint_range(0.0, 1.0) = 0.52;
uniform vec3 u_color : source_color = vec3(0.60, 0.32, 0.10);
// 能见度曲线：浓度 → 画出来有多实。**不能**直接拿 d 当 alpha ——
// smoothstep 让外半圈衰减得太快（0.7R 处 d 只有 0.22），直接乘出来是 9% 的
// 透明，等于"有痛感的地方看不见"。这里把可见的边界推到 0.8R 左右，
// 而那里的机制浓度只剩 0.06，几乎不痛 —— 看得见的边界也就是痛感的边界。
// 由 rust_test 的"开始吃 debuff 就一定要看得见"那一项守着。
uniform float u_vis_lo : hint_range(0.0, 0.2) = 0.03;
uniform float u_vis_hi : hint_range(0.1, 1.0) = 0.32;
// BUG-245｜落地核心的世界位置 / 是否生效 / 雾毯让出半径。
// 俯视机位下雾毯在核心上方，depth_draw_never 会把它半透明叠在核心上；
// 在核心周围把 alpha 平滑渐隐，核心完整露出，全图其余风暴雾不变。
uniform vec3 u_core_pos = vec3(0.0);
uniform float u_core_mask = 0.0;
uniform float u_core_radius = 1.8;
// 翻滚噪声的两个尺度（世界坐标 → uv，与 terrain.gdshader 的噪声同一张可平铺贴图）
uniform float u_churn_fine : hint_range(0.005, 0.3) = 0.05;
uniform float u_churn_coarse : hint_range(0.002, 0.1) = 0.015;

varying vec3 v_world;


void vertex() {
	// 网格建在世界坐标里（节点在原点、无旋转），所以局部 == 世界，直接改 VERTEX.y
	vec4 wp = MODEL_MATRIX * vec4(VERTEX, 1.0);
	vec2 huv = (wp.xz - u_h_origin) / (u_h_cell * u_h_size);
	float h = texture(u_height, clamp(huv, vec2(0.0), vec2(1.0))).r;
	VERTEX.y = h + u_lift;
	v_world = wp.xyz;
}


void fragment() {
	if (u_blob_count <= 0) {
		discard;
	}
	float d = 0.0;
	vec2 drift = vec2(0.0);
	for (int i = 0; i < 8; i++) {
		if (i >= u_blob_count) {
			break;
		}
		// 与 RustFog.density_at() 同一条 smoothstep，多团同样取 max（不是求和）
		float dist = distance(v_world.xz, u_blob_xy[i]);
		d = max(d, 1.0 - smoothstep(0.0, 1.0, clamp(dist / u_radius, 0.0, 1.0)));
		drift = u_blob_vel[i];
	}
	if (d <= 0.002) {
		discard;
	}
	// 翻滚：噪声按 drift*t 平移，等于粉尘被云带着一起走 ——
	// 所以哪怕站在雾心不动，也能看出这片东西在往哪边流
	vec2 scroll = drift * u_time;
	float n_fine = texture(u_noise, (v_world.xz - scroll) * u_churn_fine).r;
	float n_coarse = texture(u_noise, (v_world.xz + scroll * 0.35) * u_churn_coarse
		+ vec2(u_time * 0.006, 0.0)).g;
	float churn = clamp(n_fine * 0.62 + n_coarse * 0.58, 0.0, 1.0);
	float vis = smoothstep(u_vis_lo, u_vis_hi, d);
	float a = vis * u_opacity * (0.42 + 0.78 * churn);
	// BUG-245｜核心落地时在它周围把雾毯平滑渐隐，避免半透明雾盖住核心顶部；
	// 全图其余区域雾完全不变，风暴表现保留（雾毯不整体消失）。
	if (u_core_mask > 0.5) {
		float cd = distance(v_world.xz, u_core_pos.xz);
		a *= smoothstep(u_core_radius * 0.55, u_core_radius, cd);
	}
	if (a < 0.004) {
		discard;
	}
	ALBEDO = u_color;
	ALPHA = clamp(a, 0.0, 1.0);
}
