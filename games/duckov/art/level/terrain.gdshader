shader_type spatial;
// 地形着色：三层尺度的细节叠在一起，才有"近看有颗粒、远看有块面"的层次。
//   1) 分类层：art/level/terrain_mask.res，1 m 一个纹素的 RGBA 权重图
//      （R 路面 G 夯实土 B 草 A 湿泥，剩下的算裸土），逐像素混合，边界不再是 2 m 的台阶；
//   2) 噪声层：256² 可平铺噪声按世界坐标取三个尺度——区域 / 斑块 / 颗粒，
//      每个尺度各自按距离淡出，远处不会闪；
//   3) 法线层：用高频噪声的梯度扰动法线。地形几何只有 2 m 一格，光靠 albedo
//      永远是塑料板，起伏感全靠这一层。
// 噪声贴图由 scripts/terrain.gd 运行时生成；掩码由 tools/bake_terrain.gd 烘焙。

uniform sampler2D u_noise;
uniform sampler2D u_mask;
// 掩码覆盖的世界矩形（x, z）+ 尺寸，用来把世界坐标换成 uv
uniform vec2 u_mask_origin = vec2(-40.0, -950.0);
uniform vec2 u_mask_size = vec2(840.0, 1210.0);

// ---- 调色板（线性空间，最终统一乘 u_brightness）----
uniform vec3 u_grass : source_color = vec3(0.22, 0.42, 0.11);
uniform vec3 u_grass_deep : source_color = vec3(0.11, 0.27, 0.05);
uniform vec3 u_grass_dry : source_color = vec3(0.38, 0.33, 0.16);
uniform vec3 u_grass_wild : source_color = vec3(0.20, 0.32, 0.10);
uniform vec3 u_dirt : source_color = vec3(0.24, 0.17, 0.10);
uniform vec3 u_dirt_dry : source_color = vec3(0.34, 0.25, 0.14);
uniform vec3 u_sand : source_color = vec3(0.44, 0.37, 0.25);
uniform vec3 u_gravel : source_color = vec3(0.36, 0.34, 0.30);
uniform vec3 u_compact : source_color = vec3(0.28, 0.25, 0.21);
uniform vec3 u_rock : source_color = vec3(0.33, 0.31, 0.28);
uniform vec3 u_mud : source_color = vec3(0.13, 0.12, 0.09);

// 整体亮度：场景本身偏曝所以地面压得比肉眼预期暗，但要留住草 / 土 / 路的色相差
uniform float u_brightness : hint_range(0.1, 2.0) = 0.38;
// 四个噪声尺度：区域(~400 m) / 斑块(~22 m) / 颗粒(~3 m) / 微颗粒(~0.9 m)
uniform float u_scale_zone : hint_range(0.0002, 0.01) = 0.0025;
uniform float u_scale_patch : hint_range(0.002, 0.2) = 0.045;
uniform float u_scale_grain : hint_range(0.02, 1.5) = 0.34;
uniform float u_scale_micro : hint_range(0.1, 6.0) = 1.15;
uniform float u_patch : hint_range(0.0, 1.0) = 0.55;
uniform float u_rock_slope : hint_range(0.0, 1.0) = 0.30;
uniform float u_normal_strength : hint_range(0.0, 2.0) = 0.85;
uniform float u_ao_strength : hint_range(0.0, 1.0) = 0.75;
// 各噪声层开始/彻底淡出的距离（米）：远处高频只会闪，按层淡掉
uniform float u_fade_near : hint_range(10.0, 400.0) = 70.0;
uniform float u_fade_far : hint_range(50.0, 1200.0) = 260.0;

varying vec3 v_world;
varying vec3 v_norm;
varying float v_ao;


void vertex() {
	vec4 wp = MODEL_MATRIX * vec4(VERTEX, 1.0);
	v_world = wp.xyz;
	v_norm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	// 顶点色只带遮蔽（烘焙时算的凹陷度）
	v_ao = COLOR.a;
}


