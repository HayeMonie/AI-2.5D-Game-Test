shader_type spatial;
render_mode cull_disabled;
uniform vec4 tone : source_color = vec4(0.7, 0.72, 0.59, 1.0);
uniform int finish = 0;
varying vec2 metre;
void vertex() {
	metre = (MODEL_MATRIX * vec4(VERTEX, 1.)).xz;
}
float grain(vec2 at) {
	return fract(sin(dot(mod(at, 891.0), vec2(12.9898,78.233))) * 43758.545);
}
void fragment() {
	vec3 col = tone.rgb;
	if (finish == 1) {
		vec2 tile = metre / vec2(1.20, 0.60);
		tile.x += mod(floor(tile.y), 2.)*.5;
		vec2 f = abs(fract(tile - .5) - .5);
		vec2 aa = max(fwidth(tile), vec2(.0008));
		vec2 joint = 1.-smoothstep(vec2(0.), aa+vec2(.007), f);
		float fade = 1.-smoothstep(.07,.45,max(aa.x,aa.y));
		col *= 1.+fade*(.035*(grain(floor(tile))-.5)-.18*max(joint.x,joint.y));
	} else if (finish == 2) {
		float lawn = cos(metre.x * .29 + .3*sin(metre.y*.04));
		col *= .99+.045*lawn;
	} else if (finish == 3) {
		col *= .98+.035*sin(dot(metre,vec2(.37,.51))+.5*sin(metre.x*.2));
	}
	ALBEDO=col;
	ROUGHNESS= finish == 3 ? .38 : .92;
}
