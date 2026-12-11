shader_type spatial;
render_mode unshaded, depth_draw_never, depth_test_disabled, cull_disabled, fog_disabled, shadows_disabled;

uniform sampler2D scene_depth : hint_depth_texture, repeat_disable, filter_nearest;
uniform sampler2D scene_color : hint_screen_texture, repeat_disable, filter_nearest;
uniform sampler2D sight_depth : filter_nearest, repeat_disable;
uniform vec4 rooms[64]; // world-space minimum and maximum XZ
uniform float room_state[64]; // 0 unknown, 1 visited, 2 occupied
uniform int count;
uniform int primary_count;
uniform bool indoors;
uniform vec2 eye;
uniform vec2 forward_xz;
uniform float half_angle;
uniform float feet_y;
void vertex() { POSITION = vec4(VERTEX.xy, 1., 1.); }
float sight(vec2 delta) {
	if (length(delta)<.28) { return 1.; }
	float angle=atan(forward_xz.x*delta.y-forward_xz.y*delta.x,dot(forward_xz,delta));
	if (abs(angle)>=half_angle) { return 0.; }
	int last=textureSize(sight_depth,0).x-1;
	float u=clamp((angle/half_angle*.5+.5)*float(last),0.,float(last));
	int i=clamp(int(u),0,last-1);
	float a=texelFetch(sight_depth,ivec2(i,0),0).r;
	float b=texelFetch(sight_depth,ivec2(i+1,0),0).r;
	float reach=abs(a-b)<.45 ? mix(a,b,fract(u)) : min(a,b);
	return (1.-smoothstep(reach-.03,reach+.04,length(delta))) *
		(1.-smoothstep(half_angle-.025,half_angle,abs(angle)));
}
void fragment() {
	float z=texture(scene_depth,SCREEN_UV).r;
	#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 ndc=vec3(SCREEN_UV,z)*2.-1.;
	#else
	vec3 ndc=vec3(SCREEN_UV*2.-1.,z);
	#endif
	vec4 view=INV_PROJECTION_MATRIX*vec4(ndc,1.);
	vec3 world=(INV_VIEW_MATRIX*vec4(view.xyz/view.w,1.)).xyz;
	float state=-1.; bool primary=true;
	for(int i=0;i<64;i++) {
		if(i>=count) {break;}
		vec4 r=rooms[i];
		if(all(greaterThanEqual(world.xz,r.xy)) && all(lessThanEqual(world.xz,r.zw))) {
			state=max(state,room_state[i]);
			primary=i<primary_count;
		}
	}
	float live=(primary ? sight(world.xz-eye) : 0.);
	float shadow=0.;
	vec3 dark=vec3(.003,.004,.006);
	if (state>=0. && state<1.5) {
		shadow=1.-live;
		if(state>.5) {
			float value=dot(texture(scene_color,SCREEN_UV).rgb,vec3(.2126,.7152,.0722));
			dark+=vec3(.057,.056,.052)*value;
		}
	} else if (state<0. && indoors) {
		// Keep a neutral trace of the street, without leaking colour/activity
		// around the cut edge of a physically opaque door or privacy pane.
		float value=dot(texture(scene_color,SCREEN_UV).rgb,vec3(.2126,.7152,.0722));
		dark+=vec3(.019,.02,.022)*value;
		shadow=1.-live;
	}
	// Do not paint the avatar dark where its shoulders project across a boundary.
	if(distance(world.xz,eye)<.46 && world.y>=feet_y-.02 && world.y<feet_y+2.0) {shadow=0.;}
	ALBEDO=dark;
	ALPHA=shadow;
}