// 按层取噪声：dist 越远，高频越往中值收
vec3 noise_at(vec2 w, float scale, float fade) {
	return mix(vec3(0.5), texture(u_noise, w * scale).rgb, fade);
}


void fragment() {
	vec3 n_world = normalize(v_norm);
	float slope = 1.0 - clamp(n_world.y, 0.0, 1.0);
	float dist = length(v_world - CAMERA_POSITION_WORLD);
	// 颗粒层 60 m 外就淡掉，斑块层撑到 260 m，区域层全程保留
	float fade_grain = 1.0 - smoothstep(u_fade_near * 0.55, u_fade_far * 0.55, dist);
	float fade_patch = 1.0 - smoothstep(u_fade_near, u_fade_far, dist);
	// 微颗粒只在脚边十几米内存在：再远就不到一个像素，只会闪
	float fade_micro = 1.0 - smoothstep(9.0, 30.0, dist);

	// 陡坡上按 ZY 采一遍，避免噪声在立面被拉成条纹
	float tri = smoothstep(0.25, 0.65, slope);
	vec2 w_xz = v_world.xz;
	vec2 w_zy = v_world.zy;
	vec2 w_det = mix(w_xz, w_zy, tri);

	vec3 nz_zone = texture(u_noise, w_xz * u_scale_zone).rgb;
	vec3 nz_patch = noise_at(w_det, u_scale_patch, fade_patch);
	vec3 nz_grain = noise_at(w_det, u_scale_grain, fade_grain);
	vec3 nz_micro = noise_at(w_det, u_scale_micro, fade_micro);

	// ---- 1. 分类权重 ----
	vec4 m = texture(u_mask, (v_world.xz - u_mask_origin) / u_mask_size);
	float w_road = m.r;
	float w_built = m.g;
	float rest = max(1.0 - w_road - w_built, 0.001);
	float w_grass = clamp(m.b / rest, 0.0, 1.0);
	float w_mud = clamp(m.a / rest, 0.0, 1.0);
	float w_dirt = clamp(1.0 - w_grass - w_mud, 0.0, 1.0);

	// ---- 2. 区域：超低频噪声把整张图分成偏湿的绿野和偏干的黄草滩 ----
	float zone = clamp(nz_zone.r * 1.35 - 0.15, 0.0, 1.0);
	float zone2 = clamp(nz_zone.b * 1.2 - 0.1, 0.0, 1.0);

	// ---- 3. 各类地表的基色：每类都有自己的斑块与颗粒，不是一块死色 ----
	// 裸土：干湿两档 + 颗粒；高处偏沙
	vec3 dirt_c = mix(u_dirt, u_dirt_dry, clamp(nz_patch.r * 1.3 - 0.15, 0.0, 1.0));
	dirt_c = mix(dirt_c, u_sand, clamp((v_world.y - 4.0) / 12.0, 0.0, 1.0) * 0.45);
	dirt_c *= 0.86 + 0.28 * nz_grain.g;
	dirt_c *= 0.92 + 0.16 * nz_micro.b;
	// 草：深浅两档交错，再按区域压向枯黄
	vec3 grass_c = mix(u_grass_deep, u_grass, clamp(nz_patch.b * 1.25 - 0.1, 0.0, 1.0));
	grass_c = mix(grass_c, u_grass_wild, zone2 * 0.35);
	grass_c = mix(grass_c, u_grass_dry, zone * 0.30);
	// 草的颗粒：细密的高频亮暗，模拟草叶丛的明暗，这是近景"有东西看"的关键
	grass_c *= 0.80 + 0.42 * nz_grain.r;
	grass_c *= 0.94 + 0.14 * nz_patch.g;
	// 微颗粒：贴地看时的一层细砂质感，不然近处就是一块纯色
	grass_c *= 0.90 + 0.20 * nz_micro.g;
	// 湿泥：更深、更暗，低洼积水感
	vec3 mud_c = u_mud * (0.82 + 0.36 * nz_patch.g);
	// 夯实土 / 路面：被人和车压实，颗粒偏细偏匀
	vec3 compact_c = u_compact * (0.88 + 0.22 * nz_grain.b);
	vec3 road_c = u_gravel * (0.84 + 0.30 * nz_grain.g) * (0.95 + 0.12 * nz_patch.r);
	// 岩石：陡坡露出来，带块状裂纹
	float rock = smoothstep(u_rock_slope, u_rock_slope + 0.20, slope);
	vec3 rock_c = u_rock * (0.72 + 0.52 * nz_patch.g) * (0.88 + 0.26 * nz_grain.b);

	// ---- 4. 按权重合成（覆盖顺序：土 → 草 → 泥 → 夯实土 → 路面 → 岩石）----
	vec3 col = dirt_c;
	col = mix(col, grass_c, w_grass);
	col = mix(col, mud_c, w_mud);
	col = mix(col, compact_c, w_built);
	col = mix(col, road_c, w_road);
	// 坡上的碎屑带：中频噪声决定哪一段露岩，边界不成直线
	float debris = rock * clamp(0.35 + nz_patch.b * 0.9, 0.0, 1.0);
	col = mix(col, rock_c, debris);

	// ---- 5. 法线扰动：噪声梯度当高度场，坡度越陡扰动越强 ----
	// 差分步长取半个草丛的尺度：梯度 = 相邻差 / 步长
	float e = 0.45;
	vec2 o = vec2(e, 0.0);
	float h0 = texture(u_noise, (w_det + vec2(0.0)) * u_scale_grain).g;
	float hx = texture(u_noise, (w_det + o.xy) * u_scale_grain).g;
	float hz = texture(u_noise, (w_det + o.yx) * u_scale_grain).g;
	float p0 = texture(u_noise, w_det * u_scale_patch).r;
	float px = texture(u_noise, (w_det + o.xy) * u_scale_patch).r;
	float pz = texture(u_noise, (w_det + o.yx) * u_scale_patch).r;
	// 微颗粒要用更短的步长取差分，否则 0.9 m 的起伏被 0.45 m 的步长抹平
	float m0 = texture(u_noise, w_det * u_scale_micro).b;
	float mx = texture(u_noise, (w_det + vec2(0.12, 0.0)) * u_scale_micro).b;
	float mz = texture(u_noise, (w_det + vec2(0.0, 0.12)) * u_scale_micro).b;
	// 颗粒层给细碎起伏，斑块层给大坡度起伏；草地起伏最碎，路面几乎平
	float rough = mix(0.35, 1.0, w_grass) * (1.0 - w_road * 0.75) * (0.6 + 0.8 * debris);
	float dx = -((hx - h0) + (px - p0) * 1.6 * fade_patch + (mx - m0) * 0.6 * fade_micro)
			* u_normal_strength * rough * fade_grain;
	float dz = -((hz - h0) + (pz - p0) * 1.6 * fade_patch + (mz - m0) * 0.6 * fade_micro)
			* fade_grain;
	vec3 tangent = normalize(cross(vec3(0.0, 0.0, 1.0), n_world) + vec3(1e-4, 0.0, 0.0));
	vec3 bitan = normalize(cross(n_world, tangent));
	vec3 n_bump = normalize(n_world + tangent * dx + bitan * dz);
	NORMAL = normalize((VIEW_MATRIX * vec4(n_bump, 0.0)).xyz);

	// ---- 6. 明暗：烘焙的凹陷遮蔽 + 大尺度起伏 + 湿地压暗 ----
	float ao = mix(1.0, v_ao, u_ao_strength);
	col *= ao;
	// 大尺度明暗，避免整片一个亮度
	col *= 0.93 + 0.15 * nz_patch.r;

	ALBEDO = col * u_brightness;
	AO = ao;
	AO_LIGHT_AFFECT = 0.6;
	// 泥地湿、路面干：粗糙度分开，才有材质区别而不只是颜色区别
	float wet = clamp(w_mud * 1.4 + max(-v_world.y, 0.0) * 0.05, 0.0, 1.0);
	ROUGHNESS = mix(1.0, 0.55, wet) * (1.0 - w_road * 0.15);
	SPECULAR = mix(0.0, 0.25, wet);
}
