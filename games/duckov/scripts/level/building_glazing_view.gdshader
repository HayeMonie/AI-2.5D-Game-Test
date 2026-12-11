shader_type spatial;
render_mode depth_prepass_alpha;

uniform sampler2D albedo_map : source_color, hint_default_white, repeat_enable;
uniform vec4 tint : source_color = vec4(1.);
uniform bool vertex_color;
uniform vec2 uv_scale = vec2(1.);
uniform vec2 uv_offset;
uniform float rough = .45;
uniform float metal = 0.;
uniform mat4 site_inverse;
uniform sampler2D reach_map : filter_nearest, repeat_disable;
uniform vec2 eye_xz;
uniform vec2 facing;
uniform float half_angle;
uniform float body_y;
varying vec3 site_point;

void vertex() {
	site_point = (site_inverse * MODEL_MATRIX * vec4(VERTEX,1.)).xyz;
}
void fragment() {
	vec2 delta = site_point.xz - eye_xz;
	float angle = atan(facing.x*delta.y-facing.y*delta.x, dot(facing,delta));
	int last = textureSize(reach_map,0).x-1;
	int index = clamp(int((angle/half_angle*.5+.5)*float(last)),0,last-1);
	float reached = min(texelFetch(reach_map,ivec2(index,0),0).r,texelFetch(reach_map,ivec2(index+1,0),0).r);
	float can_see = (1.-smoothstep(half_angle-.045,half_angle,abs(angle))) *
			(1.-smoothstep(reached-.03,reached+.025,length(delta)));
	// An intact pane between the camera and the avatar may also fade locally, so
	// looking away from the window never replaces the player with a sheet of glass.
	vec3 camera_local=(site_inverse*vec4(CAMERA_POSITION_WORLD,1.)).xyz;
	vec3 ray=(PROJECTION_MATRIX[3][3]>.5) ? mat3(site_inverse)*(-INV_VIEW_MATRIX[2].xyz) : site_point-camera_local;
	if(ray.y<-.0001) {
		float t=(body_y-site_point.y)/ray.y;
		if(t>=0.) {
			can_see=max(can_see,1.-smoothstep(.30,.55,distance((site_point+ray*t).xz,eye_xz)));
		}
	}
	vec4 base=texture(albedo_map,UV*uv_scale+uv_offset)*tint;
	ALBEDO=base.rgb*(vertex_color?COLOR.rgb:vec3(1.));
	ROUGHNESS=rough; METALLIC=metal;
	ALPHA=base.a*mix(1.,.18,can_see);
}
