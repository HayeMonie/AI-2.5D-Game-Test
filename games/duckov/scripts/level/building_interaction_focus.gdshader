shader_type spatial;
render_mode unshaded, cull_back, depth_draw_never, shadows_disabled;
uniform vec3 lo;
uniform vec3 hi;
uniform vec4 amber : source_color = vec4(1.0,0.73,0.38,1.0);
varying vec3 local_point;
void vertex(){ local_point=VERTEX; }
void fragment(){
	// Distance in screen pixels to each *edge*, not just to the nearest box face.
	vec3 d=max(min(local_point-lo,hi-local_point),vec3(0.0))/max(fwidth(local_point),vec3(0.0002));
	float second=max(min(d.x,d.y),min(max(d.x,d.y),d.z));
	float rim=pow(1.0-clamp(abs(dot(normalize(NORMAL),normalize(VIEW))),0.0,1.0),3.0);
	ALBEDO=amber.rgb;
	ALPHA=mix(.13,.92,max(1.0-smoothstep(.7,2.1,second),rim));
}
