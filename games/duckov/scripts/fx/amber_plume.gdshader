shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_lambert_wrap, specular_disabled, skip_vertex_transform;

// One instanced draw per family. The painted cells have no horizon or cast shadow;
// the renderer places them at separate depths around the actual hit.
uniform sampler2D brushes : source_color, filter_linear_mipmap, repeat_disable;
uniform int family = 0; // 0 flash, 1 fire, 2 smoke, 3 ground dust, 4 cinders, 5 contact, 6 jets
uniform bool grounded = false;
uniform float clock = 0.0;
uniform float variant = 0.0;
uniform float span = 7.4;
uniform float amount = 1.0;
varying flat vec4 brush; // cell index, opacity, life fraction, seed

float hash1(float p) { return fract(sin(p * 31.316 + 11.94) * 16735.391); }
float noise2(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	f = f*f*(3.0-2.0*f);
	float n = i.x + 57.0*i.y;
	return mix(mix(hash1(n),hash1(n+1.0),f.x),mix(hash1(n+57.0),hash1(n+58.0),f.x),f.y);
}
void vertex() {
	float id = float(INSTANCE_ID);
	float seed = id + variant + float(family)*19.7;
	float a = hash1(seed + 2.3), b = hash1(seed + 5.7), c = hash1(seed + 7.1);
	float theta = TAU * ((id + 0.6*(a-0.5))/amount + variant*0.137);
	vec3 outdir = vec3(cos(theta),0.0,sin(theta));
	vec3 offset = vec3(0.0);
	vec2 dims = vec2(1.0);
	float t = 0.0, opacity = 0.0, cell = 0.0, tilt = 0.0, mirror = 1.0;
	float incl = grounded ? 1.0 : -1.15 + 2.6*b;
	vec3 shoot = normalize(outdir * (0.60 + a) + vec3(0.0,incl*(0.4+0.9*c),0.0));
	vec2 axis = (VIEW_MATRIX*vec4(shoot,0.0)).xy;
	float az = atan(-axis.x, axis.y + 0.0001);
	if (family == 0) {
		t = clamp(clock/0.125,0.0,1.0);
		offset.y = grounded ? 0.32 : 0.0;
		dims = vec2(2.45,2.0)*(0.55+0.65*t);
		opacity = pow(1.0-t,1.45);
	} else if (family == 1) {
		// One attached hot mass and several rolling pockets, at different depths.
		float born = id < 0.5 ? 0.0 : 0.006+0.047*a;
		t = clamp((clock-born)/(0.22 + 0.11*c),0.0,1.0);
		float push = 1.0-pow(1.0-t,3.0);
		offset = shoot*(id < 0.5 ? 0.1*push : 0.18+(0.95+0.60*b)*push);
		offset.y += grounded ? 0.50+0.55*t : 0.0;
		dims = vec2(1.80+0.70*a,1.50+0.67*b)*(0.50+0.73*push);
		tilt = az*0.49+(c-0.5)*(0.42+0.81*push);
		cell = mod(id,2.0);
		opacity = smoothstep(-0.07,0.08,(clock-born)*6.0)*(1.0-smoothstep(0.49,1.0,t));
	} else if (family == 2) {
		float born = 0.035 + a*0.13;
		t = clamp((clock-born)/(0.76+0.37*b),0.0,1.0);
		float push = 1.0-pow(1.0-t,2.9);
		offset = outdir*(0.17+(0.69+0.77*c)*push) + vec3(0.54,0.0,-0.16)*t*t;
		offset.y = grounded ? 0.50 + push*(0.46+0.94*b)+0.8*t : (b-0.5)*2.3*push+0.77*t;
		dims = vec2(1.65+0.5*c,1.48+0.7*b)*(0.42+0.96*push);
		tilt = (a-0.5)*0.83+(c-0.5)*0.55*t;
		cell = 2.0;
		opacity = (grounded ? 0.77 : 0.64)*smoothstep(0.0,0.15,t)*(1.0-smoothstep(0.32,1.0,t));
	} else if (family == 3) {
		float born = a*0.055;
		t = clamp((clock-born)/(0.52+0.33*c),0.0,1.0);
		float push = 1.0-pow(1.0-t,3.8);
		offset = outdir*(0.23+(2.1+0.86*a)*push);
		offset.y = 0.025 + 0.07*t*b;
		dims = vec2(2.6+0.8*a,0.60+0.40*b)*(0.33+0.93*push);
		tilt = (a-0.5)*0.18;
		cell = 3.0;
		opacity = 0.69*smoothstep(0.0,0.10,t)*(1.0-smoothstep(0.33,1.0,t));
	} else if (family == 4) {
		t = clamp(clock/(0.29+0.37*b),0.0,1.0);
		float push = 1.0-pow(1.0-t,1.9);
		offset = shoot*(0.20 + (2.1+1.65*b)*push);
		offset.y += (grounded ? 0.24 : 0.0) - 0.94*t*t;
		dims = vec2(0.045+0.043*a,0.22+0.33*c)*(1.0-0.56*t);
		tilt = az+0.55*t*t*(a-0.5);
		opacity = (1.0-smoothstep(0.42,1.0,t))*smoothstep(0.0,0.05,t);
	} else if (family == 6) {
		t = clamp((clock-a*0.018)/(0.28+c*0.14),0.0,1.0);
		float push = 1.0-pow(1.0-t,2.2);
		vec3 jet = normalize(outdir*mix(0.65,1.0,a) + vec3(0.0,grounded ? (0.40+1.1*c) : incl,0.0));
		vec2 proj = (VIEW_MATRIX*vec4(jet,0.0)).xy;
		tilt = atan(-proj.x,proj.y+0.0001);
		offset = jet*(0.33+(1.24+0.87*b)*push);
		offset.y += grounded ? 0.14 : 0.0;
		dims = vec2(0.24+0.47*push,0.70+0.92*push)*vec2(0.84+b*0.3,max(0.38,length(proj)));
		cell = 2.0;
		opacity = 0.70*smoothstep(0.0,0.11,t)*(1.0-smoothstep(0.27,1.0,t));
	} else {
		t = clamp(clock/0.69,0.0,1.0);
		offset.y = 0.035;
		dims = vec2(3.2,2.8)*(0.35+1.35*(1.0-pow(1.0-t,3.0)));
		opacity = 0.28*(1.0-smoothstep(0.27,1.0,t));
	}
	float size_scale = span / 7.4;
	vec4 center = MODELVIEW_MATRIX[3] + VIEW_MATRIX*vec4(offset*size_scale,0.0);
	if (family == 5) {
		vec3 floor_delta = vec3(VERTEX.x*dims.x,0.0,VERTEX.y*dims.y)*size_scale;
		center += VIEW_MATRIX*vec4(floor_delta,0.0);
	} else if (family == 3) {
		// Each puff travels radially across the floor, with a minimum visible
		// thickness even when the camera looks along its tangent.
		vec3 tangent = vec3(-outdir.z,0.0,outdir.x);
		vec3 right = normalize(vec3(INV_VIEW_MATRIX[0].x,0.0,INV_VIEW_MATRIX[0].z)+vec3(0.0001,0.0,0.0));
		if (dot(tangent,right)<0.0) { tangent = -tangent; }
		vec3 across = normalize(mix(right,tangent,0.27));
		vec3 away = cross(vec3(0.0,1.0,0.0),right);
		vec3 skirt = VERTEX.x*dims.x*across + VERTEX.y*dims.y*away*0.92;
		skirt.y += (VERTEX.y+0.5)*dims.y*0.70;
		center += VIEW_MATRIX*vec4(skirt*size_scale,0.0);
	} else {
		vec2 delta = VERTEX.xy * dims * size_scale;
		float cs = cos(tilt), sn = sin(tilt);
		center.xy += mat2(vec2(cs,sn),vec2(-sn,cs))*delta;
	}
	VERTEX = center.xyz;
	// Keep lighting mostly upward-facing, so a rotating camera can't relight the smoke.
	NORMAL = normalize((VIEW_MATRIX*vec4(0.12,0.98,-0.09,0.0)).xyz);
	mirror = b < 0.5 ? -1.0 : 1.0;
	brush = vec4(cell,opacity,t,mirror*(0.02+a));
}
void fragment() {
	vec2 p = UV;
	if (brush.w < 0.0) { p.x=1.0-p.x; }
	float t = brush.z, alpha = brush.y;
	vec3 col = vec3(0.0), glow = vec3(0.0);
	if (family == 0 || family == 5) {
		float r = length(2.0*p-1.0);
		float falloff = 1.0-smoothstep(0.0,1.0,r);
		alpha *= falloff*falloff;
		if (family == 0) { glow=vec3(1.6,1.03,0.42); }
		else { col=vec3(0.072,0.068,0.052); }
	} else if (family == 4) {
		float edge = max(abs(p.x-0.5)*2.0,abs(p.y-0.5)*2.0);
		alpha *= 1.0-smoothstep(0.54,1.0,edge);
		glow = mix(vec3(1.18,0.71,0.24),vec3(0.63,0.26,0.067),t);
	} else {
		// Erode the silhouette as hot edges cool and the dust mixes with air.
		float seed = abs(brush.w)*12.0;
		float n = noise2(p*5.5 + vec2(seed,1.8*t));
		p += (vec2(n,noise2(p*7.0+seed-1.4*t))-0.5) * (0.028+0.076*t);
		vec2 cell = vec2(mod(brush.x,2.0),floor(brush.x*0.5));
		vec4 art = texture(brushes,(cell+clamp(p,vec2(0.002),vec2(0.998)))*0.5);
		alpha *= art.a * smoothstep(-0.22,0.20,n-(t*t)*0.76);
		if (family == 1) {
			float hot = smoothstep(0.12,0.79,art.r) * smoothstep(0.12,0.63,art.g);
			glow = art.rgb * (0.06+hot*mix(1.18,0.50,t));
			col = art.rgb * (0.72-0.48*hot);
		} else {
			col = art.rgb * (family==3 ? vec3(0.68,0.71,0.68) : vec3(0.60,0.65,0.68));
			if (family==3) { alpha *= smoothstep(-0.06,0.25,1.0-p.y+0.14*(n-0.5)); }
			if (family==6) {
				col *= 0.71;
				alpha *= smoothstep(0.0,0.65,1.0-abs(p.x-0.5)*2.0);
			}
		}
	}
	ALBEDO = col;
	EMISSION = glow;
	ROUGHNESS = 1.0;
	ALPHA = clamp(alpha,0.0,1.0);
}
